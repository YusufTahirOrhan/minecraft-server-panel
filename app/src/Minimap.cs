// Minecraft Server Panel - minimap: a read-only reader for the Bedrock world database (Mojang's LevelDB fork) and the tools
// built on it. Nothing here writes into a world folder: tables and logs are opened with FileShare.ReadWrite | FileShare.Delete,
// no LOCK file is taken and nothing is ever written next to them.
// This file does not depend on the panel (ServerPanel.cs); the tests compile it on its own.
//   ServerPanel.exe --minimap-inspect <db dir>   prints what the reader finds (tables, logs, compression, keys, subchunks, blocks).
//   ServerPanel.exe --minimap-worker --source <db dir or Java region folder> --out <dir> [--force]
//                                                renders the overworld into tiles\0\<level>\<x>_<z>.png (manual mode; a folder
//                                                of r.<x>.<z>.mca files is drawn by JavaMap.cs).
//   ServerPanel.exe --minimap-worker --app <app folder> --world <name> [--edition java] [--force]
//                                                one refresh started by the panel: snapshot (SnapshotManager), then render into
//                                                app\minimap\<world key>\ (background priority, duty cycle).

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

namespace MinecraftServerPanel.Minimap
{
    // CRC-32C (Castagnoli, reflected polynomial 0x82F63B78) and LevelDB's CRC masking.
    static class Crc32C
    {
        static readonly uint[] table = MakeTable();

        static uint[] MakeTable()
        {
            var t = new uint[256];
            for (uint i = 0; i < 256; i++)
            {
                uint c = i;
                for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? (c >> 1) ^ 0x82F63B78u : c >> 1;
                t[i] = c;
            }
            return t;
        }

        internal static uint Compute(byte[] data, int offset, int count)
        {
            uint c = 0xFFFFFFFFu;
            for (int i = offset; i < offset + count; i++) c = table[(c ^ data[i]) & 0xFF] ^ (c >> 8);
            return c ^ 0xFFFFFFFFu;
        }

        // Continues a CRC over more bytes (crc is the value returned for the bytes before).
        internal static uint Extend(uint crc, byte[] data, int offset, int count)
        {
            uint c = crc ^ 0xFFFFFFFFu;
            for (int i = offset; i < offset + count; i++) c = table[(c ^ data[i]) & 0xFF] ^ (c >> 8);
            return c ^ 0xFFFFFFFFu;
        }

        internal const uint MaskDelta = 0xa282ead8u;
        internal static uint Mask(uint c) { return unchecked(((c >> 15) | (c << 17)) + MaskDelta); }
        internal static uint Unmask(uint m) { uint r = unchecked(m - MaskDelta); return (r >> 17) | (r << 15); }
    }

    // Little-endian integers and LEB128 varints. Reads past `end` throw InvalidDataException.
    static class Bin
    {
        internal static ushort U16(byte[] b, int p) { return (ushort)(b[p] | (b[p + 1] << 8)); }
        internal static uint U32(byte[] b, int p) { return (uint)(b[p] | (b[p + 1] << 8) | (b[p + 2] << 16) | (b[p + 3] << 24)); }
        internal static int I32(byte[] b, int p) { return (int)U32(b, p); }
        internal static ulong U64(byte[] b, int p) { return U32(b, p) | ((ulong)U32(b, p + 4) << 32); }

        internal static ulong VarU64(byte[] b, ref int pos, int end)
        {
            ulong v = 0;
            for (int shift = 0; shift <= 63; shift += 7)
            {
                if (pos >= end) throw new InvalidDataException("truncated varint");
                byte x = b[pos++];
                if (shift == 63 && x > 1) throw new InvalidDataException("varint too long");
                v |= (ulong)(x & 0x7F) << shift;
                if ((x & 0x80) == 0) return v;
            }
            throw new InvalidDataException("varint too long");
        }

        internal static uint VarU32(byte[] b, ref int pos, int end)
        {
            uint v = 0;
            for (int shift = 0; shift <= 28; shift += 7)
            {
                if (pos >= end) throw new InvalidDataException("truncated varint");
                byte x = b[pos++];
                if (shift == 28 && x > 0x0F) throw new InvalidDataException("varint32 too long");
                v |= (uint)(x & 0x7F) << shift;
                if ((x & 0x80) == 0) return v;
            }
            throw new InvalidDataException("varint32 too long");
        }

        // A varint length followed by that many bytes.
        internal static byte[] LengthPrefixed(byte[] b, ref int pos, int end)
        {
            uint n = VarU32(b, ref pos, end);
            if (n > (uint)(end - pos)) throw new InvalidDataException("truncated slice");
            var r = new byte[n];
            Buffer.BlockCopy(b, pos, r, 0, (int)n);
            pos += (int)n;
            return r;
        }

        internal static int Compare(byte[] a, byte[] b)
        {
            int n = Math.Min(a.Length, b.Length);
            for (int i = 0; i < n; i++) if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
            return a.Length.CompareTo(b.Length);
        }

        internal static string Hex(byte[] b, int max)
        {
            var s = new StringBuilder();
            for (int i = 0; i < b.Length && i < max; i++) s.Append(b[i].ToString("x2"));
            if (b.Length > max) s.Append("..");
            return s.ToString();
        }

        // Opens a file for reading without blocking the server (it may write, rename or delete the file meanwhile).
        internal static FileStream OpenShared(string path)
        {
            return new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 65536);
        }

