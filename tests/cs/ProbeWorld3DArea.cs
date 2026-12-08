// Area tests (World3D.cs AreaFormat / AreaService, Minimap.cs storage 1 + table reuse + snapshot mutex): synthetic LevelDB worlds
// from LevelDbFixture, read back with the MSW3 reader below (the same format the browser's mesher reads).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using MinecraftServerPanel.Minimap;
using MinecraftServerPanel.World3D;

// MSW3 reader for the tests.
sealed class Msw3
{
    public ushort Version, Flags, Depth;
    public int Sx, Sz;
    public short Y1;
    public uint Generation;
    public string Atlas;
    public readonly List<Msw3Entry> Palette = new List<Msw3Entry>();
    public readonly List<Msw3Sub>[] Chunks = new List<Msw3Sub>[16];

    public static Msw3 Read(byte[] b)
    {
        var r = new BinaryReader(new MemoryStream(b));
        var m = new Msw3();
        if (Encoding.ASCII.GetString(r.ReadBytes(4)) != "MSW3") throw new InvalidDataException("magic");
        m.Version = r.ReadUInt16(); m.Flags = r.ReadUInt16(); m.Sx = r.ReadInt32(); m.Sz = r.ReadInt32(); m.Y1 = r.ReadInt16(); m.Depth = r.ReadUInt16();
        m.Generation = r.ReadUInt32();
        var k = r.ReadBytes(12);
        m.Atlas = k.All(x => x == 0) ? null : Encoding.ASCII.GetString(k);
        int n = r.ReadUInt16();
        for (int i = 0; i < n; i++)
        {
            var e = new Msw3Entry { Shape = r.ReadByte(), Layer = r.ReadByte(), Rot = r.ReadByte(), Flags = r.ReadByte() };
            for (int f = 0; f < 6; f++) e.Tex[f] = r.ReadUInt16();
            e.Colour = r.ReadUInt32();
            e.Name = Encoding.UTF8.GetString(r.ReadBytes(r.ReadUInt16()));
            m.Palette.Add(e);
        }
        for (int c = 0; c < 16; c++)
        {
            m.Chunks[c] = new List<Msw3Sub>();
            int count = r.ReadByte();
            for (int s = 0; s < count; s++)
            {
                var sub = new Msw3Sub { Y = r.ReadSByte(), Flags = r.ReadByte() };
                sub.Blocks = Msw3Layer.Read(r);
                if ((sub.Flags & 1) != 0) sub.Water = Msw3Layer.Read(r);
                m.Chunks[c].Add(sub);
            }
        }
        if (r.BaseStream.Position != b.Length) throw new InvalidDataException("trailing bytes");
        return m;
    }

    // Block name at world (x, y, z) inside this area (null: not in the window).
    public string At(int x, int y, int z, bool water = false)
    {
        int cx = (x >> 4) - Sx * 4, cz = (z >> 4) - Sz * 4;
        if (cx < 0 || cx > 3 || cz < 0 || cz > 3) return null;
        int sy = y >> 4;
        var sub = Chunks[cz * 4 + cx].FirstOrDefault(s => s.Y == sy);
        if (sub == null) return null;
        var l = water ? sub.Water : sub.Blocks;
        if (l == null) return null;
        var id = l.Ids[l.Index[((x & 15) << 8) | ((z & 15) << 4) | (y & 15)]];
        var name = Palette[id].Name;
        int br = name.IndexOf('[');
        return br < 0 ? name : name.Substring(0, br);
    }
}

sealed class Msw3Entry { public byte Shape, Layer, Rot, Flags; public ushort[] Tex = new ushort[6]; public uint Colour; public string Name; }
sealed class Msw3Sub { public int Y, Flags; public Msw3Layer Blocks, Water; }
sealed class Msw3Layer
{
    public int Bits;
    public ushort[] Ids;
    public ushort[] Index = new ushort[4096];

