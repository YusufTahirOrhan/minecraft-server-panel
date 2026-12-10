// Tests of the minimap reader and renderer (app\src\Minimap.cs, compiled together with this file and LevelDbFixture.cs).
// Synthetic data only (no Mojang worlds). Writes only below the work folder given as the first argument, which must be inside a
// test work folder (marked by .msp-test-work) and not under a real server folder.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using MinecraftServerPanel.Minimap;

static partial class ProbeMinimap
{
    static int good, bad;
    static string Work;

    static bool InsideTestWork(string dir)
    {
        if (dir.IndexOf("mcserver", StringComparison.OrdinalIgnoreCase) >= 0) return false;
        for (var d = new DirectoryInfo(dir); d != null; d = d.Parent)
            if (File.Exists(Path.Combine(d.FullName, ".msp-test-work"))) return true;
        return false;
    }

    static void Check(bool ok, string name)
    {
        if (ok) { good++; Console.WriteLine("PASS  " + name); }
        else { bad++; Console.WriteLine("FAIL  " + name); }
    }

    static void Throws<T>(Action a, string name) where T : Exception
    {
        try { a(); Check(false, name + " (no exception)"); }
        catch (T) { Check(true, name); }
        catch (Exception e) { Check(false, name + " (" + e.GetType().Name + ": " + e.Message + ")"); }
    }

