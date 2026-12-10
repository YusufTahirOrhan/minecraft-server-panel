// Test fixture for the minimap reader (app\src\Minimap.cs): writes synthetic LevelDB databases and Bedrock subchunks.
// Everything here is written from the format description, with its own CRC and zlib code, so that a bug in the reader is not
// repeated by the writer. Only used by ProbeMinimap.cs.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;

static class Fx
{
    // Bitwise CRC-32C (no table: deliberately different from the reader's code).
    public static uint Crc(byte[] b, int off, int n)
    {
        uint c = 0xFFFFFFFFu;
        for (int i = off; i < off + n; i++)
        {
            c ^= b[i];
            for (int k = 0; k < 8; k++) c = (c & 1) == 1 ? (c >> 1) ^ 0x82F63B78u : c >> 1;
        }
        return ~c;
    }
    public static uint Crc(byte[] b) { return Crc(b, 0, b.Length); }
    public static uint Mask(uint c) { return unchecked(((c >> 15) | (c << 17)) + 0xa282ead8u); }

    public static void PutVar(List<byte> o, ulong v)
    {
        while (v >= 0x80) { o.Add((byte)(v | 0x80)); v >>= 7; }
        o.Add((byte)v);
    }
    public static void PutU32(List<byte> o, uint v) { for (int i = 0; i < 4; i++) o.Add((byte)(v >> (8 * i))); }
    public static void PutU64(List<byte> o, ulong v) { for (int i = 0; i < 8; i++) o.Add((byte)(v >> (8 * i))); }
    public static void PutSlice(List<byte> o, byte[] b) { PutVar(o, (ulong)b.Length); o.AddRange(b); }
    public static byte[] Ascii(string s) { return Encoding.ASCII.GetBytes(s); }

    public static byte[] IKey(byte[] user, ulong seq, byte type)
    {
        var o = new List<byte>(user);
        PutU64(o, (seq << 8) | type);
        return o.ToArray();
    }

    // zlib stream: header 78 9C, raw deflate, Adler-32 big-endian.
    public static byte[] Zlib(byte[] data)
    {
        var o = new List<byte> { 0x78, 0x9C };
        o.AddRange(RawDeflate(data));
        uint a = 1, b = 0;
        foreach (var x in data) { a = (a + x) % 65521; b = (b + a) % 65521; }
        uint ad = (b << 16) | a;
        o.Add((byte)(ad >> 24)); o.Add((byte)(ad >> 16)); o.Add((byte)(ad >> 8)); o.Add((byte)ad);
        return o.ToArray();
    }
    public static byte[] RawDeflate(byte[] data)
    {
        var ms = new MemoryStream();
        using (var d = new DeflateStream(ms, CompressionMode.Compress, true)) d.Write(data, 0, data.Length);
        return ms.ToArray();
    }

    // Chunk keys.
    public static byte[] ChunkKey(int x, int z, int dim, byte tag, int sub)
    {
        var o = new List<byte>();
        PutU32(o, (uint)x); PutU32(o, (uint)z);
        if (dim != 0) PutU32(o, (uint)dim);
        o.Add(tag);
        if (sub != int.MinValue) o.Add((byte)(sbyte)sub);
        return o.ToArray();
    }
    public static byte[] SubKey(int x, int z, int sub) { return ChunkKey(x, z, 0, 47, sub); }
    // A subchunk key of a dimension (0 overworld, 1 Nether, 2 End: x, z, [dimension], 47, index).
    public static byte[] SubKey(int x, int z, int dim, int sub) { return ChunkKey(x, z, dim, 47, sub); }
}