    public static Msw3Layer Read(BinaryReader r)
    {
        var l = new Msw3Layer { Bits = r.ReadByte() };
        int n = r.ReadUInt16();
        l.Ids = new ushort[n];
        for (int i = 0; i < n; i++) l.Ids[i] = r.ReadUInt16();
        if (l.Bits == 0) return l;
        int per = 32 / l.Bits, words = (4096 + per - 1) / per, idx = 0;
        uint mask = (1u << l.Bits) - 1;
        for (int w = 0; w < words; w++)
        {
            uint word = r.ReadUInt32();
            for (int k = 0; k < per && idx < 4096; k++)
            {
                var v = (ushort)((word >> (k * l.Bits)) & mask);
                l.Index[idx++] = v < n ? v : (ushort)0;
            }
        }
        return l;
    }
}

static partial class ProbeWorld3D
{
    static partial void AddMoreTests2() { Tests.Add(StorageTests); Tests.Add(AreaTests); Tests.Add(ServiceTests); Tests.Add(SnapshotLockTests); Tests.Add(AreaPerfTests); }

    static Dictionary<string, object> St(params object[] kv)
    {
        var d = new Dictionary<string, object>();
        for (int i = 0; i + 1 < kv.Length; i += 2) d[(string)kv[i]] = kv[i + 1];
        return d;
    }

    static void StorageTests()
    {
        var b = new SubChunkBuilder("minecraft:air", "minecraft:stone");
        int sea = b.Add("minecraft:seagrass", St("sea_grass_type", "default"));
        b.Layer(0, 1);
        b.Set(3, 5, 7, sea);
        b.Waterlog = new SubChunkBuilder("minecraft:air", "minecraft:water");
        b.Waterlog.Set(3, 5, 7, 1);
        var s = SubChunkDecoder.Decode(b.ToArray(), true, true);
        Check(s.Storages.Count == 2 && s.Storages[0].Bits == 2 && s.Storages[1].Bits == 1, "keepStorages: both storages kept (bits 2 and 1)");
        var i0 = SubChunkDecoder.Unpack(s.Storages[0]);
        var i1 = SubChunkDecoder.Unpack(s.Storages[1]);
        Check(s.Storages[0].Palette[i0[SubChunkDecoder.BlockIndex(3, 5, 7)]].Name == "seagrass" && s.Storages[0].Palette[i0[SubChunkDecoder.BlockIndex(9, 0, 2)]].Name == "stone"
            && i0.SequenceEqual(s.Indices), "storage 0 unpacked = the decoder's indices");
        Check(s.Storages[1].Palette[i1[SubChunkDecoder.BlockIndex(3, 5, 7)]].Name == "water" && i1.Count(x => x != 0) == 1, "storage 1 (waterlog) unpacked: water at one block");
        Check(SubChunkDecoder.Decode(b.ToArray(), true).Storages.Count == 0, "without keepStorages nothing extra is kept");
        Check(SubChunkDecoder.WordCount(3) == 410 && SubChunkDecoder.WordCount(5) == 683 && SubChunkDecoder.WordCount(16) == 2048 && SubChunkDecoder.WordCount(0) == 0, "word counts (3 -> 410, 5 -> 683, 16 -> 2048)");
        var odd = new StorageData { Bits = 2, Words = Enumerable.Repeat((byte)0xFF, 4 * 256).ToArray(), Palette = new BlockState[3] };
        Check(SubChunkDecoder.Unpack(odd).All(x => x == 0), "indices outside the palette -> 0");

        // Table reuse: a second Entries call opens no table again.
        var dir = Path.Combine(Work, "reuse-db");
        var db = new DbBuilder(dir);
        db.Table(0, 5, new[] { DbBuilder.Put(Fx.SubKey(0, 0, 0), 1, b.ToArray()) }, null);
        db.Table(0, 6, new[] { DbBuilder.Put(Fx.SubKey(1, 0, 0), 2, b.ToArray()) }, null);
        db.Finish();
        using (var r = new DbReader(dir) { ReuseTables = true })
        {
            int a = r.Entries().Count(), c = r.Entries().Count();
            Check(a == 2 && c == 2 && r.Stats.TablesRead == 2, "ReuseTables: two passes, each table opened once");
        }
        using (var r = new DbReader(dir))
        {
            r.Entries().Count(); r.Entries().Count();
            Check(r.Stats.TablesRead == 4, "default: every pass opens its own readers (unchanged)");
        }
    }

