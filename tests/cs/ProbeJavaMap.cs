// Tests of the Java world map (app\src\JavaMap.cs with Minimap.cs): NBT, region files, sections, block name mapping, the region
// renderer, the world layout and the snapshot of region files. Compiled into ProbeMinimap with JavaRegionFixture.cs; every world is
// made up in code (no Mojang data). Writes only below the work folder.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using MinecraftServerPanel.Minimap;

static partial class ProbeMinimap
{
    // ---------------------------------------------------------------- NBT
    static void JavaNbtTests()
    {
        var text = "a\u0000\u015f\U0001F600z";   // U+0000 (C0 80), a 2-byte letter (s with cedilla), an emoji (two 3-byte surrogates)
        var root = new NbtCompound()
            .Put("b", new NbtByte(-3)).Put("s", new NbtShort(-300)).Put("i", -70000).Put("l", -5000000000L).Put("f", 1.5f).Put("d", -2.25)
            .Put("ba", new byte[] { 1, 2, 255 }).Put("str", text).Put("list", new NbtList(3, new object[] { 1, 2, 3 }))
            .Put("empty", new NbtList(0, new object[0])).Put("c", new NbtCompound().Put("x", "y")).Put("ia", new[] { 1, -2 }).Put("la", new[] { 1L, -2L, long.MinValue })
            .Put("skipme", new NbtCompound().Put("deep", new NbtList(10, new object[] { new NbtCompound().Put("q", 1L) })))
            .Put("mixed", new NbtList(10, new object[] { new NbtCompound().Put("", "minecraft:stone"), new NbtCompound().Put("id", "minecraft:oak_log") }));
        var b = NbtWriter.Root(root);
        var d = Nbt.ReadRoot(b, 0, b.Length, new HashSet<string> { "skipme" });
        Check((int)d["b"] == -3 && (int)d["s"] == -300 && (int)d["i"] == -70000 && (long)d["l"] == -5000000000L && (float)d["f"] == 1.5f && (double)d["d"] == -2.25,
            "nbt: byte, short, int, long, float, double (big-endian, signed)");
        Check(((byte[])d["ba"]).SequenceEqual(new byte[] { 1, 2, 255 }) && ((int[])d["ia"]).SequenceEqual(new[] { 1, -2 }) && ((long[])d["la"]).SequenceEqual(new[] { 1L, -2L, long.MinValue }),
            "nbt: byte, int and long arrays");
        Check((string)d["str"] == text, "nbt: modified UTF-8 (U+0000 as C0 80, surrogate pairs, 2-byte letters)");
        var list = (List<object>)d["list"];
        Check(list.Count == 3 && (int)list[2] == 3 && ((List<object>)d["empty"]).Count == 0 && (string)((Dictionary<string, object>)d["c"])["x"] == "y", "nbt: lists (also empty) and compounds");
        Check(!d.ContainsKey("skipme"), "nbt: a skipped entry is stepped over");
        var mixed = (List<object>)d["mixed"];
        Check(mixed[0] is string && (string)mixed[0] == "minecraft:stone" && mixed[1] is Dictionary<string, object>, "nbt: a list of mixed types: {\"\": value} unwrapped, other compounds kept");
        Throws<InvalidDataException>(() => Nbt.ReadRoot(b, 0, b.Length - 3, null), "nbt: truncated -> InvalidDataException");
        Throws<InvalidDataException>(() => Nbt.ReadRoot(new byte[] { 8, 0, 0 }, 0, 3, null), "nbt: root not a compound -> InvalidDataException");
        var bad = NbtWriter.Root(new NbtCompound().Put("x", 1));
        bad[3] = 13;   // tag type of "x"
        Throws<InvalidDataException>(() => Nbt.ReadRoot(bad, 0, bad.Length, null), "nbt: unknown tag type -> InvalidDataException");
        var neg = NbtWriter.Root(new NbtCompound().Put("a", new long[] { 1 }));
        neg[7] = 0xFF;   // length of the long array -> negative
        Throws<InvalidDataException>(() => Nbt.ReadRoot(neg, 0, neg.Length, null), "nbt: negative length -> InvalidDataException");
        var deep = new NbtCompound();
        var cur = deep;
        for (int i = 0; i < 80; i++) { var n = new NbtCompound(); cur.Put("n", n); cur = n; }
        var db = NbtWriter.Root(deep);
        Throws<InvalidDataException>(() => Nbt.ReadRoot(db, 0, db.Length, null), "nbt: nesting deeper than 64 -> InvalidDataException");
        Throws<InvalidDataException>(() => Nbt.ReadRoot(db, 0, db.Length, new HashSet<string>()), "nbt: deep nesting also refused while skipping is possible");
    }

    // ---------------------------------------------------------------- region files
    static void JavaRegionFileTests()
    {
        var nbt = JavaFixture.Chunk(0, 0, JavaFixture.Flat(64, "minecraft:grass_block"));
        var stored = new Dictionary<int, byte[]>
        {
            { 0, JavaFixture.Store(nbt, 2) }, { 1, JavaFixture.Store(nbt, 1) }, { 2, JavaFixture.Store(nbt, 3) },
            { 3, JavaFixture.Store(nbt, 4) }, { 4, JavaFixture.Store(nbt, 130) }, { 5, JavaFixture.Store(nbt, 9) }
        };
        var f = new RegionFile { Data = JavaFixture.Region(stored) };
        string why;
        Check(f.Inflate(0, out why).SequenceEqual(nbt) && f.Inflate(1, out why).SequenceEqual(nbt) && f.Inflate(2, out why).SequenceEqual(nbt), "region: zlib, gzip and uncompressed chunks read back");
        Check(f.Inflate(3, out why) == null && why == "lz4" && f.Inflate(4, out why) == null && why == "external", "region: LZ4 and external chunks are recognised, not read");
        Check(f.Inflate(5, out why) == null && why.StartsWith("unknown compression"), "region: unknown compression -> reason");
        Check(f.Present(0) && !f.Present(6) && f.Timestamp(0) == 1700000000, "region: present chunks, save time");
        Check(f.Hash(0) != 0 && f.Hash(0) != f.Hash(1) && f.Hash(6) == 0, "region: chunk hash over the stored bytes");
        var broken = (byte[])f.Data.Clone();
        broken[0] = 0xFF;   // location of chunk 0 past the end
        Check(new RegionFile { Data = broken }.Inflate(0, out why) == null && why == "chunk location out of range", "region: location past the end -> error");
        var badZ = (byte[])f.Data.Clone();
        int at = ((badZ[0] << 16) | (badZ[1] << 8) | badZ[2]) * 4096;
        for (int i = at + 7; i < at + 40; i++) badZ[i] = 0xFF;
        Check(new RegionFile { Data = badZ }.Inflate(0, out why) == null && why != null, "region: damaged zlib data -> error, no exception");
        Check(new RegionFile { Data = new byte[100] }.Present(0) == false, "region: a file shorter than its header has no chunks");
    }