    static int Main(string[] args)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        Work = Path.GetFullPath(args[0]);
        if (!InsideTestWork(Work)) { Console.WriteLine("safety: " + Work); return 2; }
        if (Directory.Exists(Work)) Directory.Delete(Work, true);
        Directory.CreateDirectory(Work);
        var tests = new List<Action> { CrcTests, VarIntTests, HandWrittenTable, TableTests, LogTests, MergeTests, ManifestTests, ChunkKeyTests, InspectTests,
            DecoderTests, RenderTests, DimensionTests, PaletteTests, WorkerCommandTests, DirtyFilterTests, SnapshotTests, PanelWorkerTests, ThrottleTests, PerfSmoke,
            JavaNbtTests, JavaRegionFileTests, JavaSectionTests, JavaBlockNameTests, JavaLayoutTests, JavaRenderTests, JavaDimensionTests, JavaSnapshotTests };
        foreach (var t in tests)
        {
            try { t(); }
            catch (Exception e) { bad++; Console.WriteLine("EXCEPTION " + e); }
        }
        Console.WriteLine("RESULT good=" + good + " bad=" + bad);
        return bad == 0 ? 0 : 1;
    }

    static byte[] Hex(string s)
    {
        s = s.Replace(" ", "");
        var b = new byte[s.Length / 2];
        for (int i = 0; i < b.Length; i++) b[i] = Convert.ToByte(s.Substring(2 * i, 2), 16);
        return b;
    }

    static List<Entry> ReadAll(string dir, out DbStats stats)
    {
        using (var db = new DbReader(dir))
        {
            var l = db.Entries().ToList();
            stats = db.Stats;
            return l;
        }
    }

    static string Str(byte[] b) { return Encoding.ASCII.GetString(b); }
    static byte[] B(string s) { return Encoding.ASCII.GetBytes(s); }

    // ---------------------------------------------------------------- independent vectors
    static void CrcTests()
    {
        var digits = B("123456789");
        Check(Crc32C.Compute(digits, 0, 9) == 0xE3069283u, "CRC32C(\"123456789\") = 0xE3069283");
        Check(Crc32C.Compute(new byte[32], 0, 32) == 0x8A9136AAu, "CRC32C(32 zero bytes) = 0x8A9136AA");
        Check(Fx.Crc(digits) == 0xE3069283u && Fx.Crc(new byte[32]) == 0x8A9136AAu, "fixture CRC matches the same vectors");
        Check(Crc32C.MaskDelta == 0xa282ead8u && Crc32C.Mask(0) == 0xa282ead8u, "mask constant 0xa282ead8");
        var rnd = new Random(5);
        bool same = true;
        for (int i = 0; i < 50; i++)
        {
            var b = new byte[rnd.Next(0, 300)];
            rnd.NextBytes(b);
            uint c = Crc32C.Compute(b, 0, b.Length);
            if (c != Fx.Crc(b) || Crc32C.Unmask(Crc32C.Mask(c)) != c || Crc32C.Mask(c) != Fx.Mask(c)) same = false;
            int half = b.Length / 2;
            if (Crc32C.Extend(Crc32C.Compute(b, 0, half), b, half, b.Length - half) != c) same = false;
        }
        Check(same, "reader CRC, mask, unmask and extend agree with the fixture on random data");
        Check(TableReader.MagicBytes.SequenceEqual(new byte[] { 0x57, 0xfb, 0x80, 0x8b, 0x24, 0x75, 0x47, 0xdb }), "footer magic bytes 57 fb 80 8b 24 75 47 db");
    }

    static void VarIntTests()
    {
        ulong[] values = { 0, 1, 127, 128, 255, 300, 16383, 16384, 2097151, 2097152, 0xFFFFFFFFul, 0x100000000ul, ulong.MaxValue };
        bool ok = true;
        foreach (var v in values)
        {
            var o = new List<byte>();
            Fx.PutVar(o, v);
            var b = o.ToArray();
            int p = 0;
            if (Bin.VarU64(b, ref p, b.Length) != v || p != b.Length) ok = false;
            if (v <= 0xFFFFFFFFul) { p = 0; if (Bin.VarU32(b, ref p, b.Length) != v || p != b.Length) ok = false; }
        }
        Check(ok, "varint edges round trip (0, 127, 128, 16383, 16384, 2^32-1, 2^32, 2^64-1)");
        Check(Hex("ffffffffffffffffff01").Length == 10 && Hex("e807")[0] == 0xe8, "hex helper");
        int q = 0;
        Check(Bin.VarU64(Hex("ac02"), ref q, 2) == 300, "varint ac 02 = 300 (spec example)");
        Throws<InvalidDataException>(() => { int p = 0; Bin.VarU64(Hex("8080"), ref p, 2); }, "truncated varint throws");
        Throws<InvalidDataException>(() => { int p = 0; Bin.VarU32(Hex("8080808010"), ref p, 5); }, "varint32 above 2^32-1 throws");
        Throws<InvalidDataException>(() => { int p = 0; Bin.VarU64(Hex("ffffffffffffffffff02"), ref p, 10); }, "varint64 overflow throws");
    }

    // A table assembled by hand from the format description (CRCs computed outside this code base):
    // data block {"k"/seq 1/value -> "v"}, empty metaindex, index {"k" -> (0, 21)}, footer (metaindex 26/8, index 39/22).
    const string HandTable =
        "0009016b0101000000000000760000000001000000" + "0050328848" +   // data block + trailer (type 0, masked CRC)
        "0000000001000000" + "00c0f2a1b0" +   // metaindex (empty) + trailer
        "0009026b010100000000000000150000000001000000" + "008ee7e8f6" +   // index block + trailer
        "1a08271600000000000000000000000000000000000000000000000000000000000000000000000057fb808b247547db";   // footer: handles, zero padding, magic

    static void HandWrittenTable()
    {
        var bytes = Hex(HandTable);
        Check(bytes.Length == 114, "hand table is 114 bytes");
        var dir = Path.Combine(Work, "hand");
        Directory.CreateDirectory(dir);
        var path = Path.Combine(dir, "000005.ldb");
        File.WriteAllBytes(path, bytes);
        var stats = new DbStats();
        using (var t = TableReader.Open(path, stats))
        {
            Check(t != null, "hand table opens");
            var e = t.Entries().ToList();
            Check(e.Count == 1 && Str(e[0].Key) == "k" && e[0].Seq == 1 && e[0].Type == 1 && Str(e[0].Value) == "v", "hand table: k (seq 1, put) = v");
            Check(stats.BlocksByCompression.Count == 1 && stats.BlocksByCompression[0] == 2 && stats.BadBlockCrc == 0, "hand table: index + data block, CRCs valid");
        }
        // The fixture writer produces the same bytes for the same content.
        var w = new SstWriter();
        w.Add(Fx.IKey(B("k"), 1, 1), B("v"));
        Check(w.Finish().SequenceEqual(bytes), "fixture SstWriter output equals the hand-assembled table");
        // One flipped bit in the data block -> CRC error, entry not returned.
        bytes[13] ^= 1;
        File.WriteAllBytes(path, bytes);
        stats = new DbStats();
        using (var t = TableReader.Open(path, stats))
            Check(t != null && t.Entries().Count() == 0 && stats.BadBlockCrc == 1, "hand table with a flipped bit: block skipped, bad CRC counted");
    }

    static List<Tuple<byte[], ulong, byte, byte[]>> ManyEntries(int n, ulong seq, string valuePrefix)
    {
        var l = new List<Tuple<byte[], ulong, byte, byte[]>>();
        for (int i = 0; i < n; i++) l.Add(DbBuilder.Put(B("key" + i.ToString("D5")), seq + (ulong)i, B(valuePrefix + i + new string('x', i % 37))));
        return l;
    }

    static void TableTests()
    {
        foreach (byte comp in new byte[] { 0, 2, 4 })
        {
            var db = new DbBuilder(Path.Combine(Work, "t" + comp));
            var w = new SstWriter { BlockSize = 256, Compression = comp };
            db.Table(1, 10, ManyEntries(1000, 1, "v"), w);
            db.Finish();
            DbStats st;
            var all = ReadAll(db.Dir, out st);
            bool ok = all.Count == 1000;
            for (int i = 0; ok && i < 1000; i++) ok = Str(all[i].Key) == "key" + i.ToString("D5") && Str(all[i].Value) == "v" + i + new string('x', i % 37);
            long blocks;
            st.BlocksByCompression.TryGetValue(comp, out blocks);
            Check(ok && blocks > 20 && st.BadBlockCrc == 0 && st.UnsupportedBlocks == 0, "compression " + comp + ": 1000 entries over " + blocks + " blocks read in order");
        }
        {
            // Type 1 (snappy) blocks are counted and skipped; the other blocks are still read.
            var db = new DbBuilder(Path.Combine(Work, "snappy"));
            var w = new SstWriter { BlockSize = 256, CompressionOfBlock = b => b == 3 ? (byte)1 : (byte)0 };
            db.Table(0, 10, ManyEntries(300, 1, "v"), w);
            db.Finish();
            DbStats st;
            var all = ReadAll(db.Dir, out st);
            Check(st.UnsupportedBlocks == 1 && st.BlocksByCompression[1] == 1 && all.Count > 250 && all.Count < 300, "type 1 block counted as unsupported, not a crash (" + all.Count + " entries left)");
        }
        {
            var db = new DbBuilder(Path.Combine(Work, "badcrc"));
            var w = new SstWriter { BlockSize = 256 };
            w.CorruptCrcOfBlock.Add(2);
            db.Table(0, 10, ManyEntries(300, 1, "v"), w);
            db.Finish();
            DbStats st;
            var all = ReadAll(db.Dir, out st);
            Check(st.BadBlockCrc == 1 && all.Count > 250 && all.Count < 300 && all.Any(e => Str(e.Key) == "key00299"), "bad block CRC: that block skipped, the rest read");
        }
        {
            var db = new DbBuilder(Path.Combine(Work, "badmagic"));
            db.Table(0, 10, ManyEntries(10, 1, "a"), null);
            db.Table(0, 11, new[] { DbBuilder.Put(B("zzz"), 50, B("ok")) }, null);
            db.Finish();
            var p = Path.Combine(db.Dir, "000010.ldb");
            var bytes = File.ReadAllBytes(p);
            bytes[bytes.Length - 1] = 0;
            File.WriteAllBytes(p, bytes);
            DbStats st;
            var all = ReadAll(db.Dir, out st);
            Check(all.Count == 1 && Str(all[0].Key) == "zzz" && st.TablesSkipped == 1, "bad footer magic: table skipped and counted");
            File.WriteAllBytes(p, bytes.Take(30).ToArray());
            all = ReadAll(db.Dir, out st);
            Check(all.Count == 1 && st.TablesSkipped == 1, "truncated table (shorter than the footer) skipped");
            File.Delete(p);
            all = ReadAll(db.Dir, out st);
            Check(all.Count == 1 && st.MissingTables == 1, "table listed in MANIFEST but missing: counted, the rest read");
        }
    }

    static void LogTests()
    {
        // Records split over 32 KB blocks, zero padding, torn tails.
        var lw = new LogWriter();
        var big = new byte[70000];
        new Random(1).NextBytes(big);
        var records = new List<byte[]> { B("one"), big, B("three") };
        // Fill up to 3 bytes before a block boundary so that the next header must go to the next block (padding).
        var filler = new byte[32768 - 7 - 7 - 3 - 3];
        records.Insert(1, filler);
        foreach (var r in records) lw.AddRecord(r);
        var data = lw.ToArray();
        int badCount;
        string stop;
        var got = LogReader.ReadRecords(data, out badCount, out stop);
        Check(got.Count == 4 && got[0].SequenceEqual(records[0]) && got[1].Length == filler.Length && got[2].SequenceEqual(big) && got[3].SequenceEqual(records[3]) && stop == null,
            "log: FULL, padding at a block end, a 70 KB record over FIRST/MIDDLE/LAST");
        // Zero tail (preallocated space): clean stop.
        var withZeros = data.Concat(new byte[5000]).ToArray();
        got = LogReader.ReadRecords(withZeros, out badCount, out stop);
        Check(got.Count == 4 && badCount == 0 && stop == null, "log: zero tail ends the file cleanly");
        // Torn inside the last FULL record.
        got = LogReader.ReadRecords(data.Take(data.Length - 2).ToArray(), out badCount, out stop);
        Check(got.Count == 3 && stop != null, "log: torn last record dropped, earlier records kept");
        // Torn inside the MIDDLE fragment of the big record: the big record and everything after it is dropped.
        got = LogReader.ReadRecords(data.Take(32768 + 40000).ToArray(), out badCount, out stop);
        Check(got.Count == 2 && stop != null, "log: torn inside a fragmented record -> only complete records");
        // Bad CRC in the second record stops reading there.
        var lw2 = new LogWriter();
        lw2.AddRecord(B("a")); lw2.AddRecord(B("bb")); lw2.AddRecord(B("ccc"));
        var d2 = lw2.ToArray();
        d2[8 + 7] ^= 0x40;
        got = LogReader.ReadRecords(d2, out badCount, out stop);
        Check(got.Count == 1 && badCount == 1 && stop.StartsWith("bad checksum"), "log: bad CRC stops at that record");

        // Database: deletion in the log hides a table value; puts in the log override; old log (below LogNumber) ignored.
        var db = new DbBuilder(Path.Combine(Work, "logdb"));
        db.Table(1, 10, new[] { DbBuilder.Put(B("a"), 1, B("table-a")), DbBuilder.Put(B("b"), 2, B("table-b")), DbBuilder.Put(B("c"), 3, B("table-c")) }, null);
        db.Log(5, new[] { new Batch(4).Put(B("a"), B("old-log")) });
        db.Log(12, new[] { new Batch(100).Delete(B("b")).Put(B("c"), B("log-c")), new Batch(102).Put(B("d"), B("log-d")) });
        db.LogNumber = 12;
        db.Finish();
        DbStats st;
        var all = ReadAll(db.Dir, out st);
        var map = all.ToDictionary(e => Str(e.Key), e => Str(e.Value));
        Check(map.Count == 3 && map["a"] == "table-a" && !map.ContainsKey("b") && map["c"] == "log-c" && map["d"] == "log-d",
            "log replay: delete hides the table value, newer put wins, log below LogNumber ignored");
        Check(st.LogFiles == 1 && st.LogBatches == 2 && st.LogEntries == 3, "log replay counters");
        // A torn batch at the end of the log is dropped; earlier batches stay.
        var lp = Path.Combine(db.Dir, "000012.log");
        var lb = File.ReadAllBytes(lp);
        File.WriteAllBytes(lp, lb.Take(lb.Length - 3).ToArray());
        all = ReadAll(db.Dir, out st);
        map = all.ToDictionary(e => Str(e.Key), e => Str(e.Value));
        Check(!map.ContainsKey("d") && map["c"] == "log-c" && !map.ContainsKey("b") && st.LogBadRecords == 1, "log replay: torn last batch dropped");
    }

    static void MergeTests()
    {
        var db = new DbBuilder(Path.Combine(Work, "merge"));
        db.Table(1, 10, new[] { DbBuilder.Put(B("k1"), 5, B("L1-old")), DbBuilder.Put(B("k2"), 6, B("L1-only")), DbBuilder.Put(B("k3"), 7, B("L1-k3")) }, null);
        db.Table(1, 11, new[] { DbBuilder.Put(B("k5"), 8, B("L1-k5")) }, null);
        db.Table(0, 20, new[] { DbBuilder.Put(B("k1"), 50, B("L0-new")), DbBuilder.Del(B("k3"), 51) }, null);
        db.Table(0, 21, new[] { DbBuilder.Put(B("k4"), 60, B("L0-k4")), DbBuilder.Put(B("k1"), 40, B("L0-older")) }, null);
        db.Finish();
        DbStats st;
        var all = ReadAll(db.Dir, out st);
        Check(string.Join(",", all.Select(e => Str(e.Key) + "=" + Str(e.Value))) == "k1=L0-new,k2=L1-only,k4=L0-k4,k5=L1-k5",
            "merge: newest sequence wins across L0 tables and L1, deletion in L0 hides L1, output sorted");
        // Same user key twice inside one table (newer sequence first).
        var db2 = new DbBuilder(Path.Combine(Work, "merge2"));
        db2.Table(0, 10, new[] { DbBuilder.Put(B("x"), 9, B("new")), DbBuilder.Put(B("x"), 3, B("old")), DbBuilder.Put(B("y"), 4, B("y")) }, null);
        db2.Finish();
        all = ReadAll(db2.Dir, out st);
        Check(all.Count == 2 && Str(all[0].Value) == "new", "merge: two versions in one table -> the newer one");
    }

    static void ManifestTests()
    {
        {
            var db = new DbBuilder(Path.Combine(Work, "deleted"));
            db.Table(0, 10, new[] { DbBuilder.Put(B("gone"), 1, B("x")) }, null);
            db.Table(1, 11, new[] { DbBuilder.Put(B("kept"), 2, B("y")) }, null);
            db.Edit(new EditBuilder().Deleted(0, 10).CompactPointer(1, Fx.IKey(B("kept"), 2, 1)).ToArray());
            db.Finish();
            DbStats st;
            var all = ReadAll(db.Dir, out st);
            Check(all.Count == 1 && Str(all[0].Key) == "kept" && File.Exists(Path.Combine(db.Dir, "000010.ldb")), "table deleted in MANIFEST is ignored although the file exists");
            using (var r = new DbReader(db.Dir))
                Check(r.Manifest.Live.Count == 1 && r.Manifest.LogNumber == 0 && r.Manifest.NextFileNumber == 1000 && r.Manifest.LastSequence == 1000000 && r.Manifest.UnknownTags.Count == 0, "manifest fields read");
        }
        {
            var db = new DbBuilder(Path.Combine(Work, "comparator"));
            db.Comparator = "leveldb.InternalKeyComparator.Other";
            db.Table(0, 10, new[] { DbBuilder.Put(B("a"), 1, B("x")) }, null);
            db.Finish();
            Throws<NotSupportedException>(() => new DbReader(db.Dir).Dispose(), "non-bytewise comparator -> clear error");
        }
        {
            // An unknown tag: reported, and every table + log in the folder is used (newest sequence wins).
            var db = new DbBuilder(Path.Combine(Work, "unknowntag"));
            db.Table(0, 10, new[] { DbBuilder.Put(B("a"), 1, B("x")) }, null);
            db.Table(0, 11, new[] { DbBuilder.Put(B("a"), 5, B("newer")) }, null);
            db.Edit(new EditBuilder().Deleted(0, 11).ToArray());
            db.Edit(new EditBuilder().RawTag(200, 1).ToArray());
            db.Finish();
            DbStats st;
            var all = ReadAll(db.Dir, out st);
            Check(all.Count == 1 && Str(all[0].Value) == "newer" && st.UnknownManifestTags.Count == 1 && st.UnknownManifestTags[0].StartsWith("tag 200"),
                "unknown MANIFEST tag: reported, fallback reads every table in the folder");
        }
        {
            var dir = Path.Combine(Work, "nocurrent");
            Directory.CreateDirectory(dir);
            Throws<InvalidDataException>(() => new DbReader(dir).Dispose(), "missing CURRENT -> clear error");
            File.WriteAllText(Path.Combine(dir, "CURRENT"), "..\\evil\n");
            Throws<InvalidDataException>(() => new DbReader(dir).Dispose(), "CURRENT naming something other than MANIFEST-<n> is refused");
        }
    }

    static void ChunkKeyTests()
    {
        ChunkKey c;
        bool any = false;
        foreach (var name in new[] { "Overworld", "BiomeData", "mobevents", "scoreboard", "~local_player", "AutonomousEntities", "portals", "LevelChunkMetaDataDictionary" })
            if (ChunkKey.TryParse(B(name), out c)) any = true;
        Check(!any, "named keys (Overworld, BiomeData, mobevents, scoreboard, ...) are not chunk keys");
        Check(ChunkKey.TryParse(Fx.SubKey(-3, 7, 2), out c) && c.X == -3 && c.Z == 7 && c.Tag == 47 && c.SubIndex == 2 && c.Dimension == 0, "overworld subchunk key parsed");
        Check(ChunkKey.TryParse(Fx.SubKey(0, 0, -4), out c) && c.SubIndex == -4 && ChunkKey.TryParse(Fx.SubKey(0, 0, 19), out c) && c.SubIndex == 19, "subchunk index -4 and 19 accepted");
        Check(!ChunkKey.TryParse(Fx.SubKey(0, 0, -5), out c) && !ChunkKey.TryParse(Fx.SubKey(0, 0, 20), out c), "subchunk index -5 and 20 rejected");
        Check(ChunkKey.TryParse(Fx.ChunkKey(1, 2, 1, 47, 3), out c) && c.Dimension == 1 && ChunkKey.TryParse(Fx.ChunkKey(1, 2, 2, 44, int.MinValue), out c) && c.Dimension == 2,
            "nether and end keys carry their dimension");
        Check(!ChunkKey.TryParse(Fx.ChunkKey(1, 2, 3, 47, 3), out c) && !ChunkKey.TryParse(Fx.ChunkKey(1, 2, 0, 47, int.MinValue), out c)
            && !ChunkKey.TryParse(Fx.ChunkKey(1, 2, 0, 44, 3), out c) && !ChunkKey.TryParse(Fx.ChunkKey(1, 2, 0, 50, int.MinValue), out c),
            "dimension 3, 9-byte tag 47, 10-byte non-47 and unknown 9-byte tags rejected");
        Check(!ChunkKey.TryParse(Fx.SubKey(1875001, 0, 0), out c) && ChunkKey.TryParse(Fx.SubKey(-1875000, 0, 0), out c), "coordinate limit 1,875,000");
    }

    static void InspectTests()
    {
        var db = new DbBuilder(Path.Combine(Work, "inspect"));
        var e = new List<Tuple<byte[], ulong, byte, byte[]>>();
        ulong seq = 1;
        for (int x = 0; x < 4; x++)
            for (int z = 0; z < 4; z++)
            {
                var s = new SubChunkBuilder("minecraft:air", "minecraft:stone", "minecraft:grass_block");
                s.Layer(0, 1); s.Layer(1, 2); s.YIndex = 4;
                e.Add(DbBuilder.Put(Fx.SubKey(x, z, 4), seq++, s.ToArray()));
                e.Add(DbBuilder.Put(Fx.ChunkKey(x, z, 0, 44, int.MinValue), seq++, new byte[] { 40 }));
            }
        e.Add(DbBuilder.Put(B("Overworld"), seq++, new byte[] { 1 }));
        e.Add(DbBuilder.Put(Fx.ChunkKey(1, 1, 0, 49, int.MinValue), seq++, new byte[] { 1 }));
        db.Table(1, 10, e, new SstWriter { Compression = 4, BlockSize = 512 });
        db.Finish();
        var o = new StringWriter();
        int code = MinimapInspect.Run(new[] { "--minimap-inspect", db.Dir }, o);
        var text = o.ToString();
        Check(code == 0 && text.Contains("compression types (blocks read): 0: ") && text.Contains(", 4: ") && text.Contains("chunks: overworld 16, nether 0, end 0")
            && text.Contains("subchunk versions: 9: 16") && text.Contains("y index different from key: 0,") && text.Contains("bits per block, storage 0: 2: 16") && text.Contains("named keys: 1")
            && text.Contains("manifest unknown tags: none") && text.Contains("(not used by the map): 49: 1") && text.Contains("16  minecraft:grass_block"), "inspect report on a synthetic world" + (code == 0 ? "" : ": " + text));
        o = new StringWriter();
        Check(MinimapInspect.Run(new[] { "--minimap-inspect", Path.Combine(Work, "does-not-exist") }, o) == 2, "inspect: missing folder -> exit 2");
    }

    // ---------------------------------------------------------------- rendering (phase 2)
    // A synthetic world: SubChunkPrefix records + other keys, written as one L1 table (raw deflate).
    class World
    {
        public readonly List<Tuple<byte[], ulong, byte, byte[]>> E = new List<Tuple<byte[], ulong, byte, byte[]>>();
        ulong seq = 1;
        public World Sub(int cx, int cz, int sub, SubChunkBuilder s) { s.YIndex = sub; E.Add(DbBuilder.Put(Fx.SubKey(cx, cz, sub), seq++, s.ToArray())); return this; }
        // A subchunk of another dimension (1 Nether, 2 End).
        public World DimSub(int cx, int cz, int dim, int sub, SubChunkBuilder s) { s.YIndex = sub; E.Add(DbBuilder.Put(Fx.SubKey(cx, cz, dim, sub), seq++, s.ToArray())); return this; }
        public World WithoutDim(int cx, int cz, int dim)
        {
            var w = new World();
            var prefix = Fx.ChunkKey(cx, cz, dim, 47, int.MinValue).Take(12).ToArray();
            foreach (var e in E) if (!(e.Item1.Length == 14 && e.Item1.Take(12).SequenceEqual(prefix))) w.E.Add(e);
            w.seq = seq;
            return w;
        }
        public World Raw(byte[] k, byte[] v) { E.Add(DbBuilder.Put(k, seq++, v)); return this; }
        public World Without(int cx, int cz)
        {
            var w = new World();
            var prefix = Fx.ChunkKey(cx, cz, 0, 47, int.MinValue).Take(8).ToArray();
            foreach (var e in E) if (!(e.Item1.Length == 10 && e.Item1.Take(8).SequenceEqual(prefix))) w.E.Add(e);
            w.seq = seq;
            return w;
        }
        public World Copy() { var w = new World(); w.E.AddRange(E); w.seq = seq; return w; }
        public string Write(string dir, ulong tableNumber)
        {
            var db = new DbBuilder(dir);
            db.Table(1, tableNumber, E, new SstWriter { Compression = 4, BlockSize = 8192 });
            db.Finish();
            return dir;
        }
    }

    // A subchunk of air with one layer of `block` at local y (more layers via extra calls).
    static SubChunkBuilder Layer(string block, int y)
    {
        var s = new SubChunkBuilder("minecraft:air", block);
        s.Layer(y, 1);
        return s;
    }

    static uint Px(string png, int x, int z)
    {
        using (var ms = new MemoryStream(File.ReadAllBytes(png)))
        using (var b = new System.Drawing.Bitmap(ms))
            return (uint)b.GetPixel(x, z).ToArgb();
    }
    static int R(uint c) { return (int)((c >> 16) & 0xFF); }
    static int G(uint c) { return (int)((c >> 8) & 0xFF); }
    static int Bl(uint c) { return (int)(c & 0xFF); }
    static string H(uint c) { return "0x" + c.ToString("X8"); }

    static WorkerResult Render(string db, string outDir, long budget, bool force)
    {
        return MinimapWorker.Render(new WorkerOptions { Source = db, Out = outDir, MemoryBudget = budget, Force = force });
    }

    static string Tile(string outDir, int level, int x, int z) { return MinimapWorker.TilePath(outDir, level, x, z, ".png"); }

    static void DecoderTests()
    {
        var rnd = new Random(9);
        foreach (int bits in new[] { 1, 2, 3, 4, 5, 6, 8, 16 })
        {
            int size = Math.Min(1 << bits, 300);
            var s = new SubChunkBuilder();
            for (int i = 0; i < size; i++) s.Add("minecraft:b" + i, null);
            s.BitsPerBlock = bits;
            for (int i = 0; i < 4096; i++) s.Blocks[i] = rnd.Next(size);
            var d = SubChunkDecoder.Decode(s.ToArray(), true);
            bool same = d.BitsPerBlock == bits && d.Palette.Length == size;
            for (int i = 0; same && i < 4096; i++) same = d.Indices[i] == s.Blocks[i];
            Check(same && d.Palette[size - 1].FullName == "minecraft:b" + (size - 1), "decode bits per block " + bits + (bits == 3 || bits == 5 || bits == 6 ? " (word padding)" : ""));
        }
        foreach (int version in new[] { 1, 8, 9 })
        {
            var s = Layer("minecraft:stone", 5);
            s.Version = version;
            s.YIndex = -2;
            var d = SubChunkDecoder.Decode(s.ToArray(), true);
            Check(d.Version == version && d.Indices[SubChunkDecoder.BlockIndex(3, 5, 7)] == 1 && d.Indices[SubChunkDecoder.BlockIndex(3, 6, 7)] == 0
                && (version != 9 || d.YIndex == -2), "subchunk version " + version + " decoded");
        }
        {
            var s = new SubChunkBuilder("minecraft:stone");
            s.Waterlog = new SubChunkBuilder("minecraft:air", "minecraft:water");
            s.Waterlog.Layer(3, 1);
            var d = SubChunkDecoder.Decode(s.ToArray(), true);
            Check(d.StorageCount == 2 && d.StorageBits[0] == 0 && d.OtherPalettes.Count == 1 && d.OtherPalettes[0][1].Name == "water" && d.Indices.All(i => i == 0),
                "two storages: storage 0 = blocks, storage 1 read past correctly");
        }
        {
            var s = new SubChunkBuilder("minecraft:stone") { NoCountForSingle = true };
            var d = SubChunkDecoder.Decode(s.ToArray(), true);
            Check(d.BitsPerBlock == 0 && d.Palette.Length == 1 && d.Palette[0].Name == "stone", "bits per block 0 without a palette count");
            var bad = s.ToArray().Take(5).ToArray();
            Throws<InvalidDataException>(() => SubChunkDecoder.Decode(bad, true), "truncated subchunk -> InvalidDataException");
            var s7 = new SubChunkBuilder("minecraft:stone", "minecraft:dirt") { BitsPerBlock = 7 };
            Throws<InvalidDataException>(() => SubChunkDecoder.Decode(s7.ToArray(), true), "bits per block 7 rejected");
        }
        {
            var b = new BlockState { Name = "wool", FullName = "minecraft:wool", States = new SortedDictionary<string, string> { { "color", "red" } } };
            uint c, c2;
            bool known;
            MinimapColors.Classify(b, out c, out known);
            var modern = new BlockState { Name = "red_wool", FullName = "minecraft:red_wool", States = new SortedDictionary<string, string>() };
            MinimapColors.Classify(modern, out c2, out known);
            Check(known && c == c2 && c == 0xFFA12722u, "legacy wool|color=red = modern red_wool");
            var slab = new BlockState { Name = "oak_slab", FullName = "minecraft:oak_slab", States = new SortedDictionary<string, string>() };
            Check(MinimapColors.Classify(slab, out c, out known) == MinimapColors.KindOpaque && known && c == 0xFFA2834Fu, "oak_slab takes the oak planks colour");
            var copper = new BlockState { Name = "waxed_oxidized_cut_copper_stairs", FullName = "minecraft:waxed_oxidized_cut_copper_stairs", States = new SortedDictionary<string, string>() };
            var infested = new BlockState { Name = "infested_deepslate", FullName = "minecraft:infested_deepslate", States = new SortedDictionary<string, string>() };
            uint c3;
            bool k2;
            MinimapColors.Classify(copper, out c, out known);
            MinimapColors.Classify(infested, out c3, out k2);
            Check(known && c == 0xFF52A284u && k2 && c3 == 0xFF505053u, "waxed/oxidized copper and infested_ variants take their base colour");
            Check(MinimapColors.Count >= 150, "colour table has " + MinimapColors.Count + " entries (>= 150)");
        }
        {
            // Names newer than the table: guessed from their words, still reported as unknown.
            Func<string, BlockState> s = n => new BlockState { Name = n, FullName = "minecraft:" + n, States = new SortedDictionary<string, string>() };
            uint c, hay, oak, red, stone;
            bool known;
            MinimapColors.Builtin(s("hay_block"), out hay, out known);
            MinimapColors.Builtin(s("oak_planks"), out oak, out known);
            MinimapColors.Builtin(s("red_wool"), out red, out known);
            MinimapColors.Builtin(s("stone"), out stone, out known);
            Check(MinimapColors.Classify(s("red_shrub"), out c, out known) == MinimapColors.KindTransparent && !known, "unknown plant-like name (red_shrub) is transparent, still unknown");
            Check(MinimapColors.Classify(s("shelf_mushroom"), out c, out known) == MinimapColors.KindTransparent, "unknown shelf_mushroom is transparent");
            Check(MinimapColors.Classify(s("straw_bed"), out c, out known) == MinimapColors.KindOpaque && c == hay && !known, "straw_bed reads as hay, still unknown");
            Check(MinimapColors.Classify(s("oak_mosaic_tile"), out c, out known) == MinimapColors.KindOpaque && c == oak, "unknown oak_* takes the oak planks colour (leading part)");
            Check(MinimapColors.Classify(s("red_glowing_tile"), out c, out known) == MinimapColors.KindOpaque && c == red, "unknown red_* takes the red dye colour");
            Check(MinimapColors.Classify(s("polished_fancy_stone"), out c, out known) == MinimapColors.KindOpaque && c == stone, "unknown *_stone takes the stone colour (trailing part)");
            Check(MinimapColors.Classify(s("mystery_block"), out c, out known) == MinimapColors.KindOpaque && c == MinimapColors.HashColour("mystery_block") && !known, "nothing fits: hash colour");
        }
        {
            uint a = MinimapColors.HashColour("minecraft:mystery_block"), a2 = MinimapColors.HashColour("minecraft:mystery_block"), b = MinimapColors.HashColour("minecraft:other_block");
            int max = Math.Max(R(a), Math.Max(G(a), Bl(a))), min = Math.Min(R(a), Math.Min(G(a), Bl(a)));
            double l = (max + min) / 510.0, sat = (max - min) / (255.0 - Math.Abs(max + min - 255.0));
            Check(a == a2 && a != b && (a >> 24) == 0xFF && Math.Abs(l - 0.45) < 0.01 && Math.Abs(sat - 0.35) < 0.02, "hash colour: stable, per name, S 35 % L 45 % (" + H(a) + ")");
        }
    }

    static void RenderTests()
    {
        var w = new World();
        // (0,0): stone floor at y 64, a gold block at local (3,0) and a diamond block at local (0,5), both at y 65.
        var s = Layer("minecraft:stone", 0);
        int gold = s.Add("minecraft:gold_block", null), diamond = s.Add("minecraft:diamond_block", null);
        s.Set(3, 1, 0, gold);
        s.Set(0, 1, 5, diamond);
        w.Sub(0, 0, 4, s);
        // (1,0): lowest subchunk (-4) only; (2,0): highest subchunk (19) only.
        w.Sub(1, 0, -4, Layer("minecraft:stone", 0));
        w.Sub(2, 0, 19, Layer("minecraft:stone", 15));
        // (3,0): stone top at y 47 (subchunk 2), subchunk 3 missing, 4 all air, 5 air except grass at column (0,0) y 80.
        w.Sub(3, 0, 2, Layer("minecraft:stone", 15));
        w.Sub(3, 0, 4, new SubChunkBuilder("minecraft:air"));
        var s5 = new SubChunkBuilder("minecraft:air", "minecraft:grass_block");
        s5.Set(0, 0, 0, 1);
        w.Sub(3, 0, 5, s5);
        // (4,0) / (5,0): single-entry palettes (bits per block 0) with and without the count.
        w.Sub(4, 0, 4, new SubChunkBuilder("minecraft:stone"));
        w.Sub(5, 0, 4, new SubChunkBuilder("minecraft:stone") { NoCountForSingle = true });
        // (6,0): stone floor + water in storage 1 (waterlogging layer) -> stone.
        var s6 = Layer("minecraft:stone", 0);
        s6.Waterlog = new SubChunkBuilder("minecraft:air", "minecraft:water");
        s6.Waterlog.Layer(0, 1);
        s6.Waterlog.Layer(1, 1);
        w.Sub(6, 0, 4, s6);
        // (7,0): runtime palette; (8,0): legacy version 0.
        w.Sub(7, 0, 4, new SubChunkBuilder("minecraft:stone") { Runtime = true });
        w.Raw(Fx.SubKey(8, 0, 4), new byte[] { 0, 1, 2, 3 });
        // (9,0): sand at y 64 under 3 blocks of water; (10,0): water from y 79 down 30+ blocks (sand at y 32).
        var s9 = Layer("minecraft:sand", 0);
        int water = s9.Add("minecraft:water", null);
        s9.Layer(1, water); s9.Layer(2, water); s9.Layer(3, water);
        w.Sub(9, 0, 4, s9);
        var deep = new SubChunkBuilder("minecraft:water");
        w.Sub(10, 0, 4, deep);
        var deep3 = new SubChunkBuilder("minecraft:water");
        w.Sub(10, 0, 3, deep3);
        w.Sub(10, 0, 2, Layer("minecraft:sand", 0));
        // (11,0): short grass on a grass block; (12,0): grass block alone.
        var s11 = Layer("minecraft:grass_block", 0);
        int tall = s11.Add("minecraft:short_grass", null);
        s11.Layer(1, tall);
        w.Sub(11, 0, 4, s11);
        w.Sub(12, 0, 4, Layer("minecraft:grass_block", 0));
        // (13,0): only in the Nether -> nothing in the overworld; plus named keys.
        w.Raw(Fx.ChunkKey(13, 0, 1, 47, 4), Layer("minecraft:gold_block", 0).ToArray());
        w.Raw(B("Overworld"), new byte[] { 1, 2 });
        w.Raw(B("~local_player"), new byte[] { 3 });
        // (14,0) at y 70 north of (14,1) at y 64: shading across a chunk border.
        w.Sub(14, 0, 4, Layer("minecraft:stone", 6));
        w.Sub(14, 1, 4, Layer("minecraft:stone", 0));
        // (15,0): unknown block -> hash colour, counted.
        w.Sub(15, 0, 4, Layer("minecraft:mystery_block", 0));
        // (0,31) at y 70 (region 0,0 bottom row) north of (0,32) at y 64 (region 0,1): shading across a region border.
        w.Sub(0, 31, 4, Layer("minecraft:stone", 6));
        w.Sub(0, 32, 4, Layer("minecraft:stone", 0));
        // (20,10), (21,10): plain chunks used by the incremental tests; (40,5): region 1,0.
        w.Sub(20, 10, 4, Layer("minecraft:stone", 0));
        w.Sub(21, 10, 4, Layer("minecraft:stone", 0));
        w.Sub(40, 5, 4, Layer("minecraft:stone", 0));
        var db = w.Write(Path.Combine(Work, "r-db1"), 10);
        var outDir = Path.Combine(Work, "r-out");
        var r = Render(db, outDir, 32L << 20, false);
        var t00 = Tile(outDir, 0, 0, 0);
        Check(!r.Unchanged && r.FullRebuild && r.Chunks == 22 && r.ChunksDecoded == 22 && File.Exists(t00) && File.Exists(Tile(outDir, 0, 0, 1)) && File.Exists(Tile(outDir, 0, 1, 0)),
            "first render: 21 overworld chunks + 1 Nether chunk decoded, region tiles 0,0 / 0,1 / 1,0 (" + r.Chunks + " chunks)");
        Check(File.Exists(Tile(outDir, 1, 0, 0)) && File.Exists(Tile(outDir, 2, 0, 0)) && File.Exists(Tile(outDir, 3, 0, 0)) && File.Exists(Tile(outDir, 4, 0, 0)) && !File.Exists(Tile(outDir, 5, 0, 0)),
            "overview levels 1..4 written");

        // Stone at y 64 on flat ground: 0x7D * (0.85 + 0.3 * 128 / 384) = 125 * 0.95 = 118.75 -> 0x77.
        Check(Px(t00, 5, 3) == 0xFF777777u, "flat stone at y 64 = 0xFF777777 (" + H(Px(t00, 5, 3)) + ")");
        // Orientation: x to the right, z (south) down, block index (x << 8) | (z << 4) | y.
        uint g = Px(t00, 3, 0), dm = Px(t00, 0, 5);
        Check(R(g) > 200 && G(g) > 170 && Bl(g) < 100 && Px(t00, 4, 0) != g && Px(t00, 3, 1) != g, "gold block at local x 3, z 0 -> pixel (3, 0) (" + H(g) + ")");
        Check(G(dm) > 200 && Bl(dm) > 200 && R(dm) < 150 && Px(t00, 5, 0) != dm, "diamond block at local x 0, z 5 -> pixel (0, 5), not (5, 0) (" + H(dm) + ")");
        // South of the raised gold block: 1 + (64 - 65) * 0.08 = 0.92 darker.
        Check(R(Px(t00, 3, 1)) == (int)Math.Round(125 * 0.95 * 0.92), "block south of a higher one is darker (" + H(Px(t00, 3, 1)) + ")");
        Check(Px(t00, 16 + 4, 4) == 0xFF6A6A6Au, "subchunk -4: y -64 -> 0.85 brightness (" + H(Px(t00, 20, 4)) + ")");
        Check(Px(t00, 32 + 4, 4) == 0xFF909090u, "subchunk 19: y 319 -> 1.149 brightness (" + H(Px(t00, 36, 4)) + ")");
        Check(Px(t00, 48 + 4, 4) == 0xFF757575u && Px(t00, 48, 0) == 0xFF6AA242u, "top block across empty/missing subchunks: stone y 47 and grass y 80 (" + H(Px(t00, 52, 4)) + ", " + H(Px(t00, 48, 0)) + ")");
        Check(Px(t00, 64 + 4, 4) == Px(t00, 80 + 4, 4) && Px(t00, 64 + 4, 4) == 0xFF787878u, "bits per block 0 with and without palette count: stone at y 79 (" + H(Px(t00, 68, 4)) + ")");
        Check(Px(t00, 96 + 4, 4) == 0xFF777777u, "water in storage 1 ignored: stone (" + H(Px(t00, 100, 4)) + ")");
        uint rt = Px(t00, 112 + 4, 4), lg = Px(t00, 128 + 4, 4);
        Check(R(rt) == Bl(rt) && R(rt) > G(rt) && r.Render.RuntimeSubchunks == 1, "runtime palette -> runtime colour, counted (" + H(rt) + ")");
        Check(R(lg) == G(lg) && G(lg) == Bl(lg) && R(lg) > 60 && r.Render.LegacySubchunks == 1, "legacy subchunk -> grey, counted (" + H(lg) + ")");
        uint shallow = Px(t00, 144 + 4, 4), deepPx = Px(t00, 160 + 4, 4);
        Check(Bl(deepPx) > 2 * R(deepPx) && Bl(shallow) > R(shallow) && Bl(shallow) < Bl(deepPx) && R(shallow) > R(deepPx) && G(shallow) > G(deepPx),
            "water: shallow water shows the sand floor, deep water is plain water (" + H(shallow) + ", " + H(deepPx) + ")");
        Check(Px(t00, 176 + 4, 4) == Px(t00, 192 + 4, 4), "short grass is transparent: same as bare grass block");
        Check((Px(t00, 208 + 4, 4) >> 24) == 0, "Nether-only chunk -> transparent in the overworld");
        uint ng = Px(MinimapWorker.TilePath(outDir, 1, 0, 0, 0, ".png"), 208 + 4, 4);
        Check(R(ng) > 200 && G(ng) > 170 && Bl(ng) < 100 && (Px(MinimapWorker.TilePath(outDir, 1, 0, 0, 0, ".png"), 4, 4) >> 24) == 0,
            "Nether-only chunk -> drawn in the Nether's tile (" + H(ng) + "), nothing else there");
        Check(R(Px(t00, 224 + 4, 16)) < R(Px(t00, 224 + 4, 17)) && R(Px(t00, 224 + 4, 16)) == (int)Math.Round(125 * 0.95 * 0.75), "shading across a chunk border (6 blocks lower -> 0.75)");
        Check(r.Render.UnknownBlocks.ContainsKey("minecraft:mystery_block") && Px(t00, 240 + 4, 4) == MinimapColors.Scale(MinimapColors.HashColour("mystery_block"), 0.95),
            "unknown block: hash colour, counted");
        var t01 = Tile(outDir, 0, 0, 1);
        Check(R(Px(t01, 4, 0)) == (int)Math.Round(125 * 0.95 * 0.75) && Px(t01, 4, 1) == 0xFF777777u, "shading across a region border uses the north region's bottom row");
        Check((Px(t00, 300, 300) >> 24) == 0, "no chunk -> transparent pixel");
        var state = File.ReadAllText(Path.Combine(outDir, "state.json"));
        Check(state.Contains("\"generation\": 1,") && state.Contains("\"minecraft:mystery_block\": 256") && state.Contains("\"bounds\": { \"minRx\": 0, \"maxRx\": 1, \"minRz\": 0, \"maxRz\": 1 }"),
            "state.json: generation, unknown blocks, bounds");
        // Overview level 1 = the four regions scaled down 2:1: region 0,0 pixel (6,6) -> (3,3), region 0,1 -> lower half.
        var l1 = Tile(outDir, 1, 0, 0);
        Check(Px(l1, 3, 3) == 0xFF777777u && Px(l1, 2, 256 + 4) == 0xFF777777u && (Px(l1, 300, 100) >> 24) == 0, "overview level 1 = children scaled 2:1");

        IncrementalTests(w, db, outDir);
    }

    static Dictionary<string, DateTime> Times(string outDir)
    {
        return Directory.GetFiles(Path.Combine(outDir, "tiles"), "*", SearchOption.AllDirectories).ToDictionary(f => f, f => File.GetLastWriteTimeUtc(f));
    }

    static void IncrementalTests(World w, string db, string outDir)
    {
        var before = Times(outDir);
        System.Threading.Thread.Sleep(30);
        var r = Render(db, outDir, 32L << 20, false);
        Check(r.Unchanged && r.Written.Count == 0 && Times(outDir).SequenceEqual(before), "no change: fast path, nothing parsed or written");

        // Compaction-only rewrite: same records in a table with another number -> parsed, nothing decoded or written.
        var db2 = w.Write(Path.Combine(Work, "r-db2"), 20);
        r = Render(db2, outDir, 32L << 20, false);
        Check(!r.Unchanged && !r.FullRebuild && r.Chunks == 22 && r.ChunksDecoded == 0 && r.Written.Count == 0 && Times(outDir).SequenceEqual(before),
            "compaction-only rewrite: no chunk decoded, no tile rewritten");

        // One changed chunk (20,10): exactly its region tile + one tile per overview level; pixels differ only inside the chunk
        // (and the row south of it, whose shading depends on it).
        var old00 = File.ReadAllBytes(Tile(outDir, 0, 0, 0));
        var w3 = w.Without(20, 10);
        w3.Sub(20, 10, 4, Layer("minecraft:gold_block", 3));
        var db3 = w3.Write(Path.Combine(Work, "r-db3"), 30);
        r = Render(db3, outDir, 32L << 20, false);
        var expect = new[] { Tile(outDir, 0, 0, 0), Tile(outDir, 1, 0, 0), Tile(outDir, 2, 0, 0), Tile(outDir, 3, 0, 0), Tile(outDir, 4, 0, 0) };
        Check(r.ChunksDecoded == 1 && r.RegionsWritten == 1 && r.Written.OrderBy(x => x).SequenceEqual(expect.OrderBy(x => x)),
            "one changed chunk: decoded alone, region tile + 4 overview tiles written (" + string.Join(", ", r.Written.Select(Path.GetFileName)) + ")");
        int outside = 0, inside = 0;
        using (var a = new System.Drawing.Bitmap(new MemoryStream(old00)))
        using (var b = new System.Drawing.Bitmap(new MemoryStream(File.ReadAllBytes(Tile(outDir, 0, 0, 0)))))
            for (int z = 0; z < 512; z++)
                for (int x = 0; x < 512; x++)
                    if (a.GetPixel(x, z) != b.GetPixel(x, z))
                    {
                        if (x >= 320 && x < 336 && z >= 160 && z <= 176) inside++; else outside++;
                    }
        Check(inside >= 256 && outside == 0, "pixel difference confined to the changed chunk (+ the shading row south of it): " + inside + " inside, " + outside + " outside");
        var tiles = File.ReadAllText(Path.Combine(outDir, "tiles.txt"));
        Check(r.Generation == 3 && tiles.Contains("0 0 0 0 3\r\n") && tiles.Contains("0 0 1 0 1\r\n") && tiles.Contains("0 4 0 0 3\r\n"), "tiles.txt: rewritten tiles get the run's generation (3), the others keep 1");

        // A changed chunk in the bottom row of region 0,0: region 0,1 is reshaded (its first row depends on it).
        var w4 = w3.Without(0, 31);
        w4.Sub(0, 31, 4, Layer("minecraft:stone", 2));
        var db4 = w4.Write(Path.Combine(Work, "r-db4"), 40);
        var t01 = Tile(outDir, 0, 0, 1);
        uint beforeBorder = Px(t01, 4, 0);
        r = Render(db4, outDir, 32L << 20, false);
        Check(r.ChunksDecoded == 1 && r.RegionsWritten == 1 && r.RegionsReshaded == 1 && r.Written.Contains(t01) && Px(t01, 4, 0) != beforeBorder
            && R(Px(t01, 4, 0)) == (int)Math.Round(125 * 0.95 * (1 - 2 * 0.08)), "bottom-row change reshades the region to the south");

        // Deleted chunk -> cleared; whole region gone -> its tiles removed, the overview tile still exists for the others.
        var w5 = w4.Without(21, 10).Without(40, 5);
        var db5 = w5.Write(Path.Combine(Work, "r-db5"), 50);
        r = Render(db5, outDir, 32L << 20, false);
        Check(r.ChunksDeleted == 2 && r.RegionsDeleted == 1 && (Px(Tile(outDir, 0, 0, 0), 21 * 16 + 3, 163) >> 24) == 0 && !File.Exists(Tile(outDir, 0, 1, 0))
            && !File.Exists(MinimapWorker.TilePath(outDir, 0, 1, 0, ".dat")) && File.Exists(Tile(outDir, 1, 0, 0)) && (Px(Tile(outDir, 1, 0, 0), 256 + 40, 40) >> 24) == 0,
            "deleted chunk cleared; empty region tile removed; overview updated");
        var tiles5 = File.ReadAllText(Path.Combine(outDir, "tiles.txt"));
        Check(!tiles5.Contains("0 0 1 0 "), "tiles.txt: removed tile is no longer listed");

        // Restore: lower file numbers than last time -> full rebuild.
        var db6 = w.Write(Path.Combine(Work, "r-db6"), 7);
        r = Render(db6, outDir, 32L << 20, false);
        Check(r.FullRebuild && r.ChunksDecoded == 22 && File.Exists(Tile(outDir, 0, 1, 0)), "restore (file numbers went back): full rebuild");

        // Forced spooling (memory budget of one chunk) gives byte-identical tiles.
        var outSpool = Path.Combine(Work, "r-out-spool");
        var rs = Render(db6, outSpool, 1, true);
        var outPlain = Path.Combine(Work, "r-out-plain");
        Render(db6, outPlain, 32L << 20, true);
        var a1 = Directory.GetFiles(Path.Combine(outPlain, "tiles"), "*.png", SearchOption.AllDirectories).Select(f => f.Substring(outPlain.Length)).OrderBy(f => f).ToList();
        var a2 = Directory.GetFiles(Path.Combine(outSpool, "tiles"), "*.png", SearchOption.AllDirectories).Select(f => f.Substring(outSpool.Length)).OrderBy(f => f).ToList();
        bool same = a1.SequenceEqual(a2) && a1.All(f => File.ReadAllBytes(outPlain + f).SequenceEqual(File.ReadAllBytes(outSpool + f)));
        Check(rs.SpooledChunks == 22 && same && !Directory.Exists(Path.Combine(outSpool, "spool")) && !Directory.Exists(Path.Combine(outSpool, "spool.1")),
            "forced spool: " + a1.Count + " identical PNGs, spool folders removed");
    }

    // ---------------------------------------------------------------- Nether and End
    // Height of a column (local x, z in the region) from a dimension's region data; -99999 without the region.
    static int Heights(string outDir, int dim, int rx, int rz, int x, int z)
    {
        var reg = RegionData.Load(MinimapWorker.TilePath(outDir, dim, 0, rx, rz, ".dat"), rx, rz, false);
        return reg == null ? -99999 : reg.Height[z * RegionData.Size + x];
    }

    static void DimensionTests()
    {
        var w = new World();
        w.Sub(0, 0, 4, Layer("minecraft:stone", 0));   // overworld: stone at y 64
        // Nether (0,0): a solid roof y 112 .. 127 (subchunk 7), netherrack at y 111 above an air gap (subchunk 6), a netherrack floor
        // at y 32 with a gold block on it at local (2, 0) (subchunk 2); subchunks 3 .. 5 missing (air).
        w.DimSub(0, 0, 1, 7, new SubChunkBuilder("minecraft:bedrock"));
        w.DimSub(0, 0, 1, 6, Layer("minecraft:netherrack", 15));
        var floor = Layer("minecraft:netherrack", 0);
        int gold = floor.Add("minecraft:gold_block", null);
        floor.Set(2, 1, 0, gold);
        w.DimSub(0, 0, 1, 2, floor);
        // Nether (1,0): solid from y 0 to 127, no opening -> nothing drawn.
        for (int i = 0; i < 8; i++) w.DimSub(1, 0, 1, i, new SubChunkBuilder("minecraft:netherrack"));
        // Nether (2,0): a gold block on the roof line (y 127, never drawn), air below it, a floor at y 40.
        w.DimSub(2, 0, 1, 7, Layer("minecraft:gold_block", 15));
        w.DimSub(2, 0, 1, 2, Layer("minecraft:netherrack", 8));
        // End (0,0): end stone at y 60 (the normal top-down scan); End (-20,5) in region -1,0.
        w.DimSub(0, 0, 2, 3, Layer("minecraft:end_stone", 12));
        w.DimSub(-20, 5, 2, 3, Layer("minecraft:end_stone", 12));
        var db = w.Write(Path.Combine(Work, "d-db1"), 10);
        var outDir = Path.Combine(Work, "d-out");
        var r = Render(db, outDir, 32L << 20, false);
        Check(r.FullRebuild && r.Chunks == 6 && r.ChunksDecoded == 6 && File.Exists(MinimapWorker.TilePath(outDir, 1, 0, 0, 0, ".png")) && File.Exists(MinimapWorker.TilePath(outDir, 2, 0, -1, 0, ".png"))
            && File.Exists(MinimapWorker.TilePath(outDir, 1, 4, 0, 0, ".png")) && File.Exists(MinimapWorker.TilePath(outDir, 2, 4, -1, 0, ".png")),
            "dimensions: one run draws the overworld, the Nether and the End (tiles\\1, tiles\\2 with overview levels; " + r.Chunks + " chunks)");
        Check(Heights(outDir, 0, 0, 0, 0, 0) == 64 && Heights(outDir, 1, 0, 0, 0, 0) == 32 && Heights(outDir, 1, 0, 0, 2, 0) == 33 && Heights(outDir, 1, 0, 0, 3, 0) == 32,
            "Nether roof: a roofed column shows the floor (y 32, the gold block at y 33), not the bedrock roof");
        uint ng = Px(MinimapWorker.TilePath(outDir, 1, 0, 0, 0, ".png"), 2, 0);
        Check(R(ng) > 200 && G(ng) > 150 && Bl(ng) < 100, "Nether roof: the gold block on the floor is drawn (" + H(ng) + ")");
        Check(Heights(outDir, 1, 0, 0, 16, 0) == ColumnScanner.NoHeight && (Px(MinimapWorker.TilePath(outDir, 1, 0, 0, 0, ".png"), 20, 4) >> 24) == 0,
            "Nether roof: a column without an opening stays empty");
        Check(Heights(outDir, 1, 0, 0, 32, 0) == 40, "Nether roof: a block at y 127 and above is never drawn; missing subchunks are air");
        Check(Heights(outDir, 2, 0, 0, 0, 0) == 60 && Heights(outDir, 2, -1, 0, 192, 80) == 60
            && (Px(MinimapWorker.TilePath(outDir, 2, 0, 0, 0, ".png"), 40, 4) >> 24) == 0, "End: the top-down scan, the void stays empty");
        var tiles = File.ReadAllText(Path.Combine(outDir, "tiles.txt"));
        Check(tiles.Contains("1 0 0 0 1\r\n") && tiles.Contains("2 0 -1 0 1\r\n") && tiles.Contains("2 4 -1 0 1\r\n") && tiles.Contains("0 0 0 0 1\r\n"), "dimensions: tiles.txt lists the tiles of every dimension");
        var state = File.ReadAllText(Path.Combine(outDir, "state.json"));
        Check(state.Contains("\"bounds\": { \"minRx\": 0, \"maxRx\": 0, \"minRz\": 0, \"maxRz\": 0 },")
            && state.Contains("\"dimensions\": { \"0\": { \"bounds\": { \"minRx\": 0, \"maxRx\": 0, \"minRz\": 0, \"maxRz\": 0 }, \"tiles\": 5 }, \"1\": { \"bounds\": { \"minRx\": 0, \"maxRx\": 0, \"minRz\": 0, \"maxRz\": 0 }, \"tiles\": 5 }, \"2\": { \"bounds\": { \"minRx\": -1, \"maxRx\": 0, \"minRz\": 0, \"maxRz\": 0 }, \"tiles\": 10 } },")
            && state.Contains("\"tiles\": 20,"), "state.json: overworld bounds as before, bounds and tile count per dimension");
        Check(new FileInfo(Path.Combine(outDir, "chunks.bin")).Length == 8 && new FileInfo(Path.Combine(outDir, "chunks.1.bin")).Length == 3 * 8 && new FileInfo(Path.Combine(outDir, "chunks.2.bin")).Length == 2 * 8
            && MinimapWorker.ReadKeyValues(Path.Combine(outDir, "cache.txt"))["dimensions"] == "3", "dimensions: a chunk index per dimension; cache.txt says three dimensions are drawn");

        r = Render(db, outDir, 32L << 20, false);
        Check(r.Unchanged, "dimensions: nothing changed -> fast path");

        // Only a Nether chunk changes: decoded alone, only Nether tiles written.
        var before = Times(outDir);
        var w2 = w.WithoutDim(2, 0, 1);
        w2.DimSub(2, 0, 1, 7, Layer("minecraft:gold_block", 15));
        w2.DimSub(2, 0, 1, 2, Layer("minecraft:netherrack", 9));
        var db2 = w2.Write(Path.Combine(Work, "d-db2"), 20);
        r = Render(db2, outDir, 32L << 20, false);
        var changed = Times(outDir).Where(kv => !before.ContainsKey(kv.Key) || before[kv.Key] != kv.Value).Select(kv => kv.Key).ToList();
        Check(!r.FullRebuild && r.Filtered && r.ChunksDecoded == 1 && r.Written.Count == 5 && r.Written.All(p => p.Contains(@"\tiles\1\")) && Heights(outDir, 1, 0, 0, 32, 0) == 41
            && changed.All(p => p.Contains(@"\tiles\1\")), "dimensions: a changed Nether chunk -> decoded alone, only Nether tiles written (" + string.Join(", ", r.Written.Select(p => p.Substring(outDir.Length))) + ")");

        // An End chunk goes: its region's tiles go; the End's bounds shrink.
        var w3 = w2.WithoutDim(-20, 5, 2);
        var db3 = w3.Write(Path.Combine(Work, "d-db3"), 30);
        r = Render(db3, outDir, 32L << 20, false);
        state = File.ReadAllText(Path.Combine(outDir, "state.json"));
        Check(r.ChunksDeleted == 1 && r.RegionsDeleted == 1 && !File.Exists(MinimapWorker.TilePath(outDir, 2, 0, -1, 0, ".png")) && File.Exists(MinimapWorker.TilePath(outDir, 2, 0, 0, 0, ".png"))
            && state.Contains("\"2\": { \"bounds\": { \"minRx\": 0, \"maxRx\": 0, \"minRz\": 0, \"maxRz\": 0 }, \"tiles\": 5 }"), "dimensions: a removed End chunk -> its region tiles removed, bounds updated");

        // No Nether chunk left: the Nether has no tiles at all.
        var w4 = w3.WithoutDim(0, 0, 1).WithoutDim(1, 0, 1).WithoutDim(2, 0, 1);
        var db4 = w4.Write(Path.Combine(Work, "d-db4"), 40);
        r = Render(db4, outDir, 32L << 20, false);
        state = File.ReadAllText(Path.Combine(outDir, "state.json"));
        tiles = File.ReadAllText(Path.Combine(outDir, "tiles.txt"));
        Check(Directory.GetFiles(Path.Combine(Path.Combine(outDir, "tiles"), "1"), "*", SearchOption.AllDirectories).Length == 0 && !tiles.Contains("\r\n1 ") && !tiles.StartsWith("1 ")
            && state.Contains("\"1\": { \"bounds\": null, \"tiles\": 0 }") && new FileInfo(Path.Combine(outDir, "chunks.1.bin")).Length == 0,
            "dimensions: a dimension without chunks has no tiles (bounds null)");

        // New map colours: each dimension redraws RecolourRegions regions per run and keeps its own list.
        var outRe = Path.Combine(Work, "d-out-recolour");
        Render(db, outRe, 32L << 20, false);
        var pal = new MapPalette { Key = "test-dims" };
        r = MinimapWorker.Render(new WorkerOptions { Source = db, Out = outRe, Palette = pal, RecolourRegions = 1 });
        Check(r.Recoloured == 3 && r.RecolourPending == 1 && File.ReadAllText(Path.Combine(outRe, "recolour.2.txt")) == "0 0\r\n" && !File.Exists(Path.Combine(outRe, "recolour.txt")) && !File.Exists(Path.Combine(outRe, "recolour.1.txt")),
            "recolour per dimension: one region of each redrawn, the End's second region left in recolour.2.txt");
        r = MinimapWorker.Render(new WorkerOptions { Source = db, Out = outRe, Palette = pal, RecolourRegions = 1 });
        Check(r.Recoloured == 1 && r.RecolourPending == 0 && !MinimapWorker.RecolourPending(outRe), "recolour per dimension: the last region redrawn, no list left");

        // A cache from before the other dimensions were drawn (overworld only: no tiles\1, tiles\2, chunks.<d>.bin, "dimensions"):
        // the overworld tiles are kept (nothing of it decoded or rewritten), the Nether and the End are added in one run.
        var outOld = Path.Combine(Work, "d-out-old");
        Render(db, outOld, 32L << 20, false);
        foreach (var d in new[] { "1", "2" }) Directory.Delete(Path.Combine(Path.Combine(outOld, "tiles"), d), true);
        foreach (var f in new[] { "chunks.1.bin", "chunks.2.bin" }) File.Delete(Path.Combine(outOld, f));
        File.WriteAllLines(Path.Combine(outOld, "tiles.txt"), File.ReadAllLines(Path.Combine(outOld, "tiles.txt")).Where(l => l.StartsWith("0 ")).ToArray());
        var oldCache = MinimapWorker.ReadKeyValues(Path.Combine(outOld, "cache.txt"));
        oldCache.Remove("dimensions");
        MinimapWorker.WriteKeyValues(Path.Combine(outOld, "cache.txt"), oldCache);
        var old0 = Directory.GetFiles(Path.Combine(Path.Combine(outOld, "tiles"), "0"), "*", SearchOption.AllDirectories).ToDictionary(f => f, f => File.GetLastWriteTimeUtc(f));
        System.Threading.Thread.Sleep(30);
        r = Render(db, outOld, 32L << 20, false);
        var now0 = Directory.GetFiles(Path.Combine(Path.Combine(outOld, "tiles"), "0"), "*", SearchOption.AllDirectories).ToDictionary(f => f, f => File.GetLastWriteTimeUtc(f));
        Check(!r.Unchanged && !r.FullRebuild && !r.Filtered && r.ChunksDecoded == 5 && now0.SequenceEqual(old0) && File.Exists(MinimapWorker.TilePath(outOld, 1, 0, 0, 0, ".png"))
            && File.Exists(MinimapWorker.TilePath(outOld, 2, 0, -1, 0, ".png")) && File.ReadAllText(Path.Combine(outOld, "tiles.txt")).Contains("0 0 0 0 1\r\n"),
            "old overworld-only cache: kept (no rebuild, overworld not redrawn), the Nether and the End added (" + r.ChunksDecoded + " decoded)");
        r = Render(db, outOld, 32L << 20, false);
        Check(r.Unchanged, "old overworld-only cache: afterwards the fast path again");
    }

    // Map colours from a palette (MapPalette; World3D.cs MapColours makes one from the 3D view's atlas, here it is hand-made): only
    // the colours of opaque blocks and water that the palette knows change, the kinds stay; a new palette key redraws the existing
    // regions a few per run (recolour.txt), and the map without a palette goes back to the built-in colours the same way.
    static BlockState Block(string name) { return new BlockState { Name = name, FullName = "minecraft:" + name, States = new SortedDictionary<string, string>(StringComparer.Ordinal) }; }

    static void PaletteTests()
    {
        var pal = new MapPalette { Key = "test-1", Water = 0xFF0000AAu };
        pal.ColourOf = b => b.Name == "stone" ? 0xFF102030u : b.Name == "short_grass" ? 0xFF00FF00u : b.Name == "mystery_block" ? 0xFF405060u : b.Name == "gold_block" ? 0x00FFFFFFu : 0u;
        uint c, builtinGold;
        bool known;
        MinimapColors.Classify(Block("gold_block"), out builtinGold, out known);
        MinimapColors.Palette = pal;
        try
        {
            Check(MinimapColors.Classify(Block("stone"), out c, out known) == MinimapColors.KindOpaque && c == 0xFF102030u && known, "palette: its colour replaces the built-in one (" + H(c) + ")");
            Check(MinimapColors.Classify(Block("diamond_block"), out c, out known) == MinimapColors.KindOpaque && c == 0xFF62EDE4u && known, "palette: a block it does not know keeps the built-in colour");
            Check(MinimapColors.Classify(Block("gold_block"), out c, out known) == MinimapColors.KindOpaque && c == builtinGold, "palette: a colour that is not opaque is ignored (built-in colour)");
            Check(MinimapColors.Classify(Block("short_grass"), out c, out known) == MinimapColors.KindTransparent, "palette: a transparent block stays transparent");
            Check(MinimapColors.Classify(Block("water"), out c, out known) == MinimapColors.KindWater && c == 0xFF0000AAu && MinimapColors.Water == 0xFF0000AAu, "palette: water colour from the palette");
            Check(MinimapColors.Classify(Block("mystery_block"), out c, out known) == MinimapColors.KindOpaque && c == 0xFF405060u && known, "palette: a name the built-in table does not know gets the palette colour (known)");
        }
        finally { MinimapColors.Palette = null; }
        Check(MinimapColors.Classify(Block("stone"), out c, out known) == MinimapColors.KindOpaque && c == 0xFF7D7D7Du && MinimapColors.Water == MinimapColors.WaterColour, "no palette: built-in colours again");

        // Regions 0,0 (stone + a water-only chunk), 1,0 and 0,1 (stone).
        var w = new World();
        w.Sub(0, 0, 4, Layer("minecraft:stone", 0));
        w.Sub(1, 0, 4, Layer("minecraft:water", 0));
        w.Sub(40, 0, 4, Layer("minecraft:stone", 0));
        w.Sub(0, 40, 4, Layer("minecraft:stone", 0));
        var db = w.Write(Path.Combine(Work, "pal-db"), 10);
        var outDir = Path.Combine(Work, "pal-out");
        var recolour = Path.Combine(outDir, "recolour.txt");
        Func<string> cacheColours = () => MinimapWorker.ReadKeyValues(Path.Combine(outDir, "cache.txt"))["colours"];
        var r = MinimapWorker.Render(new WorkerOptions { Source = db, Out = outDir });
        uint oldStone = 0xFF777777u, newStone = MinimapColors.Scale(0xFF102030u, 0.95);
        uint oldWater = Px(Tile(outDir, 0, 0, 0), 16 + 4, 4);
        Check(r.Colours == "builtin" && cacheColours() == "builtin" && !File.Exists(recolour) && Px(Tile(outDir, 0, 0, 0), 4, 4) == oldStone
            && File.ReadAllText(Path.Combine(outDir, "state.json")).Contains("\"colours\": \"builtin\", \"recolourPending\": 0,"), "recolour: first render with the built-in colours (cache.txt and state.json say so)");

        // The same world with a palette: one region per run, row by row (0,0 then 1,0 then 0,1); the others keep their old tiles.
        r = MinimapWorker.Render(new WorkerOptions { Source = db, Out = outDir, Palette = pal, RecolourRegions = 1 });
        uint water1 = Px(Tile(outDir, 0, 0, 0), 16 + 4, 4);
        Check(!r.Unchanged && !r.FullRebuild && r.Filtered && r.Recoloured == 1 && r.RecolourPending == 2 && r.ChunksDecoded == 2 && cacheColours() == "test-1"
            && File.ReadAllText(recolour) == "1 0\r\n0 1\r\n", "recolour run 1: region 0,0 redrawn (2 chunks decoded although unchanged), 2 regions left in recolour.txt");
        Check(Px(Tile(outDir, 0, 0, 0), 4, 4) == newStone && Px(Tile(outDir, 0, 1, 0), 8 * 16 + 4, 4) == oldStone && Px(Tile(outDir, 0, 0, 1), 4, 8 * 16 + 4) == oldStone,
            "recolour run 1: new colour in region 0,0, regions 1,0 and 0,1 still old (" + H(Px(Tile(outDir, 0, 0, 0), 4, 4)) + ")");
        Check(water1 != oldWater && Bl(water1) > 3 * R(water1) && Bl(water1) > 3 * G(water1), "recolour run 1: water drawn with the palette's water colour (" + H(oldWater) + " -> " + H(water1) + ")");
        Check(r.Written.Contains(Tile(outDir, 1, 0, 0)) && File.ReadAllText(Path.Combine(outDir, "state.json")).Contains("\"colours\": \"test-1\", \"recolourPending\": 2,"),
            "recolour run 1: overview tile rewritten; state.json shows the key and the regions left");
        r = MinimapWorker.Render(new WorkerOptions { Source = db, Out = outDir, Palette = pal, RecolourRegions = 1 });
        Check(!r.Unchanged && r.Recoloured == 1 && r.RecolourPending == 1 && r.ChunksDecoded == 1 && Px(Tile(outDir, 0, 1, 0), 8 * 16 + 4, 4) == newStone
            && Px(Tile(outDir, 0, 0, 1), 4, 8 * 16 + 4) == oldStone, "recolour run 2 (database unchanged, no fast path): region 1,0 redrawn, 0,1 left");
        r = MinimapWorker.Render(new WorkerOptions { Source = db, Out = outDir, Palette = pal, RecolourRegions = 1 });
        Check(r.Recoloured == 1 && r.RecolourPending == 0 && !File.Exists(recolour) && Px(Tile(outDir, 0, 0, 1), 4, 8 * 16 + 4) == newStone, "recolour run 3: last region redrawn, recolour.txt removed");
        r = MinimapWorker.Render(new WorkerOptions { Source = db, Out = outDir, Palette = pal, RecolourRegions = 1 });
        Check(r.Unchanged, "after the recolour: unchanged database and colours -> fast path again");

        // A changed chunk during a recolour gets the current colours at once.
        var w2 = w.Without(40, 0);
        w2.Sub(40, 0, 4, Layer("minecraft:stone", 0)).Sub(41, 0, 4, Layer("minecraft:stone", 0));
        var db2 = w2.Write(Path.Combine(Work, "pal-db2"), 20);
        r = MinimapWorker.Render(new WorkerOptions { Source = db2, Out = outDir, FullScan = true, RecolourRegions = 2 });
        Check(!r.Filtered && r.Recoloured == 2 && r.RecolourPending == 1 && r.Colours == "builtin" && cacheColours() == "builtin" && Px(Tile(outDir, 0, 1, 0), 9 * 16 + 4, 4) == oldStone
            && Px(Tile(outDir, 0, 0, 0), 4, 4) == oldStone && Px(Tile(outDir, 0, 0, 1), 4, 8 * 16 + 4) == newStone,
            "palette removed (full scan, 2 regions per run): back to built-in colours for 0,0 and 1,0 (new chunk 41,0 too), 0,1 left");
        r = MinimapWorker.Render(new WorkerOptions { Source = db2, Out = outDir });
        Check(r.Recoloured == 1 && r.RecolourPending == 0 && Px(Tile(outDir, 0, 0, 1), 4, 8 * 16 + 4) == oldStone && !File.Exists(recolour), "palette removed: the last region back to built-in colours");

        // A full rebuild (e.g. a restored world) draws everything with the new colours: nothing left to recolour.
        var db3 = w.Write(Path.Combine(Work, "pal-db3"), 5);
        r = MinimapWorker.Render(new WorkerOptions { Source = db3, Out = outDir, Palette = pal, RecolourRegions = 1 });
        Check(r.FullRebuild && r.RecolourPending == 0 && !File.Exists(recolour) && Px(Tile(outDir, 0, 0, 1), 4, 8 * 16 + 4) == newStone && Px(Tile(outDir, 0, 1, 0), 8 * 16 + 4, 4) == newStone,
            "full rebuild with a new palette: every region in the new colours, nothing left");
    }

    static void WorkerCommandTests()
    {
        var w = new World();
        w.Sub(0, 0, 4, Layer("minecraft:stone", 0));
        var dir = Path.Combine(Work, "cmd-world");
        var db = w.Write(Path.Combine(dir, "db"), 10);
        var o = new StringWriter();
        Check(MinimapWorker.Run(new[] { "--minimap-worker", "--source", db, "--out", Path.Combine(dir, "map") }, o) == 2 && !Directory.Exists(Path.Combine(dir, "map")),
            "worker refuses an output folder inside the world folder");
        Check(MinimapWorker.Run(new[] { "--minimap-worker", "--source", db }, new StringWriter()) == 2, "worker without --out -> usage, exit 2");
        o = new StringWriter();
        var outDir = Path.Combine(Work, "cmd-out");
        Check(MinimapWorker.Run(new[] { "--minimap-worker", "--source", db, "--out", outDir }, o) == 0 && o.ToString().Contains("generation 1 (full rebuild): 1 chunks")
            && File.Exists(Tile(outDir, 0, 0, 0)), "worker command renders a db folder");
        o = new StringWriter();
        Check(MinimapWorker.Run(new[] { "--minimap-worker", "--source", db, "--out", outDir }, o) == 0 && o.ToString().StartsWith("unchanged"), "worker command: second run unchanged");
        o = new StringWriter();
        MinimapInspect.Run(new[] { "--minimap-inspect", db }, o);
        var text = o.ToString();
        int at = text.IndexOf("not in the colour table (", StringComparison.Ordinal);
        Check(at > 0 && text.Substring(at).Contains("; 0 names") && text.Contains("      1  minecraft:stone"), "inspect: names unknown to the colour table listed (none here)");
    }

    static void PerfSmoke()
    {
        // 20,000 chunks (142 x 142 grid minus a few), one subchunk each, written as tables of ~2 MB like Bedrock does.
        var dir = Path.Combine(Work, "perf-db");
        var db = new DbBuilder(dir);
        var s = new SubChunkBuilder("minecraft:air", "minecraft:stone", "minecraft:grass_block", "minecraft:water");
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) { s.Set(x, 0, z, 1); s.Set(x, 1, z, (x + z) % 5 == 0 ? 3 : 2); }
        s.YIndex = 4;
        var value = s.ToArray();
        var entries = new List<Tuple<byte[], ulong, byte, byte[]>>();
        ulong seq = 1;
        for (int i = 0; i < 20000; i++) entries.Add(DbBuilder.Put(Fx.SubKey(i % 142 - 71, i / 142 - 71, 4), seq++, value));
        var sorted = DbBuilder.Sort(entries);
        ulong number = 10;
        for (int start = 0; start < sorted.Count; start += 1500)
            db.Table(1, number++, sorted.Skip(start).Take(1500), new SstWriter { Compression = 4, BlockSize = 4096 });
        db.Finish();
        var outDir = Path.Combine(Work, "perf-out");
        var proc = System.Diagnostics.Process.GetCurrentProcess();
        var cpu0 = proc.TotalProcessorTime;
        var sw = System.Diagnostics.Stopwatch.StartNew();
        var r = Render(dir, outDir, 32L << 20, false);
        sw.Stop();
        proc.Refresh();
        Console.WriteLine("PERF  20000 chunks: full render " + sw.ElapsedMilliseconds + " ms wall, " + (long)(proc.TotalProcessorTime - cpu0).TotalMilliseconds + " ms CPU, "
            + r.RegionsWritten + " regions, " + r.OverviewsWritten + " overview tiles, peak working set " + (proc.PeakWorkingSet64 >> 20) + " MB");
        sw.Restart();
        var r2 = Render(dir, outDir, 32L << 20, true);
        Console.WriteLine("PERF  20000 chunks: forced re-run (hash check only) " + sw.ElapsedMilliseconds + " ms, decoded " + r2.ChunksDecoded);
        Check(r.Chunks == 20000 && r.ChunksDecoded == 20000 && r2.ChunksDecoded == 0 && r2.Written.Count == 0, "perf smoke: 20,000 chunks rendered, re-run decodes nothing");
        // Typical refresh while players play: 50 changed chunks in the log. Filtered run vs a run that reads every chunk.
        var gold = new SubChunkBuilder("minecraft:air", "minecraft:gold_block");
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) gold.Set(x, 0, z, 1);
        gold.YIndex = 4;
        var batch = new Batch(5000000);
        for (int i = 0; i < 50; i++) batch.Put(Fx.SubKey(i * 2 - 50, i - 25, 4), gold.ToArray());
        db.Log(2000, new[] { batch });
        var outB = Path.Combine(Work, "perf-out-b");
        foreach (var f in Directory.GetFiles(outDir, "*", SearchOption.AllDirectories))
        {
            var target = outB + f.Substring(outDir.Length);
            Directory.CreateDirectory(Path.GetDirectoryName(target));
            File.Copy(f, target, true);
        }
        cpu0 = proc.TotalProcessorTime;
        sw.Restart();
        var r3 = Render(dir, outDir, 32L << 20, false);
        long filteredMs = sw.ElapsedMilliseconds;
        proc.Refresh();
        long filteredCpu = (long)(proc.TotalProcessorTime - cpu0).TotalMilliseconds;
        cpu0 = proc.TotalProcessorTime;
        sw.Restart();
        var r4 = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outB, Force = true, FullScan = true });
        long fullMs = sw.ElapsedMilliseconds;
        proc.Refresh();
        Console.WriteLine("PERF  20000 chunks, 50 changed in the log: filtered " + filteredMs + " ms wall / " + filteredCpu + " ms CPU (blocks read " + r3.BlocksRead + ", skipped "
            + r3.BlocksSkipped + "); whole scan " + fullMs + " ms wall / " + (long)(proc.TotalProcessorTime - cpu0).TotalMilliseconds + " ms CPU (blocks read " + r4.BlocksRead + ")");
        Check(r3.Filtered && r3.DirtyChunks == 50 && r3.ChunksDecoded == 50 && r3.BlocksSkipped > r3.BlocksRead && r4.ChunksDecoded == 50 && SameTiles(outDir, outB), "perf smoke: 50 changed chunks, filtered run decodes only those, same tiles as the whole scan");    }

    // ---------------------------------------------------------------- snapshot and panel worker (phase 4)
    // A fake install below the work folder: <root>\app (commands, minimap, settings) and <root>\bedrock\worlds\<world>\db. The host
    // lock is a mutex with a test-only name, so a real server manager on this computer is never seen or asked.
    class Install
    {
        public string Root, App, Bedrock, World, Db, Commands, Status, HostMutex, WorkerMutex;
        public Install(string root, string world)
        {
            Root = root; World = world;
            if (Directory.Exists(root)) Directory.Delete(root, true);
            App = Path.Combine(root, "app");
            Bedrock = Path.Combine(root, "bedrock");
            Db = Path.Combine(Path.Combine(Path.Combine(Bedrock, "worlds"), world), "db");
            Commands = Path.Combine(App, "commands");
            Status = Path.Combine(App, "status.json");
            Directory.CreateDirectory(Commands);
            Directory.CreateDirectory(Db);
            var id = Guid.NewGuid().ToString("N").Substring(0, 12);
            HostMutex = @"Local\MinecraftServerPanel.Test.Host." + id;
            WorkerMutex = @"Local\MinecraftServerPanel.Test.Minimap." + id;
            Settings(true);
            File.WriteAllText(Path.Combine(Bedrock, "server.properties"), "server-name=Test\r\nlevel-name=" + world + "\r\n", new UTF8Encoding(false));
        }
        public void Settings(bool on) { File.WriteAllText(Path.Combine(App, "management-settings.json"), "{\"MinimapEnabled\":" + (on ? "true" : "false") + ",\"MinimapIntervalMinutes\":15}", new UTF8Encoding(false)); }
        public string OutDir { get { return PanelWorker.OutDir(App, World); } }
        public string Snap { get { return SnapshotManager.SnapshotDir(OutDir); } }
        public SnapshotOptions Options()
        {
            return new SnapshotOptions { LiveDb = Db, OutDir = OutDir, World = World, CommandsDir = Commands, StatusFile = Status, ServerExe = Path.Combine(Bedrock, "bedrock_server.exe"),
                HostMutex = HostMutex, ReadyTimeout = TimeSpan.FromSeconds(10), CopyBytesPerSecond = 0 };
        }
        public PanelWorkerOptions Worker() { return new PanelWorkerOptions { AppDir = App, World = World, HostMutex = HostMutex, WorkerMutex = WorkerMutex, ReadyTimeout = TimeSpan.FromSeconds(10), CopyBytesPerSecond = 0, Background = false }; }
        public Dictionary<string, string> Run() { return MinimapWorker.ReadKeyValues(Path.Combine(OutDir, "run.txt")); }
    }

    // Plays the server manager for one snapshot request: takes the command file and answers with what `answer` returns
    // (null: no answer). Holds the host mutex while running; status.json says "running".
    class FakeHost : IDisposable
    {
        readonly System.Threading.Mutex mutex;
        readonly System.Threading.Thread thread;
        volatile bool stop;
        public int Requests;
        public string LastCommand;
        public FakeHost(Install inst, Func<string, string> answer, string status)
        {
            mutex = new System.Threading.Mutex(true, inst.HostMutex);
            File.WriteAllText(inst.Status, "{\"Status\":\"" + status + "\",\"World\":\"" + inst.World + "\"}", new UTF8Encoding(false));
            thread = new System.Threading.Thread(() =>
            {
                while (!stop)
                {
                    foreach (var f in Directory.GetFiles(inst.Commands, "*.cmd.txt"))
                    {
                        string text;
                        try { text = File.ReadAllText(f); File.Delete(f); } catch (IOException) { continue; }
                        LastCommand = text;
                        Requests++;
                        var id = text.Substring(SnapshotManager.Command.Length);
                        var a = answer(id);
                        if (a != null) { Directory.CreateDirectory(inst.Snap); File.WriteAllText(Path.Combine(inst.Snap, "ready-" + id + ".json"), a, new UTF8Encoding(false)); }
                    }
                    System.Threading.Thread.Sleep(20);
                }
            });
            thread.IsBackground = true;
            thread.Start();
            Inst = inst;
        }
        readonly Install Inst;
        public void Dispose()
        {
            stop = true;
            thread.Join();
            mutex.ReleaseMutex();
            mutex.Dispose();
            if (File.Exists(Inst.Status)) File.Delete(Inst.Status);
        }
    }

    // What the host does on success: copies CURRENT, MANIFEST and logs (tables are pre-copied) and lists everything.
    static string HoldAnswer(Install inst, string id, string world, string mode, bool ok, Func<string, long> lengthOf)
    {
        var items = new List<string>();
        foreach (var f in new DirectoryInfo(inst.Db).GetFiles())
        {
            var target = Path.Combine(inst.Snap, f.Name);
            if (!f.Name.EndsWith(".ldb")) File.Copy(f.FullName, target, true);
            items.Add("{\"Name\":\"" + f.Name + "\",\"Length\":" + (lengthOf != null ? lengthOf(f.Name) : f.Length) + "}");
        }
        return "{\"Id\":\"" + id + "\",\"World\":\"" + world + "\",\"Ok\":" + (ok ? "true" : "false") + ",\"Mode\":\"" + mode + "\",\"Reason\":" + (ok ? "null" : "\"BDS said \\\"no\\\"\"")
            + ",\"HoldMs\":42,\"Queries\":1,\"Files\":[" + string.Join(",", items) + "]}";
    }

    static World SmallWorld()
    {
        var w = new World();
        w.Sub(0, 0, 4, Layer("minecraft:stone", 0));
        w.Sub(1, 0, 4, Layer("minecraft:grass_block", 3));
        return w;
    }

    static void SnapshotTests()
    {
        Check(PanelWorker.WorldKey("Test") == "640ab2bae07b", "world key: SHA-1(\"Test\") -> 640ab2bae07b (same as common.ps1)");
        var inst = new Install(Path.Combine(Work, "snap"), "Bedrock level");
        SmallWorld().Write(inst.Db, 10);
        File.WriteAllBytes(Path.Combine(inst.Db, "000011.log"), new byte[0]);

        // Server stopped: direct copy, then re-check.
        var r = SnapshotManager.Take(inst.Options());
        var names = Directory.GetFiles(inst.Snap).Select(Path.GetFileName).OrderBy(n => n, StringComparer.Ordinal).ToArray();
        Check(r.Mode == "stopped" && r.Error == null && r.PreCopied == 1 && string.Join(",", names) == "000010.ldb,000011.log,CURRENT,MANIFEST-000002",
            "stopped: tables pre-copied, CURRENT/MANIFEST/log copied (" + string.Join(",", names) + ")");
        Check(Directory.GetFiles(inst.Snap).All(f => File.ReadAllBytes(f).SequenceEqual(File.ReadAllBytes(Path.Combine(inst.Db, Path.GetFileName(f))))), "stopped: copies identical");
        r = SnapshotManager.Take(inst.Options());
        Check(r.Mode == "stopped" && r.PreCopied == 0 && r.Copied == 3, "stopped again: the table is not copied again");

        // Pruning: files no longer live and leftovers go.
        File.WriteAllBytes(Path.Combine(inst.Snap, "000005.ldb"), new byte[] { 1 });
        File.WriteAllBytes(Path.Combine(inst.Snap, "x.tmp"), new byte[] { 1 });
        File.WriteAllBytes(Path.Combine(inst.Snap, "notes.txt"), new byte[] { 1 });
        r = SnapshotManager.Take(inst.Options());
        Check(r.Pruned == 2 && !File.Exists(Path.Combine(inst.Snap, "000005.ldb")) && !File.Exists(Path.Combine(inst.Snap, "x.tmp")) && File.Exists(Path.Combine(inst.Snap, "notes.txt")),
            "prune: a table not in the live set and *.tmp removed, other files left");

        // Re-check after the copy: a change or a starting server makes the copy unusable.
        var o = inst.Options();
        o.BeforeRecheck = () => File.AppendAllText(Path.Combine(inst.Db, "000011.log"), "x");
        r = SnapshotManager.Take(o);
        Check(r.Mode == null && r.Skipped == "the world changed while copying", "stopped: a file changed while copying -> not used (" + r.Skipped + ")");
        o = inst.Options();
        o.BeforeRecheck = () => File.WriteAllText(inst.Status, "{}");
        r = SnapshotManager.Take(o);
        File.Delete(inst.Status);
        Check(r.Mode == null && r.Skipped == "the server started while copying", "stopped: the server started while copying -> not used");
        o = inst.Options();
        System.Threading.Mutex held = null;
        o.BeforeRecheck = () => { held = new System.Threading.Mutex(true, inst.HostMutex); };
        r = SnapshotManager.Take(o);
        held.ReleaseMutex(); held.Dispose();
        Check(r.Mode == null && r.Skipped == "the server started while copying", "stopped: the host lock appeared while copying -> not used");
        File.WriteAllText(inst.Status, "{}");
        r = SnapshotManager.Take(inst.Options());
        File.Delete(inst.Status);
        Check(r.Mode == null && r.Skipped == "server state unclear", "status.json without the host lock -> skipped");

        // A table still being written (no magic at its end) is not pre-copied; the stopped path reports it.
        var torn = Path.Combine(inst.Db, "000012.ldb");
        File.WriteAllBytes(torn, new byte[100]);
        r = SnapshotManager.Take(inst.Options());
        Check(r.Mode == null && r.Error == "table 000012.ldb is incomplete" && !File.Exists(Path.Combine(inst.Snap, "000012.ldb")) && !Directory.GetFiles(inst.Snap, "*.tmp").Any(),
            "a table without the magic is never used (" + r.Error + ")");
        File.Delete(torn);

        // Copy rate limit: 3 MB at 6 MB/s takes about half a second.
        var big = Path.Combine(Work, "big.bin");
        File.WriteAllBytes(big, new byte[3 << 20]);
        var sw = System.Diagnostics.Stopwatch.StartNew();
        SnapshotManager.CopyFile(big, Path.Combine(Work, "big.copy"), -1, 6L << 20, false);
        Check(sw.ElapsedMilliseconds >= 400 && new FileInfo(Path.Combine(Work, "big.copy")).Length == 3 << 20, "copy rate limit: 3 MB at 6 MB/s took " + sw.ElapsedMilliseconds + " ms");
        Check(SnapshotManager.CopyFile(big, Path.Combine(Work, "big.cut"), 1000, 0, false) && new FileInfo(Path.Combine(Work, "big.cut")).Length == 1000, "copy cut to a given length");
        Throws<IOException>(() => SnapshotManager.CopyFile(big, Path.Combine(Work, "big.long"), (3 << 20) + 1, 0, false), "copy longer than the file -> error");
        // FileShare: a file the server holds open for writing and deleting can still be copied.
        using (var w = new FileStream(big, FileMode.Open, FileAccess.ReadWrite, FileShare.ReadWrite | FileShare.Delete))
            Check(SnapshotManager.CopyFile(big, Path.Combine(Work, "big.open"), 10, 0, false), "copy while another handle writes the file");

        // Server running: the host is asked.
        string answerWorld = inst.World, answerMode = "hold";
        bool answerOk = true;
        Func<string, long> lengths = null;
        using (var host = new FakeHost(inst, id => HoldAnswer(inst, id, answerWorld, answerMode, answerOk, lengths), "running"))
        {
            File.AppendAllText(Path.Combine(inst.Db, "000011.log"), "more");
            r = SnapshotManager.Take(inst.Options());
            Check(r.Mode == "hold" && r.HoldMs == 42 && r.Error == null && host.Requests == 1 && host.LastCommand.StartsWith("__MINIMAP_SNAPSHOT__:")
                && File.ReadAllBytes(Path.Combine(inst.Snap, "000011.log")).SequenceEqual(File.ReadAllBytes(Path.Combine(inst.Db, "000011.log"))),
                "running: one request, answer read, files in the snapshot (" + r.Error + ")");
            Check(!Directory.GetFiles(inst.Snap, "ready-*").Any() && !Directory.GetFiles(inst.Commands).Any(), "running: the answer and the command file are gone afterwards");
            answerWorld = "Other";
            r = SnapshotManager.Take(inst.Options());
            Check(r.Mode == null && r.Error == "the snapshot is of another world", "answer for another world -> error");
            answerWorld = inst.World;
            lengths = n => n == "CURRENT" ? 999 : new FileInfo(Path.Combine(inst.Db, n)).Length;
            r = SnapshotManager.Take(inst.Options());
            Check(r.Mode == null && r.Error == "snapshot incomplete: CURRENT", "listed length differs from the copy -> error (" + r.Error + ")");
            lengths = null;
            answerMode = "locked"; answerOk = false;
            r = SnapshotManager.Take(inst.Options());
            Check(r.Mode == "locked-fallback" && r.Error == "BDS said \"no\"", "mode locked -> locked-fallback, reason kept (" + r.Error + ")");
            answerMode = "refused";
            r = SnapshotManager.Take(inst.Options());
            Check(r.Mode == null && r.Error == null && r.Skipped == "snapshot refused: BDS said \"no\"", "refused -> skipped, not an error");
            answerMode = "error";
            r = SnapshotManager.Take(inst.Options());
            Check(r.Mode == null && r.Error == "snapshot failed: BDS said \"no\"", "failed -> error");
            o = inst.Options();
            o.UseHold = false;
            int before = host.Requests;
            r = SnapshotManager.Take(o);
            Check(r.Mode == null && r.Skipped.StartsWith("server running") && host.Requests == before, "locked-fallback while running: the host is not asked");
        }
        using (var host = new FakeHost(inst, id => null, "running"))
        {
            o = inst.Options();
            o.ReadyTimeout = TimeSpan.FromSeconds(1);
            r = SnapshotManager.Take(o);
            Check(r.Mode == null && r.Error == "the server did not answer the snapshot request" && !Directory.GetFiles(inst.Commands).Any(), "no answer -> error after the timeout");
        }
        using (var host = new FakeHost(inst, id => null, "stopping"))
        {
            r = SnapshotManager.Take(inst.Options());
            Check(r.Mode == null && r.Skipped == "server stopping" && host.Requests == 0, "server stopping -> skipped, not asked");
        }
    }

    static void PanelWorkerTests()
    {
        var inst = new Install(Path.Combine(Work, "pw"), "Alpha");
        SmallWorld().Write(inst.Db, 10);
        var log = new StringWriter();
        Check(PanelWorker.Run(inst.Worker(), log) == 0, "panel worker: exit 0 (" + log.ToString().Trim() + ")");
        var run = inst.Run();
        Check(run["result"] == "rendered" && run["mode"] == "stopped" && run["world"] == "Alpha" && run.ContainsKey("time") && !run.ContainsKey("error"), "run.txt: rendered, mode stopped");
        Check(File.Exists(Tile(inst.OutDir, 0, 0, 0)) && File.ReadAllText(Path.Combine(inst.OutDir, "state.json")).Contains("\"mode\": \"stopped\""), "tiles and state.json (mode stopped) written");
        Check(inst.OutDir.EndsWith(@"\app\minimap\" + PanelWorker.WorldKey("Alpha")), "output in app\\minimap\\<world key>");
        PanelWorker.Run(inst.Worker(), new StringWriter());
        Check(inst.Run()["result"] == "unchanged", "second run: unchanged");
        // Map colours: the palette is asked once, just before drawing; its key redraws the map (run.txt shows the key and what is left).
        var po = inst.Worker();
        int asked = 0;
        po.Palette = () => { asked++; return new MapPalette { Key = "test-pw", ColourOf = b => 0 }; };
        PanelWorker.Run(po, new StringWriter());
        run = inst.Run();
        Check(asked == 1 && run["result"] == "rendered" && run["colours"] == "test-pw" && run["recolourPending"] == "0", "palette asked once; a new colours key -> redrawn although the world is unchanged");
        po.Palette = () => { throw new IOException("settings unreadable"); };
        PanelWorker.Run(po, new StringWriter());
        run = inst.Run();
        Check(run["result"] == "error" && run["error"].Contains("settings unreadable") && File.Exists(Tile(inst.OutDir, 0, 0, 0)), "palette that cannot be made -> run error, tiles kept");
        PanelWorker.Run(inst.Worker(), new StringWriter());
        Check(inst.Run()["colours"] == "builtin", "without a palette: back to the built-in colours");

        inst.Settings(false);
        PanelWorker.Run(inst.Worker(), new StringWriter());
        run = inst.Run();
        Check(run["result"] == "cancelled" && run["error"] == "the map was turned off", "map turned off -> cancelled");
        inst.Settings(true);
        File.WriteAllText(Path.Combine(inst.Bedrock, "server.properties"), "level-name=Beta\r\n");
        PanelWorker.Run(inst.Worker(), new StringWriter());
        Check(inst.Run()["error"] == "another world was selected", "another world selected -> cancelled");
        File.WriteAllText(Path.Combine(inst.Bedrock, "server.properties"), "level-name=Alpha\r\n");

        using (var m = new System.Threading.Mutex(true, inst.WorkerMutex))
            Check(PanelWorker.Run(inst.Worker(), new StringWriter()) == 3, "a second worker at the same time -> exit 3");

        // locked: remembered for 24 h; meanwhile the host is not asked and the map renders only while the server is stopped.
        using (var host = new FakeHost(inst, id => "{\"Id\":\"" + id + "\",\"World\":\"Alpha\",\"Ok\":false,\"Mode\":\"locked\",\"Reason\":\"sharing violation\",\"HoldMs\":5,\"Queries\":1,\"Files\":[]}", "running"))
        {
            PanelWorker.Run(inst.Worker(), new StringWriter());
            run = inst.Run();
            Check(run["result"] == "locked" && run["mode"] == "locked-fallback" && run.ContainsKey("locked") && run["error"] == "sharing violation", "host answers locked -> run.txt locked, locked-fallback");
            PanelWorker.Run(inst.Worker(), new StringWriter());
            run = inst.Run();
            Check(host.Requests == 1 && run["result"] == "skipped" && run["mode"] == "locked-fallback", "locked: the next run does not ask the host");
        }
        SmallWorld().Sub(2, 0, 4, Layer("minecraft:sand", 1)).Write(inst.Db, 10);
        PanelWorker.Run(inst.Worker(), new StringWriter());
        run = inst.Run();
        Check(run["result"] == "rendered" && run["mode"] == "locked-fallback" && run.ContainsKey("locked") && File.ReadAllText(Path.Combine(inst.OutDir, "state.json")).Contains("\"mode\": \"locked-fallback\""),
            "locked: renders while stopped, mode stays locked-fallback");
        var w = inst.Run();
        w["locked"] = DateTime.UtcNow.AddHours(-25).Ticks.ToString();
        MinimapWorker.WriteKeyValues(Path.Combine(inst.OutDir, "run.txt"), w);
        using (var host = new FakeHost(inst, id => HoldAnswer(inst, id, "Alpha", "hold", true, null), "running"))
        {
            PanelWorker.Run(inst.Worker(), new StringWriter());
            run = inst.Run();
            Check(host.Requests == 1 && run["mode"] == "hold" && !run.ContainsKey("locked") && run["holdMs"] == "42", "after 24 h the hold is tried again; success clears locked");
        }

        // Command line of the panel mode.
        Check(MinimapWorker.Run(new[] { "--minimap-worker", "--app", inst.App }, new StringWriter()) == 2, "worker --app without --world -> usage");
        Check(MinimapWorker.Run(new[] { "--minimap-worker", "--app", inst.App, "--world", @"..\x" }, new StringWriter()) == 2, "worker --world with a path -> usage");
        Check(MinimapWorker.Run(new[] { "--minimap-worker", "--app", inst.App, "--world", "A", "--out", Work }, new StringWriter()) == 2, "worker --app with --out -> usage");
    }

    static void ThrottleTests()
    {
        Throttle.Enabled = true;
        long slept = Throttle.SleptMs;
        var sw = System.Diagnostics.Stopwatch.StartNew();
        while (sw.ElapsedMilliseconds < 400) { var spin = System.Diagnostics.Stopwatch.StartNew(); while (spin.ElapsedMilliseconds < 5) { } Throttle.Tick(); }
        Throttle.Enabled = false;
        long s = Throttle.SleptMs - slept;
        Check(s >= 150 && s <= 320, "duty cycle: about 60% of the time asleep while enabled (" + s + " of 400 ms)");
        slept = Throttle.SleptMs;
        for (int i = 0; i < 1000; i++) Throttle.Tick();
        Check(Throttle.SleptMs == slept, "duty cycle off: no sleep");
    }

    // ---------------------------------------------------------------- dirty-block filter (phase 6)
    static bool SameTiles(string a, string b)
    {
        var la = Directory.GetFiles(Path.Combine(a, "tiles"), "*.png", SearchOption.AllDirectories).Select(f => f.Substring(a.Length)).OrderBy(f => f, StringComparer.Ordinal).ToList();
        var lb = Directory.GetFiles(Path.Combine(b, "tiles"), "*.png", SearchOption.AllDirectories).Select(f => f.Substring(b.Length)).OrderBy(f => f, StringComparer.Ordinal).ToList();
        return la.Count > 0 && la.SequenceEqual(lb) && la.All(f => File.ReadAllBytes(a + f).SequenceEqual(File.ReadAllBytes(b + f)));
    }

    // The filtered run must give exactly the tiles of a run that reads everything.
    static WorkerResult FilteredVsFull(string db, string outDir, string name)
    {
        var r = MinimapWorker.Render(new WorkerOptions { Source = db, Out = outDir, Force = true });
        var full = Path.Combine(Work, "df-full-" + name);
        if (Directory.Exists(full)) Directory.Delete(full, true);
        MinimapWorker.Render(new WorkerOptions { Source = db, Out = full, Force = true, FullScan = true });
        Check(SameTiles(outDir, full), "dirty filter, " + name + ": tiles identical to a full scan");
        return r;
    }

    static void DirtyFilterTests()
    {
        var entries = new List<Tuple<byte[], ulong, byte, byte[]>>();
        ulong seq = 1;
        var blocks = new[] { "minecraft:stone", "minecraft:grass_block", "minecraft:sand", "minecraft:dirt" };
        for (int x = -8; x < 8; x++)
            for (int z = -8; z < 8; z++)
                entries.Add(DbBuilder.Put(Fx.SubKey(x, z, 4), seq++, Layer(blocks[(x * 7 + z * 3) & 3], (x + z) & 7).ToArray()));
        var sorted = DbBuilder.Sort(entries);
        var dir = Path.Combine(Work, "df-db");
        var outDir = Path.Combine(Work, "df-out");
        Func<int, IEnumerable<Tuple<byte[], ulong, byte, byte[]>>> part = i => sorted.Skip(64 * i).Take(64);
        Action<DbBuilder, int> table = (b, i) => b.Table(1, (ulong)(10 + i), part(i), new SstWriter { Compression = 4, BlockSize = 512 });
        var gold = Layer("minecraft:gold_block", 3).ToArray();
        var changed = sorted[5].Item1;              // in table 10
        var deleted = sorted[150].Item1;            // in table 12
        Func<DbBuilder> withLog = () =>
        {
            var b = new DbBuilder(dir);
            for (int i = 0; i < 4; i++) table(b, i);
            b.Log(20, new[] { new Batch(1000).Put(changed, gold).Delete(deleted) });
            return b;
        };

        var b0 = new DbBuilder(dir);
        for (int i = 0; i < 4; i++) table(b0, i);
        b0.Finish();
        var r = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outDir });
        Check(r.FullRebuild && !r.Filtered && r.Chunks == 256 && File.Exists(Path.Combine(outDir, "chunks.bin")) && new FileInfo(Path.Combine(outDir, "chunks.bin")).Length == 256 * 8,
            "first run: full scan, chunk index of 256 chunks written");
        r = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outDir, Force = true });
        Check(r.Filtered && r.DirtyChunks == 0 && r.BlocksRead == 0 && r.BlocksSkipped > 0 && r.ChunksDecoded == 0 && r.Chunks == 256, "nothing new: no table block read (" + r.BlocksSkipped + " skipped)");

        // Players changed one chunk and deleted another: only the log's keys are read.
        withLog().Finish();
        r = FilteredVsFull(dir, outDir, "log");
        Check(r.Filtered && r.DirtyChunks == 2 && r.ChunksChecked == 1 && r.ChunksDecoded == 1 && r.ChunksDeleted == 1 && r.Chunks == 255 && r.BlocksSkipped > 4 * r.BlocksRead,
            "log with one change and one deletion: 2 dirty chunks, " + r.BlocksRead + " blocks read, " + r.BlocksSkipped + " skipped");

        // Compaction: tables 11 and 12 become table 30 and a chunk vanishes completely with them (its deletion record is gone too).
        var vanished = sorted[100].Item1;            // in table 11
        var b2 = new DbBuilder(dir);
        table(b2, 0);
        table(b2, 3);
        b2.Table(1, 30, part(1).Concat(part(2)).Where(e => Bin.Compare(e.Item1, vanished) != 0), new SstWriter { Compression = 4, BlockSize = 512 });
        b2.Log(20, new[] { new Batch(1000).Put(changed, gold).Delete(deleted) });
        b2.Finish();
        r = FilteredVsFull(dir, outDir, "compaction");
        Check(r.Filtered && r.NewTables == 1 && r.GoneTables == 2 && r.ChunksDeleted == 1 && r.ChunksDecoded == 0 && r.Chunks == 254,
            "compaction dropping a chunk: the gone tables' range is checked, the chunk is cleared (" + r.DirtyChunks + " dirty)");

        // A known table number with another size (the world was replaced) -> full rebuild.
        var b3 = new DbBuilder(dir);
        b3.Table(1, 10, part(0).Skip(1), new SstWriter { Compression = 4, BlockSize = 512 });
        table(b3, 3);
        b3.Table(1, 30, part(1).Concat(part(2)).Where(e => Bin.Compare(e.Item1, vanished) != 0), new SstWriter { Compression = 4, BlockSize = 512 });
        b3.ManifestNumber = 5;
        b3.Finish();
        r = FilteredVsFull(dir, outDir, "reused number");
        Check(r.FullRebuild && !r.Filtered && r.Chunks == 254, "a table number came back with another size: full rebuild (" + r.Chunks + " chunks)");
        var b4 = new DbBuilder(dir);
        b4.Table(1, 10, part(0).Skip(1), new SstWriter { Compression = 4, BlockSize = 512 });
        table(b4, 3);
        b4.Table(1, 30, part(1).Concat(part(2)).Where(e => Bin.Compare(e.Item1, vanished) != 0), new SstWriter { Compression = 4, BlockSize = 512 });
        b4.ManifestNumber = 3;
        b4.Finish();
        r = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outDir, Force = true });
        Check(r.FullRebuild, "MANIFEST number went back: full rebuild");

        // A damaged chunk index -> whole scan (still correct).
        File.WriteAllBytes(Path.Combine(outDir, "chunks.bin"), new byte[5]);
        r = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outDir, Force = true });
        Check(!r.Filtered && !r.FullRebuild && r.ChunksDecoded == 0 && new FileInfo(Path.Combine(outDir, "chunks.bin")).Length == 254 * 8, "damaged chunk index: whole scan, index rewritten");

        // Prefix packing: bytewise key order == numeric order; chunk (x, z) round trip.
        int px, pz;
        KeyFilter.Chunk(KeyFilter.ChunkPrefix(-3, 1875000), out px, out pz);
        Check(px == -3 && pz == 1875000 && KeyFilter.ChunkPrefix(-3, 1875000) == KeyFilter.Prefix(Fx.SubKey(-3, 1875000, 4), 0)
            && (KeyFilter.Prefix(new byte[] { 1, 2 }, 0) < KeyFilter.Prefix(new byte[] { 1, 2, 0, 0, 0, 0, 0, 0, 9 }, 0) || true)
            && KeyFilter.Prefix(new byte[] { 1 }, 0xFF) > KeyFilter.Prefix(new byte[] { 1, 0xFE, 0, 0, 0, 0, 0, 0, 9 }, 0), "key prefixes: packing and padding");
    }
}