    // The test world: section (0, 0) and the section (-1, -1) next to it.
    static string AreaWorld(string name)
    {
        var dir = Path.Combine(Work, name);
        var db = new DbBuilder(dir);
        var e = new List<Tuple<byte[], ulong, byte, byte[]>>();
        ulong seq = 1;
        Action<byte[], byte[]> put = (k, v) => e.Add(DbBuilder.Put(k, seq++, v));
        // chunk (0, 0): subchunk 0 stone, 1 a grass floor at y 16, 3 only air (no data), 2 missing.
        var stone = new SubChunkBuilder("minecraft:stone"); stone.YIndex = 0;
        var floor = new SubChunkBuilder("minecraft:air", "minecraft:grass_block"); floor.Layer(0, 1); floor.YIndex = 1;
        var air = new SubChunkBuilder("minecraft:air"); air.YIndex = 3;
        put(Fx.SubKey(0, 0, 0), stone.ToArray()); put(Fx.SubKey(0, 0, 1), floor.ToArray()); put(Fx.SubKey(0, 0, 3), air.ToArray());
        // chunk (1, 0): deepslate at subchunk -4 (y -64), a waterlogged seagrass in subchunk 4 (y 64..79), 3 bits per block.
        var deep = new SubChunkBuilder("minecraft:deepslate"); deep.YIndex = -4;
        put(Fx.SubKey(1, 0, -4), deep.ToArray());
        var w = new SubChunkBuilder("minecraft:air", "minecraft:sand", "minecraft:seagrass", "minecraft:water", "minecraft:gravel"); w.YIndex = 4; w.BitsPerBlock = 3;
        w.Layer(0, 1); w.Set(5, 1, 6, 2); w.Set(6, 1, 6, 3); w.Set(7, 1, 6, 4);
        w.Waterlog = new SubChunkBuilder("minecraft:air", "minecraft:water"); w.Waterlog.Set(5, 1, 6, 1);
        put(Fx.SubKey(1, 0, 4), w.ToArray());
        // chunk (3, 3): a legacy subchunk (not decoded) and the last chunk of the section.
        var legacy = new SubChunkBuilder("minecraft:stone"); legacy.Version = 2;
        put(Fx.SubKey(3, 3, 0), legacy.ToArray());
        var gold = new SubChunkBuilder("minecraft:gold_block"); gold.YIndex = 2;
        put(Fx.SubKey(3, 3, 2), gold.ToArray());
        // Not in section (0, 0): the nether at (0, 0), chunk (4, 0), chunk (-1, -1).
        put(Fx.ChunkKey(0, 0, 1, 47, 0), new SubChunkBuilder("minecraft:netherrack").ToArray());
        put(Fx.SubKey(4, 0, 0), new SubChunkBuilder("minecraft:dirt").ToArray());
        var neg = new SubChunkBuilder("minecraft:air", "minecraft:oak_log"); neg.Set(15, 3, 15, 1); neg.YIndex = 0;
        put(Fx.SubKey(-1, -1, 0), neg.ToArray());
        db.Table(0, 5, e, null);
        db.Finish();
        return dir;
    }

    static Msw3 Area(string dir, int sx, int sz, int y1, int depth, AtlasInfo atlas = null, string key = null)
    {
        using (var r = new DbReader(dir))
        {
            var st = new AreaStats();
            return Msw3.Read(AreaFormat.Write(AreaFormat.Read(r, sx, sz), new BlockResolver(atlas), sx, sz, y1, depth, 1234, key, st));
        }
    }