    // ---------------------------------------------------------------- sections
    static void JavaSectionTests()
    {
        // 20 palette entries -> 5 bits; both packings.
        var names = Enumerable.Range(0, 20).Select(i => (object)("minecraft:b" + i)).ToArray();
        foreach (var tight in new[] { false, true })
        {
            var s = new JSection(0, names) { Tight = tight };
            for (int i = 0; i < 4096; i++) s.Blocks[i] = (ushort)(i * 7 % 20);
            var sec = new JavaSection { Y = 0, Palette = s.Palette.Select(x => (object)new Dictionary<string, object> { { "Name", (string)x } }).ToList(), Data = JavaFixture.Pack(s.Blocks, 5, tight),
                DataVersion = tight ? 2500 : JavaFixture.DataVersion };
            Check(sec.Indices().SequenceEqual(s.Blocks), "section: 5-bit indices, " + (tight ? "tight packing (before 20w17a)" : "no spanning (20w17a and later)"));
        }
        var one = new JavaSection { Y = 3, Palette = new List<object> { "minecraft:stone" }, Data = null };
        Check(one.Indices().All(x => x == 0), "section: a palette of one entry has no data");
        var wide = new JSection(0, "minecraft:air", "minecraft:stone") { ForceBits = 6 };
        wide.Set(1, 2, 3, 1);
        var ws = new JavaSection { Palette = wide.Palette.ToList(), Data = JavaFixture.Pack(wide.Blocks, 6, false), DataVersion = JavaFixture.DataVersion };
        Check(ws.Indices()[(2 << 8) | (3 << 4) | 1] == 1 && ws.Indices().Count(x => x != 0) == 1, "section: more bits than the palette needs follow the data length");
        Throws<InvalidDataException>(() => new JavaSection { Palette = new List<object> { "a", "b" }, Data = new long[7], DataVersion = JavaFixture.DataVersion }.Indices(), "section: data of a wrong length -> InvalidDataException");
        var outside = new JavaSection { Palette = new List<object> { "minecraft:air", "minecraft:stone", "minecraft:dirt" }, Data = Enumerable.Repeat(-1L, 256).ToArray(), DataVersion = JavaFixture.DataVersion };
        Check(outside.Indices().All(x => x == 0), "section: indices outside the palette -> 0");

        // Decode: Java YZX -> Bedrock XZY, equal states merged, storages as Bedrock packs them, the water layer.
        var j = new JSection(2, "minecraft:air", "minecraft:stone", JavaFixture.State("minecraft:oak_stairs", "facing", "north", "half", "bottom", "waterlogged", "true"),
            JavaFixture.State("minecraft:oak_stairs", "facing", "north", "half", "bottom", "waterlogged", "false"), "minecraft:granite");
        j.Set(3, 5, 7, 1).Set(4, 5, 7, 2).Set(5, 5, 7, 3).Set(0, 15, 15, 4);
        var js = new JavaSection { Y = 2, Palette = j.Palette.Select(x => x is string ? (object)new Dictionary<string, object> { { "Name", x } } : ToDict((NbtCompound)x)).ToList(),
            Data = JavaFixture.Pack(j.Blocks, 4, false), DataVersion = JavaFixture.DataVersion };
        var blocks = new JavaBlocks();
        var sub = js.Decode(blocks, true);
        Func<int, int, int, string> at = (x, y, z) => sub.Palette[sub.Indices[SubChunkDecoder.BlockIndex(x, y, z)]].Name;
        Check(at(3, 5, 7) == "stone" && at(4, 5, 7) == "oak_stairs" && at(0, 15, 15) == "granite" && at(7, 5, 3) == "air", "decode: blocks at the right place (Java YZX -> Bedrock XZY)");
        Check(sub.Palette.Length == 4 && sub.YIndex == 2, "decode: the waterlogged and the dry stairs are one state (palette 4)");
        Check(sub.Storages.Count == 2 && SubChunkDecoder.Unpack(sub.Storages[0]).SequenceEqual(sub.Indices) && sub.Storages[0].Bits == 2, "decode: storage 0 packed as Bedrock (2 bits), unpacks to the indices");
        var water = SubChunkDecoder.Unpack(sub.Storages[1]);
        Check(sub.Storages[1].Palette[1].Name == "water" && water[SubChunkDecoder.BlockIndex(4, 5, 7)] == 1 && water.Count(x => x != 0) == 1, "decode: water layer at the waterlogged block only");
        Check(js.Decode(blocks, false).Storages.Count == 0, "decode: no storages unless asked (map)");
        foreach (var n in new[] { 1, 2, 3, 5, 9, 17, 300 })
        {
            var pal = Enumerable.Range(0, n).Select(i => new BlockState { Name = "x" + i, FullName = "minecraft:x" + i, States = new SortedDictionary<string, string>() }).ToArray();
            var idx = new ushort[4096];
            for (int i = 0; i < 4096; i++) idx[i] = (ushort)(i % n);
            var p = JavaSection.Pack(idx, pal);
            Check(Array.IndexOf(SubChunkDecoder.ValidBits, p.Bits) >= 0 && (n == 1 ? p.Bits == 0 : SubChunkDecoder.Unpack(p).SequenceEqual(idx)), "pack: palette of " + n + " -> " + p.Bits + " bits, round trip");
        }
    }

    static Dictionary<string, object> ToDict(NbtCompound c)
    {
        var d = new Dictionary<string, object>();
        foreach (var kv in c) d[kv.Key] = kv.Value is NbtCompound ? ToDict((NbtCompound)kv.Value) : kv.Value;
        return d;
    }

    // ---------------------------------------------------------------- block names
    static string Mapped(string name, params string[] kv)
    {
        var p = new SortedDictionary<string, string>();
        for (int i = 0; i + 1 < kv.Length; i += 2) p[kv[i]] = kv[i + 1];
        var s = JavaBlocks.Map(name, p).State;
        return s.FullName + (s.States.Count > 0 ? "[" + string.Join(",", s.States.Select(x => x.Key + "=" + x.Value)) + "]" : "");
    }

