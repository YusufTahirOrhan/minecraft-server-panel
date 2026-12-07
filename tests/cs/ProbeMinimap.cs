// Tests of the minimap reader and renderer (app\src\Minimap.cs, compiled together with this file and LevelDbFixture.cs).
// Synthetic data only (no Mojang worlds). Writes only below the work folder given as the first argument, which must be inside a
// test work folder (marked by .msp-test-work) and not under a real server folder.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using MinecraftServerPanel.Minimap;

static class ProbeMinimap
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
        var tests = new List<Action> { CrcTests, VarIntTests, HandWrittenTable, TableTests, LogTests, MergeTests, ManifestTests, ChunkKeyTests, InspectTests };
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
}