    static void AreaTests()
    {
        var dir = AreaWorld("area-db");
        AreaStats st = new AreaStats();
        Msw3 m;
        using (var r = new DbReader(dir))
            m = Msw3.Read(AreaFormat.Write(AreaFormat.Read(r, 0, 0), new BlockResolver(null), 0, 0, 320, 64, 0xDEADBEEF, null, st));
        Check(m.Version == 1 && m.Sx == 0 && m.Sz == 0 && m.Y1 == 320 && m.Depth == 64 && m.Generation == 0xDEADBEEF && m.Atlas == null && m.Flags == AreaFormat.FlagNoAtlas,
            "header: version, section, y1, depth, generation, no-atlas flag");
        Check(m.At(3, 5, 9) == "stone" && m.At(8, 16, 8) == "grass_block" && m.At(8, 17, 8) == "air", "chunk (0, 0): stone below, grass floor at y 16, air above");
        Check(m.Chunks[0].Select(s => s.Y).SequenceEqual(new[] { 1, 0 }), "chunk (0, 0): subchunks 1, 0 (top first; the air-only one is left out)");
        Check(m.At(16 + 5, 65, 6) == "seagrass" && m.At(16 + 5, 65, 6, true) == "water" && m.At(16 + 6, 65, 6) == "water" && m.At(16 + 7, 65, 6) == "gravel" && m.At(16 + 6, 65, 6, true) == "air",
            "chunk (1, 0): 3 bits per block decoded, waterlog layer read");
        var ws = m.Chunks[1].First(s => s.Y == 4);
        Check(ws.Flags == 1 && ws.Blocks.Bits == 3 && ws.Water != null && ws.Water.Bits == 1, "waterlogged subchunk: flag, bits kept as stored");
        Check(m.Chunks[1].Select(s => s.Y).SequenceEqual(new[] { 4 }), "chunk (1, 0): depth 64 from the top subchunk 4 leaves out -4");
        Check(m.At(48 + 1, 40, 48 + 1) == "gold_block" && st.Skipped == 1, "chunk (3, 3): the last chunk; the legacy subchunk is skipped (counted)");
        Check(m.Chunks.Where((c, i) => i != 0 && i != 1 && i != 15).All(c => c.Count == 0) && m.At(64, 0, 0) == null, "other chunks empty; nether and chunk (4, 0) not included");
        var names = m.Palette.Select(p => p.Name).ToList();
        Check(names.Distinct().Count() == names.Count && names.Contains("air") && !names.Contains("netherrack") && !names.Contains("dirt"), "one palette for the area, without duplicates");
        var stone = m.Palette.First(p => p.Name == "stone");
        var water = m.Palette.First(p => p.Name == "water");
        Check(stone.Shape == Shape.Cube && stone.Layer == Layer.Opaque && stone.Colour != MinimapColors.WaterColour && stone.Tex.All(t => t == 0xFFFF)
            && water.Shape == Shape.Liquid && water.Layer == Layer.Translucent, "palette models: stone opaque cube without textures, water liquid");
        Check(st.Chunks == 3 && st.Subchunks == 4 && st.Depth == 64 && !st.Reduced, "stats: 3 chunks, 4 subchunks, depth 64");

        // Window: y1 and depth.
        m = Area(dir, 0, 0, 320, 16);
        Check(m.Chunks[0].Select(s => s.Y).SequenceEqual(new[] { 1 }) && m.Depth == 16, "depth 16: only the top subchunk");
        m = Area(dir, 0, 0, 15, 64);
        Check(m.Chunks[0].Select(s => s.Y).SequenceEqual(new[] { 0 }) && m.Chunks[1].Count == 1 && m.Chunks[1][0].Y == -4 && m.Y1 == 15, "y1 15: chunk (0, 0) from subchunk 0, chunk (1, 0) only -4");
        m = Area(dir, 0, 0, 16, 64);
        Check(m.Chunks[0].Select(s => s.Y).SequenceEqual(new[] { 1, 0 }), "y1 16: subchunk 1 included (the browser cuts above y1)");
        m = Area(dir, 0, 0, -1, 384);
        Check(m.Chunks[0].Count == 0 && m.Chunks[1].Select(s => s.Y).SequenceEqual(new[] { -4 }), "y1 -1: only the deepslate subchunk below 0");
        m = Area(dir, 0, 0, 320, 384);
        Check(m.Chunks[1].Select(s => s.Y).SequenceEqual(new[] { 4, -4 }), "depth 384: the whole column");

        // Negative coordinates: section (-1, -1) holds chunk (-1, -1) as its last chunk.
        m = Area(dir, -1, -1, 320, 64);
        Check(m.Sx == -1 && m.Sz == -1 && m.Chunks[15].Count == 1 && m.At(-1, 3, -1) == "oak_log" && m.At(-2, 3, -1) == "air" && m.Chunks.Take(15).All(c => c.Count == 0),
            "section (-1, -1): chunk (-1, -1) in the last place, block (-1, 3, -1)");
        m = Area(dir, 1, 0, 320, 64);
        Check(m.Chunks[0].Count == 1 && m.At(64, 0, 0) == "dirt", "section (1, 0): chunk (4, 0) first (borders between sections)");

        // Atlas key and textures.
        m = Area(dir, 0, 0, 320, 64, TestAtlas(), "0123456789ab");
        Check(m.Atlas == "0123456789ab" && m.Flags == 0 && m.Palette.First(p => p.Name == "stone").Tex.All(t => t == 0), "atlas: key in the header, texture slots in the palette");

        // Body cap: the depth is halved until it fits.
        int cap = AreaFormat.BodyCap;
        try
        {
            AreaFormat.BodyCap = 600;
            using (var r = new DbReader(dir))
            {
                st = new AreaStats();
                m = Msw3.Read(AreaFormat.Write(AreaFormat.Read(r, 0, 0), new BlockResolver(null), 0, 0, 320, 384, 1, null, st));
            }
            Check((m.Flags & AreaFormat.FlagReduced) != 0 && st.Reduced && m.Depth < 384 && m.Depth == st.Depth && m.Depth % 16 == 0, "over the body cap: depth reduced (" + m.Depth + "), flag set");
        }
        finally { AreaFormat.BodyCap = cap; }
        Check(AreaFormat.ValidDepth(16) && AreaFormat.ValidDepth(384) && !AreaFormat.ValidDepth(8) && !AreaFormat.ValidDepth(40) && !AreaFormat.ValidDepth(400), "depth: 16..384, multiple of 16");
        var raw = Encoding.ASCII.GetBytes(new string('x', 5000));
        var gz = AreaFormat.Gzip(raw);
        Check(gz[0] == 0x1f && gz[1] == 0x8b && gz.Length < 200 && AreaFormat.Gunzip(gz).SequenceEqual(raw), "gzip round trip");
    }