// SSTable writer: prefix-compressed entries (restart every RestartInterval), data blocks of about BlockSize bytes, one index
// block, an empty metaindex block and the 48-byte footer. Compression per block: 0 none, 2 zlib, 4 raw deflate,
// 1 = "snappy" (written as type 1 with the raw bytes: the reader must count it as unsupported, not crash).
class SstWriter
{
    public int BlockSize = 4096, RestartInterval = 16;
    public byte Compression = 0;
    public Func<int, byte> CompressionOfBlock;   // optional: per data block number
    public HashSet<int> CorruptCrcOfBlock = new HashSet<int>();
    readonly List<byte> file = new List<byte>();
    readonly List<KeyValuePair<byte[], byte[]>> pending = new List<KeyValuePair<byte[], byte[]>>();
    readonly List<KeyValuePair<byte[], byte[]>> index = new List<KeyValuePair<byte[], byte[]>>();
    int pendingSize, blockNumber;
    public byte[] Smallest, Largest;

    public void Add(byte[] ikey, byte[] value)
    {
        if (Smallest == null) Smallest = ikey;
        Largest = ikey;
        pending.Add(new KeyValuePair<byte[], byte[]>(ikey, value));
        pendingSize += ikey.Length + value.Length + 3;
        if (pendingSize >= BlockSize) FlushData();
    }

    static byte[] BuildBlock(List<KeyValuePair<byte[], byte[]>> entries, int restartInterval)
    {
        var o = new List<byte>();
        var restarts = new List<uint>();
        byte[] last = new byte[0];
        for (int i = 0; i < entries.Count; i++)
        {
            var k = entries[i].Key;
            int shared = 0;
            if (i % restartInterval == 0) restarts.Add((uint)o.Count);
            else while (shared < last.Length && shared < k.Length && last[shared] == k[shared]) shared++;
            Fx.PutVar(o, (ulong)shared);
            Fx.PutVar(o, (ulong)(k.Length - shared));
            Fx.PutVar(o, (ulong)entries[i].Value.Length);
            for (int j = shared; j < k.Length; j++) o.Add(k[j]);
            o.AddRange(entries[i].Value);
            last = k;
        }
        if (restarts.Count == 0) restarts.Add(0);
        foreach (var r in restarts) Fx.PutU32(o, r);
        Fx.PutU32(o, (uint)restarts.Count);
        return o.ToArray();
    }

    // Writes a block with its trailer; returns the handle (offset, size).
    KeyValuePair<ulong, ulong> WriteBlock(byte[] raw, byte type, bool corrupt)
    {
        byte[] contents = raw;
        if (type == 2) contents = Fx.Zlib(raw);
        else if (type == 4) contents = Fx.RawDeflate(raw);
        ulong offset = (ulong)file.Count;
        file.AddRange(contents);
        file.Add(type);
        var withType = new byte[contents.Length + 1];
        Buffer.BlockCopy(contents, 0, withType, 0, contents.Length);
        withType[contents.Length] = type;
        uint m = Fx.Mask(Fx.Crc(withType));
        if (corrupt) m ^= 0x10;
        Fx.PutU32(file, m);
        return new KeyValuePair<ulong, ulong>(offset, (ulong)contents.Length);
    }

    void FlushData()
    {
        if (pending.Count == 0) return;
        byte type = CompressionOfBlock != null ? CompressionOfBlock(blockNumber) : Compression;
        var h = WriteBlock(BuildBlock(pending, RestartInterval), type, CorruptCrcOfBlock.Contains(blockNumber));
        var hv = new List<byte>();
        Fx.PutVar(hv, h.Key); Fx.PutVar(hv, h.Value);
        index.Add(new KeyValuePair<byte[], byte[]>(pending[pending.Count - 1].Key, hv.ToArray()));
        pending.Clear();
        pendingSize = 0;
        blockNumber++;
    }

    public byte[] Finish()
    {
        FlushData();
        var meta = WriteBlock(BuildBlock(new List<KeyValuePair<byte[], byte[]>>(), RestartInterval), 0, false);
        var idx = WriteBlock(BuildBlock(index, 1), 0, false);
        var footer = new List<byte>();
        Fx.PutVar(footer, meta.Key); Fx.PutVar(footer, meta.Value);
        Fx.PutVar(footer, idx.Key); Fx.PutVar(footer, idx.Value);
        while (footer.Count < 40) footer.Add(0);
        footer.AddRange(new byte[] { 0x57, 0xfb, 0x80, 0x8b, 0x24, 0x75, 0x47, 0xdb });
        file.AddRange(footer);
        return file.ToArray();
    }
}

