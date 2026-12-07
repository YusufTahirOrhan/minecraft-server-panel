// Minecraft Server Panel - minimap: a read-only reader for the Bedrock world database (Mojang's LevelDB fork) and the tools
// built on it. Nothing here writes into a world folder: tables and logs are opened with FileShare.ReadWrite | FileShare.Delete,
// no LOCK file is taken and nothing is ever written next to them.
// This file does not depend on the panel (ServerPanel.cs); the tests compile it on its own.
//   ServerPanel.exe --minimap-inspect <db dir>   prints what the reader finds (tables, logs, compression, keys, subchunks, blocks).

using System;
using System.Collections.Generic;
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
        internal IEnumerable<Entry> Entries()
        {
            foreach (var h in dataBlocks)
            {
                var block = ReadBlock(h.Key, h.Value);
                if (block == null) continue;
                List<KeyValuePair<byte[], byte[]>> entries;
                try { entries = BlockEntries(block); }
                catch (InvalidDataException) { stats.BadBlocks++; continue; }
                foreach (var kv in entries)
                {
                    var e = InternalKey.ToEntry(kv.Key, kv.Value);
                    if (e != null) yield return e;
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
        readonly MemTable mem = new MemTable();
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

        // Live (key, value) pairs in user key order.
        public IEnumerable<Entry> Entries()
        {
            var sources = new List<IEnumerable<Entry>>();
            sources.Add(mem.Entries());
            var byLevel = new SortedDictionary<int, List<TableReader>>();
            foreach (var f in Tables)
            {
                var path = TablePath(f.Number);
                if (!File.Exists(path)) { Stats.MissingTables++; Stats.Error("table missing: " + Path.GetFileName(path)); continue; }
                var t = TableReader.Open(path, Stats);
                if (t == null) continue;
                readers.Add(t);
                if (f.Level == 0 || FallbackAllFiles) sources.Add(t.Entries());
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
                sources.Add(Concat(ordered));
            }
            return MergingIterator.Merge(sources, Stats);
        }

        static IEnumerable<Entry> Concat(List<TableReader> tables)
        {
            foreach (var t in tables)
                foreach (var e in t.Entries()) yield return e;
        }

        public void Dispose()
        {
            foreach (var r in readers) r.Dispose();
            readers.Clear();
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
    }

    static class SubChunkDecoder
    {
        // Block index inside a subchunk: XZY order. The single place to change if the order were different.
        internal static int BlockIndex(int x, int y, int z) { return (x << 8) | (z << 4) | y; }

        internal static readonly int[] ValidBits = { 0, 1, 2, 3, 4, 5, 6, 8, 16 };

        internal static SubChunk Decode(byte[] v, bool wantIndices)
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

        // Phase 2 lists the names that the colour table does not know.
        static void WriteUnknownColours(Dictionary<string, long> names, TextWriter o) { }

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
}