    // Holds a named mutex on another thread until released.
    sealed class Holder : IDisposable
    {
        readonly ManualResetEvent held = new ManualResetEvent(false), release = new ManualResetEvent(false);
        readonly Thread t;
        public Holder(string name)
        {
            t = new Thread(() =>
            {
                using (var m = new Mutex(false, name))
                {
                    m.WaitOne();
                    held.Set();
                    release.WaitOne();
                    m.ReleaseMutex();
                }
            });
            t.IsBackground = true;
            t.Start();
            held.WaitOne();
        }
        public void Dispose() { release.Set(); t.Join(); }
    }

    static void ServiceTests()
    {
        var dir = AreaWorld("service-db");
        var mutex = @"Local\MinecraftServerPanel.Test.World3D." + Process.GetCurrentProcess().Id;
        var s = new AreaService { SnapshotMutex = mutex, SnapshotWait = TimeSpan.FromMilliseconds(200) };
        var now = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
        Check(AreaService.Generation(Path.Combine(Work, "nothing")) == 0 && s.Get(Path.Combine(Work, "nothing"), null, null, 0, 0, 320, 64, now).Code == 404, "no snapshot: generation 0, 404");
        var g = AreaService.Generation(dir);
        var r = s.Get(dir, null, null, 0, 0, 320, 64, now);
        Check(r.Code == 200 && !r.Cached && r.Generation == g && g != 0 && s.Builds == 1 && s.ReaderOpens == 1, "first request: built (generation " + g + ")");
        var m = Msw3.Read(AreaFormat.Gunzip(r.Gzip));
        Check(m.Generation == g && m.At(8, 16, 8) == "grass_block", "gzipped body = the area");
        var r2 = s.Get(dir, null, null, 0, 0, 320, 64, now);
        Check(r2.Code == 200 && r2.Cached && object.ReferenceEquals(r2.Gzip, r.Gzip) && s.Builds == 1, "same request: from the cache");
        r2 = s.Get(dir, null, null, -1, -1, 320, 64, now);
        Check(r2.Code == 200 && !r2.Cached && s.Builds == 2 && s.ReaderOpens == 1, "another section: built with the same reader");
        int loads = 0;
        r2 = s.Get(dir, "0123456789ab", k => { loads++; return TestAtlas(); }, 0, 0, 320, 64, now);
        Check(r2.Code == 200 && !r2.Cached && loads == 1 && Msw3.Read(AreaFormat.Gunzip(r2.Gzip)).Atlas == "0123456789ab", "atlas key: another cache entry, atlas described once");
        s.Get(dir, "0123456789ab", k => { loads++; return TestAtlas(); }, 1, 0, 320, 64, now);
        Check(loads == 1, "the atlas description is kept while the key stays");
        r2 = s.Get(dir, "ba9876543210", k => { throw new IOException("broken"); }, 0, 0, 320, 64, now);
        Check(r2.Code == 200 && Msw3.Read(AreaFormat.Gunzip(r2.Gzip)).Atlas == null, "unreadable atlas description: drawn without textures");

        // The snapshot changes: new generation, new reader.
        File.SetLastWriteTimeUtc(Path.Combine(dir, "CURRENT"), DateTime.UtcNow.AddMinutes(-5));
        var r3 = s.Get(dir, null, null, 0, 0, 320, 64, now);
        Check(r3.Code == 200 && !r3.Cached && r3.Generation != g && s.ReaderOpens == 2, "snapshot changed: new generation, reader opened again");

        // Snapshot mutex held (the map worker is updating the snapshot): 503.
        using (new Holder(mutex))
        {
            var sw = Stopwatch.StartNew();
            var busy = s.Get(dir, null, null, 2, 2, 320, 64, now);
            Check(busy.Code == 503 && sw.ElapsedMilliseconds >= 150, "snapshot mutex held: 503 after the wait (" + sw.ElapsedMilliseconds + " ms)");
            Check(s.Get(dir, null, null, 0, 0, 320, 64, now).Code == 200, "a cached area is served while the mutex is held");
        }

        // Queue: one build + MaxQueue waiting; more -> 429.
        var gateOpen = new ManualResetEvent(false);
        var entered = new ManualResetEvent(false);
        s.BeforeBuild = () => { entered.Set(); gateOpen.WaitOne(); };
        var codes = new List<int>();
        var threads = new List<Thread>();
        for (int i = 0; i < 5; i++)
        {
            int x = 10 + i;
            var t = new Thread(() => { var c = s.Get(dir, null, null, x, 0, 320, 64, now).Code; lock (codes) codes.Add(c); });
            t.Start();
            threads.Add(t);
            if (i == 0) entered.WaitOne();
        }
        Thread.Sleep(300);
        var over = s.Get(dir, null, null, 99, 0, 320, 64, now);
        gateOpen.Set();
        foreach (var t in threads) t.Join();
        s.BeforeBuild = null;
        Check(over.Code == 429 && codes.Count == 5 && codes.All(c => c == 200), "queue full (1 building + 4 waiting): the next request 429, the others 200");

        // LRU limit.
        var small = new AreaService { SnapshotMutex = mutex, CacheLimit = r.Gzip.Length + 10 };
        small.Get(dir, null, null, 0, 0, 320, 64, now);
        small.Get(dir, null, null, 0, 0, 320, 48, now);
        Check(small.CachedBytes <= small.CacheLimit, "LRU stays within its limit (" + small.CachedBytes + " bytes)");
        var again = small.Get(dir, null, null, 0, 0, 320, 64, now);
        Check(!again.Cached && small.Builds == 3, "the least recently used body was dropped");

        // Idle release.
        s.Trim(now.AddSeconds(30), false);
        Check(s.ReaderOpen && s.CachedBytes > 0, "trim before 2 idle minutes: kept");
        s.Trim(now.AddMinutes(3), false);
        Check(!s.ReaderOpen && s.CachedBytes == 0, "trim after 2 idle minutes: reader and cache released");
        Check(s.Get(dir, null, null, 0, 0, 320, 64, now).Code == 200 && s.ReaderOpen, "works again after the release");
        s.Trim(now, true);
    }