// Log writer (MANIFEST and *.log): 32 KB blocks, FULL/FIRST/MIDDLE/LAST fragments, zero padding when < 7 bytes are left.
class LogWriter
{
    public readonly List<byte> Data = new List<byte>();

    public void AddRecord(byte[] payload)
    {
        int pos = 0;
        bool first = true;
        do
        {
            int left = 32768 - Data.Count % 32768;
            if (left < 7) { for (int i = 0; i < left; i++) Data.Add(0); left = 32768; }
            int avail = left - 7;
            int n = Math.Min(avail, payload.Length - pos);
            bool last = pos + n == payload.Length;
            byte type = first && last ? (byte)1 : first ? (byte)2 : last ? (byte)4 : (byte)3;
            var body = new byte[n + 1];
            body[0] = type;
            Buffer.BlockCopy(payload, pos, body, 1, n);
            Fx.PutU32(Data, Fx.Mask(Fx.Crc(body)));
            Data.Add((byte)n); Data.Add((byte)(n >> 8));
            Data.Add(type);
            for (int i = 0; i < n; i++) Data.Add(payload[pos + i]);
            pos += n;
            first = false;
        } while (pos < payload.Length);
    }

    public byte[] ToArray() { return Data.ToArray(); }
}

// WriteBatch: u64 sequence, u32 count, ops.
class Batch
{
    public ulong Seq;
    readonly List<byte> ops = new List<byte>();
    int count;
    public Batch(ulong seq) { Seq = seq; }
    public Batch Put(byte[] k, byte[] v) { ops.Add(1); Fx.PutSlice(ops, k); Fx.PutSlice(ops, v); count++; return this; }
    public Batch Delete(byte[] k) { ops.Add(0); Fx.PutSlice(ops, k); count++; return this; }
    public byte[] ToArray()
    {
        var o = new List<byte>();
        Fx.PutU64(o, Seq);
        Fx.PutU32(o, (uint)count);
        o.AddRange(ops);
        return o.ToArray();
    }
}

class EditBuilder
{
    readonly List<byte> o = new List<byte>();
    public EditBuilder Comparator(string s) { Fx.PutVar(o, 1); Fx.PutSlice(o, Fx.Ascii(s)); return this; }
    public EditBuilder LogNumber(ulong n) { Fx.PutVar(o, 2); Fx.PutVar(o, n); return this; }
    public EditBuilder NextFile(ulong n) { Fx.PutVar(o, 3); Fx.PutVar(o, n); return this; }
    public EditBuilder LastSeq(ulong n) { Fx.PutVar(o, 4); Fx.PutVar(o, n); return this; }
    public EditBuilder CompactPointer(int level, byte[] k) { Fx.PutVar(o, 5); Fx.PutVar(o, (ulong)level); Fx.PutSlice(o, k); return this; }
    public EditBuilder Deleted(int level, ulong n) { Fx.PutVar(o, 6); Fx.PutVar(o, (ulong)level); Fx.PutVar(o, n); return this; }
    public EditBuilder NewFile(int level, ulong n, ulong size, byte[] smallest, byte[] largest)
    {
        Fx.PutVar(o, 7); Fx.PutVar(o, (ulong)level); Fx.PutVar(o, n); Fx.PutVar(o, size); Fx.PutSlice(o, smallest); Fx.PutSlice(o, largest);
        return this;
    }
    public EditBuilder PrevLog(ulong n) { Fx.PutVar(o, 9); Fx.PutVar(o, n); return this; }
    public EditBuilder RawTag(ulong tag, ulong value) { Fx.PutVar(o, tag); Fx.PutVar(o, value); return this; }
    public byte[] ToArray() { return o.ToArray(); }
}