    static void JavaBlockNameTests()
    {
        var cases = new[]
        {
            new[] { Mapped("minecraft:stone"), "minecraft:stone" },
            new[] { Mapped("minecraft:grass_block", "snowy", "false"), "minecraft:grass_block" },
            new[] { Mapped("minecraft:grass"), "minecraft:short_grass" },
            new[] { Mapped("minecraft:snow", "layers", "3"), "minecraft:snow_layer[height=2]" },
            new[] { Mapped("minecraft:snow_block"), "minecraft:snow" },
            new[] { Mapped("minecraft:oak_log", "axis", "x"), "minecraft:oak_log[pillar_axis=x]" },
            new[] { Mapped("minecraft:oak_stairs", "facing", "north", "half", "top", "shape", "straight"), "minecraft:oak_stairs[upside_down_bit=1,weirdo_direction=3]" },
            new[] { Mapped("minecraft:stone_slab", "type", "double"), "minecraft:normal_stone_double_slab" },
            new[] { Mapped("minecraft:oak_slab", "type", "top"), "minecraft:oak_slab[minecraft:vertical_half=top]" },
            new[] { Mapped("minecraft:oak_slab", "type", "bottom"), "minecraft:oak_slab[minecraft:vertical_half=bottom]" },
            new[] { Mapped("minecraft:furnace", "lit", "true", "facing", "east"), "minecraft:lit_furnace[minecraft:cardinal_direction=east]" },
            new[] { Mapped("minecraft:furnace", "lit", "false"), "minecraft:furnace" },
            new[] { Mapped("minecraft:redstone_wall_torch", "lit", "false"), "minecraft:unlit_redstone_torch" },
            new[] { Mapped("minecraft:wall_torch", "facing", "south"), "minecraft:torch[minecraft:cardinal_direction=south]" },
            new[] { Mapped("minecraft:potted_poppy"), "minecraft:flower_pot" },
            new[] { Mapped("minecraft:oak_door", "half", "upper", "facing", "west"), "minecraft:oak_door[minecraft:cardinal_direction=west,upper_block_bit=1]" },
            new[] { Mapped("minecraft:wheat", "age", "7"), "minecraft:wheat[age=7]" },
            new[] { Mapped("minecraft:water", "level", "0"), "minecraft:water" },
            new[] { Mapped("minecraft:kelp_plant"), "minecraft:kelp" },
            new[] { Mapped("minecraft:sugar_cane"), "minecraft:reeds" },
            new[] { Mapped("minecraft:lily_pad"), "minecraft:waterlily" },
            new[] { Mapped("minecraft:dirt_path"), "minecraft:grass_path" },
            new[] { Mapped("minecraft:terracotta"), "minecraft:hardened_clay" },
            new[] { Mapped("minecraft:bricks"), "minecraft:brick_block" },
            new[] { Mapped("minecraft:magma_block"), "minecraft:magma" },
            new[] { Mapped("minecraft:nether_portal", "axis", "z"), "minecraft:portal[pillar_axis=z]" },
            new[] { Mapped("mymod:thing", "facing", "north"), "mymod:thing[minecraft:cardinal_direction=north]" }
        };
        foreach (var c in cases) Check(c[0] == c[1], "name mapping: " + c[1] + (c[0] == c[1] ? "" : " (got " + c[0] + ")"));
        Check(JavaBlocks.Map("minecraft:oak_fence", new Dictionary<string, string> { { "waterlogged", "true" } }).Water && JavaBlocks.Map("minecraft:seagrass", null).Water
            && !JavaBlocks.Map("minecraft:stone", null).Water, "water: waterlogged blocks and seagrass hold water");
        SortedDictionary<string, string> props;
        Check(JavaBlocks.ParseStateString("minecraft:oak_stairs[facing=east,half=bottom]", out props) == "minecraft:oak_stairs" && props["facing"] == "east" && props.Count == 2
            && JavaBlocks.ParseStateString("stone", out props) == "minecraft:stone" && props == null, "state strings: name[key=value,...]; a missing namespace becomes minecraft:");
        var blocks = new JavaBlocks();
        var a = blocks.Map(new Dictionary<string, object> { { "Name", "minecraft:oak_stairs" }, { "Properties", new Dictionary<string, object> { { "facing", "east" }, { "waterlogged", "true" } } } });
        var b = blocks.Map(new Dictionary<string, object> { { "id", "minecraft:oak_stairs" }, { "properties", new Dictionary<string, object> { { "facing", "east" }, { "waterlogged", "false" } } } });
        var c2 = blocks.Map("minecraft:oak_stairs[facing=east]");
        Check(ReferenceEquals(a.State, b.State) && ReferenceEquals(b.State, c2.State) && a.Water && !b.Water, "palette entries: {Name, Properties}, {id, properties} and strings map to one shared state");

        // The built-in map colours know the common Java blocks after mapping (the same table as Bedrock).
        uint colour;
        bool known;
        var unknown = new List<string>();
        foreach (var n in new[] { "stone", "grass_block", "dirt", "sand", "gravel", "water", "lava", "oak_leaves", "oak_log", "snow_block", "ice", "sandstone", "deepslate",
            "short_grass", "clay", "netherrack", "end_stone", "spruce_leaves", "birch_log", "terracotta", "dirt_path", "magma_block", "lily_pad", "sugar_cane" })
        {
            var st = JavaBlocks.Map("minecraft:" + n, null).State;
            if (MinimapColors.Classify(st, out colour, out known) != MinimapColors.KindTransparent && !known) unknown.Add(n);
        }
        Check(unknown.Count == 0, "map colours: common Java blocks are in the colour table after mapping" + (unknown.Count > 0 ? " (missing: " + string.Join(", ", unknown) + ")" : ""));
        uint c1;
        var made = JavaBlocks.Map("minecraft:made_up_block", null).State;
        MinimapColors.Classify(made, out c1, out known);
        MinimapColors.Classify(JavaBlocks.Map("minecraft:made_up_block", null).State, out colour, out known);
        Check(!known && c1 == colour && c1 != 0, "map colours: an unknown block keeps a stable colour from its name");
        Check(MinimapColors.Classify(JavaBlocks.Map("minecraft:water", new Dictionary<string, string> { { "level", "0" } }).State, out colour, out known) == MinimapColors.KindWater, "map colours: water is water");
    }

    // ---------------------------------------------------------------- world layout
    static void JavaLayoutTests()
    {
        var root = Path.Combine(Work, "java-layout");
        var modern = Path.Combine(root, "modern");
        var classic = Path.Combine(root, "classic");
        Directory.CreateDirectory(JavaWorld.ModernRegionDir(modern, 0));
        Directory.CreateDirectory(JavaWorld.ModernRegionDir(modern, 1));
        Directory.CreateDirectory(JavaWorld.ModernRegionDir(modern, 2));
        Directory.CreateDirectory(Path.Combine(classic, "region"));
        Directory.CreateDirectory(Path.Combine(Path.Combine(classic, "DIM-1"), "region"));
        Directory.CreateDirectory(Path.Combine(Path.Combine(root, "classic_the_end"), Path.Combine("DIM1", "region")));
        Check(JavaWorld.RegionDir(modern, 0).EndsWith(@"dimensions\minecraft\overworld\region") && JavaWorld.RegionDir(modern, 1).EndsWith(@"minecraft\the_nether\region")
            && JavaWorld.RegionDir(modern, 2).EndsWith(@"minecraft\the_end\region"), "layout: 26.x dimensions\\minecraft\\<dimension>\\region");
        Check(JavaWorld.RegionDir(classic, 0) == Path.Combine(classic, "region") && JavaWorld.RegionDir(classic, 1) == Path.Combine(Path.Combine(classic, "DIM-1"), "region")
            && JavaWorld.RegionDir(classic, 2) == Path.Combine(Path.Combine(Path.Combine(root, "classic_the_end"), "DIM1"), "region"), "layout: classic region, DIM-1 and Bukkit's <world>_the_end\\DIM1");
        Check(JavaWorld.RegionDir(Path.Combine(root, "none"), 0) == null && JavaWorld.RegionDir(modern, 3) == null, "layout: no folder -> null");
        var dir = JavaWorld.RegionDir(modern, 0);
        foreach (var n in new[] { "r.0.0.mca", "r.-1.-2.mca", "r.0.0.mcc", "c.0.0.mca", "r.a.0.mca", "r.0.0.mca.tmp", "r.99999999.0.mca" }) File.WriteAllBytes(Path.Combine(dir, n), new byte[0]);
        var files = JavaWorld.RegionFiles(dir).Select(f => f.Name).OrderBy(x => x, StringComparer.Ordinal).ToList();
        Check(files.SequenceEqual(new[] { "r.-1.-2.mca", "r.0.0.mca" }), "layout: only r.<x>.<z>.mca files count (" + string.Join(", ", files) + ")");
    }