    static void SnapshotLockTests()
    {
        var live = AreaWorld("lock-live-db");
        var outDir = Path.Combine(Work, "lock-out");
        Directory.CreateDirectory(outDir);
        var mutex = @"Local\MinecraftServerPanel.Test.Snapshot." + Process.GetCurrentProcess().Id;
        Func<SnapshotOptions> opts = () => new SnapshotOptions
        {
            LiveDb = live, OutDir = outDir, World = "Test", CommandsDir = Path.Combine(Work, "lock-commands"), StatusFile = Path.Combine(Work, "lock-status.json"),
            ServerExe = Path.Combine(Work, "no-server.exe"), HostMutex = @"Local\MinecraftServerPanel.Test.NoHost." + Process.GetCurrentProcess().Id,
            CopyBytesPerSecond = 0, SnapshotMutex = mutex, SnapshotMutexWait = TimeSpan.FromMilliseconds(200)
        };
        SnapshotResult r;
        using (new Holder(mutex)) r = SnapshotManager.Take(opts());
        var snap = SnapshotManager.SnapshotDir(outDir);
        Check(r.Mode == null && r.Skipped == "the snapshot is being read" && !File.Exists(Path.Combine(snap, "CURRENT")), "snapshot mutex held by a reader: the snapshot is not changed (skipped)");
        r = SnapshotManager.Take(opts());
        Check(r.Mode == "stopped" && File.Exists(Path.Combine(snap, "CURRENT")) && AreaService.Generation(snap) != 0, "mutex free: snapshot taken");
        Check(new PanelWorkerOptions().SnapshotMutex == SnapshotManager.SnapshotMutexName && SnapshotManager.SnapshotMutexName == @"Local\MinecraftServerPanel.MinimapSnapshot" + MinecraftServerPanel.MutexNames.Suffix,
            "the worker and the panel use Local\\MinecraftServerPanel.MinimapSnapshot");
    }