        internal static byte[] ReadAllShared(string path)
        {
            using (var f = OpenShared(path))
            {
                var ms = new MemoryStream();
                f.CopyTo(ms);
                return ms.ToArray();
            }
        }
    }

    // Counters filled by the reader; --minimap-inspect prints them and the worker keeps them in state.json.
    class DbStats
    {
        public readonly SortedDictionary<int, long> BlocksByCompression = new SortedDictionary<int, long>();
        public long BadBlockCrc, UnsupportedBlocks, BadBlocks, TablesRead, TablesSkipped, MissingTables;
        public long LogFiles, LogRecords, LogBadRecords, LogBatches, LogBadBatches, LogEntries;
        public long UnknownEntryTypes;
        public long BlocksRead, BlocksSkipped;   // data blocks decompressed / left out by a key filter (phase 6)
        public readonly List<string> UnknownManifestTags = new List<string>();
        public readonly List<string> Errors = new List<string>();
        public readonly List<string> LogSummaries = new List<string>();

        internal void Error(string s) { if (Errors.Count < 200) Errors.Add(s); }
        internal void CountCompression(int type)
        {
            long n;
            BlocksByCompression.TryGetValue(type, out n);
            BlocksByCompression[type] = n + 1;
        }
    }

    // LevelDB log format (MANIFEST and *.log): 32 KB blocks of records; header = masked crc32c (u32), length (u16), type (u8).
    // Reading stops at the first bad or incomplete record (a torn tail is normal while the server writes).
    static class LogReader
    {
        internal const int BlockSize = 32768;
        internal const int HeaderSize = 7;

        // Returns the complete records of a log file. stopReason: null if the file ended cleanly.
        internal static List<byte[]> ReadRecords(byte[] data, out int badRecords, out string stopReason)
        {
            var records = new List<byte[]>();
            badRecords = 0;
            stopReason = null;
            MemoryStream fragment = null;
            int pos = 0;
            while (pos < data.Length)
            {
                int blockLeft = BlockSize - (pos % BlockSize);
                if (blockLeft < HeaderSize)
                {
                    pos += blockLeft;   // trailer padding of a block
                    continue;
                }
                if (data.Length - pos < HeaderSize) { stopReason = "incomplete header at " + pos; badRecords++; break; }
                uint maskedCrc = Bin.U32(data, pos);
                int length = Bin.U16(data, pos + 4);
                byte type = data[pos + 6];
                if (type == 0 && length == 0)
                {
                    // Zero tail (preallocated space): the end of the written part.
                    if (maskedCrc != 0) { stopReason = "zero-type record with a checksum at " + pos; badRecords++; }
                    break;
                }
                if (HeaderSize + length > blockLeft) { stopReason = "record crosses a block boundary at " + pos; badRecords++; break; }
                if (pos + HeaderSize + length > data.Length) { stopReason = "incomplete record at " + pos; badRecords++; break; }
                uint crc = Crc32C.Compute(data, pos + 6, 1 + length);
                if (Crc32C.Unmask(maskedCrc) != crc) { stopReason = "bad checksum at " + pos; badRecords++; break; }
                int payload = pos + HeaderSize;
                pos += HeaderSize + length;
                switch (type)
                {
                    case 1:
                        if (fragment != null) { stopReason = "FULL record inside a fragmented record"; badRecords++; return records; }
                        var r = new byte[length];
                        Buffer.BlockCopy(data, payload, r, 0, length);
                        records.Add(r);
                        break;
                    case 2:
                        if (fragment != null) { stopReason = "FIRST record inside a fragmented record"; badRecords++; return records; }
                        fragment = new MemoryStream();
                        fragment.Write(data, payload, length);
                        break;
                    case 3:
                        if (fragment == null) { stopReason = "MIDDLE record without FIRST at " + (pos - HeaderSize - length); badRecords++; return records; }
                        fragment.Write(data, payload, length);
                        break;
                    case 4:
                        if (fragment == null) { stopReason = "LAST record without FIRST at " + (pos - HeaderSize - length); badRecords++; return records; }
                        fragment.Write(data, payload, length);
                        records.Add(fragment.ToArray());
                        fragment = null;
                        break;
                    default:
                        stopReason = "unknown record type " + type + " at " + (pos - HeaderSize - length);
                        badRecords++;
                        return records;
                }
            }
            if (fragment != null && stopReason == null) stopReason = "file ends inside a fragmented record";
            return records;
        }
    }

    class FileMeta
    {
        public int Level;
        public ulong Number, Size;
        public byte[] Smallest, Largest;   // internal keys
    }

    // MANIFEST: CURRENT names it; its records are VersionEdits. Live tables = added - deleted.
    class Manifest
    {
        public string Name;
        public string Comparator;
        public ulong LogNumber, PrevLogNumber, NextFileNumber, LastSequence;
        public bool HasLogNumber;
        public readonly Dictionary<ulong, FileMeta> Live = new Dictionary<ulong, FileMeta>();
        public readonly List<string> UnknownTags = new List<string>();
        public int Edits;

        internal const string BytewiseComparator = "leveldb.BytewiseComparator";

        internal static Manifest Read(string dbDir, DbStats stats)
        {
            var currentPath = Path.Combine(dbDir, "CURRENT");
            if (!File.Exists(currentPath)) throw new InvalidDataException("CURRENT not found in " + dbDir);
            var name = Encoding.ASCII.GetString(Bin.ReadAllShared(currentPath)).Trim();
            if (!Regex.IsMatch(name, @"^MANIFEST-[0-9]{1,20}$")) throw new InvalidDataException("CURRENT does not name a manifest: " + name);
            var m = new Manifest();
            m.Name = name;
            var data = Bin.ReadAllShared(Path.Combine(dbDir, name));
            int bad;
            string stop;
            var records = LogReader.ReadRecords(data, out bad, out stop);
            if (stop != null) stats.Error(name + ": " + stop);
            foreach (var r in records) m.Apply(r);
            foreach (var t in m.UnknownTags) stats.UnknownManifestTags.Add(t);
            return m;
        }

        void Apply(byte[] r)
        {
            Edits++;
            int pos = 0, end = r.Length;
            try
            {
                while (pos < end)
                {
                    uint tag = Bin.VarU32(r, ref pos, end);
                    switch (tag)
                    {
                        case 1: Comparator = Encoding.UTF8.GetString(Bin.LengthPrefixed(r, ref pos, end)); break;
                        case 2: LogNumber = Bin.VarU64(r, ref pos, end); HasLogNumber = true; break;
                        case 3: NextFileNumber = Bin.VarU64(r, ref pos, end); break;
                        case 4: LastSequence = Bin.VarU64(r, ref pos, end); break;
                        case 5: Bin.VarU32(r, ref pos, end); Bin.LengthPrefixed(r, ref pos, end); break;
                        case 6:
                            {
                                Bin.VarU32(r, ref pos, end);
                                ulong number = Bin.VarU64(r, ref pos, end);
                                Live.Remove(number);
                                break;
                            }
                        case 7:
                            {
                                var f = new FileMeta();
                                f.Level = (int)Bin.VarU32(r, ref pos, end);
                                f.Number = Bin.VarU64(r, ref pos, end);
                                f.Size = Bin.VarU64(r, ref pos, end);
                                f.Smallest = Bin.LengthPrefixed(r, ref pos, end);
                                f.Largest = Bin.LengthPrefixed(r, ref pos, end);
                                Live[f.Number] = f;
                                break;
                            }
                        case 9: PrevLogNumber = Bin.VarU64(r, ref pos, end); break;
                        default:
                            // The length of an unknown field is not known: the rest of this edit cannot be read.
                            if (UnknownTags.Count < 50) UnknownTags.Add("tag " + tag + " in edit " + Edits);
                            return;
                    }
                }
            }
            catch (InvalidDataException e)
            {
                if (UnknownTags.Count < 50) UnknownTags.Add("malformed edit " + Edits + ": " + e.Message);
            }
        }
    }

    class Entry
    {
        public byte[] Key;     // user key
        public ulong Seq;
        public byte Type;      // 1 value, 0 deletion
        public byte[] Value;
    }

    // One SSTable (.ldb / .sst). Data blocks are read one at a time while iterating.
    sealed class TableReader : IDisposable
    {
        internal static readonly byte[] MagicBytes = { 0x57, 0xfb, 0x80, 0x8b, 0x24, 0x75, 0x47, 0xdb };
        internal const int FooterSize = 48;

        readonly FileStream file;
        readonly DbStats stats;
        readonly string name;
        readonly List<KeyValuePair<ulong, ulong>> dataBlocks = new List<KeyValuePair<ulong, ulong>>();
        readonly List<byte[]> separators = new List<byte[]>();   // user key of each index entry: >= every key of its block

        public bool Valid { get; private set; }
        public string Name { get { return name; } }

        TableReader(FileStream f, string name, DbStats stats) { file = f; this.name = name; this.stats = stats; }

        // Null if the table cannot be used (bad footer magic, truncated, unreadable index); counted in stats.
        internal static TableReader Open(string path, DbStats stats)
        {
            FileStream f;
            try { f = Bin.OpenShared(path); }
            catch (IOException e) { stats.MissingTables++; stats.Error(Path.GetFileName(path) + ": " + e.Message); return null; }
            catch (UnauthorizedAccessException e) { stats.MissingTables++; stats.Error(Path.GetFileName(path) + ": " + e.Message); return null; }
            var t = new TableReader(f, Path.GetFileName(path), stats);
            try
            {
                if (t.ReadFooter()) { stats.TablesRead++; return t; }
            }
            catch (InvalidDataException e) { stats.Error(t.name + ": " + e.Message); }
            catch (IOException e) { stats.Error(t.name + ": " + e.Message); }
            stats.TablesSkipped++;
            t.Dispose();
            return null;
        }

        bool ReadFooter()
        {
            long len = file.Length;
            if (len < FooterSize) { stats.Error(name + ": shorter than a footer"); return false; }
            var footer = ReadAt(len - FooterSize, FooterSize);
            if (footer == null) { stats.Error(name + ": footer unreadable"); return false; }
            for (int i = 0; i < 8; i++)
                if (footer[40 + i] != MagicBytes[i]) { stats.Error(name + ": bad table magic"); return false; }
            int pos = 0;
            Bin.VarU64(footer, ref pos, 40); Bin.VarU64(footer, ref pos, 40);   // metaindex (filters; not used)
            ulong indexOffset = Bin.VarU64(footer, ref pos, 40);
            ulong indexSize = Bin.VarU64(footer, ref pos, 40);
            var index = ReadBlock(indexOffset, indexSize);
            if (index == null) { stats.Error(name + ": index block unreadable"); return false; }
            foreach (var e in BlockEntries(index))
            {
                int p = 0;
                ulong off = Bin.VarU64(e.Value, ref p, e.Value.Length);
                ulong size = Bin.VarU64(e.Value, ref p, e.Value.Length);
                dataBlocks.Add(new KeyValuePair<ulong, ulong>(off, size));
                separators.Add(InternalKey.UserKey(e.Key));
            }
            Valid = true;
            return true;
        }

        byte[] ReadAt(long offset, int count)
        {
            if (offset < 0 || count < 0 || offset + count > file.Length) return null;
            var b = new byte[count];
            file.Position = offset;
            int got = 0;
            while (got < count)
            {
                int n = file.Read(b, got, count - got);
                if (n <= 0) return null;
                got += n;
            }
            return b;
        }

        // Block contents + 5-byte trailer (compression type, masked crc32c over contents + type). Null when unusable (counted).
        byte[] ReadBlock(ulong offset, ulong size)
        {
            if (size > 64 * 1024 * 1024 || offset > (ulong)file.Length) { stats.BadBlocks++; return null; }
            var raw = ReadAt((long)offset, (int)size + 5);
            if (raw == null) { stats.BadBlocks++; return null; }
            int n = (int)size;
            byte type = raw[n];
            stats.CountCompression(type);
            if (Crc32C.Unmask(Bin.U32(raw, n + 1)) != Crc32C.Compute(raw, 0, n + 1)) { stats.BadBlockCrc++; return null; }
            try { return Decompress(raw, n, type); }
            catch (InvalidDataException) { stats.BadBlocks++; return null; }
        }

        byte[] Decompress(byte[] raw, int n, byte type)
        {
            switch (type)
            {
                case 0:
                    {
                        var r = new byte[n];
                        Buffer.BlockCopy(raw, 0, r, 0, n);
                        return r;
                    }
                case 2:
                    {
                        // zlib: 2-byte header (deflate, no preset dictionary), deflate data, Adler-32 (not checked; the block CRC covers it).
                        if (n < 2 || (raw[0] & 0x0F) != 8 || ((raw[0] << 8) | raw[1]) % 31 != 0 || (raw[1] & 0x20) != 0)
                            throw new InvalidDataException("bad zlib header");
                        return Inflate(raw, 2, n - 2);
                    }
                case 4:
                    return Inflate(raw, 0, n);
                default:
                    stats.UnsupportedBlocks++;   // 1 = snappy and anything else: not supported
                    return null;
            }
        }

        internal static byte[] Inflate(byte[] b, int offset, int count)
        {
            using (var d = new DeflateStream(new MemoryStream(b, offset, count), CompressionMode.Decompress))
            {
                var ms = new MemoryStream(count * 4);
                d.CopyTo(ms);
                return ms.ToArray();
            }
        }

        // Entries of a block: varint shared, varint nonShared, varint valueLength, key delta, value; then u32 restarts[n], u32 n.
        internal static IEnumerable<KeyValuePair<byte[], byte[]>> BlockEntriesRaw(byte[] block)
        {
            if (block.Length < 4) throw new InvalidDataException("block too short");
            uint restarts = Bin.U32(block, block.Length - 4);
            long limit = block.Length - 4 - 4L * restarts;
            if (restarts == 0 || limit < 0) throw new InvalidDataException("bad restart array");
            int end = (int)limit;
            int pos = 0;
            byte[] last = new byte[0];
            while (pos < end)
            {
                int shared = (int)Bin.VarU32(block, ref pos, end);
                int nonShared = (int)Bin.VarU32(block, ref pos, end);
                int valueLength = (int)Bin.VarU32(block, ref pos, end);
                if (shared > last.Length || nonShared < 0 || valueLength < 0 || (long)nonShared + valueLength > end - pos)
                    throw new InvalidDataException("bad block entry");
                var key = new byte[shared + nonShared];
                Buffer.BlockCopy(last, 0, key, 0, shared);
                Buffer.BlockCopy(block, pos, key, shared, nonShared);
                pos += nonShared;
                var value = new byte[valueLength];
                Buffer.BlockCopy(block, pos, value, 0, valueLength);
                pos += valueLength;
                last = key;
                yield return new KeyValuePair<byte[], byte[]>(key, value);
            }
        }

        static List<KeyValuePair<byte[], byte[]>> BlockEntries(byte[] block)
        {
            return BlockEntriesRaw(block).ToList();
        }

        // Entries in table order (user key ascending, sequence descending). A bad block is skipped (counted).
        // filter: only blocks whose key range may hold a wanted key are decompressed, and only wanted keys are returned.
        // Block i holds keys k with separator[i-1] <= k <= separator[i] (user keys).
        internal IEnumerable<Entry> Entries(KeyFilter filter = null)
        {
            for (int i = 0; i < dataBlocks.Count; i++)
            {
                var h = dataBlocks[i];
                if (filter != null && !filter.BlockWanted(i > 0 ? separators[i - 1] : null, separators[i])) { stats.BlocksSkipped++; continue; }
                stats.BlocksRead++;
                var block = ReadBlock(h.Key, h.Value);
                if (block == null) continue;
                List<KeyValuePair<byte[], byte[]>> entries;
                try { entries = BlockEntries(block); }
                catch (InvalidDataException) { stats.BadBlocks++; continue; }
                foreach (var kv in entries)
                {
                    var e = InternalKey.ToEntry(kv.Key, kv.Value);
                    if (e != null && (filter == null || filter.KeyWanted(e.Key))) yield return e;
                }
            }
        }

        public void Dispose() { file.Dispose(); }
    }

    // Internal key = user key + u64 (sequence << 8 | type).
    static class InternalKey
    {
        internal static Entry ToEntry(byte[] ikey, byte[] value)
        {
            if (ikey.Length < 8) return null;
            var e = new Entry();
            e.Key = new byte[ikey.Length - 8];
            Buffer.BlockCopy(ikey, 0, e.Key, 0, e.Key.Length);
            ulong trailer = Bin.U64(ikey, ikey.Length - 8);
            e.Seq = trailer >> 8;
            e.Type = (byte)(trailer & 0xFF);
            e.Value = value;
            return e;
        }

        internal static byte[] UserKey(byte[] ikey)
        {
            if (ikey == null || ikey.Length < 8) return new byte[0];
            var k = new byte[ikey.Length - 8];
            Buffer.BlockCopy(ikey, 0, k, 0, k.Length);
            return k;
        }

        // User key ascending, then sequence descending (newest first).
        internal static int CompareEntries(Entry a, Entry b)
        {
            int c = Bin.Compare(a.Key, b.Key);
            if (c != 0) return c;
            return b.Seq.CompareTo(a.Seq);
        }
    }

    // Records from the *.log files: WriteBatch = u64 sequence, u32 count, ops (1 Put: key, value; 0 Delete: key); op i has sequence + i.
    class MemTable
    {
        readonly List<Entry> entries = new List<Entry>();
        bool sorted = true;

        internal int Count { get { return entries.Count; } }
        internal IEnumerable<byte[]> Keys() { return entries.Select(e => e.Key); }

        internal bool AddBatch(byte[] r, DbStats stats)
        {
            if (r.Length < 12) return false;
            ulong seq = Bin.U64(r, 0);
            uint count = Bin.U32(r, 8);
            int pos = 12, end = r.Length;
            var batch = new List<Entry>();
            try
            {
                for (uint i = 0; i < count; i++)
                {
                    if (pos >= end) return false;
                    byte op = r[pos++];
                    var e = new Entry();
                    e.Seq = seq + i;
                    e.Key = Bin.LengthPrefixed(r, ref pos, end);
                    if (op == 1) { e.Type = 1; e.Value = Bin.LengthPrefixed(r, ref pos, end); }
                    else if (op == 0) { e.Type = 0; e.Value = new byte[0]; }
                    else return false;
                    batch.Add(e);
                }
            }
            catch (InvalidDataException) { return false; }
            entries.AddRange(batch);
            stats.LogEntries += batch.Count;
            sorted = false;
            return true;
        }

        internal IEnumerable<Entry> Entries()
        {
            if (!sorted)
            {
                // Stable for equal (key, seq): keep the later write.
                var indexed = entries.Select((e, i) => new KeyValuePair<Entry, int>(e, i)).ToList();
                indexed.Sort((a, b) =>
                {
                    int c = InternalKey.CompareEntries(a.Key, b.Key);
                    return c != 0 ? c : b.Value.CompareTo(a.Value);
                });
                entries.Clear();
                entries.AddRange(indexed.Select(x => x.Key));
                sorted = true;
            }
            return entries;
        }
    }

    // K-way merge of sorted sources; per user key the entry with the highest sequence wins, a deletion hides the key.
    static class MergingIterator
    {
        internal static IEnumerable<Entry> Merge(IList<IEnumerable<Entry>> sources, DbStats stats)
        {
            var heads = new List<IEnumerator<Entry>>();
            try
            {
                foreach (var s in sources)
                {
                    var e = s.GetEnumerator();
                    if (e.MoveNext()) heads.Add(e); else e.Dispose();
                }
                while (heads.Count > 0)
                {
                    Entry best = null;
                    foreach (var h in heads)
                        if (best == null || InternalKey.CompareEntries(h.Current, best) < 0) best = h.Current;
                    var key = best.Key;
                    for (int i = heads.Count - 1; i >= 0; i--)
                    {
                        var h = heads[i];
                        bool alive = true;
                        while (Bin.Compare(h.Current.Key, key) == 0)
                        {
                            if (!h.MoveNext()) { alive = false; break; }
                        }
                        if (!alive) { h.Dispose(); heads.RemoveAt(i); }
                    }
                    if (best.Type == 1) yield return best;
                    else if (best.Type != 0) stats.UnknownEntryTypes++;
                }
            }
            finally
            {
                foreach (var h in heads) h.Dispose();
            }
        }
    }

    // The whole database as a read-only, sorted sequence of live (key, value) pairs: MANIFEST live tables + replayed logs.
    sealed class DbReader : IDisposable
    {
        public readonly DbStats Stats = new DbStats();
        public Manifest Manifest;
        public bool FallbackAllFiles;   // MANIFEST had unknown fields: every table and log in the folder is used
        public readonly List<FileMeta> Tables = new List<FileMeta>();
        public readonly List<string> Logs = new List<string>();
        readonly List<TableReader> readers = new List<TableReader>();
        readonly Dictionary<ulong, TableReader> reused = new Dictionary<ulong, TableReader>();
        readonly MemTable mem = new MemTable();
        // true: Entries opens each table once and keeps it open for later calls (a reader kept by the 3D view between requests;
        // one caller at a time). false: every call opens its own readers (closed by Dispose).
        public bool ReuseTables;
        readonly string dir;

        public DbReader(string dbDir)
        {
            dir = dbDir;
            Manifest = Manifest.Read(dir, Stats);
            if (Manifest.Comparator != null && Manifest.Comparator != Manifest.BytewiseComparator)
                throw new NotSupportedException("unsupported comparator: " + Manifest.Comparator);
            FallbackAllFiles = Manifest.UnknownTags.Count > 0;
            var numbered = new Regex(@"^([0-9]{1,20})\.(ldb|sst|log)$", RegexOptions.IgnoreCase);
            var tableFiles = new Dictionary<ulong, string>();
            var logFiles = new SortedDictionary<ulong, string>();
            foreach (var path in Directory.GetFiles(dir))
            {
                var m = numbered.Match(Path.GetFileName(path));
                if (!m.Success) continue;
                ulong n;
                if (!ulong.TryParse(m.Groups[1].Value, NumberStyles.None, CultureInfo.InvariantCulture, out n)) continue;
                if (m.Groups[2].Value.Equals("log", StringComparison.OrdinalIgnoreCase)) logFiles[n] = path;
                else tableFiles[n] = path;
            }
            if (FallbackAllFiles)
            {
                Stats.Error("unsupported manifest (" + string.Join(", ", Manifest.UnknownTags.Take(5)) + "): using every table and log in the folder");
                foreach (var kv in tableFiles.OrderBy(k => k.Key))
                {
                    var f = new FileMeta();
                    f.Level = 0;
                    f.Number = kv.Key;
                    f.Size = (ulong)new FileInfo(kv.Value).Length;
                    Tables.Add(f);
                }
                Logs.AddRange(logFiles.Values);
            }
            else
            {
                Tables.AddRange(Manifest.Live.Values.OrderBy(f => f.Level).ThenBy(f => f.Number));
                ulong min = Manifest.LogNumber;
                if (Manifest.PrevLogNumber != 0 && Manifest.PrevLogNumber < min) min = Manifest.PrevLogNumber;
                foreach (var kv in logFiles) if (kv.Key >= min) Logs.Add(kv.Value);
            }
            foreach (var log in Logs) ReplayLog(log);
        }

        void ReplayLog(string path)
        {
            Stats.LogFiles++;
            byte[] data;
            try { data = Bin.ReadAllShared(path); }
            catch (IOException e) { Stats.Error(Path.GetFileName(path) + ": " + e.Message); return; }
            int bad;
            string stop;
            var records = LogReader.ReadRecords(data, out bad, out stop);
            Stats.LogRecords += records.Count;
            Stats.LogBadRecords += bad;
            int batches = 0, badBatches = 0;
            foreach (var r in records)
            {
                if (mem.AddBatch(r, Stats)) batches++;
                else badBatches++;
            }
            Stats.LogBatches += batches;
            Stats.LogBadBatches += badBatches;
            Stats.LogSummaries.Add(Path.GetFileName(path) + ": " + data.Length + " bytes, " + records.Count + " records, " + batches + " batches"
                + (badBatches > 0 ? ", " + badBatches + " bad batches" : "") + (stop != null ? ", stopped: " + stop : ""));
        }

        internal string TablePath(ulong number)
        {
            var ldb = Path.Combine(dir, number.ToString("D6", CultureInfo.InvariantCulture) + ".ldb");
            if (File.Exists(ldb)) return ldb;
            var sst = Path.Combine(dir, number.ToString("D6", CultureInfo.InvariantCulture) + ".sst");
            if (File.Exists(sst)) return sst;
            return ldb;
        }

        // Keys written by the replayed logs (puts and deletions).
        internal IEnumerable<byte[]> LogKeys() { return mem.Keys(); }

        // Every entry of one table (all versions, deletions included); empty if the table cannot be read.
        internal List<Entry> TableEntries(FileMeta f)
        {
            var path = TablePath(f.Number);
            if (!File.Exists(path)) return new List<Entry>();
            using (var t = TableReader.Open(path, Stats))
                return t == null ? new List<Entry>() : t.Entries().ToList();
        }

        // Live (key, value) pairs in user key order. filter: only keys it wants (and only the table blocks that may hold them).
        public IEnumerable<Entry> Entries(KeyFilter filter = null)
        {
            var sources = new List<IEnumerable<Entry>>();
            sources.Add(filter == null ? mem.Entries() : mem.Entries().Where(e => filter.KeyWanted(e.Key)));
            var byLevel = new SortedDictionary<int, List<TableReader>>();
            foreach (var f in Tables)
            {
                TableReader t;
                if (!ReuseTables || !reused.TryGetValue(f.Number, out t))
                {
                    var path = TablePath(f.Number);
                    if (!File.Exists(path)) { Stats.MissingTables++; Stats.Error("table missing: " + Path.GetFileName(path)); continue; }
                    t = TableReader.Open(path, Stats);
                    if (ReuseTables) reused[f.Number] = t;   // null (unusable) is kept too: not tried again
                    if (t == null) continue;
                    readers.Add(t);
                }
                if (t == null) continue;
                if (f.Level == 0 || FallbackAllFiles) sources.Add(t.Entries(filter));
                else
                {
                    List<TableReader> l;
                    if (!byLevel.TryGetValue(f.Level, out l)) byLevel[f.Level] = l = new List<TableReader>();
                    l.Add(t);
                }
            }
            // Tables of a level >= 1 do not overlap: read them one after another (by smallest key) as a single source.
            foreach (var kv in byLevel)
            {
                var metas = Tables.Where(f => f.Level == kv.Key).ToDictionary(f => f.Number.ToString("D6", CultureInfo.InvariantCulture));
                var ordered = kv.Value.OrderBy(t =>
                {
                    FileMeta m;
                    return metas.TryGetValue(Path.GetFileNameWithoutExtension(t.Name), out m) ? InternalKey.UserKey(m.Smallest) : new byte[0];
                }, Comparer<byte[]>.Create(Bin.Compare)).ToList();
                sources.Add(Concat(ordered, filter));
            }
            return MergingIterator.Merge(sources, Stats);
        }

        static IEnumerable<Entry> Concat(List<TableReader> tables, KeyFilter filter)
        {
            foreach (var t in tables)
                foreach (var e in t.Entries(filter)) yield return e;
        }

        public void Dispose()
        {
            foreach (var r in readers) r.Dispose();
            readers.Clear();
            reused.Clear();
        }
    }

    // Which chunks a run reads (phase 6, large worlds): a set of 8-byte key prefixes (chunk x, z as stored), kept as big-endian
    // numbers so that numeric order is the bytewise key order. A table block is read only if its key range can hold one of them.
    sealed class KeyFilter
    {
        readonly HashSet<ulong> set;
        readonly ulong[] sorted;

        internal KeyFilter(IEnumerable<ulong> prefixes)
        {
            set = new HashSet<ulong>(prefixes);
            sorted = set.ToArray();
            Array.Sort(sorted);
        }

        internal int Count { get { return sorted.Length; } }

        // First 8 bytes of a key as a big-endian number; shorter keys are padded with pad.
        internal static ulong Prefix(byte[] k, byte pad)
        {
            ulong v = 0;
            for (int i = 0; i < 8; i++) v = (v << 8) | (i < k.Length ? k[i] : pad);
            return v;
        }

        // Prefix of the chunk (x, z): x and z little-endian, as in the keys.
        internal static ulong ChunkPrefix(int x, int z)
        {
            var b = new byte[8];
            for (int i = 0; i < 4; i++) { b[i] = (byte)(x >> (8 * i)); b[4 + i] = (byte)(z >> (8 * i)); }
            return Prefix(b, 0);
        }

        internal static void Chunk(ulong prefix, out int x, out int z)
        {
            x = z = 0;
            for (int i = 0; i < 4; i++)
            {
                x |= (int)((prefix >> (8 * (7 - i))) & 0xFF) << (8 * i);
                z |= (int)((prefix >> (8 * (3 - i))) & 0xFF) << (8 * i);
            }
        }

        internal bool KeyWanted(byte[] key) { return key.Length >= 9 && set.Contains(Prefix(key, 0)); }
        internal bool Contains(ulong prefix) { return set.Contains(prefix); }

        // lo: separator of the previous block (null for the first block); hi: this block's separator.
        internal bool BlockWanted(byte[] lo, byte[] hi)
        {
            ulong a = lo == null ? 0 : Prefix(lo, 0), b = Prefix(hi, 0xFF);
            int i = LowerBound(sorted, a);
            return i < sorted.Length && sorted[i] <= b;
        }

        // Index of the first element >= v.
        internal static int LowerBound(ulong[] a, ulong v)
        {
            int lo = 0, hi = a.Length;
            while (lo < hi)
            {
                int m = (lo + hi) >> 1;
                if (a[m] < v) lo = m + 1; else hi = m;
            }
            return lo;
        }
    }

    // Bedrock chunk keys: x i32, z i32, [dimension i32 (1 Nether, 2 End)], tag u8, [subchunk index i8 for tag 47].
    struct ChunkKey
    {
        public int X, Z, Dimension, Tag, SubIndex;

        internal const int TagData3D = 43, TagVersion = 44, TagData2D = 45, TagSubChunkPrefix = 47, TagFinalizedState = 54, TagLegacyVersion = 118;
        internal const int MaxCoordinate = 1875000;

        internal static bool TryParse(byte[] k, out ChunkKey c)
        {
            c = new ChunkKey();
            int n = k.Length;
            if (n != 9 && n != 10 && n != 13 && n != 14) return false;
            c.X = Bin.I32(k, 0);
            c.Z = Bin.I32(k, 4);
            if (c.X > MaxCoordinate || c.X < -MaxCoordinate || c.Z > MaxCoordinate || c.Z < -MaxCoordinate) return false;
            int p = 8;
            if (n >= 13)
            {
                c.Dimension = Bin.I32(k, 8);
                if (c.Dimension != 1 && c.Dimension != 2) return false;
                p = 12;
            }
            c.Tag = k[p];
            if (n == 10 || n == 14)
            {
                if (c.Tag != TagSubChunkPrefix) return false;
                c.SubIndex = (sbyte)k[p + 1];
                return c.SubIndex >= -4 && c.SubIndex <= 19;
            }
            return c.Tag == TagData3D || c.Tag == TagVersion || c.Tag == TagData2D || c.Tag == TagLegacyVersion || c.Tag == TagFinalizedState;
        }
    }

    // Little-endian NBT (Bedrock). Reads compounds; keeps strings, integers and nested compounds, skips everything else.
    static class LeNbt
    {
        internal static Dictionary<string, object> ReadRootCompound(byte[] b, ref int pos, int end)
        {
            if (pos >= end || b[pos] != 10) throw new InvalidDataException("NBT root is not a compound");
            pos++;
            ReadString(b, ref pos, end);
            return ReadCompound(b, ref pos, end, 0);
        }

        static string ReadString(byte[] b, ref int pos, int end)
        {
            Need(pos, 2, end);
            int n = Bin.U16(b, pos);
            pos += 2;
            Need(pos, n, end);
            var s = Encoding.UTF8.GetString(b, pos, n);
            pos += n;
            return s;
        }

        static void Need(int pos, long n, int end) { if (n < 0 || pos + n > end) throw new InvalidDataException("truncated NBT"); }

        static Dictionary<string, object> ReadCompound(byte[] b, ref int pos, int end, int depth)
        {
            if (depth > 32) throw new InvalidDataException("NBT too deep");
            var d = new Dictionary<string, object>(StringComparer.Ordinal);
            while (true)
            {
                Need(pos, 1, end);
                byte type = b[pos++];
                if (type == 0) return d;
                var name = ReadString(b, ref pos, end);
                var v = ReadPayload(b, ref pos, end, type, depth);
                if (v != null) d[name] = v;
            }
        }

        static object ReadPayload(byte[] b, ref int pos, int end, byte type, int depth)
        {
            switch (type)
            {
                case 1: Need(pos, 1, end); return (int)(sbyte)b[pos++];
                case 2: Need(pos, 2, end); pos += 2; return (int)(short)Bin.U16(b, pos - 2);
                case 3: Need(pos, 4, end); pos += 4; return Bin.I32(b, pos - 4);
                case 4: Need(pos, 8, end); pos += 8; return (long)Bin.U64(b, pos - 8);
                case 5: Need(pos, 4, end); pos += 4; return null;
                case 6: Need(pos, 8, end); pos += 8; return null;
                case 7: { Need(pos, 4, end); int n = Bin.I32(b, pos); pos += 4; Need(pos, n, end); pos += n; return null; }
                case 8: return ReadString(b, ref pos, end);
                case 9:
                    {
                        Need(pos, 5, end);
                        byte et = b[pos];
                        int n = Bin.I32(b, pos + 1);
                        pos += 5;
                        if (n < 0 || n > 1 << 24) throw new InvalidDataException("bad NBT list length");
                        if (n > 0 && (et == 0 || et > 12)) throw new InvalidDataException("bad NBT list type");
                        for (int i = 0; i < n; i++) ReadPayload(b, ref pos, end, et, depth + 1);
                        return null;
                    }
                case 10: return ReadCompound(b, ref pos, end, depth + 1);
                case 11: { Need(pos, 4, end); int n = Bin.I32(b, pos); pos += 4; Need(pos, 4L * n, end); pos += 4 * n; return null; }
                case 12: { Need(pos, 4, end); int n = Bin.I32(b, pos); pos += 4; Need(pos, 8L * n, end); pos += 8 * n; return null; }
                default: throw new InvalidDataException("unknown NBT tag type " + type);
            }
        }
    }

    // One palette entry: block name (without "minecraft:") and the states that matter for the colour (strings and integers).
    sealed class BlockState
    {
        public string Name;
        public string FullName;
        public SortedDictionary<string, string> States;

        internal static BlockState FromNbt(Dictionary<string, object> c)
        {
            var s = new BlockState();
            object n;
            s.FullName = c.TryGetValue("name", out n) && n is string ? (string)n : "";
            s.Name = s.FullName.StartsWith("minecraft:", StringComparison.Ordinal) ? s.FullName.Substring(10) : s.FullName;
            s.States = new SortedDictionary<string, string>(StringComparer.Ordinal);
            object st;
            if (c.TryGetValue("states", out st))
            {
                var d = st as Dictionary<string, object>;
                if (d != null)
                    foreach (var kv in d)
                        if (kv.Value is string || kv.Value is int) s.States[kv.Key] = Convert.ToString(kv.Value, CultureInfo.InvariantCulture);
            }
            object val;
            if (c.TryGetValue("val", out val) && val is int) s.States["val"] = ((int)val).ToString(CultureInfo.InvariantCulture);   // pre-1.13 palettes
            return s;
        }
    }

    // Decoded SubChunkPrefix (tag 47) value: storage 0 (blocks) as 4096 palette indices + palette. Index = (x << 8) | (z << 4) | y.
    sealed class SubChunk
    {
        public int Version;
        public int StorageCount;
        public int YIndex = int.MinValue;     // v9 only
        public bool Legacy;                   // versions 0, 2..7 (pre-palette format): not decoded
        public bool Runtime;                  // runtime-id palette (header bit 0 set): not decoded
        public bool Empty;                    // no storages
        public int BitsPerBlock = -1;
        public readonly List<int> StorageBits = new List<int>();
        public ushort[] Indices;              // storage 0
        public BlockState[] Palette;          // storage 0
        public readonly List<BlockState[]> OtherPalettes = new List<BlockState[]>();
        public readonly List<StorageData> Storages = new List<StorageData>();   // every storage as stored (Decode with keepStorages)
    }

    // One block storage of a subchunk as stored: bits per block, the packed words (little-endian u32, unchanged) and its palette.
    // Storage 0 holds the blocks, storage 1 (if any) the "liquid" layer (waterlogged blocks).
    sealed class StorageData
    {
        public int Bits;
        public byte[] Words;
        public BlockState[] Palette;
    }

    static class SubChunkDecoder
    {
        // Block index inside a subchunk: XZY order. The single place to change if the order were different.
        internal static int BlockIndex(int x, int y, int z) { return (x << 8) | (z << 4) | y; }

        internal static readonly int[] ValidBits = { 0, 1, 2, 3, 4, 5, 6, 8, 16 };

        internal static SubChunk Decode(byte[] v, bool wantIndices) { return Decode(v, wantIndices, false); }

        // Number of u32 words of a storage with the given bits per block (0 for bits 0).
        internal static int WordCount(int bits) { if (bits == 0) return 0; int perWord = 32 / bits; return (4096 + perWord - 1) / perWord; }

        // Palette indices (XZY) of a stored storage; indices outside the palette become 0 (the first entry).
        internal static ushort[] Unpack(StorageData d)
        {
            var indices = new ushort[4096];
            if (d.Bits == 0) return indices;
            int perWord = 32 / d.Bits, words = WordCount(d.Bits), count = d.Palette != null ? d.Palette.Length : 1;
            uint mask = (1u << d.Bits) - 1;
            int idx = 0;
            for (int w = 0; w < words && idx < 4096; w++)
            {
                uint word = Bin.U32(d.Words, 4 * w);
                for (int k = 0; k < perWord && idx < 4096; k++)
                {
                    var x = (ushort)((word >> (k * d.Bits)) & mask);
                    indices[idx++] = x < count ? x : (ushort)0;
                }
            }
            return indices;
        }

        // keepStorages: every storage in palette form is also kept as stored (SubChunk.Storages; the 3D view sends them as they are).
        internal static SubChunk Decode(byte[] v, bool wantIndices, bool keepStorages)
        {
            var s = new SubChunk();
            if (v.Length < 1) throw new InvalidDataException("empty subchunk");
            int pos = 0, end = v.Length;
            s.Version = v[pos++];
            if (s.Version == 1) s.StorageCount = 1;
            else if (s.Version == 8 || s.Version == 9)
            {
                if (pos >= end) throw new InvalidDataException("truncated subchunk");
                s.StorageCount = v[pos++];
                if (s.Version == 9)
                {
                    if (pos >= end) throw new InvalidDataException("truncated subchunk");
                    s.YIndex = (sbyte)v[pos++];
                }
            }
            else
            {
                s.Legacy = true;
                return s;
            }
            if (s.StorageCount == 0) { s.Empty = true; return s; }
            for (int i = 0; i < s.StorageCount; i++)
            {
                if (pos >= end) throw new InvalidDataException("truncated storage header");
                byte header = v[pos++];
                int bits = header >> 1;
                s.StorageBits.Add(bits);
                if (i == 0) s.BitsPerBlock = bits;
                if ((header & 1) != 0)
                {
                    if (i == 0) { s.Runtime = true; return s; }
                    return s;   // a later storage in runtime form: storage 0 is already read
                }
                if (Array.IndexOf(ValidBits, bits) < 0) throw new InvalidDataException("unsupported bits per block " + bits);
                ushort[] indices = null;
                StorageData kept = keepStorages ? new StorageData { Bits = bits, Words = new byte[4 * WordCount(bits)] } : null;
                if (kept != null && kept.Words.Length > 0 && (long)pos + kept.Words.Length <= end) Buffer.BlockCopy(v, pos, kept.Words, 0, kept.Words.Length);
                if (bits == 0)
                {
                    if (i == 0 && wantIndices) indices = new ushort[4096];
                }
                else
                {
                    int perWord = 32 / bits;
                    int words = (4096 + perWord - 1) / perWord;
                    if ((long)pos + 4L * words > end) throw new InvalidDataException("truncated block words");
                    if (i == 0 && wantIndices)
                    {
                        indices = new ushort[4096];
                        uint mask = (1u << bits) - 1;
                        int idx = 0;
                        for (int w = 0; w < words && idx < 4096; w++)
                        {
                            uint word = Bin.U32(v, pos + 4 * w);
                            for (int k = 0; k < perWord && idx < 4096; k++)
                                indices[idx++] = (ushort)((word >> (k * bits)) & mask);
                        }
                    }
                    pos += 4 * words;
                }
                int count;
                if (bits == 0 && pos < end && v[pos] == 10) count = 1;   // single palette entry without a count
                else
                {
                    if (pos + 4 > end) throw new InvalidDataException("truncated palette size");
                    count = Bin.I32(v, pos);
                    pos += 4;
                }
                if (count < 1 || count > 4096) throw new InvalidDataException("bad palette size " + count);
                var palette = new BlockState[count];
                for (int p = 0; p < count; p++) palette[p] = BlockState.FromNbt(LeNbt.ReadRootCompound(v, ref pos, end));
                if (kept != null) { kept.Palette = palette; s.Storages.Add(kept); }
                if (i == 0)
                {
                    s.Palette = palette;
                    if (indices != null)
                    {
                        for (int k = 0; k < 4096; k++) if (indices[k] >= count) indices[k] = 0;   // out of range -> first entry
                        s.Indices = indices;
                    }
                }
                else s.OtherPalettes.Add(palette);
            }
            return s;
        }
    }

    static class NativeMethods
    {
        [DllImport("kernel32.dll")]
        internal static extern bool AttachConsole(int processId);
        [DllImport("kernel32.dll")]
        internal static extern IntPtr GetStdHandle(int handle);

        [DllImport("kernel32.dll")]
        static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll")]
        static extern bool SetPriorityClass(IntPtr process, uint priorityClass);
        const uint ProcessModeBackgroundBegin = 0x00100000;

        // Background processing mode (lower CPU, I/O and memory priority) and the lowest thread priority: the map worker must not
        // slow down the server or anything else on this computer.
        internal static void EnterBackgroundMode()
        {
            try { SetPriorityClass(GetCurrentProcess(), ProcessModeBackgroundBegin); } catch (Exception) { }
            try { System.Threading.Thread.CurrentThread.Priority = System.Threading.ThreadPriority.Lowest; } catch (Exception) { }
        }

        // The panel is a window program: when started from a console without redirection, print into that console.
        internal static void UseParentConsole()
        {
            var h = GetStdHandle(-11);
            if (h == IntPtr.Zero || h == new IntPtr(-1)) AttachConsole(-1);
        }
    }

    // ServerPanel.exe --minimap-inspect <db dir>: read-only report of what the reader sees in a world database.
    static class MinimapInspect
    {
        internal static int Run(string[] args, TextWriter o)
        {
            if (args.Length < 2) { o.WriteLine("usage: ServerPanel.exe --minimap-inspect <world>\\db"); return 2; }
            var dir = Path.GetFullPath(args[1]);
            if (!Directory.Exists(dir)) { o.WriteLine("not found: " + dir); return 2; }
            o.WriteLine("db: " + dir);
            DbReader db;
            try { db = new DbReader(dir); }
            catch (Exception e) { o.WriteLine("ERROR " + e.GetType().Name + ": " + e.Message); return 1; }
            using (db)
            {
                var m = db.Manifest;
                o.WriteLine("manifest: " + m.Name + ", " + m.Edits + " edits, comparator " + (m.Comparator ?? "(none)") + ", log " + m.LogNumber
                    + ", prev log " + m.PrevLogNumber + ", next file " + m.NextFileNumber + ", last seq " + m.LastSequence);
                o.WriteLine("manifest unknown tags: " + (m.UnknownTags.Count == 0 ? "none" : string.Join("; ", m.UnknownTags)));
                if (db.FallbackAllFiles) o.WriteLine("FALLBACK: every table and log in the folder is read");
                o.WriteLine("tables (" + db.Tables.Count + "):");
                foreach (var f in db.Tables)
                    o.WriteLine("  L" + f.Level + " " + f.Number.ToString("D6", CultureInfo.InvariantCulture) + " " + f.Size + " bytes  "
                        + DescribeKey(f.Smallest) + " .. " + DescribeKey(f.Largest));
                o.WriteLine("logs (" + db.Logs.Count + "):");
                foreach (var s in db.Stats.LogSummaries) o.WriteLine("  " + s);

                var tags = new SortedDictionary<string, long>(StringComparer.Ordinal);
                var versions = new SortedDictionary<int, long>();
                var bits = new SortedDictionary<int, long>();
                var otherBits = new SortedDictionary<int, long>();
                var storageCounts = new SortedDictionary<int, long>();
                var names = new Dictionary<string, long>(StringComparer.Ordinal);
                var otherTags = new SortedDictionary<int, long>();
                var namedKeys = new List<string>();
                long entries = 0, named = 0, decodeErrors = 0, legacy = 0, runtime = 0, yMismatch = 0, keyBytes = 0, valueBytes = 0;
                var chunks = new HashSet<long>[3];
                for (int i = 0; i < 3; i++) chunks[i] = new HashSet<long>();
                int minX = int.MaxValue, maxX = int.MinValue, minZ = int.MaxValue, maxZ = int.MinValue, minSub = int.MaxValue, maxSub = int.MinValue;
                var firstErrors = new List<string>();
                foreach (var e in db.Entries())
                {
                    entries++;
                    keyBytes += e.Key.Length;
                    valueBytes += e.Value.Length;
                    ChunkKey c;
                    if (!ChunkKey.TryParse(e.Key, out c))
                    {
                        // Chunk-shaped keys with a tag the map does not use (block entities, entities, checksums, ...) vs. named keys.
                        if ((e.Key.Length == 9 || e.Key.Length == 13) && !e.Key.All(b => b >= 32 && b < 127)) Count(otherTags, (int)e.Key[e.Key.Length - 1]);
                        else
                        {
                            named++;
                            if (namedKeys.Count < 12) namedKeys.Add(Printable(e.Key));
                        }
                        continue;
                    }
                    Count(tags, "d" + c.Dimension + " tag " + c.Tag);
                    chunks[c.Dimension].Add(((long)c.X << 32) | (uint)c.Z);
                    if (c.Dimension != 0) continue;
                    if (c.X < minX) minX = c.X;
                    if (c.X > maxX) maxX = c.X;
                    if (c.Z < minZ) minZ = c.Z;
                    if (c.Z > maxZ) maxZ = c.Z;
                    if (c.Tag != ChunkKey.TagSubChunkPrefix) continue;
                    if (c.SubIndex < minSub) minSub = c.SubIndex;
                    if (c.SubIndex > maxSub) maxSub = c.SubIndex;
                    SubChunk s;
                    try { s = SubChunkDecoder.Decode(e.Value, false); }
                    catch (InvalidDataException x)
                    {
                        decodeErrors++;
                        if (firstErrors.Count < 10) firstErrors.Add("chunk " + c.X + "," + c.Z + " sub " + c.SubIndex + ": " + x.Message);
                        if (e.Value.Length > 0) Count(versions, e.Value[0]);
                        continue;
                    }
                    Count(versions, s.Version);
                    if (s.Legacy) { legacy++; continue; }
                    if (s.Runtime) runtime++;
                    Count(storageCounts, s.StorageCount);
                    if (s.YIndex != int.MinValue && s.YIndex != c.SubIndex) yMismatch++;
                    for (int i = 0; i < s.StorageBits.Count; i++) Count(i == 0 ? bits : otherBits, s.StorageBits[i]);
                    if (s.Palette != null)
                        foreach (var b in s.Palette) Count(names, BlockKey(b));
                }
                o.WriteLine("live entries: " + entries + " (" + keyBytes + " key bytes, " + valueBytes + " value bytes), named keys: " + named);
                if (namedKeys.Count > 0) o.WriteLine("  first named keys: " + string.Join(", ", namedKeys));
                o.WriteLine("chunks: overworld " + chunks[0].Count + ", nether " + chunks[1].Count + ", end " + chunks[2].Count);
                if (chunks[0].Count > 0)
                    o.WriteLine("overworld chunk range: x " + minX + ".." + maxX + ", z " + minZ + ".." + maxZ + ", subchunk index " + minSub + ".." + maxSub);
                o.WriteLine("compression types (blocks read): " + Histogram(db.Stats.BlocksByCompression));
                o.WriteLine("key tags: " + string.Join(", ", tags.Select(kv => kv.Key + ": " + kv.Value)));
                o.WriteLine("other chunk-shaped keys by tag (not used by the map): " + Histogram(otherTags));
                o.WriteLine("subchunk versions: " + Histogram(versions) + (legacy > 0 ? " (legacy " + legacy + ")" : ""));
                o.WriteLine("storages per subchunk: " + Histogram(storageCounts));
                o.WriteLine("bits per block, storage 0: " + Histogram(bits));
                o.WriteLine("bits per block, other storages: " + Histogram(otherBits));
                o.WriteLine("runtime palettes: " + runtime + ", v9 y index different from key: " + yMismatch + ", decode errors: " + decodeErrors);
                foreach (var s in firstErrors) o.WriteLine("  " + s);
                o.WriteLine("palette entries (subchunks listing each block; " + names.Count + " distinct):");
                foreach (var kv in names.OrderByDescending(k => k.Value).ThenBy(k => k.Key, StringComparer.Ordinal).Take(60))
                    o.WriteLine("  " + kv.Value.ToString(CultureInfo.InvariantCulture).PadLeft(7) + "  " + kv.Key);
                WriteUnknownColours(names, o);
                var st = db.Stats;
                o.WriteLine("tables read " + st.TablesRead + ", skipped " + st.TablesSkipped + ", missing " + st.MissingTables + "; blocks: bad crc " + st.BadBlockCrc
                    + ", unsupported compression " + st.UnsupportedBlocks + ", bad " + st.BadBlocks);
                o.WriteLine("log records " + st.LogRecords + " (bad " + st.LogBadRecords + "), batches " + st.LogBatches + " (bad " + st.LogBadBatches + "), log entries "
                    + st.LogEntries + ", unknown entry types " + st.UnknownEntryTypes);
                o.WriteLine("errors: " + (st.Errors.Count == 0 ? "none" : ""));
                foreach (var s in st.Errors) o.WriteLine("  " + s);
                return st.Errors.Count == 0 && decodeErrors == 0 ? 0 : 3;
            }
        }

        // Block names that the colour table does not know (they get a colour from a hash of the name).
        static void WriteUnknownColours(Dictionary<string, long> names, TextWriter o)
        {
            var unknown = new Dictionary<string, long>(StringComparer.Ordinal);
            foreach (var kv in names)
            {
                var full = kv.Key;
                int i = full.IndexOf(" [", StringComparison.Ordinal);
                var b = new BlockState();
                b.FullName = i < 0 ? full : full.Substring(0, i);
                b.Name = b.FullName.StartsWith("minecraft:", StringComparison.Ordinal) ? b.FullName.Substring(10) : b.FullName;
                b.States = new SortedDictionary<string, string>(StringComparer.Ordinal);
                if (i >= 0)
                    foreach (var pair in full.Substring(i + 2).TrimEnd(']').Split(','))
                    {
                        int eq = pair.IndexOf('=');
                        if (eq > 0) b.States[pair.Substring(0, eq)] = pair.Substring(eq + 1);
                    }
                if (MinimapColors.IsKnown(b)) continue;
                long n;
                unknown.TryGetValue(b.FullName, out n);
                unknown[b.FullName] = n + kv.Value;
            }
            o.WriteLine("not in the colour table (" + MinimapColors.Count + " entries; " + unknown.Count + " names, hash colour used):");
            foreach (var kv in unknown.OrderByDescending(k => k.Value).ThenBy(k => k.Key, StringComparer.Ordinal).Take(40))
                o.WriteLine("  " + kv.Value.ToString(CultureInfo.InvariantCulture).PadLeft(7) + "  " + kv.Key);
        }

        static string BlockKey(BlockState b)
        {
            if (b.States.Count == 0) return b.FullName;
            return b.FullName + " [" + string.Join(",", b.States.Select(kv => kv.Key + "=" + kv.Value)) + "]";
        }

        static void Count<T>(IDictionary<T, long> d, T k)
        {
            long n;
            d.TryGetValue(k, out n);
            d[k] = n + 1;
        }

        static string Histogram<T>(IDictionary<T, long> d)
        {
            if (d.Count == 0) return "none";
            return string.Join(", ", d.Select(kv => kv.Key + ": " + kv.Value));
        }

        static string Printable(byte[] k)
        {
            bool text = k.All(b => b >= 32 && b < 127);
            return text ? "\"" + Encoding.ASCII.GetString(k) + "\"" : "0x" + Bin.Hex(k, 24);
        }

        static string DescribeKey(byte[] ikey)
        {
            if (ikey == null) return "?";
            var u = InternalKey.UserKey(ikey);
            ChunkKey c;
            if (ChunkKey.TryParse(u, out c))
                return "(" + c.X + "," + c.Z + (c.Dimension != 0 ? " d" + c.Dimension : "") + " t" + c.Tag + (u.Length == 10 || u.Length == 14 ? " s" + c.SubIndex : "") + ")";
            return Printable(u);
        }
    }

    // ------------------------------------------------------------------------------------------------ colours
    // Colours of the map taken from somewhere else than the built-in table: the 3D view's texture atlas of the user's own pack
    // (World3D.cs MapColours builds one; this file does not depend on it). Key: part of the tile cache (cache.txt "colours"); when it
    // changes, the existing tiles are redrawn once, a few regions per run (WorkerOptions.RecolourRegions).
    sealed class MapPalette
    {
        internal const string BuiltinKey = "builtin";   // the built-in table (no palette)
        public string Key = BuiltinKey;
        public Func<BlockState, uint> ColourOf;         // ARGB of the block seen from above; 0 = not known (the built-in colour is used)
        public uint Water;                              // ARGB of water; 0 = built-in
    }

    // Map colours of common blocks (top view), modern names and legacy name|state forms. Unknown blocks get a stable colour from a
    // hash of their name (counted). Kinds: transparent (scan goes on below), water (blended with the floor), opaque.
    // A palette (MapPalette, set by MinimapWorker.Render for the run) replaces the colour of the opaque blocks and of water that it
    // knows; the kinds always come from this table.
    static class MinimapColors
    {
        internal const int KindTransparent = 0, KindOpaque = 1, KindWater = 2;
        internal const uint LegacyGrey = 0xFF8A8A8A;     // pre-palette subchunks (not decoded)
        internal const uint RuntimeColour = 0xFF8E6E8E;  // runtime-id palettes (not decoded)
        internal const uint WaterColour = 0xFF3F76E4;

        [ThreadStatic] internal static MapPalette Palette;

        // Water colour of the current palette (else the built-in one).
        internal static uint Water { get { var p = Palette; return p != null && p.Water != 0 ? p.Water : WaterColour; } }

        static readonly Dictionary<string, uint> colours = new Dictionary<string, uint>(StringComparer.Ordinal);
        static readonly HashSet<string> transparent = new HashSet<string>(StringComparer.Ordinal);
        static readonly HashSet<string> water = new HashSet<string>(StringComparer.Ordinal);
        static readonly string[] stateKeys = { "color", "stone_type", "wood_type", "old_log_type", "new_log_type", "old_leaf_type", "new_leaf_type",
            "sand_type", "dirt_type", "sponge_type", "sandstone_type", "prismarine_block_type", "chisel_type", "stone_brick_type", "double_plant_type" };
        static readonly string[] shapeSuffixes = { "_double_slab", "_slab", "_stairs", "_wall", "_fence_gate", "_fence", "_door", "_trapdoor" };
        static readonly string[] thinSuffixes = { "_button", "_pressure_plate", "_sign", "_sapling", "_carpet_thin", "_torch", "_rail", "_banner", "_head", "_skull", "_candle", "_coral_fan", "_coral_wall_fan" };

        static readonly string[] copperStages = { "exposed_", "weathered_", "oxidized_" };
        static readonly uint[] copperStageColours = { 0xA17E68, 0x6C9A6E, 0x52A284 };

        static void C(uint rgb, params string[] names) { foreach (var n in names) colours[n] = 0xFF000000u | rgb; }

        static MinimapColors()
        {
            foreach (var n in new[] { "air", "cave_air", "void_air", "structure_void", "barrier", "short_grass", "tallgrass", "tall_grass", "fern", "large_fern",
                "deadbush", "dead_bush", "yellow_flower", "red_flower", "dandelion", "poppy", "blue_orchid", "allium", "azure_bluet", "red_tulip", "orange_tulip",
                "white_tulip", "pink_tulip", "oxeye_daisy", "cornflower", "lily_of_the_valley", "wither_rose", "torchflower", "sunflower", "lilac", "rose_bush",
                "peony", "double_plant", "sapling", "torch", "soul_torch", "redstone_torch", "unlit_redstone_torch", "rail", "golden_rail", "detector_rail",
                "activator_rail", "redstone_wire", "tripwire", "tripwire_hook", "glow_lichen", "leaf_litter", "pink_petals", "wildflowers", "short_dry_grass",
                "tall_dry_grass", "bush", "firefly_bush", "lever", "ladder", "web", "cobweb", "brown_mushroom", "red_mushroom", "crimson_roots", "warped_roots",
                "nether_sprouts", "hanging_roots", "spore_blossom", "cave_vines", "cave_vines_head_with_berries", "cave_vines_body_with_berries", "sculk_vein",
                "vine", "weeping_vines", "twisting_vines", "frog_spawn", "snow_layer_none", "string", "standing_sign", "wall_sign", "pointed_dripstone",
                "small_amethyst_bud", "medium_amethyst_bud", "large_amethyst_bud", "amethyst_cluster", "end_rod", "lightning_rod", "chain", "item_frame",
                "glow_frame", "flower_pot", "pitcher_plant", "pitcher_crop", "torchflower_crop", "big_dripleaf", "small_dripleaf_block", "resin_clump", "eyeblossom",
                "open_eyeblossom", "closed_eyeblossom", "cactus_flower", "fire", "soul_fire", "cocoa", "trip_wire", "iron_chain", "candle", "sculk_vein" })
                transparent.Add(n);
            foreach (var n in new[] { "water", "flowing_water", "seagrass", "kelp", "kelp_plant", "tall_seagrass", "bubble_column" }) water.Add(n);

            // Terrain
            C(0x6EA845, "grass_block", "grass");
            C(0x866043, "dirt", "dirt|dirt_type=normal"); C(0x77553B, "coarse_dirt", "dirt|dirt_type=coarse"); C(0x5A3F1D, "podzol"); C(0x6F6265, "mycelium");
            C(0x90684D, "rooted_dirt", "dirt_with_roots"); C(0x3C3A3D, "mud"); C(0x948650, "dirt_path", "grass_path"); C(0x6B4A2B, "farmland");
            C(0x7D7D7D, "stone", "stone|stone_type=stone", "smooth_stone", "stone_bricks", "stonebrick");
            C(0x7A7A7A, "cobblestone"); C(0x6E7D5E, "mossy_cobblestone", "mossy_stone_bricks");
            C(0x9A6C5A, "granite", "stone|stone_type=granite", "polished_granite", "stone|stone_type=granite_smooth");
            C(0xBDBDBD, "diorite", "stone|stone_type=diorite", "polished_diorite", "stone|stone_type=diorite_smooth");
            C(0x888889, "andesite", "stone|stone_type=andesite", "polished_andesite", "stone|stone_type=andesite_smooth");
            C(0x505053, "deepslate", "cobbled_deepslate", "polished_deepslate"); C(0x464648, "deepslate_bricks", "deepslate_tiles");
            C(0x6C6D66, "tuff"); C(0xDFE0DC, "calcite"); C(0x866B5C, "dripstone_block"); C(0x847F7E, "gravel");
            C(0xDBCFA3, "sand", "sand|sand_type=normal", "sandstone", "cut_sandstone", "smooth_sandstone", "chiseled_sandstone");
            C(0xBE6621, "red_sand", "sand|sand_type=red", "red_sandstone", "cut_red_sandstone", "smooth_red_sandstone");
            C(0xA0A6B3, "clay"); C(0x555555, "bedrock"); C(0x0F0A18, "obsidian", "crying_obsidian");
            C(0xF9FEFE, "snow", "powder_snow"); C(0xF0FAFA, "snow_layer"); C(0x91B7FD, "ice", "frosted_ice"); C(0x8DB4FA, "packed_ice"); C(0x74A7FD, "blue_ice");
            C(0x596E2D, "moss_block", "moss_carpet"); C(0x985E43, "hardened_clay", "terracotta");
            C(0xD4590F, "lava", "flowing_lava"); C(0x8E3F1F, "magma");
            // Ores
            C(0x6A6A6A, "coal_ore"); C(0x8A8077, "iron_ore"); C(0x7C7D6F, "copper_ore"); C(0x8F8C7D, "gold_ore"); C(0x845F5F, "redstone_ore", "lit_redstone_ore");
            C(0x67708A, "lapis_ore"); C(0x79918F, "diamond_ore"); C(0x6B8A73, "emerald_ore");
            C(0x4A4A4E, "deepslate_coal_ore", "deepslate_iron_ore", "deepslate_copper_ore", "deepslate_gold_ore", "deepslate_redstone_ore",
                "lit_deepslate_redstone_ore", "deepslate_lapis_ore", "deepslate_diamond_ore", "deepslate_emerald_ore");
            // Wood (top of logs, planks)
            C(0x97784A, "oak_log", "log|old_log_type=oak", "stripped_oak_log", "oak_wood"); C(0x6B5030, "spruce_log", "log|old_log_type=spruce", "spruce_wood");
            C(0xC1B381, "birch_log", "log|old_log_type=birch", "birch_wood"); C(0x957047, "jungle_log", "log|old_log_type=jungle", "jungle_wood");
            C(0x95592F, "acacia_log", "log2|new_log_type=acacia", "acacia_wood"); C(0x4A3720, "dark_oak_log", "log2|new_log_type=dark_oak", "dark_oak_wood");
            C(0x6E2F2A, "mangrove_log", "mangrove_roots"); C(0xC48D8A, "cherry_log"); C(0xC2AF52, "bamboo_block", "bamboo_planks");
            C(0xA2834F, "oak_planks", "planks|wood_type=oak", "oak"); C(0x735531, "spruce_planks", "planks|wood_type=spruce", "spruce");
            C(0xC0AF79, "birch_planks", "planks|wood_type=birch", "birch"); C(0xA0734D, "jungle_planks", "planks|wood_type=jungle", "jungle");
            C(0xA85A32, "acacia_planks", "planks|wood_type=acacia", "acacia"); C(0x42291A, "dark_oak_planks", "planks|wood_type=dark_oak", "dark_oak");
            C(0x763631, "mangrove_planks", "mangrove"); C(0xE2B2AC, "cherry_planks", "cherry"); C(0x7E3A56, "crimson_planks", "crimson_stem", "crimson");
            C(0x2B6963, "warped_planks", "warped_stem", "warped");
            // Leaves and plants
            C(0x4A7A2A, "oak_leaves", "leaves|old_leaf_type=oak", "azalea_leaves"); C(0x3D5E3D, "spruce_leaves", "leaves|old_leaf_type=spruce");
            C(0x5D8040, "birch_leaves", "leaves|old_leaf_type=birch"); C(0x3C8A1E, "jungle_leaves", "leaves|old_leaf_type=jungle");
            C(0x4F7F1E, "acacia_leaves", "leaves2|new_leaf_type=acacia"); C(0x3F6B1E, "dark_oak_leaves", "leaves2|new_leaf_type=dark_oak");
            C(0x4D7A20, "mangrove_leaves"); C(0xE5ADC2, "cherry_leaves"); C(0x6E7642, "flowering_azalea_leaves"); C(0x6E8A5A, "pale_oak_leaves");
            C(0x5A8A2E, "cactus"); C(0x8DB65E, "sugar_cane", "reeds"); C(0xC57618, "pumpkin", "carved_pumpkin", "lit_pumpkin"); C(0x6F9223, "melon_block");
            C(0xA68C10, "hay_block"); C(0x5D8C1D, "bamboo"); C(0x208030, "waterlily", "lily_pad"); C(0xA6A03C, "wheat"); C(0x3E8A1E, "carrots", "potatoes", "beetroot");
            C(0x3C6A2A, "sweet_berry_bush"); C(0x957051, "brown_mushroom_block"); C(0xC82E2D, "red_mushroom_block"); C(0x6B7F3A, "azalea", "flowering_azalea");
            // Building blocks
            C(0x96614F, "brick_block", "bricks"); C(0xC0DBE0, "glass", "glass_pane"); C(0xEBE5DE, "quartz_block", "smooth_quartz", "quartz_bricks", "quartz_pillar");
            C(0x6B5A3A, "bookshelf"); C(0x7C5A35, "crafting_table"); C(0x6E6E6E, "furnace", "lit_furnace", "blast_furnace", "smoker", "dispenser", "dropper");
            C(0x9C6E2A, "chest", "trapped_chest", "barrel"); C(0xD8AE6B, "glowstone"); C(0xADC8BE, "sea_lantern"); C(0xDCDCDC, "iron_block");
            C(0xF6D03D, "gold_block"); C(0x62EDE4, "diamond_block"); C(0x2ACB57, "emerald_block"); C(0x1F4386, "lapis_block"); C(0xAF1805, "redstone_block");
            C(0x101010, "coal_block"); C(0xC06C50, "copper_block", "cut_copper"); C(0x63A194, "prismarine"); C(0x335B4B, "dark_prismarine");
            C(0x63AB9E, "prismarine_bricks"); C(0x89684F, "mud_bricks"); C(0x8E6B50, "packed_mud"); C(0x8662BF, "amethyst_block"); C(0x0D1E24, "sculk");
            C(0xC3C04A, "sponge"); C(0xDB441A, "tnt"); C(0x6FC05B, "slime"); C(0xF5A623, "honey_block"); C(0x4A3E2E, "composter"); C(0x3D3D3D, "anvil", "cauldron");
            C(0xA4A4A4, "stone_brick", "smooth_stone_slab"); C(0x7A5A3A, "scaffolding");
            // Nether and End
            C(0x6F3634, "netherrack"); C(0x2C1519, "nether_brick", "nether_bricks", "red_nether_brick"); C(0x513E32, "soul_sand"); C(0x4B3A2E, "soul_soil");
            C(0x515156, "basalt", "polished_basalt", "smooth_basalt"); C(0x2A2329, "blackstone", "polished_blackstone", "polished_blackstone_bricks");
            C(0x831F1F, "crimson_nylium"); C(0x2B7265, "warped_nylium"); C(0x75413E, "quartz_ore", "nether_quartz_ore"); C(0x5E4A44, "ancient_debris");
            C(0x732A2A, "nether_wart_block"); C(0x167979, "warped_wart_block"); C(0xF09246, "shroomlight"); C(0xDBDE9E, "end_stone"); C(0xDAE0A2, "end_bricks");
            C(0xA97DA9, "purpur_block", "purpur_pillar");
            // Newer and underground blocks seen in real worlds
            C(0x6C6D66, "tuff_bricks", "polished_tuff", "chiseled_tuff", "chiseled_tuff_bricks"); C(0x767676, "cracked_stone_bricks", "chiseled_stone_bricks");
            C(0x3F3F42, "cracked_deepslate_bricks", "cracked_deepslate_tiles", "chiseled_deepslate", "reinforced_deepslate");
            C(0xC06C50, "copper", "chiseled_copper", "copper_bulb", "copper_grate", "lit_copper_bulb"); C(0x9A6A4F, "raw_copper_block"); C(0xA6876B, "raw_iron_block");
            C(0xDDA92E, "raw_gold_block"); C(0x8662BF, "budding_amethyst"); C(0x1F2A33, "mob_spawner", "trial_spawner"); C(0x2E3A40, "vault");
            C(0x3D3D3D, "hopper"); C(0x0D1E24, "sculk_sensor", "calibrated_sculk_sensor", "sculk_catalyst", "sculk_shrieker"); C(0x8E2020, "bed");
            C(0x8C4F37, "decorated_pot"); C(0x4A7A2A, "azalea_leaves_flowered"); C(0x2F6B2F, "big_dripleaf_stem");

            // The 16 dye colours in six families (modern names and legacy "family|color=...").
            string[] dyes = { "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray", "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black" };
            uint[] rgb = { 0xE9ECEC, 0xF07613, 0xBD44B3, 0x3AAFD9, 0xF8C527, 0x70B919, 0xED8DAC, 0x3E4447, 0x8E8E86, 0x158991, 0x792AAC, 0x35399D, 0x724728, 0x546D1B, 0xA12722, 0x141519 };
            uint[] terracotta = { 0xD1B1A1, 0xA15325, 0x95576C, 0x716C89, 0xBA8523, 0x677534, 0xA14E4E, 0x392A23, 0x876B62, 0x575B5B, 0x7A4958, 0x4C3E5C, 0x4D3323, 0x4C532A, 0x8F3D2E, 0x251610 };
            for (int i = 0; i < 16; i++)
            {
                string legacy = dyes[i] == "light_gray" ? "silver" : dyes[i];
                C(rgb[i], dyes[i] + "_wool", "wool|color=" + legacy, dyes[i] + "_carpet", "carpet|color=" + legacy, dyes[i] + "_concrete", "concrete|color=" + legacy,
                    dyes[i] + "_concrete_powder", "concrete_powder|color=" + legacy, dyes[i] + "_stained_glass", "stained_glass|color=" + legacy,
                    dyes[i] + "_shulker_box", "shulker_box|color=" + legacy, dyes[i] + "_bed");
                C(terracotta[i], dyes[i] + "_terracotta", "stained_hardened_clay|color=" + legacy, dyes[i] + "_glazed_terracotta", legacy + "_glazed_terracotta");
            }
        }

        internal static int Count { get { return colours.Count; } }

        // Kind and colour of a palette entry with the current palette (if any); known = false when the colour came from the name hash.
        internal static int Classify(BlockState b, out uint colour, out bool known)
        {
            int kind = Builtin(b, out colour, out known);
            var p = Palette;
            if (p == null || kind == KindTransparent) return kind;
            if (kind == KindWater) { colour = Water; return kind; }
            uint c = p.ColourOf != null ? p.ColourOf(b) : 0;
            if ((c >> 24) == 0xFF) { colour = c; known = true; }
            return kind;
        }

        // Kind and colour of a palette entry from the built-in table only (the 3D view's flat colours use this too).
        internal static int Builtin(BlockState b, out uint colour, out bool known)
        {
            known = true;
            colour = 0;
            var name = b.Name;
            if (water.Contains(name)) { colour = WaterColour; return KindWater; }
            if (transparent.Contains(name) || name.StartsWith("light_block", StringComparison.Ordinal)) return KindTransparent;
            if (b.States.Count > 0)
                foreach (var k in stateKeys)
                {
                    string v;
                    if (b.States.TryGetValue(k, out v) && colours.TryGetValue(name + "|" + k + "=" + v, out colour)) return KindOpaque;
                }
            if (colours.TryGetValue(name, out colour)) return KindOpaque;
            foreach (var s in thinSuffixes) if (name.EndsWith(s, StringComparison.Ordinal)) return KindTransparent;
            // Variants with the colour of their base block: waxed_/infested_/suspicious_ prefixes, copper oxidation stages.
            var n = name;
            foreach (var prefix in new[] { "waxed_", "infested_", "suspicious_" })
                if (n.StartsWith(prefix, StringComparison.Ordinal)) n = n.Substring(prefix.Length);
            if (n.Contains("copper"))
                for (int i = 0; i < copperStages.Length; i++)
                    if (n.StartsWith(copperStages[i], StringComparison.Ordinal)) { colour = 0xFF000000u | copperStageColours[i]; return KindOpaque; }
            if (n != name && colours.TryGetValue(n, out colour)) return KindOpaque;
            name = n;
            foreach (var s in thinSuffixes) if (name.EndsWith(s, StringComparison.Ordinal)) return KindTransparent;
            // Slabs, stairs, walls, fences, doors: the colour of their material.
            foreach (var s in shapeSuffixes)
                if (name.EndsWith(s, StringComparison.Ordinal))
                {
                    var bas = name.Substring(0, name.Length - s.Length);
                    foreach (var c in new[] { bas, bas + "_planks", bas + "s", bas + "_block" })
                        if (colours.TryGetValue(c, out colour)) return KindOpaque;
                    break;
                }
            known = false;
            int guess = Guess(name, out colour);
            if (guess >= 0) return guess;
            colour = HashColour(name);
            return KindOpaque;
        }

        // Names the table does not know (often blocks newer than it), guessed from the words of the name before falling back to the
        // hash colour: a plant-like last word is transparent; otherwise the longest known leading part of the name (also with
        // _block, _planks or s added; "straw" reads as hay), then a dye colour word in front, then the longest known trailing part.
        // The result still counts as unknown (state.json lists it), so a real entry can be added later.
        static readonly HashSet<string> plantWords = new HashSet<string>(StringComparer.Ordinal) {
            "shrub", "bush", "mushroom", "flower", "flowers", "sapling", "roots", "sprouts", "sprout", "petals", "vine", "vines", "grass", "fern",
            "tulip", "blossom", "bud", "crop", "crops", "plant", "lichen", "litter", "seeds", "weed", "weeds" };
        static readonly Dictionary<string, string> wordBases = new Dictionary<string, string>(StringComparer.Ordinal) { { "straw", "hay_block" } };
        static readonly string[] dyeWords = { "light_blue", "light_gray", "white", "orange", "magenta", "yellow", "lime", "pink", "gray", "cyan", "purple", "blue", "brown", "green", "red", "black" };

        // Kind (transparent or opaque) and colour guessed for an unknown name; -1 if nothing fits.
        internal static int Guess(string name, out uint colour)
        {
            colour = 0;
            var words = name.Split('_');
            if (words.Length > 1 && plantWords.Contains(words[words.Length - 1])) return KindTransparent;
            for (int n = words.Length - 1; n >= 1; n--)
                if (KnownPart(string.Join("_", words, 0, n), out colour)) return KindOpaque;
            foreach (var d in dyeWords)
                if (name.StartsWith(d + "_", StringComparison.Ordinal) && colours.TryGetValue(d + "_wool", out colour)) return KindOpaque;
            for (int n = words.Length - 1; n >= 1; n--)
                if (KnownPart(string.Join("_", words, words.Length - n, n), out colour)) return KindOpaque;
            colour = 0;
            return -1;
        }

        static bool KnownPart(string part, out uint colour)
        {
            string b;
            if (wordBases.TryGetValue(part, out b) && colours.TryGetValue(b, out colour)) return true;
            foreach (var c in new[] { part, part + "_block", part + "_planks", part + "s" })
                if (colours.TryGetValue(c, out colour)) return true;
            colour = 0;
            return false;
        }

        internal static bool IsKnown(BlockState b)
        {
            uint c;
            bool known;
            Classify(b, out c, out known);
            return known;
        }

        // FNV-1a 32 of the name -> hue; saturation 35 %, lightness 45 %.
        internal static uint HashColour(string name)
        {
            uint h = 2166136261u;
            foreach (var b in Encoding.UTF8.GetBytes(name)) { h ^= b; h = unchecked(h * 16777619u); }
            return Hsl((h % 360u) / 360.0, 0.35, 0.45);
        }

        internal static uint Hsl(double h, double s, double l)
        {
            double q = l < 0.5 ? l * (1 + s) : l + s - l * s;
            double p = 2 * l - q;
            Func<double, double> f = t =>
            {
                if (t < 0) t += 1;
                if (t > 1) t -= 1;
                if (t < 1.0 / 6) return p + (q - p) * 6 * t;
                if (t < 0.5) return q;
                if (t < 2.0 / 3) return p + (q - p) * (2.0 / 3 - t) * 6;
                return p;
            };
            return Argb(f(h + 1.0 / 3), f(h), f(h - 1.0 / 3));
        }

        static uint Argb(double r, double g, double b)
        {
            return 0xFF000000u | ((uint)Math.Round(r * 255) << 16) | ((uint)Math.Round(g * 255) << 8) | (uint)Math.Round(b * 255);
        }

        internal static uint Scale(uint c, double f)
        {
            int r = (int)Math.Round(((c >> 16) & 0xFF) * f), g = (int)Math.Round(((c >> 8) & 0xFF) * f), b = (int)Math.Round((c & 0xFF) * f);
            return (c & 0xFF000000u) | ((uint)Clamp(r) << 16) | ((uint)Clamp(g) << 8) | (uint)Clamp(b);
        }

        internal static uint Lerp(uint a, uint b, double t)
        {
            if (t < 0) t = 0;
            if (t > 1) t = 1;
            Func<int, int> ch = s => Clamp((int)Math.Round(((a >> s) & 0xFF) * (1 - t) + ((b >> s) & 0xFF) * t));
            return 0xFF000000u | ((uint)ch(16) << 16) | ((uint)ch(8) << 8) | (uint)ch(0);
        }

        static int Clamp(int v) { return v < 0 ? 0 : v > 255 ? 255 : v; }
    }

    // ------------------------------------------------------------------------------------------------ chunk -> columns
    // Top-down result of one chunk: colour (before shading) and height of each column, index lz * 16 + lx.
    sealed class ChunkResult
    {
        public int Cx, Cz;
        public ulong Hash;
        public readonly uint[] Colour = new uint[256];
        public readonly short[] Height = new short[256];
        internal const int ApproxBytes = 256 * 6 + 64;
    }

    class RenderStats
    {
        public long Chunks, ChunksDecoded, SubchunksDecoded, SubchunkErrors, LegacySubchunks, RuntimeSubchunks;
        // Java region files (JavaMap.cs): chunks that could not be read (damaged, unknown compression), stored with LZ4 (not read),
        // stored outside the region file (c.<x>.<z>.mcc, not read), and from before 1.13 (numeric block ids, not read).
        public long ChunkErrors, Lz4Chunks, ExternalChunks, OldChunks;
        public string FirstError;
        public readonly Dictionary<string, long> UnknownBlocks = new Dictionary<string, long>(StringComparer.Ordinal);
    }

    static class ColumnScanner
    {
        internal const short NoHeight = short.MinValue;
        internal const int MaxWaterScan = 16;    // blocks below the water surface searched for the floor
        internal const double WaterClearDepth = 12;
        // The Nether (dimension 1): blocks at this height and above are never drawn (the bedrock roof and whatever is on top of
        // it). Below it a column first skips the roof: opaque blocks until a non-opaque one (or a missing / empty subchunk, which
        // is air); then the first opaque block, water or lava is taken as usual. A column without such an opening stays empty.
        internal const int NetherRoof = 127;

        sealed class Decoded
        {
            public int Index;
            public SubChunk S;
            public int[] Kind;
            public uint[] Colour;
            public string[] Unknown;
            public bool AllTransparent;
            public int Mode;   // 0 palette, 1 legacy grey, 2 runtime colour, 3 missing/undecodable
        }

        // subchunks: (subchunk index, SubChunkPrefix value).
        internal static ChunkResult Scan(int cx, int cz, List<KeyValuePair<int, byte[]>> subchunks, RenderStats stats) { return Scan(cx, cz, 0, subchunks, stats); }

        // dimension: 0 overworld, 1 Nether (roof rule, NetherRoof), 2 End.
        internal static ChunkResult Scan(int cx, int cz, int dimension, List<KeyValuePair<int, byte[]>> subchunks, RenderStats stats)
        {
            var l = new List<KeyValuePair<int, Func<Decoded>>>();
            foreach (var kv in subchunks)
            {
                var k = kv;
                l.Add(new KeyValuePair<int, Func<Decoded>>(k.Key, () => Decode(k.Key, k.Value, stats)));
            }
            return ScanCore(cx, cz, dimension, l, stats);
        }

        // Java chunks (JavaMap.cs): (section y, its blocks as a SubChunk made on demand: palette + XZY indices). Sections below the
        // lowest one needed are never made. An InvalidDataException counts as a subchunk error (the section is skipped).
        internal static ChunkResult ScanSections(int cx, int cz, List<KeyValuePair<int, Func<SubChunk>>> sections, RenderStats stats) { return ScanSections(cx, cz, 0, sections, stats); }

        internal static ChunkResult ScanSections(int cx, int cz, int dimension, List<KeyValuePair<int, Func<SubChunk>>> sections, RenderStats stats)
        {
            var l = new List<KeyValuePair<int, Func<Decoded>>>();
            foreach (var kv in sections)
            {
                var k = kv;
                l.Add(new KeyValuePair<int, Func<Decoded>>(k.Key, () =>
                {
                    SubChunk s;
                    try { s = k.Value(); }
                    catch (InvalidDataException) { stats.SubchunkErrors++; return new Decoded { Index = k.Key, Mode = 3 }; }
                    stats.SubchunksDecoded++;
                    return Prepare(k.Key, s, stats);
                }));
            }
            return ScanCore(cx, cz, dimension, l, stats);
        }

        static ChunkResult ScanCore(int cx, int cz, int dimension, List<KeyValuePair<int, Func<Decoded>>> subchunks, RenderStats stats)
        {
            var r = new ChunkResult();
            r.Cx = cx;
            r.Cz = cz;
            for (int i = 0; i < 256; i++) r.Height[i] = NoHeight;
            var order = subchunks.OrderByDescending(k => k.Key).ToList();
            var resolved = new bool[256];
            var inWater = new bool[256];
            var waterTop = new int[256];
            var waterDepth = new int[256];
            int left = 256;
            int previousIndex = int.MaxValue;
            bool nether = dimension == 1;
            bool[] roof = null;               // Nether: the column is still inside the roof
            int coveredBelow = NetherRoof;    // Nether: lowest y of the subchunks taken so far
            if (nether)
            {
                roof = new bool[256];
                for (int c = 0; c < 256; c++) roof[c] = true;
            }
            foreach (var kv in order)
            {
                if (left == 0) break;
                int top = 15;
                if (nether)
                {
                    if (kv.Key * 16 >= NetherRoof) continue;
                    top = Math.Min(15, NetherRoof - 1 - kv.Key * 16);
                    // Missing subchunks between the roof line (or the last subchunk) and this one are air: an opening everywhere.
                    if (kv.Key * 16 + top < coveredBelow - 1) Array.Clear(roof, 0, 256);
                    coveredBelow = kv.Key * 16;
                }
                // Missing subchunks between two present ones are air: water columns go 16 blocks deeper per missing subchunk.
                if (previousIndex != int.MaxValue && previousIndex - kv.Key > 1)
                    for (int c = 0; c < 256; c++)
                        if (!resolved[c] && inWater[c]) waterDepth[c] += 16 * (previousIndex - kv.Key - 1);
                previousIndex = kv.Key;
                ResolveDeepWater(r, resolved, inWater, waterTop, waterDepth, ref left, null);
                var d = kv.Value();
                if (d.Mode == 3) continue;
                if (d.AllTransparent)
                {
                    if (nether) Array.Clear(roof, 0, 256);
                    for (int c = 0; c < 256; c++) if (!resolved[c] && inWater[c]) waterDepth[c] += 16;
                    continue;
                }
                for (int lz = 0; lz < 16; lz++)
                    for (int lx = 0; lx < 16; lx++)
                    {
                        int c = lz * 16 + lx;
                        if (resolved[c]) continue;
                        for (int y = top; y >= 0; y--)
                        {
                            int kind;
                            uint colour;
                            string unknown = null;
                            if (d.Mode == 1) { kind = MinimapColors.KindOpaque; colour = MinimapColors.LegacyGrey; }
                            else if (d.Mode == 2) { kind = MinimapColors.KindOpaque; colour = MinimapColors.RuntimeColour; }
                            else
                            {
                                int p = d.S.Indices[SubChunkDecoder.BlockIndex(lx, y, lz)];
                                kind = d.Kind[p];
                                colour = d.Colour[p];
                                unknown = d.Unknown[p];
                            }
                            int h = kv.Key * 16 + y;
                            if (nether && roof[c])
                            {
                                if (kind == MinimapColors.KindTransparent) roof[c] = false;
                                continue;
                            }
                            if (inWater[c])
                            {
                                if (kind == MinimapColors.KindOpaque)
                                {
                                    Finish(r, c, waterTop[c], MinimapColors.Lerp(MinimapColors.Water, MinimapColors.Scale(colour, 0.6), 1 - (waterTop[c] - h) / WaterClearDepth));
                                    resolved[c] = true; left--;
                                    break;
                                }
                                if (waterTop[c] - h >= MaxWaterScan) { Finish(r, c, waterTop[c], MinimapColors.Water); resolved[c] = true; left--; break; }
                                continue;
                            }
                            if (kind == MinimapColors.KindTransparent) continue;
                            if (kind == MinimapColors.KindWater) { inWater[c] = true; waterTop[c] = h; continue; }
                            if (unknown != null) Count(stats.UnknownBlocks, unknown);
                            Finish(r, c, h, colour);
                            resolved[c] = true; left--;
                            break;
                        }
                    }
            }
            // Water without a floor in reach (or above missing subchunks down to the bottom): plain water.
            for (int c = 0; c < 256; c++)
                if (!resolved[c] && inWater[c]) Finish(r, c, waterTop[c], MinimapColors.Water);
            return r;
        }

        static void ResolveDeepWater(ChunkResult r, bool[] resolved, bool[] inWater, int[] waterTop, int[] waterDepth, ref int left, object unused)
        {
            for (int c = 0; c < 256; c++)
                if (!resolved[c] && inWater[c] && waterDepth[c] >= MaxWaterScan)
                {
                    Finish(r, c, waterTop[c], MinimapColors.Water);
                    resolved[c] = true;
                    left--;
                }
        }

        static void Finish(ChunkResult r, int c, int h, uint colour)
        {
            r.Colour[c] = colour;
            r.Height[c] = (short)h;
        }

        static void Count(Dictionary<string, long> d, string k)
        {
            long n;
            d.TryGetValue(k, out n);
            d[k] = n + 1;
        }

        static Decoded Decode(int index, byte[] value, RenderStats stats)
        {
            SubChunk s;
            try { s = SubChunkDecoder.Decode(value, true); }
            catch (InvalidDataException) { stats.SubchunkErrors++; return new Decoded { Index = index, Mode = 3 }; }
            stats.SubchunksDecoded++;
            return Prepare(index, s, stats);
        }

        static Decoded Prepare(int index, SubChunk s, RenderStats stats)
        {
            var d = new Decoded();
            d.Index = index;
            d.S = s;
            if (d.S.Legacy) { stats.LegacySubchunks++; d.Mode = 1; return d; }
            if (d.S.Runtime) { stats.RuntimeSubchunks++; d.Mode = 2; return d; }
            if (d.S.Empty || d.S.Palette == null) { d.AllTransparent = true; return d; }
            if (d.S.Indices == null) { stats.SubchunkErrors++; d.Mode = 3; return d; }
            int n = d.S.Palette.Length;
            d.Kind = new int[n];
            d.Colour = new uint[n];
            d.Unknown = new string[n];
            d.AllTransparent = true;
            for (int i = 0; i < n; i++)
            {
                bool known;
                d.Kind[i] = MinimapColors.Classify(d.S.Palette[i], out d.Colour[i], out known);
                if (!known) d.Unknown[i] = d.S.Palette[i].FullName;
                if (d.Kind[i] != MinimapColors.KindTransparent) d.AllTransparent = false;
            }
            return d;
        }
    }

    // ------------------------------------------------------------------------------------------------ region tiles
    // One region = 32 x 32 chunks = 512 x 512 blocks. Stored as tiles\<d>\0\<rx>_<rz>.dat ("MSPM", u16 version, deflated:
    // u64 chunkHash[1024], u8 present[128], u32 baseColour[262144], i16 height[262144]) next to the rendered <rx>_<rz>.png.
    sealed class RegionData
    {
        internal const int Size = 512, Chunks = 32, Pixels = Size * Size;
        internal const ushort Version = 1;
        internal static readonly byte[] Magic = { (byte)'M', (byte)'S', (byte)'P', (byte)'M' };

        public int Rx, Rz;
        public readonly ulong[] Hash = new ulong[1024];
        public readonly byte[] Present = new byte[128];
        public uint[] Colour;
        public short[] Height;

        internal bool IsPresent(int ci) { return (Present[ci >> 3] & (1 << (ci & 7))) != 0; }
        internal void SetPresent(int ci, bool on)
        {
            if (on) Present[ci >> 3] |= (byte)(1 << (ci & 7));
            else Present[ci >> 3] &= (byte)~(1 << (ci & 7));
        }
        internal bool Any() { return Present.Any(b => b != 0); }

        internal static RegionData Empty(int rx, int rz)
        {
            var r = new RegionData();
            r.Rx = rx;
            r.Rz = rz;
            r.Colour = new uint[Pixels];
            r.Height = new short[Pixels];
            for (int i = 0; i < Pixels; i++) r.Height[i] = ColumnScanner.NoHeight;
            return r;
        }

        // hashesOnly: inflate only the hash and presence part (cheap; used to decide which chunks changed).
        internal static RegionData Load(string path, int rx, int rz, bool hashesOnly)
        {
            if (!File.Exists(path)) return null;
            try
            {
                using (var f = Bin.OpenShared(path))
                {
                    var head = new byte[6];
                    if (f.Read(head, 0, 6) != 6 || head[0] != Magic[0] || head[1] != Magic[1] || head[2] != Magic[2] || head[3] != Magic[3] || Bin.U16(head, 4) != Version)
                        return null;
                    using (var z = new DeflateStream(f, CompressionMode.Decompress))
                    {
                        var r = new RegionData();
                        r.Rx = rx;
                        r.Rz = rz;
                        var b = ReadExactly(z, 8 * 1024 + 128);
                        for (int i = 0; i < 1024; i++) r.Hash[i] = Bin.U64(b, 8 * i);
                        Buffer.BlockCopy(b, 8 * 1024, r.Present, 0, 128);
                        if (hashesOnly) return r;
                        var c = ReadExactly(z, Pixels * 4);
                        r.Colour = new uint[Pixels];
                        Buffer.BlockCopy(c, 0, r.Colour, 0, c.Length);
                        var h = ReadExactly(z, Pixels * 2);
                        r.Height = new short[Pixels];
                        Buffer.BlockCopy(h, 0, r.Height, 0, h.Length);
                        return r;
                    }
                }
            }
            catch (InvalidDataException) { return null; }
            catch (EndOfStreamException) { return null; }
        }

        static byte[] ReadExactly(Stream s, int n)
        {
            var b = new byte[n];
            int got = 0;
            while (got < n)
            {
                int k = s.Read(b, got, n - got);
                if (k <= 0) throw new EndOfStreamException();
                got += k;
            }
            return b;
        }

        internal void Save(string path)
        {
            var ms = new MemoryStream();
            ms.Write(Magic, 0, 4);
            ms.WriteByte((byte)(Version & 0xFF));
            ms.WriteByte((byte)(Version >> 8));
            using (var z = new DeflateStream(ms, CompressionLevel.Fastest, true))
            {
                var b = new byte[8 * 1024];
                for (int i = 0; i < 1024; i++) for (int k = 0; k < 8; k++) b[8 * i + k] = (byte)(Hash[i] >> (8 * k));
                z.Write(b, 0, b.Length);
                z.Write(Present, 0, 128);
                var c = new byte[Pixels * 4];
                Buffer.BlockCopy(Colour, 0, c, 0, c.Length);
                z.Write(c, 0, c.Length);
                var h = new byte[Pixels * 2];
                Buffer.BlockCopy(Height, 0, h, 0, h.Length);
                z.Write(h, 0, h.Length);
            }
            TileFiles.WriteAtomic(path, ms.ToArray());
        }

        internal void Clear(int ci)
        {
            int lcx = ci & 31, lcz = ci >> 5;
            for (int lz = 0; lz < 16; lz++)
                for (int lx = 0; lx < 16; lx++)
                {
                    int p = (lcz * 16 + lz) * Size + lcx * 16 + lx;
                    Colour[p] = 0;
                    Height[p] = ColumnScanner.NoHeight;
                }
            Hash[ci] = 0;
            SetPresent(ci, false);
        }

        internal void Apply(ChunkResult c)
        {
            int lcx = c.Cx & 31, lcz = c.Cz & 31, ci = lcz * 32 + lcx;
            for (int lz = 0; lz < 16; lz++)
                for (int lx = 0; lx < 16; lx++)
                {
                    int p = (lcz * 16 + lz) * Size + lcx * 16 + lx;
                    Colour[p] = c.Colour[lz * 16 + lx];
                    Height[p] = c.Height[lz * 16 + lx];
                }
            Hash[ci] = c.Hash;
            SetPresent(ci, true);
        }

        internal short[] BottomRow()
        {
            var r = new short[Size];
            Array.Copy(Height, (Size - 1) * Size, r, 0, Size);
            return r;
        }
    }

    static class Shading
    {
        internal const int MinHeight = -64, MaxHeight = 320;   // fixed range: every tile is shaded the same way

        // northRow: heights of the row just north of this region (bottom row of the region above), null if none.
        internal static uint[] Shade(RegionData r, short[] northRow)
        {
            var px = new uint[RegionData.Pixels];
            for (int z = 0; z < RegionData.Size; z++)
                for (int x = 0; x < RegionData.Size; x++)
                {
                    int i = z * RegionData.Size + x;
                    short h = r.Height[i];
                    if (h == ColumnScanner.NoHeight || r.Colour[i] == 0) continue;
                    short hn = z > 0 ? r.Height[i - RegionData.Size] : northRow != null ? northRow[x] : ColumnScanner.NoHeight;
                    px[i] = MinimapColors.Scale(r.Colour[i], Factor(h, hn));
                }
            return px;
        }

        internal static double Factor(int h, int hNorth)
        {
            double f = 1;
            if (hNorth != ColumnScanner.NoHeight) f += Math.Max(-0.25, Math.Min(0.25, (h - hNorth) * 0.08));
            double g = 0.85 + 0.3 * Math.Max(0, Math.Min(1, (h - MinHeight) / (double)(MaxHeight - MinHeight)));
            return f * g;
        }
    }

    static class TileFiles
    {
        // Write next to the target, then replace it: a reader sees the old or the new file, never half of one.
        internal static void WriteAtomic(string path, byte[] data)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            var tmp = path + ".tmp";
            File.WriteAllBytes(tmp, data);
            if (File.Exists(path))
            {
                try { File.Replace(tmp, path, null); return; }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                File.Delete(path);
            }
            File.Move(tmp, path);
        }

        internal static byte[] EncodePng(uint[] argb, int size)
        {
            using (var bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb))
            {
                var data = bmp.LockBits(new Rectangle(0, 0, size, size), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                try
                {
                    var ints = new int[argb.Length];
                    Buffer.BlockCopy(argb, 0, ints, 0, argb.Length * 4);
                    if (data.Stride == size * 4) Marshal.Copy(ints, 0, data.Scan0, ints.Length);
                    else for (int y = 0; y < size; y++) Marshal.Copy(ints, y * size, data.Scan0 + y * data.Stride, size);
                }
                finally { bmp.UnlockBits(data); }
                var ms = new MemoryStream();
                bmp.Save(ms, ImageFormat.Png);
                return ms.ToArray();
            }
        }

        internal static uint[] DecodePng(string path, int size)
        {
            if (!File.Exists(path)) return null;
            byte[] bytes;
            try { bytes = Bin.ReadAllShared(path); }
            catch (IOException) { return null; }
            using (var ms = new MemoryStream(bytes))
            using (var src = new Bitmap(ms))
            {
                if (src.Width != size || src.Height != size) return null;
                using (var bmp = src.Clone(new Rectangle(0, 0, size, size), PixelFormat.Format32bppArgb))
                {
                    var data = bmp.LockBits(new Rectangle(0, 0, size, size), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                    try
                    {
                        var ints = new int[size * size];
                        if (data.Stride == size * 4) Marshal.Copy(data.Scan0, ints, 0, ints.Length);
                        else for (int y = 0; y < size; y++) Marshal.Copy(data.Scan0 + y * data.Stride, ints, y * size, size);
                        var r = new uint[ints.Length];
                        Buffer.BlockCopy(ints, 0, r, 0, ints.Length * 4);
                        return r;
                    }
                    finally { bmp.UnlockBits(data); }
                }
            }
        }

        // 2:1 downscale of one child tile into a quadrant of the parent (average of the non-transparent pixels).
        internal static void DownscaleInto(uint[] child, uint[] parent, int qx, int qz, int size)
        {
            int half = size / 2;
            for (int z = 0; z < half; z++)
                for (int x = 0; x < half; x++)
                {
                    int r = 0, g = 0, b = 0, n = 0;
                    for (int dz = 0; dz < 2; dz++)
                        for (int dx = 0; dx < 2; dx++)
                        {
                            uint c = child[(2 * z + dz) * size + 2 * x + dx];
                            if ((c >> 24) == 0) continue;
                            r += (int)((c >> 16) & 0xFF); g += (int)((c >> 8) & 0xFF); b += (int)(c & 0xFF); n++;
                        }
                    uint o = 0;
                    if (n > 0) o = 0xFF000000u | ((uint)((r + n / 2) / n) << 16) | ((uint)((g + n / 2) / n) << 8) | (uint)((b + n / 2) / n);
                    parent[(qz * half + z) * size + qx * half + x] = o;
                }
        }
    }

    // Per-region chunk results that do not fit in memory: appended to spool\<rx>_<rz>.bin, at most 32 files open at once.
    sealed class Spool : IDisposable
    {
        readonly string dir;
        readonly Dictionary<long, FileStream> open = new Dictionary<long, FileStream>();
        readonly LinkedList<long> lru = new LinkedList<long>();
        internal const int MaxOpen = 32;
        internal const int RecordSize = 4 + 4 + 8 + 256 * 4 + 256 * 2;
        public long Records;
        public readonly HashSet<long> Regions = new HashSet<long>();

        internal Spool(string dir)
        {
            this.dir = dir;
            if (Directory.Exists(dir)) Directory.Delete(dir, true);
        }

        string PathOf(long key) { return Path.Combine(dir, RegionKey.X(key) + "_" + RegionKey.Z(key) + ".bin"); }

        internal void Write(long key, List<ChunkResult> results)
        {
            FileStream f;
            if (!open.TryGetValue(key, out f))
            {
                if (open.Count >= MaxOpen)
                {
                    var oldest = lru.Last.Value;
                    lru.RemoveLast();
                    open[oldest].Dispose();
                    open.Remove(oldest);
                }
                Directory.CreateDirectory(dir);
                f = new FileStream(PathOf(key), FileMode.Append, FileAccess.Write, FileShare.Read);
                open[key] = f;
                lru.AddFirst(key);
            }
            else
            {
                lru.Remove(key);
                lru.AddFirst(key);
            }
            var b = new byte[RecordSize];
            foreach (var c in results)
            {
                PutI32(b, 0, c.Cx); PutI32(b, 4, c.Cz);
                PutI32(b, 8, (int)c.Hash); PutI32(b, 12, (int)(c.Hash >> 32));
                Buffer.BlockCopy(c.Colour, 0, b, 16, 1024);
                Buffer.BlockCopy(c.Height, 0, b, 16 + 1024, 512);
                f.Write(b, 0, b.Length);
                Records++;
            }
            Regions.Add(key);
        }

        static void PutI32(byte[] b, int p, int v) { b[p] = (byte)v; b[p + 1] = (byte)(v >> 8); b[p + 2] = (byte)(v >> 16); b[p + 3] = (byte)(v >> 24); }

        internal IEnumerable<ChunkResult> Read(long key)
        {
            FileStream f;
            if (open.TryGetValue(key, out f)) { f.Dispose(); open.Remove(key); lru.Remove(key); }
            var path = PathOf(key);
            if (!File.Exists(path)) yield break;
            var all = File.ReadAllBytes(path);
            for (int p = 0; p + RecordSize <= all.Length; p += RecordSize)
            {
                var c = new ChunkResult();
                c.Cx = Bin.I32(all, p);
                c.Cz = Bin.I32(all, p + 4);
                c.Hash = Bin.U64(all, p + 8);
                Buffer.BlockCopy(all, p + 16, c.Colour, 0, 1024);
                Buffer.BlockCopy(all, p + 16 + 1024, c.Height, 0, 512);
                yield return c;
            }
        }

        public void Dispose()
        {
            foreach (var f in open.Values) f.Dispose();
            open.Clear();
            try { if (Directory.Exists(dir)) Directory.Delete(dir, true); } catch (IOException) { }
        }
    }

    static class RegionKey
    {
        internal static long Of(int rx, int rz) { return ((long)rx << 32) | (uint)rz; }
        internal static int X(long k) { return (int)(k >> 32); }
        internal static int Z(long k) { return (int)(k & 0xFFFFFFFF); }
        // Compose order: north to south, then west to east (the north neighbour of a region is always done first).
        internal static int CompareRowMajor(long a, long b)
        {
            int c = Z(a).CompareTo(Z(b));
            return c != 0 ? c : X(a).CompareTo(X(b));
        }
    }

    class WorkerOptions
    {
        public string Source;          // world db folder (read only)
        public string Out;             // cache folder: tiles\, state.json, ...
        public long MemoryBudget = 32L * 1024 * 1024;
        public bool Force;             // ignore the unchanged-snapshot fast path
        public bool FullScan;          // read every chunk (no dirty-block filter); tests compare both ways
        public string Mode = "directory";   // how the source was made (hold, stopped, locked-fallback; directory = manual); kept in state.json
        public TextWriter Log;
        public MapPalette Palette;     // colours from the 3D view's atlas; null = the built-in table
        public int RecolourRegions = 16;   // after a colour change: existing regions redrawn per run (the others in later runs)
        public bool Java;              // Source is a folder of Java region files (r.<x>.<z>.mca; JavaMap.cs JavaRender)
    }

    class WorkerResult
    {
        public bool Unchanged, FullRebuild, Filtered;
        public long DirtyChunks, NewTables, GoneTables, ChunksChecked, BlocksRead, BlocksSkipped;
        public long Chunks, ChunksDecoded, ChunksDeleted, RegionsWritten, RegionsDeleted, RegionsReshaded, OverviewsWritten, OverviewsDeleted, SpooledChunks;
        public long Recoloured, RecolourPending;   // regions redrawn for new map colours in this run / still to do
        public string Colours;                    // key of the map colours (MapPalette.Key)
        public long Milliseconds;
        public int Generation;
        public string Mode;
        public readonly List<string> Written = new List<string>();
        public readonly List<string> Deleted = new List<string>();
        public DbStats Db;
        public RenderStats Render;
    }

    // Renders a world database into region tiles + overview levels, for each dimension (0 overworld, 1 Nether, 2 End) in the same
    // run: tiles\<d>\<level>\. Incremental: a chunk is decoded only if the hash of its subchunk records changed since the last run;
    // nothing is parsed at all when the database files are unchanged. Each dimension has its own chunk index and recolour list
    // (DimensionFile: the overworld keeps the names it had before the other dimensions were drawn, so an older cache stays usable).
    static class MinimapWorker
    {
        internal const int Levels = 4;            // overview levels 1..4 (2^l regions per side in one 512 px tile)
        internal const int CacheFormat = 2;      // 2: chunks.bin + table list (dirty-block filter)
        internal const int Dimensions = 3;        // 0 overworld, 1 Nether, 2 End
        // cache.txt "dimensions": how many dimensions the cache draws. A cache without it (only the overworld) skips the
        // unchanged-world fast path once, so that the other dimensions are drawn; its overworld tiles are kept.
        internal const string DimensionsDrawn = "3";

        internal static string TileDir(string outDir, int level) { return TileDir(outDir, 0, level); }
        internal static string TileDir(string outDir, int dimension, int level)
        {
            return Path.Combine(outDir, "tiles", dimension.ToString(CultureInfo.InvariantCulture), level.ToString(CultureInfo.InvariantCulture));
        }
        internal static string TilePath(string outDir, int level, int x, int z, string ext) { return TilePath(outDir, 0, level, x, z, ext); }
        internal static string TilePath(string outDir, int dimension, int level, int x, int z, string ext)
        {
            return Path.Combine(TileDir(outDir, dimension, level), x.ToString(CultureInfo.InvariantCulture) + "_" + z.ToString(CultureInfo.InvariantCulture) + ext);
        }

        // A per-dimension cache file: <name><ext> for the overworld, <name>.<d><ext> for the others (chunks.1.bin, recolour.2.txt).
        internal static string DimensionFile(string outDir, string name, string ext, int dimension)
        {
            return Path.Combine(outDir, dimension == 0 ? name + ext : name + "." + dimension.ToString(CultureInfo.InvariantCulture) + ext);
        }

        // Is a recolour list left for any dimension?
        internal static bool RecolourPending(string outDir)
        {
            for (int d = 0; d < Dimensions; d++) if (File.Exists(DimensionFile(outDir, "recolour", ".txt", d))) return true;
            return false;
        }

        // Name + length of every database file: equal to the last run -> nothing to do.
        internal static string Signature(string db)
        {
            var parts = new List<string>();
            foreach (var f in new DirectoryInfo(db).GetFiles())
            {
                var n = f.Name;
                if (n == "CURRENT" || n.StartsWith("MANIFEST-", StringComparison.Ordinal) || Regex.IsMatch(n, @"^[0-9]+\.(ldb|sst|log)$", RegexOptions.IgnoreCase))
                    parts.Add(n + ":" + f.Length.ToString(CultureInfo.InvariantCulture));
            }
            parts.Sort(StringComparer.Ordinal);
            return string.Join("|", parts);
        }

        static ulong MaxFileNumber(string db)
        {
            ulong max = 0;
            foreach (var f in Directory.GetFiles(db))
            {
                var m = Regex.Match(Path.GetFileName(f), @"^(?:MANIFEST-)?([0-9]{1,19})(?:\.(?:ldb|sst|log))?$", RegexOptions.IgnoreCase);
                ulong n;
                if (m.Success && ulong.TryParse(m.Groups[1].Value, NumberStyles.None, CultureInfo.InvariantCulture, out n) && n > max) max = n;
            }
            return max;
        }

        internal static Dictionary<string, string> ReadKeyValues(string path)
        {
            var d = new Dictionary<string, string>(StringComparer.Ordinal);
            if (!File.Exists(path)) return d;
            foreach (var line in File.ReadAllLines(path, Encoding.UTF8))
            {
                int i = line.IndexOf('=');
                if (i > 0) d[line.Substring(0, i)] = line.Substring(i + 1);
            }
            return d;
        }

        internal static void WriteKeyValues(string path, Dictionary<string, string> d)
        {
            var sb = new StringBuilder();
            foreach (var kv in d.OrderBy(k => k.Key, StringComparer.Ordinal)) sb.Append(kv.Key).Append('=').Append(kv.Value).Append("\r\n");
            TileFiles.WriteAtomic(path, new UTF8Encoding(false).GetBytes(sb.ToString()));
        }

        static ulong Fnv(ulong h, byte[] b)
        {
            foreach (var x in b) { h ^= x; h = unchecked(h * 1099511628211ul); }
            return h;
        }

        // Tables of a run as kept in cache.txt: "number:size:lowPrefix:highPrefix" (prefixes of the smallest / largest user key, hex).
        static string TableList(DbReader db)
        {
            var parts = new List<string>();
            foreach (var f in db.Tables.OrderBy(x => x.Number))
                parts.Add(f.Number.ToString(CultureInfo.InvariantCulture) + ":" + f.Size.ToString(CultureInfo.InvariantCulture) + ":"
                    + KeyFilter.Prefix(InternalKey.UserKey(f.Smallest), 0).ToString("x16") + ":" + KeyFilter.Prefix(InternalKey.UserKey(f.Largest), 0xFF).ToString("x16"));
            return string.Join(",", parts);
        }

        sealed class CachedTable { public ulong Size, Low, High; }

        static Dictionary<ulong, CachedTable> ParseTableList(string s)
        {
            var d = new Dictionary<ulong, CachedTable>();
            if (string.IsNullOrEmpty(s)) return d;
            foreach (var part in s.Split(','))
            {
                var p = part.Split(':');
                ulong n, size, lo, hi;
                if (p.Length != 4 || !ulong.TryParse(p[0], NumberStyles.None, CultureInfo.InvariantCulture, out n) || !ulong.TryParse(p[1], NumberStyles.None, CultureInfo.InvariantCulture, out size)
                    || !ulong.TryParse(p[2], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out lo) || !ulong.TryParse(p[3], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out hi))
                    return null;
                d[n] = new CachedTable { Size = size, Low = lo, High = hi };
            }
            return d;
        }

        // chunks.bin (chunks.<d>.bin): the chunks of one dimension the cache holds (key prefixes, sorted, u64 little-endian each). Null if missing or damaged.
        static ulong[] ReadChunkIndex(string path)
        {
            if (!File.Exists(path)) return null;
            var b = File.ReadAllBytes(path);
            if (b.Length % 8 != 0) return null;
            var a = new ulong[b.Length / 8];
            for (int i = 0; i < a.Length; i++) a[i] = Bin.U64(b, 8 * i);
            for (int i = 1; i < a.Length; i++) if (a[i] <= a[i - 1]) return null;
            return a;
        }

        static void WriteChunkIndex(string path, IEnumerable<ulong> chunks)
        {
            var a = chunks.ToArray();
            Array.Sort(a);
            var b = new byte[a.Length * 8];
            for (int i = 0; i < a.Length; i++) for (int j = 0; j < 8; j++) b[8 * i + j] = (byte)(a[i] >> (8 * j));
            TileFiles.WriteAtomic(path, b);
        }

        static bool IsSubchunk(byte[] key)
        {
            ChunkKey c;
            return ChunkKey.TryParse(key, out c) && c.Tag == ChunkKey.TagSubChunkPrefix;
        }

        // recolour.txt (recolour.<d>.txt): regions ("x z" per line) still drawn with the previous map colours.
        internal static List<long> ReadRegionList(string path)
        {
            var l = new List<long>();
            if (!File.Exists(path)) return l;
            foreach (var line in File.ReadAllLines(path))
            {
                var p = line.Split(' ');
                int x, z;
                if (p.Length == 2 && int.TryParse(p[0], NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out x)
                    && int.TryParse(p[1], NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out z)) l.Add(RegionKey.Of(x, z));
            }
            return l;
        }

        internal static void WriteRegionList(string path, IEnumerable<long> regions)
        {
            var sb = new StringBuilder();
            foreach (var k in regions) sb.Append(RegionKey.X(k).ToString(CultureInfo.InvariantCulture)).Append(' ').Append(RegionKey.Z(k).ToString(CultureInfo.InvariantCulture)).Append("\r\n");
            if (sb.Length == 0) { if (File.Exists(path)) File.Delete(path); }
            else TileFiles.WriteAtomic(path, Encoding.ASCII.GetBytes(sb.ToString()));
        }

        internal static WorkerResult Render(WorkerOptions o)
        {
            var previous = MinimapColors.Palette;
            MinimapColors.Palette = o.Palette;
            try { return o.Java ? JavaRender.Render(o) : RenderWithPalette(o); }
            finally { MinimapColors.Palette = previous; }
        }

        // The region compose step shared by both world formats (this file's database renderer and JavaMap.cs JavaRender): regions are
        // taken from Dirty north to south (their north neighbour's bottom row shades their top row), then the overview levels.
        internal sealed class Compose
        {
            public string OutDir;
            public int Dimension;
            public HashSet<long> Existing;                 // regions that have tiles (level 0 .dat)
            public SortedSet<long> Dirty;                  // regions still to draw (row-major order)
            public readonly Dictionary<long, short[]> BottomRows = new Dictionary<long, short[]>();
            public readonly HashSet<long> ChangedTiles = new HashSet<long>();
            public Dictionary<string, int> Versions;
            public int Generation;
            public WorkerResult Result;

            internal static SortedSet<long> NewDirty() { return new SortedSet<long>(Comparer<long>.Create(RegionKey.CompareRowMajor)); }
        }

        // The last step of one region: its tiles are deleted when no chunk is left; else it is saved (if modified), shaded and
        // written as a PNG. A south neighbour with tiles is drawn again when this region's bottom row changed.
        internal static void FinishRegion(Compose c, RegionData r, short[] oldBottom, bool modified)
        {
            var result = c.Result;
            int rx = r.Rx, rz = r.Rz;
            long key = RegionKey.Of(rx, rz);
            var datPath = TilePath(c.OutDir, c.Dimension, 0, rx, rz, ".dat");
            var pngPath = TilePath(c.OutDir, c.Dimension, 0, rx, rz, ".png");
            if (!r.Any())
            {
                DeleteFile(datPath, result);
                DeleteFile(pngPath, result);
                c.Versions.Remove(VersionKey(c.Dimension, 0, rx, rz));
                c.Existing.Remove(key);
                result.RegionsDeleted++;
                c.ChangedTiles.Add(key);
                c.BottomRows[key] = null;
                if (oldBottom != null) MarkSouth(rx, rz, c.Existing, c.Dirty, result);
                return;
            }
            if (modified) r.Save(datPath); else result.RegionsReshaded++;
            c.Existing.Add(key);
            short[] north;
            long northKey = RegionKey.Of(rx, rz - 1);
            if (!c.BottomRows.TryGetValue(northKey, out north))
            {
                var nr = c.Existing.Contains(northKey) ? RegionData.Load(TilePath(c.OutDir, c.Dimension, 0, rx, rz - 1, ".dat"), rx, rz - 1, false) : null;
                north = nr != null ? nr.BottomRow() : null;
            }
            var png = TileFiles.EncodePng(Shading.Shade(r, north), RegionData.Size);
            TileFiles.WriteAtomic(pngPath, png);
            result.Written.Add(pngPath);
            c.Versions[VersionKey(c.Dimension, 0, rx, rz)] = c.Generation;
            if (modified) result.RegionsWritten++;
            c.ChangedTiles.Add(key);
            var bottom = r.BottomRow();
            c.BottomRows[key] = bottom;
            if (oldBottom == null || !oldBottom.SequenceEqual(bottom)) MarkSouth(rx, rz, c.Existing, c.Dirty, result);
        }

        // Overview levels: each parent tile = its four children, each scaled down 2:1.
        internal static void WriteOverviews(Compose c)
        {
            var result = c.Result;
            var changedTiles = c.ChangedTiles;
            for (int level = 1; level <= Levels && changedTiles.Count > 0; level++)
            {
                var parents = new HashSet<long>();
                foreach (var k in changedTiles) parents.Add(RegionKey.Of(RegionKey.X(k) >> 1, RegionKey.Z(k) >> 1));
                foreach (var p in parents)
                {
                    Throttle.Tick();
                    int px = RegionKey.X(p), pz = RegionKey.Z(p);
                    var pixels = new uint[RegionData.Pixels];
                    int children = 0;
                    for (int q = 0; q < 4; q++)
                    {
                        var child = TileFiles.DecodePng(TilePath(c.OutDir, c.Dimension, level - 1, 2 * px + (q & 1), 2 * pz + (q >> 1), ".png"), RegionData.Size);
                        if (child == null) continue;
                        children++;
                        TileFiles.DownscaleInto(child, pixels, q & 1, q >> 1, RegionData.Size);
                    }
                    var path = TilePath(c.OutDir, c.Dimension, level, px, pz, ".png");
                    if (children == 0)
                    {
                        if (DeleteFile(path, result)) result.OverviewsDeleted++;
                        c.Versions.Remove(VersionKey(c.Dimension, level, px, pz));
                        continue;
                    }
                    TileFiles.WriteAtomic(path, TileFiles.EncodePng(pixels, RegionData.Size));
                    result.Written.Add(path);
                    result.OverviewsWritten++;
                    c.Versions[VersionKey(c.Dimension, level, px, pz)] = c.Generation;
                }
                changedTiles = parents;
            }
        }

        // Map colours (o.Palette): their key is kept in cache.txt ("colours"; none = built in). When it differs from the last run, every
        // existing region is put on recolour.txt; each run then decodes all chunks of the first RecolourRegions regions of that list
        // again (row by row) and redraws them, until the list is empty. The old tiles stay visible until they are replaced; nothing is
        // drawn at once and the duty cycle (Throttle) applies as usual. The panel keeps starting runs while the list is not empty.
        static WorkerResult RenderWithPalette(WorkerOptions o)
        {
            var sw = System.Diagnostics.Stopwatch.StartNew();
            var result = new WorkerResult();
            result.Mode = o.Mode;
            var log = o.Log ?? TextWriter.Null;
            var source = Path.GetFullPath(o.Source);
            var outDir = Path.GetFullPath(o.Out);
            Directory.CreateDirectory(outDir);
            var cachePath = Path.Combine(outDir, "cache.txt");
            var cache = ReadKeyValues(cachePath);
            var signature = Signature(source);
            ulong maxFile = MaxFileNumber(source);
            string s;
            int generation = cache.TryGetValue("generation", out s) ? int.Parse(s, CultureInfo.InvariantCulture) : 0;
            bool formatOk = cache.TryGetValue("format", out s) && s == CacheFormat.ToString(CultureInfo.InvariantCulture);
            ulong lastMax = cache.TryGetValue("maxFile", out s) ? ulong.Parse(s, CultureInfo.InvariantCulture) : 0;
            var colours = o.Palette != null && !string.IsNullOrEmpty(o.Palette.Key) ? o.Palette.Key : MapPalette.BuiltinKey;
            var oldColours = cache.TryGetValue("colours", out s) ? s : MapPalette.BuiltinKey;
            bool recolour = colours != oldColours || RecolourPending(outDir);
            bool dimensionsOk = cache.TryGetValue("dimensions", out s) && s == DimensionsDrawn;
            result.Colours = colours;
            if (!o.Force && !recolour && formatOk && dimensionsOk && cache.TryGetValue("signature", out s) && s == signature && Directory.Exists(TileDir(outDir, 0)))
            {
                result.Unchanged = true;
                result.Generation = generation;
                result.Milliseconds = sw.ElapsedMilliseconds;
                return result;
            }

            var stats = new RenderStats();
            result.Render = stats;
            var dims = new DimensionRun[Dimensions];
            try
            {
                using (var db = new DbReader(source))
                {
                    result.Db = db.Stats;
                    // Start from scratch when the cache format changed or the database went back in time (restore, import, a world
                    // replaced): file numbers or the MANIFEST number went backwards, or a known table number came back with another size.
                    var oldTables = formatOk && cache.TryGetValue("tables", out s) ? ParseTableList(s) : null;
                    ulong manifestNumber = 0, lastManifest = 0;
                    if (db.Manifest.Name != null) ulong.TryParse(Regex.Match(db.Manifest.Name, "[0-9]+").Value, NumberStyles.None, CultureInfo.InvariantCulture, out manifestNumber);
                    if (cache.TryGetValue("manifest", out s)) ulong.TryParse(s, NumberStyles.None, CultureInfo.InvariantCulture, out lastManifest);
                    bool reused = oldTables != null && db.Tables.Any(f => { CachedTable c; return oldTables.TryGetValue(f.Number, out c) && c.Size != f.Size; });
                    result.FullRebuild = !formatOk || maxFile < lastMax || manifestNumber < lastManifest || reused;
                    if (result.FullRebuild && Directory.Exists(Path.Combine(outDir, "tiles"))) Directory.Delete(Path.Combine(outDir, "tiles"), true);
                    generation++;
                    result.Generation = generation;
                    var versions = result.FullRebuild ? new Dictionary<string, int>(StringComparer.Ordinal) : ReadVersions(Path.Combine(outDir, "tiles.txt"));
                    for (int d = 0; d < Dimensions; d++)
                    {
                        var dr = new DimensionRun();
                        dims[d] = dr;
                        dr.D = d;
                        dr.Existing = ExistingRegions(outDir, d);
                        dr.IndexPath = DimensionFile(outDir, "chunks", ".bin", d);
                        dr.RecolourPath = DimensionFile(outDir, "recolour", ".txt", d);
                        // A dimension without an index (a cache from before the Nether and the End were drawn): every chunk is read once.
                        dr.OldIndex = result.FullRebuild ? null : ReadChunkIndex(dr.IndexPath);
                        // New map colours: the regions still drawn with the old ones, and those redrawn in this run (forced: every chunk decoded).
                        dr.Stale = Compose.NewDirty();
                        if (!result.FullRebuild)
                        {
                            if (colours != oldColours) dr.Stale.UnionWith(dr.Existing);
                            else foreach (var k in ReadRegionList(dr.RecolourPath)) if (dr.Existing.Contains(k)) dr.Stale.Add(k);
                        }
                        dr.Forced = new HashSet<long>(dr.Stale.Take(Math.Max(1, o.RecolourRegions)));
                        dr.Spool = new Spool(Path.Combine(outDir, d == 0 ? "spool" : "spool." + d.ToString(CultureInfo.InvariantCulture)));
                    }

                    // Dirty-block filter: only chunks written since the last run are read. They are the keys of the logs, the keys of the
                    // tables that are new since then, and the cached chunks inside the key range of tables that are gone (a compaction may
                    // have dropped a deleted chunk completely). Without a usable chunk index (of every dimension) or table list every chunk
                    // is read. The filter holds chunk positions (x, z), so a dirty position is read in every dimension.
                    KeyFilter filter = null;
                    if (!result.FullRebuild && !o.FullScan && oldTables != null && dims.All(x => x.OldIndex != null) && !db.FallbackAllFiles)
                    {
                        var dirtySet = new HashSet<ulong>();
                        foreach (var k in db.LogKeys()) if (IsSubchunk(k)) dirtySet.Add(KeyFilter.Prefix(k, 0));
                        var live = new HashSet<ulong>();
                        foreach (var f in db.Tables)
                        {
                            live.Add(f.Number);
                            if (oldTables.ContainsKey(f.Number)) continue;
                            Throttle.Tick();
                            foreach (var e in db.TableEntries(f)) if (IsSubchunk(e.Key)) dirtySet.Add(KeyFilter.Prefix(e.Key, 0));
                            result.NewTables++;
                        }
                        foreach (var kv in oldTables)
                        {
                            if (live.Contains(kv.Key)) continue;
                            result.GoneTables++;
                            foreach (var dr in dims)
                                for (int i = KeyFilter.LowerBound(dr.OldIndex, kv.Value.Low); i < dr.OldIndex.Length && dr.OldIndex[i] <= kv.Value.High; i++) dirtySet.Add(dr.OldIndex[i]);
                        }
                        foreach (var dr in dims)
                            if (dr.Forced.Count > 0)
                                foreach (var p in dr.OldIndex)
                                {
                                    int x, z;
                                    KeyFilter.Chunk(p, out x, out z);
                                    if (dr.Forced.Contains(RegionKey.Of(x >> 5, z >> 5))) dirtySet.Add(p);
                                }
                        filter = new KeyFilter(dirtySet);
                        result.Filtered = true;
                        result.DirtyChunks = filter.Count;
                    }

                    long pendingBytes = 0;
                    int gx = 0, gz = 0, gd = 0;
                    bool inGroup = false;
                    ulong hash = 0;
                    var group = new List<KeyValuePair<int, byte[]>>();
                    Action flush = () =>
                    {
                        if (!inGroup || group.Count == 0) return;
                        var dr = dims[gd];
                        int rx = gx >> 5, rz = gz >> 5, ci = (gz & 31) * 32 + (gx & 31);
                        long key = RegionKey.Of(rx, rz);
                        bool[] sn;
                        if (!dr.Seen.TryGetValue(key, out sn)) dr.Seen[key] = sn = new bool[1024];
                        sn[ci] = true;
                        dr.SeenChunks.Add(KeyFilter.ChunkPrefix(gx, gz));
                        stats.Chunks++;
                        RegionData hr;
                        if (!dr.Hashes.TryGetValue(key, out hr))
                        {
                            hr = dr.Existing.Contains(key) ? RegionData.Load(TilePath(outDir, gd, 0, rx, rz, ".dat"), rx, rz, true) : null;
                            if (hr == null) hr = new RegionData();
                            dr.Hashes[key] = hr;
                        }
                        if (hr.IsPresent(ci) && hr.Hash[ci] == hash && !dr.Forced.Contains(key)) return;
                        Throttle.Tick();
                        var cr = ColumnScanner.Scan(gx, gz, gd, group, stats);
                        cr.Hash = hash;
                        stats.ChunksDecoded++;
                        List<ChunkResult> l;
                        if (!dr.Pending.TryGetValue(key, out l)) dr.Pending[key] = l = new List<ChunkResult>();
                        l.Add(cr);
                        pendingBytes += ChunkResult.ApproxBytes;
                        if (pendingBytes > o.MemoryBudget)
                        {
                            foreach (var x in dims)
                            {
                                foreach (var kv in x.Pending) { x.Spool.Write(kv.Key, kv.Value); result.SpooledChunks += kv.Value.Count; }
                                x.Pending.Clear();
                            }
                            pendingBytes = 0;
                        }
                    };
                    // The keys of one chunk of one dimension are next to each other (x, z, [dimension], tag, index).
                    foreach (var e in db.Entries(filter))
                    {
                        Throttle.Tick();
                        ChunkKey c;
                        if (!ChunkKey.TryParse(e.Key, out c) || c.Tag != ChunkKey.TagSubChunkPrefix) continue;
                        if (!inGroup || c.X != gx || c.Z != gz || c.Dimension != gd)
                        {
                            flush();
                            group = new List<KeyValuePair<int, byte[]>>();
                            gx = c.X;
                            gz = c.Z;
                            gd = c.Dimension;
                            inGroup = true;
                            hash = 14695981039346656037ul;
                        }
                        hash = Fnv(Fnv(hash, e.Key), e.Value);
                        group.Add(new KeyValuePair<int, byte[]>(c.SubIndex, e.Value));
                    }
                    flush();
                    result.ChunksChecked = stats.Chunks;
                    result.ChunksDecoded = stats.ChunksDecoded;

                    foreach (var dr in dims)
                    {
                        // Chunks to clear. Whole scan: every cached chunk not seen. Filtered: the dirty chunks of the index not seen.
                        var gone = new Dictionary<long, bool[]>();
                        dr.Index = new HashSet<ulong>(dr.SeenChunks);
                        if (filter != null)
                        {
                            foreach (var p in dr.OldIndex)
                            {
                                if (dr.SeenChunks.Contains(p)) continue;
                                int x, z;
                                KeyFilter.Chunk(p, out x, out z);
                                if (!filter.Contains(p)) { dr.Index.Add(p); continue; }
                                long key = RegionKey.Of(x >> 5, z >> 5);
                                bool[] g;
                                if (!gone.TryGetValue(key, out g)) gone[key] = g = new bool[1024];
                                g[(z & 31) * 32 + (x & 31)] = true;
                            }
                        }
                        result.Chunks += dr.Index.Count;

                        // Regions to compose: new results, deleted chunks, whole regions gone.
                        var dirty = Compose.NewDirty();
                        foreach (var k in dr.Pending.Keys) dirty.Add(k);
                        foreach (var k in dr.Spool.Regions) dirty.Add(k);
                        if (filter != null)
                            foreach (var k in gone.Keys) { if (dr.Existing.Contains(k)) dirty.Add(k); }
                        else
                        {
                            foreach (var kv in dr.Hashes)
                            {
                                bool[] sn = dr.Seen[kv.Key];
                                for (int ci = 0; ci < 1024; ci++)
                                    if (kv.Value.IsPresent(ci) && !sn[ci]) { dirty.Add(kv.Key); break; }
                            }
                            foreach (var k in dr.Existing) if (!dr.Seen.ContainsKey(k)) dirty.Add(k);
                        }

                        var compose = new Compose { OutDir = outDir, Dimension = dr.D, Existing = dr.Existing, Dirty = dirty, Versions = versions, Generation = generation, Result = result };
                        while (dirty.Count > 0)
                        {
                            long key = dirty.Min;
                            dirty.Remove(key);
                            Throttle.Tick();
                            int rx = RegionKey.X(key), rz = RegionKey.Z(key);
                            var r = dr.Existing.Contains(key) ? RegionData.Load(TilePath(outDir, dr.D, 0, rx, rz, ".dat"), rx, rz, false) : null;
                            var oldBottom = r != null ? r.BottomRow() : null;
                            if (r == null) r = RegionData.Empty(rx, rz);
                            bool modified = false;
                            bool[] sn, g;
                            dr.Seen.TryGetValue(key, out sn);
                            gone.TryGetValue(key, out g);
                            for (int ci = 0; ci < 1024; ci++)
                            {
                                bool clear = filter != null ? g != null && g[ci] : sn == null || !sn[ci];
                                if (clear && r.IsPresent(ci)) { r.Clear(ci); result.ChunksDeleted++; modified = true; }
                            }
                            foreach (var c in dr.Spool.Read(key)) { r.Apply(c); modified = true; }
                            List<ChunkResult> l;
                            if (dr.Pending.TryGetValue(key, out l)) { foreach (var c in l) r.Apply(c); modified = true; dr.Pending.Remove(key); }
                            FinishRegion(compose, r, oldBottom, modified);
                        }
                        WriteOverviews(compose);

                        result.Recoloured += dr.Forced.Count;
                        dr.Stale.ExceptWith(dr.Forced);
                        dr.Stale.RemoveWhere(k => !dr.Existing.Contains(k));
                        result.RecolourPending += dr.Stale.Count;
                    }
                    foreach (var dr in dims) WriteRegionList(dr.RecolourPath, dr.Stale);
                    WriteVersions(Path.Combine(outDir, "tiles.txt"), versions);
                    foreach (var dr in dims) WriteChunkIndex(dr.IndexPath, dr.Index);
                    cache["tables"] = TableList(db);
                    cache["manifest"] = manifestNumber.ToString(CultureInfo.InvariantCulture);
                    result.BlocksRead = db.Stats.BlocksRead;
                    result.BlocksSkipped = db.Stats.BlocksSkipped;
                    result.Milliseconds = sw.ElapsedMilliseconds;
                    WriteState(Path.Combine(outDir, "state.json"), result, versions);
                }
            }
            finally
            {
                foreach (var dr in dims) if (dr != null && dr.Spool != null) dr.Spool.Dispose();
            }
            cache["format"] = CacheFormat.ToString(CultureInfo.InvariantCulture);
            cache["colours"] = colours;
            cache["generation"] = generation.ToString(CultureInfo.InvariantCulture);
            cache["maxFile"] = maxFile.ToString(CultureInfo.InvariantCulture);
            cache["signature"] = signature;
            cache["dimensions"] = DimensionsDrawn;
            WriteKeyValues(cachePath, cache);
            return result;
        }

        // The state of one dimension during a database run.
        sealed class DimensionRun
        {
            public int D;
            public HashSet<long> Existing;                 // regions with tiles (level 0 .dat)
            public string IndexPath, RecolourPath;
            public ulong[] OldIndex;                       // chunks.bin of the last run; null: none (or a full rebuild)
            public SortedSet<long> Stale;                  // regions still drawn with older map colours
            public HashSet<long> Forced;                   // regions redrawn for new colours in this run
            public Spool Spool;
            public HashSet<ulong> Index;                   // the chunks the cache holds after this run
            public readonly Dictionary<long, RegionData> Hashes = new Dictionary<long, RegionData>();
            public readonly Dictionary<long, bool[]> Seen = new Dictionary<long, bool[]>();
            public readonly HashSet<ulong> SeenChunks = new HashSet<ulong>();
            public readonly Dictionary<long, List<ChunkResult>> Pending = new Dictionary<long, List<ChunkResult>>();
        }

        // Regions of a dimension that have tiles (level 0 .dat).
        internal static HashSet<long> ExistingRegions(string outDir, int dimension)
        {
            var existing = new HashSet<long>();
            var tile0 = TileDir(outDir, dimension, 0);
            if (Directory.Exists(tile0))
                foreach (var f in Directory.GetFiles(tile0, "*.dat"))
                {
                    int rx, rz;
                    if (ParseTileName(Path.GetFileNameWithoutExtension(f), out rx, out rz)) existing.Add(RegionKey.Of(rx, rz));
                }
            return existing;
        }

        static void MarkSouth(int rx, int rz, HashSet<long> existing, SortedSet<long> dirty, WorkerResult result)
        {
            long south = RegionKey.Of(rx, rz + 1);
            if (existing.Contains(south) && dirty.Add(south)) { }
        }

        internal static bool DeleteFile(string path, WorkerResult result)
        {
            if (!File.Exists(path)) return false;
            File.Delete(path);
            result.Deleted.Add(path);
            return true;
        }

        internal static bool ParseTileName(string name, out int x, out int z)
        {
            x = z = 0;
            var m = Regex.Match(name, @"^(-?[0-9]{1,7})_(-?[0-9]{1,7})$");
            return m.Success && int.TryParse(m.Groups[1].Value, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out x)
                && int.TryParse(m.Groups[2].Value, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out z);
        }

        internal static string VersionKey(int dimension, int level, int x, int z)
        {
            return dimension.ToString(CultureInfo.InvariantCulture) + " " + level.ToString(CultureInfo.InvariantCulture) + " " + x.ToString(CultureInfo.InvariantCulture) + " " + z.ToString(CultureInfo.InvariantCulture);
        }

        internal static Dictionary<string, int> ReadVersions(string path)
        {
            var d = new Dictionary<string, int>(StringComparer.Ordinal);
            if (!File.Exists(path)) return d;
            foreach (var line in File.ReadAllLines(path))
            {
                int i = line.LastIndexOf(' ');
                int v;
                if (i > 0 && int.TryParse(line.Substring(i + 1), NumberStyles.None, CultureInfo.InvariantCulture, out v)) d[line.Substring(0, i)] = v;
            }
            return d;
        }

        // tiles.txt: "<d> <level> <x> <z> <version>" per tile (the version is the generation that last wrote it).
        internal static void WriteVersions(string path, Dictionary<string, int> d)
        {
            var sb = new StringBuilder();
            foreach (var kv in d.OrderBy(k => k.Key, StringComparer.Ordinal))
                sb.Append(kv.Key).Append(' ').Append(kv.Value.ToString(CultureInfo.InvariantCulture)).Append("\r\n");
            TileFiles.WriteAtomic(path, Encoding.ASCII.GetBytes(sb.ToString()));
        }

        internal static string Json(string s)
        {
            var sb = new StringBuilder("\"");
            foreach (var ch in s)
            {
                if (ch == '"' || ch == '\\') sb.Append('\\').Append(ch);
                else if (ch < 32 || ch > 126) sb.Append("\\u").Append(((int)ch).ToString("x4"));
                else sb.Append(ch);
            }
            return sb.Append('"').ToString();
        }

        // state.json. "bounds": the region tiles (level 0) of the overworld, { minRx, maxRx, minRz, maxRz } or null (as before the
        // other dimensions were drawn); "dimensions": { "0": { "bounds": ..., "tiles": n }, "1": ..., "2": ... }, the same for every
        // dimension (tiles: its tiles of all levels; a dimension without chunks has "bounds": null, "tiles": 0); "tiles": all tiles.
        internal static void WriteState(string path, WorkerResult r, Dictionary<string, int> versions)
        {
            var minX = new int[Dimensions];
            var maxX = new int[Dimensions];
            var minZ = new int[Dimensions];
            var maxZ = new int[Dimensions];
            var any = new bool[Dimensions];
            var count = new int[Dimensions];
            foreach (var k in versions.Keys)
            {
                var p = k.Split(' ');
                int d;
                if (p.Length != 4 || !int.TryParse(p[0], NumberStyles.None, CultureInfo.InvariantCulture, out d) || d >= Dimensions) continue;
                count[d]++;
                if (p[1] != "0") continue;
                int x = int.Parse(p[2], CultureInfo.InvariantCulture), z = int.Parse(p[3], CultureInfo.InvariantCulture);
                if (!any[d]) { minX[d] = maxX[d] = x; minZ[d] = maxZ[d] = z; any[d] = true; }
                minX[d] = Math.Min(minX[d], x); maxX[d] = Math.Max(maxX[d], x); minZ[d] = Math.Min(minZ[d], z); maxZ[d] = Math.Max(maxZ[d], z);
            }
            Func<int, string> bounds = i => any[i] ? "{ \"minRx\": " + minX[i] + ", \"maxRx\": " + maxX[i] + ", \"minRz\": " + minZ[i] + ", \"maxRz\": " + maxZ[i] + " }" : "null";
            var st = r.Render;
            var db = r.Db;
            var sb = new StringBuilder();
            sb.Append("{\r\n");
            sb.Append("  \"format\": ").Append(CacheFormat).Append(",\r\n");
            sb.Append("  \"generation\": ").Append(r.Generation).Append(",\r\n");
            sb.Append("  \"time\": ").Append(Json(DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture))).Append(",\r\n");
            sb.Append("  \"mode\": ").Append(Json(r.Mode ?? "directory")).Append(",\r\n");
            sb.Append("  \"colours\": ").Append(Json(r.Colours ?? MapPalette.BuiltinKey)).Append(", \"recolourPending\": ").Append(r.RecolourPending).Append(",\r\n");
            sb.Append("  \"bounds\": ").Append(bounds(0)).Append(",\r\n");
            sb.Append("  \"dimensions\": {");
            for (int d = 0; d < Dimensions; d++)
                sb.Append(d == 0 ? " " : ", ").Append(Json(d.ToString(CultureInfo.InvariantCulture))).Append(": { \"bounds\": ").Append(bounds(d)).Append(", \"tiles\": ").Append(count[d]).Append(" }");
            sb.Append(" },\r\n");
            sb.Append("  \"tiles\": ").Append(versions.Count).Append(",\r\n");
            sb.Append("  \"lastRun\": { \"ms\": ").Append(r.Milliseconds).Append(", \"fullRebuild\": ").Append(r.FullRebuild ? "true" : "false")
                .Append(", \"chunks\": ").Append(r.Chunks).Append(", \"decoded\": ").Append(r.ChunksDecoded).Append(", \"deleted\": ").Append(r.ChunksDeleted)
                .Append(", \"regionsWritten\": ").Append(r.RegionsWritten).Append(", \"regionsReshaded\": ").Append(r.RegionsReshaded)
                .Append(", \"regionsDeleted\": ").Append(r.RegionsDeleted).Append(", \"overviewsWritten\": ").Append(r.OverviewsWritten)
                .Append(", \"spooled\": ").Append(r.SpooledChunks).Append(", \"filtered\": ").Append(r.Filtered ? "true" : "false").Append(", \"dirtyChunks\": ").Append(r.DirtyChunks)
                .Append(", \"chunksChecked\": ").Append(r.ChunksChecked).Append(", \"blocksRead\": ").Append(r.BlocksRead).Append(", \"blocksSkipped\": ").Append(r.BlocksSkipped).Append(" },\r\n");
            if (db != null)
                sb.Append("  \"counters\": { \"legacySubchunks\": ").Append(st.LegacySubchunks).Append(", \"runtimeSubchunks\": ").Append(st.RuntimeSubchunks)
                    .Append(", \"subchunkErrors\": ").Append(st.SubchunkErrors).Append(", \"unsupportedBlocks\": ").Append(db.UnsupportedBlocks)
                    .Append(", \"badBlockCrc\": ").Append(db.BadBlockCrc).Append(", \"tablesSkipped\": ").Append(db.TablesSkipped)
                    .Append(", \"logBadRecords\": ").Append(db.LogBadRecords).Append(" },\r\n");
            else   // Java region files
                sb.Append("  \"counters\": { \"subchunkErrors\": ").Append(st.SubchunkErrors).Append(", \"chunkErrors\": ").Append(st.ChunkErrors)
                    .Append(", \"lz4Chunks\": ").Append(st.Lz4Chunks).Append(", \"externalChunks\": ").Append(st.ExternalChunks)
                    .Append(", \"oldChunks\": ").Append(st.OldChunks).Append(" },\r\n");
            sb.Append("  \"unknownBlocks\": {");
            bool first = true;
            foreach (var kv in st.UnknownBlocks.OrderByDescending(k => k.Value).ThenBy(k => k.Key, StringComparer.Ordinal).Take(30))
            {
                sb.Append(first ? " " : ", ").Append(Json(kv.Key)).Append(": ").Append(kv.Value);
                first = false;
            }
            sb.Append(first ? "},\r\n" : " },\r\n");
            var lastError = db != null ? (db.Errors.Count > 0 ? db.Errors[0] : null) : st.FirstError;
            sb.Append("  \"lastError\": ").Append(lastError != null ? Json(lastError) : "null").Append("\r\n");
            sb.Append("}\r\n");
            TileFiles.WriteAtomic(path, new UTF8Encoding(false).GetBytes(sb.ToString()));
        }

        // ServerPanel.exe --minimap-worker --source <db dir> --out <dir> [--force]: renders a database folder into tiles (manual mode).
        internal static int Run(string[] args, TextWriter o) { return Run(args, o, null); }

        // palette: map colours for the panel mode (--app); the manual mode always uses the built-in table.
        internal static int Run(string[] args, TextWriter o, Func<MapPalette> palette)
        {
            string source = null, outDir = null, app = null, world = null, edition = null;
            bool force = false, fullScan = false;
            for (int i = 1; i < args.Length; i++)
            {
                if (args[i] == "--source" && i + 1 < args.Length) source = args[++i];
                else if (args[i] == "--out" && i + 1 < args.Length) outDir = args[++i];
                else if (args[i] == "--app" && i + 1 < args.Length) app = args[++i];
                else if (args[i] == "--world" && i + 1 < args.Length) world = args[++i];
                else if (args[i] == "--edition" && i + 1 < args.Length && (args[i + 1] == "java" || args[i + 1] == "bedrock")) edition = args[++i];
                else if (args[i] == "--force") force = true;
                else if (args[i] == "--full-scan") fullScan = true;   // manual mode only: read every chunk (measurements)
                else { o.WriteLine("unknown argument: " + args[i]); return 2; }
            }
            if (app != null || world != null)
            {
                // Panel mode: the world name must be a plain folder name.
                if (app == null || string.IsNullOrWhiteSpace(world) || world.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 || world.Contains("..") || source != null || outDir != null)
                { o.WriteLine("usage: ServerPanel.exe --minimap-worker --app <app folder> --world <world folder name> [--edition bedrock|java] [--force]"); return 2; }
                app = Path.GetFullPath(app).TrimEnd('\\');
                if (!Directory.Exists(app)) { o.WriteLine("not found: " + app); return 2; }
                try { return PanelWorker.Run(new PanelWorkerOptions { AppDir = app, World = world, Force = force, Palette = palette, Java = edition == "java" }, o); }
                catch (Exception e) { o.WriteLine("ERROR " + e.GetType().Name + ": " + e.Message); return 1; }
            }
            if (source == null || outDir == null || edition != null)
            { o.WriteLine("usage: ServerPanel.exe --minimap-worker --source <world>\\db or <Java region folder> --out <folder> [--force] [--full-scan]"); return 2; }
            source = Path.GetFullPath(source).TrimEnd('\\');
            outDir = Path.GetFullPath(outDir).TrimEnd('\\');
            if (!Directory.Exists(source)) { o.WriteLine("not found: " + source); return 2; }
            // A folder of Java region files (r.<x>.<z>.mca) without a database: the Java renderer.
            bool java = !File.Exists(Path.Combine(source, "CURRENT")) && JavaWorld.RegionFiles(source).Count > 0;
            // The output never goes into the world folder (the world is only read). Java: region\ sits one or four levels below it.
            var worldDir = Path.GetDirectoryName(source) ?? source;
            if (java)
            {
                var dims = Path.GetDirectoryName(Path.GetDirectoryName(worldDir) ?? "") ?? "";   // <world>\dimensions\minecraft\<dimension>\region
                if (string.Equals(Path.GetFileName(dims), "dimensions", StringComparison.OrdinalIgnoreCase)) worldDir = Path.GetDirectoryName(dims) ?? worldDir;
            }
            if ((outDir + "\\").StartsWith(worldDir + "\\", StringComparison.OrdinalIgnoreCase) || (outDir + "\\").StartsWith(source + "\\", StringComparison.OrdinalIgnoreCase))
            { o.WriteLine("the output folder must not be inside the world folder"); return 2; }
            var opt = new WorkerOptions { Source = source, Out = outDir, Force = force, FullScan = fullScan, Log = o, Java = java };
            var cpu = System.Diagnostics.Process.GetCurrentProcess();
            WorkerResult r;
            try { r = Render(opt); }
            catch (Exception e) { o.WriteLine("ERROR " + e.GetType().Name + ": " + e.Message); return 1; }
            cpu.Refresh();
            if (r.Unchanged) o.WriteLine("unchanged (generation " + r.Generation + ", " + r.Milliseconds + " ms)");
            else
                o.WriteLine("generation " + r.Generation + (r.FullRebuild ? " (full rebuild)" : "") + ": " + r.Chunks + " chunks, " + r.ChunksDecoded + " decoded, "
                    + r.ChunksDeleted + " deleted; regions written " + r.RegionsWritten + ", reshaded " + r.RegionsReshaded + ", deleted " + r.RegionsDeleted
                    + "; overview tiles " + r.OverviewsWritten + "; spooled " + r.SpooledChunks + "; " + r.Milliseconds + " ms"
                    + (r.Filtered ? "; filtered: " + r.DirtyChunks + " dirty chunks, " + r.ChunksChecked + " checked, blocks read " + r.BlocksRead + ", skipped " + r.BlocksSkipped : "; full scan, blocks read " + r.BlocksRead));
            o.WriteLine("cpu " + (long)cpu.TotalProcessorTime.TotalMilliseconds + " ms, peak working set " + (cpu.PeakWorkingSet64 / (1024 * 1024)) + " MB, peak private "
                + (cpu.PeakPagedMemorySize64 / (1024 * 1024)) + " MB");
            if (java && r.Render != null)
                o.WriteLine("java chunks: errors " + r.Render.ChunkErrors + ", lz4 " + r.Render.Lz4Chunks + ", external " + r.Render.ExternalChunks + ", before 1.13 "
                    + r.Render.OldChunks + (r.Render.FirstError != null ? "; first error: " + r.Render.FirstError : ""));
            if (r.Render != null && r.Render.UnknownBlocks.Count > 0)
                o.WriteLine("unknown blocks (columns): " + string.Join(", ", r.Render.UnknownBlocks.OrderByDescending(k => k.Value).Take(15).Select(k => k.Key + " " + k.Value)));
            return 0;
        }
    }

    // Duty cycle of the background worker (single thread): after about WorkMs of work, sleep SleepMs. Off unless enabled
    // (tests and the manual --source mode run at full speed).
    static class Throttle
    {
        internal static int WorkMs = 40, SleepMs = 60;
        internal static long SleptMs;
        static bool enabled;
        static readonly System.Diagnostics.Stopwatch slice = new System.Diagnostics.Stopwatch();

        internal static bool Enabled
        {
            get { return enabled; }
            set { enabled = value; slice.Reset(); slice.Start(); }
        }

        internal static void Tick()
        {
            if (!enabled || slice.ElapsedMilliseconds < WorkMs) return;
            System.Threading.Thread.Sleep(SleepMs);
            SleptMs += SleepMs;
            slice.Reset();
            slice.Start();
        }
    }

    class SnapshotOptions
    {
        public string LiveDb;              // <world>\db of the server (only read); Java: the world's overworld region folder
        public string OutDir;              // minimap\<world key>; the snapshot goes to its snapshot\ folder
        public string World;               // world folder name (the host's answer must name the same world)
        public string CommandsDir;         // app\commands: the host reads __MINIMAP_SNAPSHOT__:<id> from here
        public string StatusFile;          // app\status.json: present while the host runs
        public string ServerExe;           // bedrock\bedrock_server.exe: a server running without its host is not "stopped"
        public string HostMutex = SnapshotManager.HostMutexName;
        public TimeSpan ReadyTimeout = TimeSpan.FromSeconds(90);
        public long CopyBytesPerSecond = 8L * 1024 * 1024;
        public bool UseHold = true;        // false (locked-fallback): never ask the host; render only while the server is stopped
        public Action BeforeRecheck;       // tests: runs between the stopped-server copy and its re-check
        public string SnapshotMutex = SnapshotManager.SnapshotMutexName;
        public TimeSpan SnapshotMutexWait = TimeSpan.FromSeconds(30);
        public bool Java;                  // a Java world: region files (r.<x>.<z>.mca) instead of a database (JavaMap.cs JavaSnapshot)
        public string[] LiveDimensions;    // Java: the Nether's and the End's region folders (index 1, 2; null: none)
    }

    class SnapshotResult
    {
        public string Mode;                // "hold", "stopped" or "locked-fallback" (the server keeps the files locked); null: no snapshot
        public string Skipped;             // nothing to do right now (not an error), e.g. the server is starting
        public string Error;
        public int PreCopied, Copied, Pruned;
        public long HoldMs;
    }

    // A consistent copy of the world database in minimap\<world key>\snapshot, the only place the renderer reads from.
    //  - Tables (*.ldb) never change once written: the ones not in the snapshot yet are copied first, slowly (CopyBytesPerSecond,
    //    1 MB pieces) and without any hold; a copy without the table magic at its end (still being written) is dropped.
    //  - Server running: the host is asked with __MINIMAP_SNAPSHOT__:<id> (commands folder); it holds saving, copies CURRENT,
    //    MANIFEST and the logs (each cut to the length BDS lists) plus any table not copied yet, resumes saving and answers in
    //    snapshot\ready-<id>.json. Mode "locked" there (BDS keeps the files locked) -> locked-fallback.
    //  - Server stopped (no host mutex, no status.json, no bedrock_server.exe of this install): CURRENT, MANIFEST and logs are
    //    copied directly; afterwards the host must still be absent and the files unchanged (else nothing is used this time).
    //  - Files of the snapshot that are not in the live set are removed (pruning).
    static class SnapshotManager
    {
        internal static readonly string HostMutexName = MutexNames.Of(@"Local\MinecraftServerPanel.Host");
        internal static readonly string WorkerMutexName = MutexNames.Of(@"Local\MinecraftServerPanel.Minimap");
        // Held while the snapshot's CURRENT, MANIFEST, logs and the table set change (Take after the pre-copy) and while the
        // panel's 3D view reads the snapshot, so that a reader never sees a half-updated snapshot.
        internal static readonly string SnapshotMutexName = MutexNames.Of(@"Local\MinecraftServerPanel.MinimapSnapshot");
        internal const string Command = "__MINIMAP_SNAPSHOT__:";
        static readonly Regex DbFileName = new Regex(@"^(CURRENT|MANIFEST-[0-9]{1,20}|[0-9]{1,20}\.(log|ldb|sst))$", RegexOptions.IgnoreCase);
        static readonly Regex TableFileName = new Regex(@"^[0-9]{1,20}\.(ldb|sst)$", RegexOptions.IgnoreCase);

        internal static string SnapshotDir(string outDir) { return Path.Combine(outDir, "snapshot"); }

        internal static bool MutexExists(string name)
        {
            System.Threading.Mutex m;
            try
            {
                if (System.Threading.Mutex.TryOpenExisting(name, out m)) { m.Dispose(); return true; }
            }
            catch (UnauthorizedAccessException) { return true; }
            return false;
        }

        static bool ServerProcessRunning(string serverExe)
        {
            if (string.IsNullOrEmpty(serverExe)) return false;
            bool running = false;
            foreach (var p in System.Diagnostics.Process.GetProcessesByName(Path.GetFileNameWithoutExtension(serverExe)))
            {
                try { if (string.Equals(p.MainModule.FileName, serverExe, StringComparison.OrdinalIgnoreCase)) running = true; }
                catch (Exception) { }
                finally { p.Dispose(); }
            }
            return running;
        }

        // "Status" of status.json ("running", "starting", "stopping", "backingUp"); null if it cannot be read.
        static string HostStatus(string statusFile)
        {
            for (int i = 0; i < 5; i++)
            {
                try
                {
                    var m = Regex.Match(Encoding.UTF8.GetString(Bin.ReadAllShared(statusFile)), "\"Status\"\\s*:\\s*\"([A-Za-z]+)\"");
                    if (m.Success) return m.Groups[1].Value;
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                System.Threading.Thread.Sleep(50);
            }
            return null;
        }

        static bool HasTableMagic(string path)
        {
            using (var f = Bin.OpenShared(path))
            {
                if (f.Length < TableReader.FooterSize) return false;
                f.Position = f.Length - 8;
                var b = new byte[8];
                if (f.Read(b, 0, 8) != 8) return false;
                for (int i = 0; i < 8; i++) if (b[i] != TableReader.MagicBytes[i]) return false;
                return true;
            }
        }

        // Copies a database file (opened so that the server can keep writing, renaming and deleting it) to <target>.tmp, then puts it
        // in place. length < 0: the whole file. checkTable: the copy must end with the table magic, else it is dropped (false).
        // bytesPerSecond > 0: at most that fast (1 MB pieces).
        internal static bool CopyFile(string source, string target, long length, long bytesPerSecond, bool checkTable)
        {
            var temp = target + ".tmp";
            try
            {
                using (var input = Bin.OpenShared(source))
                using (var output = new FileStream(temp, FileMode.Create, FileAccess.Write, FileShare.None))
                {
                    long left = length < 0 ? input.Length : length;
                    if (input.Length < left) throw new IOException(Path.GetFileName(source) + " is shorter than expected");
                    var buffer = new byte[1 << 20];
                    var clock = System.Diagnostics.Stopwatch.StartNew();
                    long done = 0;
                    while (left > 0)
                    {
                        int n = input.Read(buffer, 0, (int)Math.Min(buffer.Length, left));
                        if (n <= 0) throw new IOException("unexpected end of " + Path.GetFileName(source));
                        output.Write(buffer, 0, n);
                        left -= n;
                        done += n;
                        if (bytesPerSecond > 0)
                        {
                            long ahead = done * 1000 / bytesPerSecond - clock.ElapsedMilliseconds;
                            if (ahead > 0) System.Threading.Thread.Sleep((int)Math.Min(ahead, 5000));
                        }
                    }
                }
                if (checkTable && !HasTableMagic(temp)) return false;
                if (File.Exists(target)) File.Delete(target);
                File.Move(temp, target);
                return true;
            }
            finally
            {
                try { if (File.Exists(temp)) File.Delete(temp); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
        }

        // Database files of a folder: name -> "length:last write ticks".
        static SortedDictionary<string, string> Listing(string dir, bool java)
        {
            var d = new SortedDictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var f in new DirectoryInfo(dir).GetFiles())
                if (java ? JavaWorld.IsRegionFileName(f.Name) : DbFileName.IsMatch(f.Name)) d[f.Name] = f.Length.ToString(CultureInfo.InvariantCulture) + ":" + f.LastWriteTimeUtc.Ticks.ToString(CultureInfo.InvariantCulture);
            return d;
        }

        static void PreCopyTables(SnapshotOptions o, string snap, SnapshotResult r)
        {
            foreach (var f in new DirectoryInfo(o.LiveDb).GetFiles())
            {
                if (!TableFileName.IsMatch(f.Name)) continue;
                var have = new FileInfo(Path.Combine(snap, f.Name));
                if (have.Exists && have.Length == f.Length) continue;
                try { if (CopyFile(f.FullName, have.FullName, -1, o.CopyBytesPerSecond, true)) r.PreCopied++; }
                catch (IOException) { }                    // removed by a compaction meanwhile: the live set decides later
                catch (UnauthorizedAccessException) { }
            }
        }

        // Removes snapshot files that are not in the live set (and leftovers: *.tmp, old answers). Java: in the dimension folders too.
        static void Prune(string snap, ICollection<string> live, SnapshotResult r, bool java)
        {
            var keep = new HashSet<string>(live, StringComparer.OrdinalIgnoreCase);
            for (int d = 0; d < (java ? JavaSnapshot.DimensionFolders.Length : 1); d++)
            {
                var dir = java ? JavaSnapshot.DimensionDir(snap, d) : snap;
                if (!Directory.Exists(dir)) continue;
                foreach (var f in new DirectoryInfo(dir).GetFiles())
                {
                    bool db = java ? JavaWorld.IsRegionFileName(f.Name) : DbFileName.IsMatch(f.Name);
                    var name = java ? JavaSnapshot.ListedName(d, f.Name) : f.Name;
                    bool leftover = f.Name.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase) || (d == 0 && f.Name.StartsWith("ready-", StringComparison.OrdinalIgnoreCase) && f.LastWriteTimeUtc < DateTime.UtcNow.AddMinutes(-10));
                    if ((db && !keep.Contains(name)) || leftover)
                    {
                        try { f.Delete(); r.Pruned++; } catch (IOException) { } catch (UnauthorizedAccessException) { }
                    }
                }
            }
        }

        internal static SnapshotResult Take(SnapshotOptions o)
        {
            var r = new SnapshotResult();
            var snap = SnapshotDir(o.OutDir);
            if (!Directory.Exists(o.LiveDb)) { r.Skipped = o.Java ? "the world has no region files yet" : "world database not found"; return r; }
            Directory.CreateDirectory(snap);
            // Bedrock: only adds tables that no MANIFEST of the snapshot names yet. Java: changed region files are copied to
            // snapshot\incoming first. No lock needed for either.
            if (o.Java) JavaSnapshot.PreCopy(o, snap, r);
            else PreCopyTables(o, snap, r);
            using (var guard = SnapshotLock.Acquire(o.SnapshotMutex, o.SnapshotMutexWait))
            {
                if (guard == null) { r.Skipped = "the snapshot is being read"; return r; }
                if (o.Java) JavaSnapshot.MoveIncoming(snap);
                TakeLocked(o, snap, r);
            }
            return r;
        }

        static void TakeLocked(SnapshotOptions o, string snap, SnapshotResult r)
        {
            if (MutexExists(o.HostMutex))
            {
                var status = HostStatus(o.StatusFile);
                if (status != "running") { r.Skipped = "server " + (status ?? "state unknown"); return; }
                if (!o.UseHold) { r.Skipped = "server running (the map refreshes only while it is stopped)"; return; }
                TakeWithHold(o, snap, r);
                return;
            }
            if (File.Exists(o.StatusFile) || ServerProcessRunning(o.ServerExe)) { r.Skipped = "server state unclear"; return; }
            TakeStopped(o, snap, r);
        }

        static void TakeStopped(SnapshotOptions o, string snap, SnapshotResult r)
        {
            var before = o.Java ? JavaSnapshot.Listing(o) : Listing(o.LiveDb, false);
            foreach (var name in before.Keys)
            {
                var target = Path.Combine(snap, name);
                if (o.Java)
                {
                    // Region files change in place: copied when they differ from the snapshot's copy (length or header).
                    target = JavaSnapshot.SnapshotPath(snap, name);
                    var live = JavaSnapshot.LivePath(o, name);
                    if (JavaSnapshot.SameRegionFile(live, target)) continue;
                    Directory.CreateDirectory(Path.GetDirectoryName(target));
                    CopyFile(live, target, -1, 0, false);
                }
                else if (TableFileName.IsMatch(name))
                {
                    var have = new FileInfo(target);
                    if (have.Exists && have.Length == new FileInfo(Path.Combine(o.LiveDb, name)).Length) continue;
                    if (!CopyFile(Path.Combine(o.LiveDb, name), target, -1, 0, true)) { r.Error = "table " + name + " is incomplete"; return; }
                }
                else CopyFile(Path.Combine(o.LiveDb, name), target, -1, 0, false);
                r.Copied++;
            }
            if (o.BeforeRecheck != null) o.BeforeRecheck();
            // The copy counts only if the server stayed stopped and nothing changed meanwhile.
            if (MutexExists(o.HostMutex) || File.Exists(o.StatusFile) || ServerProcessRunning(o.ServerExe)) { r.Skipped = "the server started while copying"; return; }
            var after = o.Java ? JavaSnapshot.Listing(o) : Listing(o.LiveDb, false);
            if (!before.SequenceEqual(after)) { r.Skipped = "the world changed while copying"; return; }
            Prune(snap, before.Keys, r, o.Java);
            r.Mode = "stopped";
        }

        static string ReadAnswer(string path)
        {
            try { return Encoding.UTF8.GetString(Bin.ReadAllShared(path)); }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
        }

        // JSON string contents written by the host (common.ps1 ConvertTo-JsonEscaped: \" \\ \uXXXX).
        internal static string JsonUnescape(string s)
        {
            var sb = new StringBuilder();
            for (int i = 0; i < s.Length; i++)
            {
                char c = s[i];
                if (c != '\\' || i + 1 >= s.Length) { sb.Append(c); continue; }
                char n = s[++i];
                if (n == 'u' && i + 4 < s.Length) { sb.Append((char)Convert.ToInt32(s.Substring(i + 1, 4), 16)); i += 4; }
                else if (n == 'n') sb.Append('\n');
                else if (n == 'r') sb.Append('\r');
                else if (n == 't') sb.Append('\t');
                else sb.Append(n);
            }
            return sb.ToString();
        }

        static void TakeWithHold(SnapshotOptions o, string snap, SnapshotResult r)
        {
            var id = Guid.NewGuid().ToString("N").Substring(0, 16);
            var answer = Path.Combine(snap, "ready-" + id + ".json");
            Directory.CreateDirectory(o.CommandsDir);
            var name = DateTime.Now.ToString("yyyyMMdd-HHmmss-fff", CultureInfo.InvariantCulture) + "-" + id.Substring(0, 6);
            var temp = Path.Combine(o.CommandsDir, name + ".tmp");
            var command = Path.Combine(o.CommandsDir, name + ".cmd.txt");
            File.WriteAllText(temp, Command + id, new UTF8Encoding(false));
            File.Move(temp, command);
            var clock = System.Diagnostics.Stopwatch.StartNew();
            string text = null;
            while (clock.Elapsed < o.ReadyTimeout)
            {
                if (File.Exists(answer) && (text = ReadAnswer(answer)) != null) break;
                if (!MutexExists(o.HostMutex)) break;      // the server stopped meanwhile
                System.Threading.Thread.Sleep(200);
            }
            try { if (File.Exists(command)) File.Delete(command); } catch (IOException) { } catch (UnauthorizedAccessException) { }   // not taken: withdrawn
            if (text == null) { r.Error = "the server did not answer the snapshot request"; return; }
            try { File.Delete(answer); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            var mode = Regex.Match(text, "\"Mode\"\\s*:\\s*\"([a-z]+)\"").Groups[1].Value;
            var reasonMatch = Regex.Match(text, "\"Reason\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
            var reason = reasonMatch.Success ? JsonUnescape(reasonMatch.Groups[1].Value) : null;
            var hold = Regex.Match(text, "\"HoldMs\"\\s*:\\s*([0-9]{1,9})");
            if (hold.Success) r.HoldMs = long.Parse(hold.Groups[1].Value, CultureInfo.InvariantCulture);
            var world = Regex.Match(text, "\"World\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
            if (mode == "locked") { r.Mode = "locked-fallback"; r.Error = reason; return; }
            if (mode == "refused") { r.Skipped = "snapshot refused: " + (reason ?? "?"); return; }
            if (!Regex.IsMatch(text, "\"Ok\"\\s*:\\s*true") || mode != "hold") { r.Error = "snapshot failed: " + (reason ?? mode); return; }
            if (!world.Success || !string.Equals(JsonUnescape(world.Groups[1].Value), o.World, StringComparison.OrdinalIgnoreCase)) { r.Error = "the snapshot is of another world"; return; }
            var live = new List<string>();
            // Java names may start with a dimension folder ("DIM-1/r.0.0.mca"; JavaSnapshot.ParseListedName).
            foreach (Match f in Regex.Matches(text, "\\{\"Name\":\"([A-Za-z0-9./-]{1,46})\",\"Length\":([0-9]{1,15})\\}"))
            {
                var listed = f.Groups[1].Value;
                var path = o.Java ? JavaSnapshot.SnapshotPath(snap, listed) : DbFileName.IsMatch(listed) ? Path.Combine(snap, listed) : null;
                var file = path != null ? new FileInfo(path) : null;
                if (file == null || !file.Exists || file.Length != long.Parse(f.Groups[2].Value, CultureInfo.InvariantCulture))
                { r.Error = "snapshot incomplete: " + listed; return; }
                live.Add(listed);
            }
            if (o.Java && live.Count == 0) { r.Error = "snapshot has no region files"; return; }
            if (!o.Java && !live.Any(n => n.Equals("CURRENT", StringComparison.OrdinalIgnoreCase))) { r.Error = "snapshot has no CURRENT"; return; }
            Prune(snap, live, r, o.Java);
            r.Copied = live.Count;
            r.Mode = "hold";
        }
    }

    // A named mutex held by this thread (Acquire: null if it was not free within the wait). An abandoned mutex counts as acquired.
    sealed class SnapshotLock : IDisposable
    {
        System.Threading.Mutex mutex;

        internal static SnapshotLock Acquire(string name, TimeSpan wait)
        {
            var m = new System.Threading.Mutex(false, name);
            bool got;
            try { got = m.WaitOne(wait); }
            catch (System.Threading.AbandonedMutexException) { got = true; }
            if (!got) { m.Dispose(); return null; }
            return new SnapshotLock { mutex = m };
        }

        public void Dispose()
        {
            if (mutex == null) return;
            try { mutex.ReleaseMutex(); } finally { mutex.Dispose(); mutex = null; }
        }
    }

    class PanelWorkerOptions
    {
        public string AppDir;              // <install>\app (the layout: ..\bedrock\worlds, app\commands, app\minimap)
        public string World;               // world folder name (server.properties level-name when the panel started the worker)
        public bool Force;
        public string HostMutex = SnapshotManager.HostMutexName;
        public string WorkerMutex = SnapshotManager.WorkerMutexName;
        public TimeSpan ReadyTimeout = TimeSpan.FromSeconds(90);
        public long CopyBytesPerSecond = 8L * 1024 * 1024;
        public bool Background = true;     // background process mode + lowest thread priority + duty cycle
        public Action BeforeRecheck;
        public string SnapshotMutex = SnapshotManager.SnapshotMutexName;
        public Func<MapPalette> Palette;   // map colours (ServerPanel.cs: from the 3D view's atlas); asked just before drawing; null = built in
        public bool Java;                  // the Java server's world (..\java\worlds\<world>, region files; --edition java)
    }

    // ServerPanel.exe --minimap-worker --app <app folder> --world <name> [--edition java] [--force]: one refresh started by the panel
    // (MinimapScheduler). One at a time (WorkerMutex); stops early if the map was turned off, another world was selected or the
    // server type was switched.
    // Result of every run: minimap\<world key>\run.txt (time, result, mode, error, ms); the tiles and state.json come from Render.
    static class PanelWorker
    {
        internal static readonly TimeSpan LockedRetry = TimeSpan.FromHours(24);   // after "locked", the hold is tried again after this long

        internal static string WorldKey(string world)
        {
            using (var sha = System.Security.Cryptography.SHA1.Create())
            {
                var h = sha.ComputeHash(new UTF8Encoding(false).GetBytes(world));
                var sb = new StringBuilder();
                for (int i = 0; i < 6; i++) sb.Append(h[i].ToString("x2", CultureInfo.InvariantCulture));
                return sb.ToString();
            }
        }

        internal static string OutDir(string appDir, string world) { return OutDir(appDir, world, false); }

        // Map folder of a world: minimap\<world key>; a Java world's key is that of "java:" + its name (':' is never part of a
        // folder name), so a Bedrock and a Java world of the same name never share a cache (common.ps1 Get-MinimapDirKey).
        internal static string DirKey(string world, bool java) { return WorldKey(java ? "java:" + world : world); }

        internal static string OutDir(string appDir, string world, bool java) { return Path.Combine(Path.Combine(appDir, "minimap"), DirKey(world, java)); }

        // Is the map still wanted for this world (MinimapEnabled in the settings, the same world selected)?
        internal static string StillWanted(PanelWorkerOptions o)
        {
            string settings = null, properties = null;
            try { settings = Encoding.UTF8.GetString(Bin.ReadAllShared(Path.Combine(o.AppDir, "management-settings.json"))); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            if (settings == null || !Regex.IsMatch(settings, "\"MinimapEnabled\"\\s*:\\s*true\\b")) return "the map was turned off";
            if (Regex.IsMatch(settings, "\"ServerEdition\"\\s*:\\s*\"java\"") != o.Java) return "the server type was switched";
            var root = Path.GetDirectoryName(o.AppDir) ?? o.AppDir;
            try { properties = Encoding.UTF8.GetString(Bin.ReadAllShared(Path.Combine(Path.Combine(root, o.Java ? "java" : "bedrock"), "server.properties"))); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            string level = null;
            if (properties != null)
                foreach (var line in properties.Split('\n'))
                {
                    var s = line.TrimEnd('\r');
                    if (s.TrimStart().StartsWith("#")) continue;
                    int e = s.IndexOf('=');
                    if (e > 0 && s.Substring(0, e).Trim() == "level-name") level = s.Substring(e + 1).Trim();
                }
            if (level == null || !string.Equals(level, o.World, StringComparison.Ordinal)) return "another world was selected";
            return null;
        }

        internal static int Run(PanelWorkerOptions o, TextWriter log)
        {
            bool created;
            using (var mutex = new System.Threading.Mutex(true, o.WorkerMutex, out created))
            {
                if (!created) { log.WriteLine("another map worker is running"); return 3; }
                try { return RunLocked(o, log); }
                finally { Throttle.Enabled = false; mutex.ReleaseMutex(); }
            }
        }

        static int RunLocked(PanelWorkerOptions o, TextWriter log)
        {
            var clock = System.Diagnostics.Stopwatch.StartNew();
            if (o.Background) NativeMethods.EnterBackgroundMode();
            Throttle.Enabled = o.Background;
            var root = Path.GetDirectoryName(o.AppDir) ?? o.AppDir;
            var server = Path.Combine(root, o.Java ? "java" : "bedrock");
            var worldDir = Path.Combine(Path.Combine(server, "worlds"), o.World);
            var outDir = OutDir(o.AppDir, o.World, o.Java);
            Directory.CreateDirectory(outDir);
            var runPath = Path.Combine(outDir, "run.txt");
            var run = MinimapWorker.ReadKeyValues(runPath);
            var previous = new Dictionary<string, string>(run, StringComparer.Ordinal);
            run.Remove("error");
            run["time"] = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
            run["world"] = o.World;
            Func<string, string, int> finish = (result, error) =>
            {
                run["result"] = result;
                if (error != null) run["error"] = error.Replace('\r', ' ').Replace('\n', ' ');
                run["ms"] = clock.ElapsedMilliseconds.ToString(CultureInfo.InvariantCulture);
                MinimapWorker.WriteKeyValues(runPath, run);
                log.WriteLine(result + (error != null ? ": " + error : "") + " (" + clock.ElapsedMilliseconds + " ms)");
                return result == "error" ? 1 : 0;
            };
            var why = StillWanted(o);
            if (why != null) return finish("cancelled", why);
            string s;
            long lockedTicks;
            bool locked = previous.TryGetValue("locked", out s) && long.TryParse(s, NumberStyles.None, CultureInfo.InvariantCulture, out lockedTicks)
                && DateTime.UtcNow - new DateTime(lockedTicks, DateTimeKind.Utc) < LockedRetry;
            var snap = SnapshotManager.Take(new SnapshotOptions
            {
                // Java: the overworld's region folder (the 26.x layout or the classic one; the 26.x path while the world has none),
                // and those of the Nether and the End (any layout; none yet: null).
                LiveDb = o.Java ? JavaWorld.RegionDir(worldDir, 0) ?? JavaWorld.ModernRegionDir(worldDir, 0) : Path.Combine(worldDir, "db"),
                LiveDimensions = o.Java ? new[] { null, JavaWorld.RegionDir(worldDir, 1), JavaWorld.RegionDir(worldDir, 2) } : null,
                OutDir = outDir,
                World = o.World,
                CommandsDir = Path.Combine(o.AppDir, "commands"),
                StatusFile = Path.Combine(o.AppDir, "status.json"),
                ServerExe = o.Java ? Path.Combine(Path.Combine(Path.Combine(server, "runtime"), "bin"), "java.exe") : Path.Combine(server, "bedrock_server.exe"),
                Java = o.Java,
                HostMutex = o.HostMutex,
                ReadyTimeout = o.ReadyTimeout,
                CopyBytesPerSecond = o.CopyBytesPerSecond,
                UseHold = !locked,
                BeforeRecheck = o.BeforeRecheck,
                SnapshotMutex = o.SnapshotMutex
            });
            if (snap.HoldMs > 0) run["holdMs"] = snap.HoldMs.ToString(CultureInfo.InvariantCulture);
            if (snap.Mode == "hold") run.Remove("locked");
            if (snap.Mode == "locked-fallback")
            {
                run["locked"] = DateTime.UtcNow.Ticks.ToString(CultureInfo.InvariantCulture);
                run["mode"] = "locked-fallback";
                return finish("locked", snap.Error);
            }
            if (snap.Mode == null)
            {
                if (locked) run["mode"] = "locked-fallback";
                return snap.Error != null ? finish("error", snap.Error) : finish("skipped", snap.Skipped);
            }
            why = StillWanted(o);
            if (why != null) return finish("cancelled", why);
            var mode = locked ? "locked-fallback" : snap.Mode;
            run["mode"] = mode;
            WorkerResult r;
            try
            {
                r = MinimapWorker.Render(new WorkerOptions { Source = SnapshotManager.SnapshotDir(outDir), Out = outDir, Force = o.Force, Mode = mode, Log = log,
                    Palette = o.Palette != null ? o.Palette() : null, Java = o.Java });
            }
            catch (Exception e) { return finish("error", e.GetType().Name + ": " + e.Message); }
            run["generation"] = r.Generation.ToString(CultureInfo.InvariantCulture);
            run["renderMs"] = r.Milliseconds.ToString(CultureInfo.InvariantCulture);
            run["colours"] = r.Colours ?? MapPalette.BuiltinKey;
            run["recolourPending"] = r.RecolourPending.ToString(CultureInfo.InvariantCulture);
            return finish(r.Unchanged ? "unchanged" : "rendered", null);
        }
    }
}