    // ---------------------------------------------------------------- renderer
    static int javaClock = 1700000000;   // save time of the chunks written (a new second for every write, as the server does)

    static void WriteJavaRegion(string dir, int rx, int rz, Dictionary<int, byte[]> chunks, int compression = 2)
    {
        Directory.CreateDirectory(dir);
        var stored = chunks.ToDictionary(k => k.Key, k => JavaFixture.Store(k.Value, compression));
        File.WriteAllBytes(JavaFixture.RegionPath(dir, rx, rz), JavaFixture.Region(stored, ++javaClock));
    }

    static RegionData LoadRegion(string outDir, int rx, int rz) { return LoadRegion(outDir, 0, rx, rz); }

    static RegionData LoadRegion(string outDir, int dim, int rx, int rz)
    {
        return RegionData.Load(MinimapWorker.TilePath(outDir, dim, 0, rx, rz, ".dat"), rx, rz, false);
    }

    static void JavaRenderTests()
    {
        var dir = Path.Combine(Work, "java-render-src");
        var outDir = Path.Combine(Work, "java-render-out");
        // r.0.0: chunk (0,0) grass at y 64 (zlib), (1,0) sand at y 70 (modern palette), (2,0) unfinished, (3,0) before 1.13, (4,0) LZ4,
        // (5,0) damaged, (6,0) a 1.16 chunk ("Level" + "Sections", tight packing), (7,0) deepest block at y -64 only.
        var chunks = new Dictionary<int, byte[]>
        {
            { JavaFixture.Index(0, 0), JavaFixture.Chunk(0, 0, JavaFixture.Flat(64, "minecraft:grass_block")) },
            { JavaFixture.Index(1, 0), JavaFixture.Chunk(1, 0, JavaFixture.Flat(70, "minecraft:sand"), modernPalette: true) },
            { JavaFixture.Index(2, 0), JavaFixture.Chunk(2, 0, JavaFixture.Flat(90, "minecraft:stone"), "minecraft:noise") },
            { JavaFixture.Index(3, 0), JavaFixture.LegacyChunk(3, 0) }
        };
        var old = new JSection(4, Enumerable.Range(0, 17).Select(i => (object)(i == 0 ? "minecraft:air" : i == 16 ? "minecraft:gold_block" : "minecraft:stone")).ToArray());
        old.Layer(3, 16);
        chunks[JavaFixture.Index(6, 0)] = JavaFixture.OldChunk(6, 0, old, 2230);
        var deep = new JSection(-4, "minecraft:air", "minecraft:bedrock");
        deep.Layer(0, 1);
        chunks[JavaFixture.Index(7, 0)] = JavaFixture.Chunk(7, 0, new[] { deep });
        var stored = chunks.ToDictionary(k => k.Key, k => JavaFixture.Store(k.Value, 2));
        stored[JavaFixture.Index(4, 0)] = JavaFixture.Store(chunks[JavaFixture.Index(0, 0)], 4);
        var damaged = JavaFixture.Store(new byte[] { 10, 0, 0, 3, 0, 1, (byte)'x' }, 3);
        stored[JavaFixture.Index(5, 0)] = damaged;
        Directory.CreateDirectory(dir);
        File.WriteAllBytes(JavaFixture.RegionPath(dir, 0, 0), JavaFixture.Region(stored));
        // r.-1.-1: one chunk at (-1,-1) (gzip).
        WriteJavaRegion(dir, -1, -1, new Dictionary<int, byte[]> { { JavaFixture.Index(-1, -1), JavaFixture.Chunk(-1, -1, JavaFixture.Flat(80, "minecraft:oak_planks")) } }, 1);

        var r = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outDir, Java = true });
        Check(r.FullRebuild && r.Chunks == 8 && r.ChunksDecoded == 5 && r.Render.OldChunks == 1 && r.Render.Lz4Chunks == 1 && r.Render.ChunkErrors == 1 && r.Render.FirstError.StartsWith("r.0.0.mca chunk 5,0: "),
            "render: 8 chunks stored, 5 drawn; unfinished left out; before 1.13, LZ4 and damaged chunks counted (" + r.Chunks + "/" + r.ChunksDecoded + ", " + r.Render.FirstError + ")");
        var reg = LoadRegion(outDir, 0, 0);
        Func<int, int, int> h = (x, z) => reg.Height[z * RegionData.Size + x];
        Check(h(0, 0) == 64 && h(15, 15) == 64 && h(16, 0) == 70 && h(32, 0) == ColumnScanner.NoHeight && h(96, 0) == 67 && h(112, 0) == -64,
            "render: heights (grass 64, sand 70, unfinished none, 1.15 gold 67, bedrock at -64)");
        Check(reg.IsPresent(0) && reg.IsPresent(1) && !reg.IsPresent(2) && !reg.IsPresent(3) && !reg.IsPresent(4) && !reg.IsPresent(5) && reg.IsPresent(6), "render: chunks present as drawn");
        // The colour is the one the Bedrock renderer gives the same column (the same scanner and colour table).
        var bedrockSub = new SubChunk { Version = 9, StorageCount = 1, YIndex = 4, Palette = new[] { JavaBlocks.Map("minecraft:air", null).State, JavaBlocks.Map("minecraft:grass_block", null).State } };
        bedrockSub.Indices = new ushort[4096];
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) bedrockSub.Indices[SubChunkDecoder.BlockIndex(x, 0, z)] = 1;
        var same = ColumnScanner.ScanSections(0, 0, new List<KeyValuePair<int, Func<SubChunk>>> { new KeyValuePair<int, Func<SubChunk>>(4, () => bedrockSub) }, new RenderStats());
        Check(reg.Colour[0] == same.Colour[0] && same.Height[0] == 64 && reg.Colour[0] != 0, "render: the same colour as a Bedrock subchunk with the same block");
        Check(File.Exists(MinimapWorker.TilePath(outDir, 0, 0, 0, ".png")) && File.Exists(MinimapWorker.TilePath(outDir, 0, -1, -1, ".png")) && File.Exists(MinimapWorker.TilePath(outDir, 1, -1, -1, ".png")),
            "render: region tiles and overview tiles written");
        var state = File.ReadAllText(Path.Combine(outDir, "state.json"));
        Check(state.Contains("\"oldChunks\": 1") && state.Contains("\"lz4Chunks\": 1") && state.Contains("\"chunkErrors\": 1") && state.Contains("\"lastError\": \"r.0.0.mca chunk 5,0"),
            "render: state.json has the Java counters and the first error");
        var cache = MinimapWorker.ReadKeyValues(Path.Combine(outDir, "cache.txt"));
        Check(cache["format"] == JavaRender.CacheFormat && cache["regions"].Contains("0,0,") && cache["regions"].Contains("-1,-1,"), "render: cache.txt has the Java format and a stamp per region file");

        var r2 = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outDir, Java = true });
        Check(r2.Unchanged, "render: nothing changed -> unchanged (no file read)");

        // One chunk changes in r.0.0 (the file is written again): only that chunk is decoded; r.-1.-1 is not read.
        chunks[JavaFixture.Index(1, 0)] = JavaFixture.Chunk(1, 0, JavaFixture.Flat(75, "minecraft:sand"), modernPalette: true);
        stored[JavaFixture.Index(1, 0)] = JavaFixture.Store(chunks[JavaFixture.Index(1, 0)], 2);
        File.WriteAllBytes(JavaFixture.RegionPath(dir, 0, 0), JavaFixture.Region(stored));
        File.SetLastWriteTimeUtc(JavaFixture.RegionPath(dir, 0, 0), DateTime.UtcNow.AddMinutes(1));
        var r3 = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outDir, Java = true });
        reg = LoadRegion(outDir, 0, 0);
        Check(!r3.Unchanged && !r3.FullRebuild && r3.ChunksDecoded == 1 && r3.DirtyChunks == 1 && reg.Height[16] == 75, "render: one changed chunk -> only it is decoded (" + r3.ChunksDecoded + "), the other region file is not read");

        // A region file is removed: its tiles go.
        File.Delete(JavaFixture.RegionPath(dir, -1, -1));
        var r4 = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outDir, Java = true });
        Check(r4.RegionsDeleted == 1 && !File.Exists(MinimapWorker.TilePath(outDir, 0, -1, -1, ".png")) && File.Exists(MinimapWorker.TilePath(outDir, 0, 0, 0, ".png")), "render: a removed region file -> its tiles are deleted");

        // New map colours: regions are drawn again (all chunks decoded).
        var pal = new MapPalette { Key = "test-colours" };
        var r5 = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outDir, Java = true, Palette = pal });
        Check(r5.Recoloured == 1 && r5.ChunksDecoded == 4 && r5.RecolourPending == 0 && MinimapWorker.ReadKeyValues(Path.Combine(outDir, "cache.txt"))["colours"] == "test-colours", "render: new colours -> the region is drawn again");

        // A Bedrock cache in the folder (another format): drawn from scratch.
        var c = MinimapWorker.ReadKeyValues(Path.Combine(outDir, "cache.txt"));
        c["format"] = "2";
        MinimapWorker.WriteKeyValues(Path.Combine(outDir, "cache.txt"), c);
        var r6 = MinimapWorker.Render(new WorkerOptions { Source = dir, Out = outDir, Java = true, Palette = pal });
        Check(r6.FullRebuild && r6.ChunksDecoded == 4, "render: a cache of another format -> full rebuild");

        // Manual mode finds the Java renderer by itself (a folder of region files without CURRENT).
        var manual = Path.Combine(Path.Combine(Path.Combine(Work, "java-manual"), "world"), "region");
        Directory.CreateDirectory(manual);
        File.Copy(JavaFixture.RegionPath(dir, 0, 0), JavaFixture.RegionPath(manual, 0, 0));
        var manualOut = Path.Combine(Path.Combine(Work, "java-manual"), "map");
        var log = new StringWriter();
        int code = MinimapWorker.Run(new[] { "--minimap-worker", "--source", manual, "--out", manualOut }, log);
        Check(code == 0 && log.ToString().Contains("java chunks: errors 1, lz4 1") && File.Exists(MinimapWorker.TilePath(manualOut, 0, 0, 0, ".png")),
            "manual worker: a folder of region files is drawn by the Java renderer (" + code + ": " + log.ToString().Replace(Environment.NewLine, " | ") + ")");
        var inside = Path.Combine(Path.Combine(Work, "java-world"), @"dimensions\minecraft\overworld\region");
        WriteJavaRegion(inside, 0, 0, new Dictionary<int, byte[]> { { 0, chunks[0] } });
        log = new StringWriter();
        Check(MinimapWorker.Run(new[] { "--minimap-worker", "--source", inside, "--out", Path.Combine(Path.Combine(Work, "java-world"), "map") }, log) == 2 && log.ToString().Contains("must not be inside the world folder"),
            "manual worker: the output may not be inside the Java world folder");
    }

    // ---------------------------------------------------------------- Nether and End
    // A Nether chunk: a solid bedrock roof y 112 .. 127, netherrack at y 111 above an air gap, a netherrack floor at `floor` with a
    // gold block on it at local (2, 0), and a gold block on top of the roof (y 128, never drawn).
    static byte[] NetherChunk(int cx, int cz, int floor)
    {
        var roof = new JSection(7, "minecraft:bedrock");
        var under = new JSection(6, "minecraft:air", "minecraft:netherrack").Layer(15, 1);
        var gap = new JSection(floor >> 4, "minecraft:air", "minecraft:netherrack", "minecraft:gold_block").Layer(floor & 15, 1).Set(2, (floor & 15) + 1, 0, 2);
        var top = new JSection(8, "minecraft:air", "minecraft:gold_block").Layer(0, 1);
        return JavaFixture.Chunk(cx, cz, new[] { gap, under, roof, top });
    }

    static byte[] EndChunk(int cx, int cz, int y)
    {
        return JavaFixture.Chunk(cx, cz, new[] { new JSection(y >> 4, "minecraft:air", "minecraft:end_stone").Layer(y & 15, 1) });
    }

    static Dictionary<string, DateTime> TileTimes(string outDir, int dim)
    {
        var dir = Path.Combine(Path.Combine(outDir, "tiles"), dim.ToString());
        return Directory.Exists(dir) ? Directory.GetFiles(dir, "*", SearchOption.AllDirectories).ToDictionary(f => f, f => File.GetLastWriteTimeUtc(f)) : new Dictionary<string, DateTime>();
    }

    static void JavaDimensionTests()
    {
        // A classic world (region, DIM-1\region) with Bukkit's End world next to it (<world>_the_end\DIM1\region), drawn in manual mode.
        var root = Path.Combine(Work, "java-dims");
        var world = Path.Combine(root, "world");
        var over = Path.Combine(world, "region");
        var nether = Path.Combine(Path.Combine(world, "DIM-1"), "region");
        var end = Path.Combine(Path.Combine(Path.Combine(root, "world_the_end"), "DIM1"), "region");
        WriteJavaRegion(over, 0, 0, new Dictionary<int, byte[]> { { 0, JavaFixture.Chunk(0, 0, JavaFixture.Flat(64, "minecraft:grass_block")) } });
        var netherChunks = new Dictionary<int, byte[]> { { JavaFixture.Index(0, 0), NetherChunk(0, 0, 32) } };
        // (1,0): solid netherrack from y 0 to 127, no opening.
        netherChunks[JavaFixture.Index(1, 0)] = JavaFixture.Chunk(1, 0, Enumerable.Range(0, 8).Select(i => new JSection(i, "minecraft:netherrack")).ToList());
        WriteJavaRegion(nether, 0, 0, netherChunks);
        WriteJavaRegion(end, -1, 0, new Dictionary<int, byte[]> { { JavaFixture.Index(-20, 5), EndChunk(-20, 5, 60) } });
        var dirs = JavaRender.DimensionDirs(over);
        Check(dirs[0] == over && dirs[1] == nether && dirs[2] == end && JavaWorld.WorldOfRegionDir(over) == world
            && JavaWorld.WorldOfRegionDir(JavaWorld.ModernRegionDir(Path.Combine(root, "modern"), 0)) == null,
            "dimensions: a world's own region folder finds the Nether and the End (classic and Bukkit layouts)");
        var outDir = Path.Combine(root, "map");
        var log = new StringWriter();
        int code = MinimapWorker.Run(new[] { "--minimap-worker", "--source", over, "--out", outDir }, log);
        Check(code == 0 && File.Exists(MinimapWorker.TilePath(outDir, 0, 0, 0, 0, ".png")) && File.Exists(MinimapWorker.TilePath(outDir, 1, 0, 0, 0, ".png"))
            && File.Exists(MinimapWorker.TilePath(outDir, 2, 0, -1, 0, ".png")) && File.Exists(MinimapWorker.TilePath(outDir, 2, 4, -1, 0, ".png")),
            "dimensions: the Java renderer draws the overworld, the Nether and the End (" + log.ToString().Replace(Environment.NewLine, " | ") + ")");
        var n = LoadRegion(outDir, 1, 0, 0);
        Check(n.Height[0] == 32 && n.Height[2] == 33 && n.Height[16] == ColumnScanner.NoHeight && LoadRegion(outDir, 0, 0, 0).Height[0] == 64,
            "Java Nether roof: the floor (y 32, gold at y 33) instead of the roof; above y 127 never drawn; no opening -> empty");
        var e = LoadRegion(outDir, 2, -1, 0);
        Check(e.Height[80 * RegionData.Size + 192] == 60 && e.Height[0] == ColumnScanner.NoHeight, "Java End: the top-down scan, the void stays empty");
        var cache = MinimapWorker.ReadKeyValues(Path.Combine(outDir, "cache.txt"));
        Check(cache["regions"].StartsWith("0,0,") && cache["regions.1"].StartsWith("0,0,") && cache["regions.2"].StartsWith("-1,0,") && cache["dimensions"] == "3",
            "dimensions: a stamp list per dimension in cache.txt");
        var state = File.ReadAllText(Path.Combine(outDir, "state.json"));
        Check(state.Contains("\"2\": { \"bounds\": { \"minRx\": -1, \"maxRx\": -1, \"minRz\": 0, \"maxRz\": 0 }, \"tiles\": 5 }"), "dimensions: state.json has the End's bounds");

        var r = MinimapWorker.Render(new WorkerOptions { Source = over, Out = outDir, Java = true });
        Check(r.Unchanged, "dimensions: nothing changed -> unchanged");

        // Only the Nether's region file changes: only its changed chunk is decoded, only Nether tiles written.
        var t0 = TileTimes(outDir, 0);
        var t2 = TileTimes(outDir, 2);
        netherChunks[JavaFixture.Index(0, 0)] = NetherChunk(0, 0, 36);
        WriteJavaRegion(nether, 0, 0, netherChunks);
        r = MinimapWorker.Render(new WorkerOptions { Source = over, Out = outDir, Java = true });
        Check(!r.Unchanged && !r.FullRebuild && r.DirtyChunks == 1 && r.ChunksDecoded == 1 && r.Written.Count == 5 && r.Written.All(p => p.Contains(@"\tiles\1\"))
            && TileTimes(outDir, 0).SequenceEqual(t0) && TileTimes(outDir, 2).SequenceEqual(t2) && LoadRegion(outDir, 1, 0, 0).Height[0] == 36,
            "dimensions: a changed Nether region file -> only its changed chunk decoded, only Nether tiles written");

        // The End's region file goes: its tiles go.
        File.Delete(JavaFixture.RegionPath(end, -1, 0));
        r = MinimapWorker.Render(new WorkerOptions { Source = over, Out = outDir, Java = true });
        Check(r.RegionsDeleted == 1 && !File.Exists(MinimapWorker.TilePath(outDir, 2, 0, -1, 0, ".png")) && !MinimapWorker.ReadKeyValues(Path.Combine(outDir, "cache.txt")).ContainsKey("regions.2")
            && File.ReadAllText(Path.Combine(outDir, "state.json")).Contains("\"2\": { \"bounds\": null, \"tiles\": 0 }"), "dimensions: no End region file left -> no End tiles");
        WriteJavaRegion(end, -1, 0, new Dictionary<int, byte[]> { { JavaFixture.Index(-20, 5), EndChunk(-20, 5, 60) } });
        MinimapWorker.Render(new WorkerOptions { Source = over, Out = outDir, Java = true });

        // A cache from before the other dimensions were drawn: kept, the Nether and the End added without touching the overworld.
        foreach (var d in new[] { "1", "2" }) Directory.Delete(Path.Combine(Path.Combine(outDir, "tiles"), d), true);
        File.WriteAllLines(Path.Combine(outDir, "tiles.txt"), File.ReadAllLines(Path.Combine(outDir, "tiles.txt")).Where(l => l.StartsWith("0 ")).ToArray());
        var c = MinimapWorker.ReadKeyValues(Path.Combine(outDir, "cache.txt"));
        foreach (var k in new[] { "regions.1", "regions.2", "dimensions" }) c.Remove(k);
        c["signature"] = JavaRender.Signature(JavaWorld.RegionFiles(over));
        MinimapWorker.WriteKeyValues(Path.Combine(outDir, "cache.txt"), c);
        t0 = TileTimes(outDir, 0);
        System.Threading.Thread.Sleep(30);
        r = MinimapWorker.Render(new WorkerOptions { Source = over, Out = outDir, Java = true });
        Check(!r.Unchanged && !r.FullRebuild && r.ChunksDecoded == 3 && TileTimes(outDir, 0).SequenceEqual(t0) && File.Exists(MinimapWorker.TilePath(outDir, 1, 0, 0, 0, ".png"))
            && File.Exists(MinimapWorker.TilePath(outDir, 2, 0, -1, 0, ".png")), "old overworld-only Java cache: kept, the Nether and the End added (" + r.ChunksDecoded + " decoded)");
    }

    // ---------------------------------------------------------------- snapshot of a Java world and the panel worker
    class JavaInstall
    {
        public string Root, App, World, WorldDir, Region, Commands, Status, HostMutex, WorkerMutex;
        public JavaInstall(string root, string world)
        {
            Root = root; World = world;
            if (Directory.Exists(root)) Directory.Delete(root, true);
            App = Path.Combine(root, "app");
            var java = Path.Combine(root, "java");
            WorldDir = Path.Combine(Path.Combine(java, "worlds"), world);
            Region = JavaWorld.ModernRegionDir(WorldDir, 0);
            Commands = Path.Combine(App, "commands");
            Status = Path.Combine(App, "status.json");
            Directory.CreateDirectory(Commands);
            Directory.CreateDirectory(Region);
            var id = Guid.NewGuid().ToString("N").Substring(0, 12);
            HostMutex = @"Local\MinecraftServerPanel.Test.Host." + id;
            WorkerMutex = @"Local\MinecraftServerPanel.Test.Minimap." + id;
            Settings(true, "java");
            File.WriteAllText(Path.Combine(java, "server.properties"), "motd=Test\r\nlevel-name=" + world + "\r\n", new UTF8Encoding(false));
            Directory.CreateDirectory(Path.Combine(root, "bedrock"));
            File.WriteAllText(Path.Combine(Path.Combine(root, "bedrock"), "server.properties"), "level-name=Bedrock level\r\n", new UTF8Encoding(false));
        }
        public void Settings(bool on, string edition)
        {
            File.WriteAllText(Path.Combine(App, "management-settings.json"), "{\"MinimapEnabled\":" + (on ? "true" : "false") + ",\"MinimapIntervalMinutes\":15,\"ServerEdition\":\"" + edition + "\"}", new UTF8Encoding(false));
        }
        public string OutDir { get { return PanelWorker.OutDir(App, World, true); } }
        public string Snap { get { return SnapshotManager.SnapshotDir(OutDir); } }
        public SnapshotOptions Options()
        {
            return new SnapshotOptions { LiveDb = Region, OutDir = OutDir, World = World, CommandsDir = Commands, StatusFile = Status, ServerExe = Path.Combine(Root, @"java\runtime\bin\java.exe"),
                HostMutex = HostMutex, ReadyTimeout = TimeSpan.FromSeconds(10), CopyBytesPerSecond = 0, Java = true,
                LiveDimensions = new[] { null, JavaWorld.RegionDir(WorldDir, 1), JavaWorld.RegionDir(WorldDir, 2) } };
        }
        public PanelWorkerOptions Worker()
        {
            return new PanelWorkerOptions { AppDir = App, World = World, HostMutex = HostMutex, WorkerMutex = WorkerMutex, ReadyTimeout = TimeSpan.FromSeconds(10), CopyBytesPerSecond = 0, Background = false, Java = true };
        }
        public void Write(int rx, int rz, int top)
        {
            var c = new Dictionary<int, byte[]> { { JavaFixture.Index(rx * 32, rz * 32), JavaFixture.Chunk(rx * 32, rz * 32, JavaFixture.Flat(top, "minecraft:grass_block")) } };
            WriteJavaRegion(Region, rx, rz, c);
        }
        // The Nether (1) or the End (2), 26.x layout.
        public string DimRegion(int d) { return JavaWorld.ModernRegionDir(WorldDir, d); }
        public void WriteDim(int d, int rx, int rz, int y)
        {
            var c = new Dictionary<int, byte[]> { { JavaFixture.Index(rx * 32, rz * 32), d == 1 ? NetherChunk(rx * 32, rz * 32, y) : EndChunk(rx * 32, rz * 32, y) } };
            WriteJavaRegion(DimRegion(d), rx, rz, c);
        }
    }

    // Plays the server manager for Java snapshot requests: copies the region files (as server-host.ps1 does after save-all flush)
    // and answers with every file and its length.
    sealed class JavaFakeHost : IDisposable
    {
        readonly System.Threading.Mutex mutex;
        readonly System.Threading.Thread thread;
        volatile bool stop;
        public int Requests;
        readonly JavaInstall inst;
        public JavaFakeHost(JavaInstall i, string status, string mode)
        {
            inst = i;
            mutex = new System.Threading.Mutex(true, i.HostMutex);
            File.WriteAllText(i.Status, "{\"Status\":\"" + status + "\",\"World\":\"" + i.World + "\"}", new UTF8Encoding(false));
            thread = new System.Threading.Thread(() =>
            {
                while (!stop)
                {
                    foreach (var f in Directory.GetFiles(i.Commands, "*.cmd.txt"))
                    {
                        string text;
                        try { text = File.ReadAllText(f); File.Delete(f); } catch (IOException) { continue; }
                        Requests++;
                        var id = text.Substring(SnapshotManager.Command.Length);
                        Directory.CreateDirectory(i.Snap);
                        var items = new List<string>();
                        foreach (var r in JavaWorld.RegionFiles(i.Region))
                        {
                            File.Copy(r.FullName, Path.Combine(i.Snap, r.Name), true);
                            items.Add("{\"Name\":\"" + r.Name + "\",\"Length\":" + r.Length + "}");
                        }
                        // The Nether and the End go to DIM-1\ and DIM1\, listed with the folder in front (as server-host.ps1 does).
                        for (int d = 1; d <= 2; d++)
                            foreach (var r in JavaWorld.RegionFiles(JavaWorld.RegionDir(i.WorldDir, d)))
                            {
                                var folder = d == 1 ? "DIM-1" : "DIM1";
                                Directory.CreateDirectory(Path.Combine(i.Snap, folder));
                                File.Copy(r.FullName, Path.Combine(Path.Combine(i.Snap, folder), r.Name), true);
                                items.Add("{\"Name\":\"" + folder + "/" + r.Name + "\",\"Length\":" + r.Length + "}");
                            }
                        var ok = mode == "hold";
                        File.WriteAllText(Path.Combine(i.Snap, "ready-" + id + ".json"), "{\"Id\":\"" + id + "\",\"World\":\"" + i.World + "\",\"Ok\":" + (ok ? "true" : "false") + ",\"Mode\":\"" + mode
                            + "\",\"Reason\":" + (ok ? "null" : "\"test\"") + ",\"HoldMs\":12,\"Queries\":0,\"Files\":[" + string.Join(",", items) + "]}", new UTF8Encoding(false));
                    }
                    System.Threading.Thread.Sleep(50);
                }
            });
            thread.Start();
        }
        public void Dispose()
        {
            stop = true;
            thread.Join();
            mutex.ReleaseMutex();
            mutex.Dispose();
            if (File.Exists(inst.Status)) File.Delete(inst.Status);
        }
    }

    static void JavaSnapshotTests()
    {
        var inst = new JavaInstall(Path.Combine(Work, "java-install"), "My World");
        Check(PanelWorker.OutDir(inst.App, inst.World, true) != PanelWorker.OutDir(inst.App, inst.World) && PanelWorker.DirKey(inst.World, true) == PanelWorker.WorldKey("java:My World"),
            "cache folder: a Java world has its own key (\"java:\" + name)");
        var none = inst.Options();
        Directory.Delete(inst.Region, true);
        var r0 = SnapshotManager.Take(none);
        Check(r0.Mode == null && r0.Skipped == "the world has no region files yet", "stopped: a world without region files -> skipped");
        inst.Write(0, 0, 64);
        inst.Write(-1, 0, 70);
        var r = SnapshotManager.Take(inst.Options());
        Check(r.Mode == "stopped" && r.Error == null && r.PreCopied + r.Copied == 2 && File.Exists(Path.Combine(inst.Snap, "r.0.0.mca")) && File.Exists(Path.Combine(inst.Snap, "r.-1.0.mca")),
            "stopped: region files copied (" + r.Copied + ", pre-copied " + r.PreCopied + ")");
        Check(!Directory.Exists(Path.Combine(inst.Snap, JavaSnapshot.Incoming)), "stopped: the incoming folder is gone afterwards");
        r = SnapshotManager.Take(inst.Options());
        Check(r.Mode == "stopped" && r.Copied == 0 && r.PreCopied == 0, "stopped: nothing changed -> nothing copied");
        inst.Write(0, 0, 66);
        File.Delete(JavaFixture.RegionPath(inst.Region, -1, 0));
        r = SnapshotManager.Take(inst.Options());
        Check(r.Mode == "stopped" && r.PreCopied == 1 && r.Copied == 0 && r.Pruned == 1 && !File.Exists(Path.Combine(inst.Snap, "r.-1.0.mca"))
            && File.ReadAllBytes(Path.Combine(inst.Snap, "r.0.0.mca")).SequenceEqual(File.ReadAllBytes(JavaFixture.RegionPath(inst.Region, 0, 0))),
            "stopped: a changed file is pre-copied and moved in, a removed one pruned (" + r.PreCopied + "/" + r.Copied + "/" + r.Pruned + ")");
        Check(JavaSnapshot.SameRegionFile(JavaFixture.RegionPath(inst.Region, 0, 0), Path.Combine(inst.Snap, "r.0.0.mca")) && !JavaSnapshot.SameRegionFile(JavaFixture.RegionPath(inst.Region, 0, 0), Path.Combine(inst.Snap, "missing.mca")),
            "same region file: length + header");
        // The server writes while the pre-copy runs: the re-check sees the change.
        inst.Write(0, 0, 67);
        var o = inst.Options();
        o.BeforeRecheck = () => inst.Write(1, 1, 60);
        r = SnapshotManager.Take(o);
        Check(r.Mode == null && r.Skipped == "the world changed while copying", "stopped: a file added while copying -> not used");
        File.Delete(JavaFixture.RegionPath(inst.Region, 1, 1));

        // While the server runs: the host copies with save-off / save-all flush and lists the files.
        using (var host = new JavaFakeHost(inst, "running", "hold"))
        {
            inst.Write(0, 0, 68);
            r = SnapshotManager.Take(inst.Options());
            Check(r.Mode == "hold" && r.HoldMs == 12 && host.Requests == 1 && r.Copied == 1, "running: the host's copy is used (mode hold, " + r.Copied + " file)");
        }
        using (new JavaFakeHost(inst, "running", "error"))
        {
            r = SnapshotManager.Take(inst.Options());
            Check(r.Mode == null && r.Error == "snapshot failed: test", "running: a failed host copy -> error");
        }

        // The Nether and the End: snapshot\DIM-1 and snapshot\DIM1, copied and pruned there like the overworld's files.
        int ld;
        string lf;
        Check(JavaSnapshot.ParseListedName("r.0.0.mca", out ld, out lf) && ld == 0 && JavaSnapshot.ParseListedName("DIM-1/r.-1.2.mca", out ld, out lf) && ld == 1 && lf == "r.-1.2.mca"
            && JavaSnapshot.ParseListedName("DIM1/r.0.0.mca", out ld, out lf) && ld == 2 && !JavaSnapshot.ParseListedName("DIM-1/../r.0.0.mca", out ld, out lf)
            && !JavaSnapshot.ParseListedName("DIM2/r.0.0.mca", out ld, out lf) && !JavaSnapshot.ParseListedName("/r.0.0.mca", out ld, out lf)
            && !JavaSnapshot.ParseListedName("DIM-1\\r.0.0.mca", out ld, out lf) && !JavaSnapshot.ParseListedName("DIM-1/DIM1/r.0.0.mca", out ld, out lf),
            "listed names: r.<x>.<z>.mca, DIM-1/... and DIM1/... only");
        inst.WriteDim(1, 0, 0, 40);
        inst.WriteDim(2, -1, 0, 60);
        var snapNether = Path.Combine(Path.Combine(inst.Snap, "DIM-1"), "r.0.0.mca");
        var snapEnd = Path.Combine(Path.Combine(inst.Snap, "DIM1"), "r.-1.0.mca");
        r = SnapshotManager.Take(inst.Options());
        Check(r.Mode == "stopped" && File.Exists(snapNether) && File.Exists(snapEnd) && !Directory.Exists(Path.Combine(Path.Combine(inst.Snap, "DIM-1"), JavaSnapshot.Incoming))
            && JavaSnapshot.SameRegionFile(JavaFixture.RegionPath(inst.DimRegion(1), 0, 0), snapNether), "stopped: the Nether's and the End's region files copied into DIM-1 and DIM1");
        File.Delete(JavaFixture.RegionPath(inst.DimRegion(2), -1, 0));
        r = SnapshotManager.Take(inst.Options());
        Check(r.Mode == "stopped" && r.Pruned == 1 && !File.Exists(snapEnd) && File.Exists(snapNether), "stopped: a removed End region file is pruned from DIM1");
        using (var host = new JavaFakeHost(inst, "running", "hold"))
        {
            inst.WriteDim(1, 0, 0, 42);
            r = SnapshotManager.Take(inst.Options());
            Check(r.Mode == "hold" && r.Copied == 2 && JavaSnapshot.SameRegionFile(JavaFixture.RegionPath(inst.DimRegion(1), 0, 0), snapNether), "running: the host's copy with DIM-1/... names is used (" + r.Copied + " files, " + r.Error + ")");
        }
        inst.WriteDim(2, -1, 0, 60);

        // The panel worker: snapshot + render into the Java world's map folder.
        var code = PanelWorker.Run(inst.Worker(), TextWriter.Null);
        var run = MinimapWorker.ReadKeyValues(Path.Combine(inst.OutDir, "run.txt"));
        Check(code == 0 && run["result"] == "rendered" && run["mode"] == "stopped" && File.Exists(MinimapWorker.TilePath(inst.OutDir, 0, 0, 0, ".png")) && LoadRegion(inst.OutDir, 0, 0).Height[0] == 68,
            "panel worker (Java): snapshot and tiles (" + (run.ContainsKey("result") ? run["result"] : "?") + ")");
        Check(LoadRegion(inst.OutDir, 1, 0, 0) != null && LoadRegion(inst.OutDir, 1, 0, 0).Height[0] == 42 && LoadRegion(inst.OutDir, 2, -1, 0) != null && LoadRegion(inst.OutDir, 2, -1, 0).Height[0] == 60,
            "panel worker (Java): the Nether and the End drawn from the snapshot's DIM-1 and DIM1");
        inst.Settings(true, "bedrock");
        PanelWorker.Run(inst.Worker(), TextWriter.Null);
        run = MinimapWorker.ReadKeyValues(Path.Combine(inst.OutDir, "run.txt"));
        Check(run["result"] == "cancelled" && run["error"] == "the server type was switched", "panel worker (Java): the server type was switched -> cancelled");
        inst.Settings(true, "java");
        var w = inst.Worker();
        w.World = "Other";
        PanelWorker.Run(w, TextWriter.Null);
        Check(MinimapWorker.ReadKeyValues(Path.Combine(PanelWorker.OutDir(inst.App, "Other", true), "run.txt"))["error"] == "another world was selected", "panel worker (Java): level-name read from java\\server.properties");
    }
}