// Writes a complete database folder: tables (by level), logs, MANIFEST-<n> and CURRENT.
class DbBuilder
{
    public readonly string Dir;
    public string Comparator = "leveldb.BytewiseComparator";
    public ulong LogNumber = 0, ManifestNumber = 2;
    readonly List<byte[]> extraEdits = new List<byte[]>();
    readonly List<Tuple<int, ulong, byte[], byte[], byte[]>> tables = new List<Tuple<int, ulong, byte[], byte[], byte[]>>();

    public DbBuilder(string dir)
    {
        Dir = dir;
        if (Directory.Exists(dir)) Directory.Delete(dir, true);
        Directory.CreateDirectory(dir);
    }

    // Entries: (user key, seq, type, value); sorted here in internal key order.
    public static List<Tuple<byte[], ulong, byte, byte[]>> Sort(IEnumerable<Tuple<byte[], ulong, byte, byte[]>> e)
    {
        var l = e.ToList();
        l.Sort((a, b) =>
        {
            int n = Math.Min(a.Item1.Length, b.Item1.Length);
            for (int i = 0; i < n; i++) if (a.Item1[i] != b.Item1[i]) return a.Item1[i].CompareTo(b.Item1[i]);
            int c = a.Item1.Length.CompareTo(b.Item1.Length);
            return c != 0 ? c : b.Item2.CompareTo(a.Item2);
        });
        return l;
    }

    public void Table(int level, ulong number, IEnumerable<Tuple<byte[], ulong, byte, byte[]>> entries, SstWriter w)
    {
        w = w ?? new SstWriter();
        foreach (var e in Sort(entries)) w.Add(Fx.IKey(e.Item1, e.Item2, e.Item3), e.Item4);
        var bytes = w.Finish();
        File.WriteAllBytes(Path.Combine(Dir, number.ToString("D6") + ".ldb"), bytes);
        tables.Add(Tuple.Create(level, number, w.Smallest, w.Largest, bytes));
    }

    public void Log(ulong number, IEnumerable<Batch> batches)
    {
        var lw = new LogWriter();
        foreach (var b in batches) lw.AddRecord(b.ToArray());
        File.WriteAllBytes(Path.Combine(Dir, number.ToString("D6") + ".log"), lw.ToArray());
    }

    public void Edit(byte[] edit) { extraEdits.Add(edit); }

    public void Finish()
    {
        var lw = new LogWriter();
        lw.AddRecord(new EditBuilder().Comparator(Comparator).ToArray());
        foreach (var t in tables)
            lw.AddRecord(new EditBuilder().NewFile(t.Item1, t.Item2, (ulong)t.Item5.Length, t.Item3, t.Item4).ToArray());
        lw.AddRecord(new EditBuilder().LogNumber(LogNumber).PrevLog(0).NextFile(1000).LastSeq(1000000).ToArray());
        foreach (var e in extraEdits) lw.AddRecord(e);
        var name = "MANIFEST-" + ManifestNumber.ToString("D6");
        File.WriteAllBytes(Path.Combine(Dir, name), lw.ToArray());
        File.WriteAllText(Path.Combine(Dir, "CURRENT"), name + "\n", new UTF8Encoding(false));
    }

    public static Tuple<byte[], ulong, byte, byte[]> Put(byte[] k, ulong seq, byte[] v) { return Tuple.Create(k, seq, (byte)1, v); }
    public static Tuple<byte[], ulong, byte, byte[]> Del(byte[] k, ulong seq) { return Tuple.Create(k, seq, (byte)0, new byte[0]); }
}

// Bedrock SubChunkPrefix values (little-endian NBT palettes).
class SubChunkBuilder
{
    public int Version = 9;
    public int YIndex;
    public int BitsPerBlock = -1;    // -1: smallest that fits the palette
    public bool Runtime;
    public bool NoCountForSingle;    // bpb 0 written without the palette count
    public readonly List<Tuple<string, Dictionary<string, object>>> Palette = new List<Tuple<string, Dictionary<string, object>>>();
    public readonly int[] Blocks = new int[4096];   // palette indices, index = (x << 8) | (z << 4) | y
    public SubChunkBuilder Waterlog;                // second storage (palette of the "liquid" layer)