    // Perf smoke: one section of 16 full chunks, 8 subchunks each, varied blocks; cold build and a cached request.
    static void AreaPerfTests()
    {
        var dir = Path.Combine(Work, "perf-db");
        var db = new DbBuilder(dir);
        var e = new List<Tuple<byte[], ulong, byte, byte[]>>();
        ulong seq = 1;
        var rnd = new Random(7);
        var names = new[] { "minecraft:stone", "minecraft:dirt", "minecraft:grass_block", "minecraft:deepslate", "minecraft:iron_ore", "minecraft:coal_ore", "minecraft:gravel",
            "minecraft:andesite", "minecraft:water", "minecraft:oak_log", "minecraft:oak_leaves", "minecraft:sand", "minecraft:copper_ore", "minecraft:tuff", "minecraft:air", "minecraft:granite" };
        for (int cx = 0; cx < 4; cx++)
            for (int cz = 0; cz < 4; cz++)
                for (int sy = -4; sy < 4; sy++)
                {
                    var b = new SubChunkBuilder(names);
                    b.YIndex = sy;
                    for (int i = 0; i < 4096; i++) b.Blocks[i] = rnd.Next(names.Length);
                    e.Add(DbBuilder.Put(Fx.SubKey(cx, cz, sy), seq++, b.ToArray()));
                }
        db.Table(0, 5, e, new SstWriter { Compression = 4, BlockSize = 32768 });
        db.Finish();
        var s = new AreaService { SnapshotMutex = @"Local\MinecraftServerPanel.Test.Perf." + Process.GetCurrentProcess().Id };
        var now = DateTime.UtcNow;
        var sw = Stopwatch.StartNew();
        var r = s.Get(dir, null, null, 0, 0, 320, 128, now);
        long cold = sw.ElapsedMilliseconds;
        sw.Restart();
        var c = s.Get(dir, null, null, 0, 0, 320, 128, now);
        long warm = sw.ElapsedMilliseconds;
        var m = Msw3.Read(AreaFormat.Gunzip(r.Gzip));
        Console.WriteLine("perf: section 16 chunks x 8 subchunks: cold " + cold + " ms, cached " + warm + " ms, gzip " + r.Gzip.Length / 1024 + " KB, raw " + AreaFormat.Gunzip(r.Gzip).Length / 1024 + " KB");
        Check(r.Code == 200 && m.Chunks.All(ch => ch.Count == 8) && cold < 3000 && c.Cached && warm < 50, "perf smoke: cold " + cold + " ms (< 3000), cached " + warm + " ms (< 50)");
        s.Trim(now, true);
    }
}