    public SubChunkBuilder(params string[] names) { foreach (var n in names) Palette.Add(Tuple.Create(n, new Dictionary<string, object>())); }

    public int Add(string name, Dictionary<string, object> states)
    {
        Palette.Add(Tuple.Create(name, states ?? new Dictionary<string, object>()));
        return Palette.Count - 1;
    }

    public static int Index(int x, int y, int z) { return (x << 8) | (z << 4) | y; }
    public void Set(int x, int y, int z, int p) { Blocks[Index(x, y, z)] = p; }
    public void Fill(int p) { for (int i = 0; i < 4096; i++) Blocks[i] = p; }
    public void Layer(int y, int p) { for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) Set(x, y, z, p); }

    static void NbtString(List<byte> o, string s)
    {
        var b = Encoding.UTF8.GetBytes(s);
        o.Add((byte)b.Length); o.Add((byte)(b.Length >> 8));
        o.AddRange(b);
    }

    static void NbtCompound(List<byte> o, string name, Dictionary<string, object> states)
    {
        o.Add(10); NbtString(o, "");
        o.Add(8); NbtString(o, "name"); NbtString(o, name);
        o.Add(10); NbtString(o, "states");
        foreach (var kv in states)
        {
            if (kv.Value is string) { o.Add(8); NbtString(o, kv.Key); NbtString(o, (string)kv.Value); }
            else if (kv.Value is int) { o.Add(3); NbtString(o, kv.Key); Fx.PutU32(o, (uint)(int)kv.Value); }
            else if (kv.Value is byte) { o.Add(1); NbtString(o, kv.Key); o.Add((byte)kv.Value); }
        }
        o.Add(0);
        o.Add(3); NbtString(o, "version"); Fx.PutU32(o, 18100737);
        // Extra tags the reader must skip: a list of floats and a long array.
        o.Add(9); NbtString(o, "x_list"); o.Add(5); Fx.PutU32(o, 2); Fx.PutU32(o, 0); Fx.PutU32(o, 0);
        o.Add(12); NbtString(o, "x_longs"); Fx.PutU32(o, 1); Fx.PutU64(o, 7);
        o.Add(0);
    }

    void WriteStorage(List<byte> o)
    {
        int bits = BitsPerBlock;
        if (bits < 0)
        {
            bits = 0;
            int[] all = { 0, 1, 2, 3, 4, 5, 6, 8, 16 };
            foreach (var b in all) { bits = b; if (Palette.Count <= (1 << b)) break; }
        }
        o.Add((byte)((bits << 1) | (Runtime ? 1 : 0)));
        if (bits > 0)
        {
            int per = 32 / bits;
            int words = (4096 + per - 1) / per;
            for (int w = 0; w < words; w++)
            {
                uint word = 0;
                for (int k = 0; k < per; k++)
                {
                    int i = w * per + k;
                    if (i < 4096) word |= (uint)Blocks[i] << (k * bits);
                }
                Fx.PutU32(o, word);
            }
        }
        if (!(bits == 0 && NoCountForSingle)) Fx.PutU32(o, (uint)Palette.Count);
        foreach (var p in Palette) NbtCompound(o, p.Item1, p.Item2);
    }

    public byte[] ToArray()
    {
        var o = new List<byte>();
        o.Add((byte)Version);
        if (Version == 8 || Version == 9)
        {
            o.Add((byte)(Waterlog != null ? 2 : 1));
            if (Version == 9) o.Add((byte)(sbyte)YIndex);
        }
        WriteStorage(o);
        if (Waterlog != null && Version != 1) Waterlog.WriteStorage(o);
        return o.ToArray();
    }
}
