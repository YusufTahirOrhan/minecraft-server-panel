// Tests of the 3D world view's server side (app\src\World3D.cs, compiled with Minimap.cs and LevelDbFixture.cs).
// Synthetic data only: the resource packs and worlds are generated here (never a Mojang file). Writes only below the work folder
// given as the first argument, which must be inside a test work folder (marked by .msp-test-work) and not under a real server folder.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using MinecraftServerPanel.Minimap;
using MinecraftServerPanel.World3D;

static partial class ProbeWorld3D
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

    static List<Action> Tests = new List<Action>();

    static int Main(string[] args)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        Work = Path.GetFullPath(args[0]);
        if (!InsideTestWork(Work)) { Console.WriteLine("safety: " + Work); return 2; }
        if (Directory.Exists(Work)) Directory.Delete(Work, true);
        Directory.CreateDirectory(Work);
        Tests.InsertRange(0, new Action[] { JsonTests, TgaTests, AtlasTests, MapColourTests, ZipTests, ToolTests });
        AddLaterTests();
        foreach (var t in Tests)
        {
            try { t(); }
            catch (Exception e) { bad++; Console.WriteLine("EXCEPTION " + e); }
        }
        Console.WriteLine("RESULT good=" + good + " bad=" + bad);
        return bad == 0 ? 0 : 1;
    }

    static partial void AddMoreTests();
    static partial void AddJavaTests();
    static void AddLaterTests() { AddMoreTests(); AddJavaTests(); }

    // ---------------------------------------------------------------- JSON with comments
    static void JsonTests()
    {
        var o = Jsonc.Parse("// head\r\n{ /* c */ \"a\": \"x // not a comment\", \"b\": [1, 2.5, -3e2,], \"c\": { \"d\": true, \"e\": null, }, \"f\": \"\\u0041\\\"\" }\r\n// tail") as Dictionary<string, object>;
        Check(o != null && (string)o["a"] == "x // not a comment", "jsonc: // inside a string is text");
        var b = (List<object>)o["b"];
        Check(b.Count == 3 && (double)b[0] == 1 && (double)b[1] == 2.5 && (double)b[2] == -300, "jsonc: numbers, trailing comma in an array");
        Check((bool)Jsonc.Obj(o, "c")["d"] && Jsonc.Obj(o, "c")["e"] == null, "jsonc: nested object with a trailing comma, true, null");
        Check((string)o["f"] == "A\"", "jsonc: escapes");
        Throws<PackException>(() => Jsonc.Parse("{ \"a\": 1 "), "jsonc: unterminated object -> PackException");
        Throws<PackException>(() => Jsonc.Parse("{ \"a\": 1 } x"), "jsonc: text after the value -> PackException");
        Throws<PackException>(() => Jsonc.Parse("/* open"), "jsonc: unterminated comment -> PackException");
        Check(Jsonc.Quote("a\"\\\u00e7") == "\"a\\\"\\\\\\u00e7\"", "jsonc: Quote escapes quotes, backslashes and non-ASCII");
    }

    // ---------------------------------------------------------------- TGA
    // pixels: ARGB rows from the top.
    internal static byte[] MakeTga(uint[] px, int w, int h, int type, int bpp, bool topOrigin)
    {
        var o = new List<byte> { 0, 0, (byte)type, 0, 0, 0, 0, 0, 0, 0, 0, 0, (byte)w, (byte)(w >> 8), (byte)h, (byte)(h >> 8), (byte)bpp, (byte)((topOrigin ? 0x20 : 0) | (bpp == 32 ? 8 : 0)) };
        var order = new List<uint>();
        for (int r = 0; r < h; r++)
        {
            int y = topOrigin ? r : h - 1 - r;
            for (int x = 0; x < w; x++) order.Add(px[y * w + x]);
        }
        Action<uint> put = p =>
        {
            if (type == 3 || type == 11) { o.Add((byte)(p & 0xFF)); return; }
            o.Add((byte)p); o.Add((byte)(p >> 8)); o.Add((byte)(p >> 16));
            if (bpp == 32) o.Add((byte)(p >> 24));
        };
        if (type == 2 || type == 3) foreach (var p in order) put(p);
        else
        {
            // RLE: runs of equal pixels as repeat packets, the rest as raw packets.
            int i = 0;
            while (i < order.Count)
            {
                int run = 1;
                while (i + run < order.Count && run < 128 && order[i + run] == order[i]) run++;
                if (run > 1) { o.Add((byte)(0x80 | (run - 1))); put(order[i]); i += run; continue; }
                int raw = 1;
                while (i + raw < order.Count && raw < 128 && (i + raw + 1 >= order.Count || order[i + raw + 1] != order[i + raw])) raw++;
                o.Add((byte)(raw - 1));
                for (int k = 0; k < raw; k++) put(order[i + k]);
                i += raw;
            }
        }
        return o.ToArray();
    }

    static void TgaTests()
    {
        uint[] px = { 0xFFFF0000, 0xFF00FF00, 0xFF0000FF, 0x80FFFFFF, 0xFF0000FF, 0xFF0000FF };   // 3 x 2
        foreach (var c in new[] { new[] { 2, 32, 0 }, new[] { 2, 32, 1 }, new[] { 10, 32, 0 }, new[] { 10, 32, 1 }, new[] { 2, 24, 0 }, new[] { 10, 24, 1 } })
        {
            var img = Tga.Decode(MakeTga(px, 3, 2, c[0], c[1], c[2] == 1));
            var want = c[1] == 24 ? px.Select(p => p | 0xFF000000u).ToArray() : px;
            Check(img.W == 3 && img.H == 2 && img.P.SequenceEqual(want), "tga type " + c[0] + ", " + c[1] + " bit, " + (c[2] == 1 ? "top" : "bottom") + " origin: pixels in place");
        }
        uint[] grey = { 0xFF101010, 0xFF808080, 0xFFF0F0F0, 0xFF000000 };
        Check(Tga.Decode(MakeTga(grey, 2, 2, 3, 8, false)).P.SequenceEqual(grey), "tga type 3 (grey, 8 bit)");
        var noAlpha = MakeTga(new uint[] { 0x00112233, 0x00445566 }, 2, 1, 2, 32, true);
        Check(Tga.Decode(noAlpha).P.SequenceEqual(new uint[] { 0xFF112233, 0xFF445566 }), "tga 32 bit with alpha all 0: opaque");
        var t = MakeTga(px, 3, 2, 2, 32, true);
        Throws<PackException>(() => Tga.Decode(t.Take(t.Length - 3).ToArray()), "tga truncated -> PackException");
        var mapped = (byte[])t.Clone(); mapped[2] = 1;
        Throws<PackException>(() => Tga.Decode(mapped), "tga type 1 (colour map) -> PackException");
        var huge = (byte[])t.Clone(); huge[12] = 0x01; huge[13] = 0x08;   // 2049 wide
        Throws<PackException>(() => Tga.Decode(huge), "tga wider than 1024 -> PackException");
    }

    // ---------------------------------------------------------------- synthetic pack
    static uint[] Solid(int w, int h, uint c) { return Enumerable.Repeat(c, w * h).ToArray(); }
    static void Png(string root, string rel, uint[] px, int w, int h) { Put(root, rel, Images.EncodePng(px, w, h)); }
    static void Put(string root, string rel, byte[] b)
    {
        var p = Path.Combine(root, rel.Replace('/', '\\'));
        Directory.CreateDirectory(Path.GetDirectoryName(p));
        File.WriteAllBytes(p, b);
    }
    static void Text(string root, string rel, string s) { Put(root, rel, new UTF8Encoding(false).GetBytes(s)); }

    internal const uint Stone = 0xFF808080, GrassTint = 0xFF40A020, Brown = 0xFF996633;

    // A pack in <dir> (the root itself): every texture form of terrain_texture.json, PNG and TGA, an animation strip, alpha kinds,
    // a colormap, comments and trailing commas, and broken references.
    internal static void MakePack(string dir)
    {
        Text(dir, "manifest.json", "{ \"format_version\": 2, \"header\": { \"name\": \"Synthetic pack\", \"version\": [1, 2, 3] } }");
        Text(dir, "blocks.json", "/* synthetic blocks */\r\n{\r\n  \"format_version\": [1, 1, 0],\r\n  \"stone\": { \"textures\": \"stone_key\" },\r\n"
            + "  \"log\": { \"textures\": { \"up\": \"same\", \"down\": \"same\", \"side\": \"logs\" } },\r\n"
            + "  \"grass\": { \"textures\": { \"up\": \"grass_top\", \"down\": \"stone_key\", \"side\": \"grass_side\" }, \"carried_textures\": \"stone_key\" },\r\n"
            + "  \"waterlily\": { \"textures\": \"lily\" },\r\n  \"water\": { \"textures\": { \"up\": \"water\", \"down\": \"water\", \"side\": \"water\" } },\r\n"
            + "  \"furnace\": { \"textures\": { \"side\": \"stone_key\", \"south\": \"varied\", \"up\": \"stone_key\", \"down\": \"stone_key\" } },\r\n"
            + "  \"glass\": { \"textures\": \"glass\" }, \"ice\": { \"textures\": \"ice\" },\r\n  // broken references\r\n"
            + "  \"nothing\": { \"textures\": \"missing\" }, \"unknownkey\": { \"textures\": \"nokey\" }, \"evil\": { \"textures\": \"evil\" },\r\n"
            + "  \"big\": { \"textures\": \"big\" }, \"wide\": { \"textures\": \"wide\" },\r\n"
            + "  \"minecraft:leaves\": { \"textures\": \"leaves\" },\r\n  \"sound_only\": { \"sound\": \"stone\" },\r\n}\r\n");
        Text(dir, "textures/terrain_texture.json", "// synthetic terrain\r\n{\r\n  \"resource_pack_name\": \"synthetic\",\r\n  \"texture_name\": \"atlas.terrain\",\r\n  \"texture_data\": {\r\n"
            + "    \"stone_key\": { \"textures\": \"textures/blocks/stone\" },\r\n"
            + "    \"logs\": { \"textures\": [ \"textures/blocks/log_a\", \"textures/blocks/log_b\" ] },\r\n"
            + "    \"same\": { \"textures\": [ \"textures/blocks/stone\", \"textures/blocks/stone\" ] },\r\n"
            + "    \"grass_top\": { \"textures\": [ \"textures/blocks/grass_top\" ] },\r\n"
            + "    \"grass_side\": { \"textures\": [ { \"path\": \"textures/blocks/grass_side\", \"overlay_color\": \"#df6827\" } ] },\r\n"
            + "    \"lily\": { \"textures\": [ { \"path\": \"textures/blocks/waterlily\", \"tint_color\": \"#208030\" } ] },\r\n"
            + "    \"water\": { \"textures\": \"textures/blocks/water_still_grey\" },\r\n"
            + "    \"varied\": { \"textures\": { \"variations\": [ { \"path\": \"textures/blocks/var_a\" }, { \"path\": \"textures/blocks/var_b\" } ] } },\r\n"
            + "    \"glass\": { \"textures\": \"textures/blocks/glass\" }, \"ice\": { \"textures\": \"textures/blocks/ice\" },\r\n"
            + "    \"leaves\": { \"textures\": [ \"textures/blocks/leaves_oak\", \"textures/blocks/leaves_cherry\" ] },\r\n"
            + "    \"missing\": { \"textures\": \"textures/blocks/nothing\" }, \"evil\": { \"textures\": \"../../outside\" },\r\n"
            + "    \"big\": { \"textures\": \"textures/blocks/big\" }, \"wide\": { \"textures\": \"textures/blocks/wide\" },\r\n"
            + "  }\r\n}\r\n");
        Text(dir, "textures/flipbook_textures.json", "// animated\r\n[ { \"flipbook_texture\": \"textures/blocks/water_still_grey\", \"atlas_tile\": \"water\", \"ticks_per_frame\": 2 } ]\r\n");
        Png(dir, "textures/colormap/grass.png", Solid(256, 256, GrassTint), 256, 256);
        Png(dir, "textures/blocks/stone.png", Solid(16, 16, Stone), 16, 16);
        // log_a: 32 x 32, 24 bit TGA from the bottom, four quadrants (resampled to 16 x 16).
        var q = new uint[32 * 32];
        for (int y = 0; y < 32; y++) for (int x = 0; x < 32; x++) q[y * 32 + x] = y < 16 ? (x < 16 ? 0xFFFF0000u : 0xFF00FF00u) : (x < 16 ? 0xFF0000FFu : 0xFFFFFF00u);
        Put(dir, "textures/blocks/log_a.tga", MakeTga(q, 32, 32, 2, 24, false));
        var b = Solid(16, 16, 0xFF203040); b[0] = 0xFFABCDEF;
        Put(dir, "textures/blocks/log_b.tga", MakeTga(b, 16, 16, 10, 32, true));
        // log_b also as PNG: the PNG wins.
        Png(dir, "textures/blocks/log_b.png", Solid(16, 16, 0xFF203040), 16, 16);
        var gs = new uint[256];
        for (int i = 0; i < 256; i++) gs[i] = i < 128 ? Stone : (Brown & 0x00FFFFFF);   // top half: grey grass (alpha 255), bottom: dirt (alpha 0)
        Put(dir, "textures/blocks/grass_side.tga", MakeTga(gs, 16, 16, 2, 32, false));
        Png(dir, "textures/blocks/grass_top.png", Solid(16, 16, 0xFFFFFFFF), 16, 16);
        Png(dir, "textures/blocks/waterlily.png", Solid(16, 16, 0xFFFFFFFF), 16, 16);
        var strip = new uint[16 * 48];
        for (int i = 0; i < strip.Length; i++) strip[i] = i < 256 ? 0xFFFFFFFF : 0xFF0000FF;   // frame 0 white, frames 1-2 blue
        Png(dir, "textures/blocks/water_still_grey.png", strip, 16, 48);
        Png(dir, "textures/blocks/var_a.png", Solid(16, 16, 0xFF111111), 16, 16);
        Png(dir, "textures/blocks/var_b.png", Solid(16, 16, 0xFF222222), 16, 16);
        var glass = Solid(16, 16, 0xFFC0DBE0); for (int i = 17; i < 256; i += 2) glass[i] = 0;
        Png(dir, "textures/blocks/glass.png", glass, 16, 16);
        Png(dir, "textures/blocks/ice.png", Solid(16, 16, 0x8091B7FD), 16, 16);
        Png(dir, "textures/blocks/leaves_oak.png", Solid(16, 16, 0xFFFFFFFF), 16, 16);
        Png(dir, "textures/blocks/leaves_cherry.png", Solid(16, 16, 0xFFE5ADC2), 16, 16);
        var junk = new byte[(1 << 20) + 10];
        junk[0] = 0x89;
        Put(dir, "textures/blocks/big.png", junk);                                  // over 1 MB: counts as missing
        Png(dir, "textures/blocks/wide.png", Solid(1025, 1, 0xFF000000), 1025, 1);  // over 1024 pixels: counts as missing
        Text(dir, "../outside.png", "not a picture");
    }

    static uint Pixel(uint[] atlas, int width, int slot, int x, int y)
    {
        return atlas[((slot / AtlasBuilder.PerRow) * 16 + y) * width + (slot % AtlasBuilder.PerRow) * 16 + x];
    }

    static uint[] LoadPng(string path, out int w, out int h)
    {
        using (var bmp = new System.Drawing.Bitmap(path))
        {
            w = bmp.Width; h = bmp.Height;
            var p = new uint[w * h];
            for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) p[y * w + x] = (uint)bmp.GetPixel(x, y).ToArgb();
            return p;
        }
    }

    static string PackDir { get { return Path.Combine(Work, "pack"); } }
    static string OutDir { get { return Path.Combine(Work, "world3d"); } }

    static void AtlasTests()
    {
        MakePack(PackDir);
        var r = AtlasBuilder.Build(PackDir, OutDir, Console.Out);
        Check(System.Text.RegularExpressions.Regex.IsMatch(r.Key, "^[0-9a-f]{12}$") && !r.Reused, "atlas: built, 12 hex digit key");
        Check(r.Name == "Synthetic pack" && r.Version == "1.2.3", "atlas: name and version from manifest.json");
        var info = AtlasInfo.Load(Path.Combine(Path.Combine(OutDir, "atlas"), r.Key));
        int w, h;
        var px = LoadPng(Path.Combine(info.Dir, "atlas.png"), out w, out h);
        Check(w == 1024 && h % 16 == 0 && h >= 16 && info.Count == r.Count && info.Key == r.Key, "atlas: 1024 wide, rows of 16, count matches (" + info.Count + ")");
        int stone = info.Keys["stone_key"][0];
        Check(Pixel(px, w, stone, 5, 5) == Stone && info.Alpha[stone] == 'o', "atlas: stone slot grey and opaque");
        Check(info.Keys["same"].Length == 2 && info.Keys["same"].All(s => s == stone), "atlas: array of identical paths -> one slot, reused by another key");
        var logs = info.Keys["logs"];
        Check(logs.Length == 2 && logs[0] != logs[1] && logs.All(s => s >= 0), "atlas: array of variants -> one slot each");
        Check(Pixel(px, w, logs[0], 0, 0) == 0xFFFF0000 && Pixel(px, w, logs[0], 15, 0) == 0xFF00FF00 && Pixel(px, w, logs[0], 0, 15) == 0xFF0000FF && Pixel(px, w, logs[0], 15, 15) == 0xFFFFFF00,
            "atlas: 32 x 32 bottom-origin TGA resampled to 16 x 16, quadrants in place");
        Check(Pixel(px, w, logs[1], 0, 0) == 0xFF203040, "atlas: .png is preferred over .tga");
        int gside = info.Keys["grass_side"][0];
        uint tinted = 0xFF000000u | ((0x80u * 0x40 / 255) << 16) | ((0x80u * 0xA0 / 255) << 8) | (0x80u * 0x20 / 255);
        Check(Pixel(px, w, gside, 3, 2) == tinted && Pixel(px, w, gside, 3, 12) == Brown && info.Alpha[gside] == 'o',
            "atlas: grass_side overlay: opaque part tinted with the grass colormap, transparent part kept, result opaque");
        Check(Pixel(px, w, info.Keys["grass_top"][0], 7, 7) == GrassTint, "atlas: grass_top tinted with the grass colormap colour");
        Check(Pixel(px, w, info.Keys["lily"][0], 1, 1) == 0xFF208030, "atlas: tint_color multiplies the texture");
        int water = info.Keys["water"][0];
        Check(Pixel(px, w, water, 0, 15) == 0xFF44AFF5 && Pixel(px, w, water, 15, 0) == 0xFF44AFF5, "atlas: animation strip cropped to the first frame and tinted with the water colour");
        Check(Pixel(px, w, info.Keys["varied"][0], 2, 2) == 0xFF111111, "atlas: variations -> the first");
        Check(info.Alpha[info.Keys["glass"][0]] == 'c' && info.Alpha[info.Keys["ice"][0]] == 't', "atlas: alpha kinds cutout (glass) and translucent (ice)");
        var leaves = info.Keys["leaves"];
        Check(Pixel(px, w, leaves[0], 1, 1) == (0xFF000000u | TintRules.FoliageDefault) && Pixel(px, w, leaves[1], 1, 1) == 0xFFE5ADC2,
            "atlas: oak leaves tinted (no foliage colormap: default), cherry leaves not");
        Check(info.Blocks["log"].SequenceEqual(new[] { "same", "same", "logs", "logs", "logs", "logs" }), "atlas: blocks.json up/down/side -> six faces");
        Check(info.Blocks["furnace"][3] == "varied" && info.Blocks["furnace"][2] == "stone_key", "atlas: blocks.json south texture kept, other sides from side");
        Check(info.Blocks.ContainsKey("leaves") && !info.Blocks.ContainsKey("sound_only"), "atlas: minecraft: prefix removed; blocks without textures skipped");
        Check(info.Unresolved.Contains("nokey") && info.Unresolved.Contains("textures/blocks/nothing") && info.Unresolved.Contains("evil")
            && info.Unresolved.Contains("textures/blocks/big") && info.Unresolved.Contains("textures/blocks/wide"),
            "atlas: unresolved: unknown key, missing file, path with .., over 1 MB, over 1024 px (" + string.Join(", ", info.Unresolved) + ")");
        Check(info.Keys["missing"].SequenceEqual(new[] { -1 }), "atlas: missing texture -> slot -1");

        // Cache reuse: the same pack again -> nothing decoded, same key.
        var again = AtlasBuilder.Build(PackDir, OutDir, null);
        Check(again.Reused && again.Key == r.Key && again.Count == r.Count, "atlas: unchanged pack -> reused");
        // A changed texture (size) -> another key, the old atlas removed.
        Png(PackDir, "textures/blocks/var_b.png", Solid(32, 32, 0xFF222222), 32, 32);
        var changed = AtlasBuilder.Build(PackDir, OutDir, null);
        Check(changed.Key != r.Key && !changed.Reused && Directory.GetDirectories(Path.Combine(OutDir, "atlas")).Length == 1, "atlas: changed pack -> new key, only the current atlas kept");
        Png(PackDir, "textures/blocks/var_b.png", Solid(16, 16, 0xFF222222), 16, 16);

        // Errors.
        Throws<PackException>(() => AtlasBuilder.Build(Path.Combine(Work, "no-such-pack"), OutDir, null), "pack not found -> PackException");
        Directory.CreateDirectory(Path.Combine(Work, "empty-pack"));
        Throws<PackException>(() => AtlasBuilder.Build(Path.Combine(Work, "empty-pack"), OutDir, null), "folder without blocks.json -> PackException");
        var nested = Path.Combine(Work, "nested");
        MakePack(Path.Combine(nested, @"bedrock-samples\resource_pack"));
        var n = AtlasBuilder.Build(nested, Path.Combine(Work, "world3d-nested"), null);
        Check(n.Key == r.Key, "pack root found two levels below the chosen folder (same key)");
        Text(PackDir, "blocks.json", "{ \"stone\": { \"textures\": \"stone_key\" ");
        Throws<PackException>(() => AtlasBuilder.Build(PackDir, Path.Combine(Work, "world3d-bad"), null), "broken blocks.json -> PackException");
        MakePack(PackDir);
    }

    // ---------------------------------------------------------------- 2D map colours from the atlas (MapColours)
    // Only the synthetic pack of MakePack (generated solid-colour pictures), never real game files.
    static BlockState Blk(string name, params string[] states)
    {
        var b = new BlockState { Name = name, FullName = "minecraft:" + name, States = new SortedDictionary<string, string>(StringComparer.Ordinal) };
        for (int i = 0; i + 1 < states.Length; i += 2) b.States[states[i]] = states[i + 1];
        return b;
    }

    static void MapColourTests()
    {
        // Slot averages: opaque pixels only (alpha >= 128), rounded; a slot without one -> 0.
        var img = new Img { W = 32, H = 16, P = new uint[32 * 16] };
        for (int y = 0; y < 16; y++)
            for (int x = 0; x < 16; x++)
            {
                img.P[y * 32 + x] = 0x7FFFFFFFu;                                                    // slot 0: alpha 127 everywhere
                img.P[y * 32 + 16 + x] = x < 8 ? 0xFF102030u : (y < 8 ? 0x80305070u : 0x00FFFFFFu);  // slot 1: half opaque, a quarter alpha 128, a quarter clear
            }
        var sc = MapColours.SlotColours(img, 2);
        Check(sc[0] == 0 && sc[1] == 0xFF000000u + ((uint)((0x10 * 128 + 0x30 * 64 + 96) / 192) << 16) + ((uint)((0x20 * 128 + 0x50 * 64 + 96) / 192) << 8) + (uint)((0x30 * 128 + 0x70 * 64 + 96) / 192),
            "map colours: slot average over the pixels with alpha >= 128; none -> 0 (" + sc[1].ToString("X8") + ")");

        MakePack(PackDir);
        var outDir = Path.Combine(Work, "world3d-colours");
        var r = AtlasBuilder.Build(PackDir, outDir, null);
        var file = Path.Combine(r.Dir, MapColours.FileName);
        Check(!File.Exists(file), "map colours: not part of the atlas itself");
        var p = MapColours.Palette(r.Dir, r.Key);
        Check(p.Key == "atlas-" + r.Key + "-v1" && p.ColourOf != null && File.Exists(file), "map colours: palette key from the atlas key; " + MapColours.FileName + " written next to the atlas");
        Func<BlockState, uint> of = p.ColourOf;
        Check(of(Blk("stone")) == Stone, "map colours: stone = its solid texture");
        Check(of(Blk("grass")) == GrassTint && of(Blk("grass_block")) == GrassTint, "map colours: grass top (and grass_block, alias as in the 3D view) carries the grass colormap tint");
        Check(of(Blk("leaves")) == (0xFF000000u | TintRules.FoliageDefault) && of(Blk("leaves", "old_leaf_type", "spruce")) == 0xFFE5ADC2u,
            "map colours: leaves tinted with the foliage colour; the state picks the texture variant like the 3D view");
        Check(p.Water == 0xFF44AFF5u && of(Blk("water")) == 0xFF44AFF5u, "map colours: water = grey water texture tinted with the 3D view's water colour");
        Check(of(Blk("glass")) == 0xFFC0DBE0u && of(Blk("ice")) == 0xFF91B7FDu, "map colours: cutout and translucent textures -> average of their opaque pixels");
        Check(of(Blk("log")) == Stone && of(Blk("log", "pillar_axis", "x")) == 0xFF808040u, "map colours: top face like the 3D view (a log on its side shows its bark on top)");
        Check(of(Blk("diamond_block")) == 0 && of(Blk("nothing")) == 0, "map colours: blocks without an atlas entry or texture -> 0");
        uint c;
        bool known;
        MinimapColors.Palette = p;
        try
        {
            Check(MinimapColors.Classify(Blk("stone"), out c, out known) == MinimapColors.KindOpaque && c == Stone, "map colours in the map: stone from the atlas");
            Check(MinimapColors.Classify(Blk("diamond_block"), out c, out known) == MinimapColors.KindOpaque && c == 0xFF62EDE4u, "map colours in the map: a block missing in the atlas keeps the built-in colour");
            Check(MinimapColors.Classify(Blk("tallgrass"), out c, out known) == MinimapColors.KindTransparent, "map colours in the map: plants stay transparent");
            // The 3D view's flat colours never ask the palette (no recursion through the resolver).
            var m = new BlockResolver(null).Resolve(Blk("stone"));
            Check(m.Colour == 0xFF7D7D7Du, "map colours: the 3D view's flat colour stays the built-in one");
        }
        finally { MinimapColors.Palette = null; }

        // Cache: read back when it belongs to the atlas (a changed entry shows), recomputed when key, count or an entry is wrong.
        var stoneSlot = AtlasInfo.Load(r.Dir).Keys["stone_key"][0];
        var d = MinimapWorker.ReadKeyValues(file);
        var list = d["colours"].Split(',');
        Check(d["key"] == p.Key && list.Length == r.Count && list[stoneSlot] == "808080", "map colours: cache file holds the key, the slot count and one colour per slot");
        Action<string, string, string> write = (key, count, colours) =>
        {
            var o = new Dictionary<string, string> { { "key", key }, { "count", count }, { "colours", colours } };
            MinimapWorker.WriteKeyValues(file, o);
        };
        list[stoneSlot] = "123456";
        write(p.Key, d["count"], string.Join(",", list));
        Check(MapColours.Palette(r.Dir, r.Key).ColourOf(Blk("stone")) == 0xFF123456u, "map colours: a cache file of this atlas is used (not recomputed)");
        write("atlas-" + r.Key + "-v0", d["count"], string.Join(",", list));
        Check(MapColours.Palette(r.Dir, r.Key).ColourOf(Blk("stone")) == Stone && MinimapWorker.ReadKeyValues(file)["key"] == p.Key, "map colours: cache of another version -> recomputed and rewritten");
        write(p.Key, (r.Count + 1).ToString(), string.Join(",", list) + ",-");
        Check(MapColours.Palette(r.Dir, r.Key).ColourOf(Blk("stone")) == Stone, "map colours: cache with another slot count -> recomputed");
        list[0] = "zz";
        write(p.Key, d["count"], string.Join(",", list));
        Check(MapColours.Palette(r.Dir, r.Key).ColourOf(Blk("stone")) == Stone && MinimapWorker.ReadKeyValues(file)["colours"].Split(',')[stoneSlot] == "808080",
            "map colours: damaged cache entry -> recomputed");

        // No usable atlas: a palette with the key but no colours (the map keeps the built-in table and is not redrawn again and again).
        var none = MapColours.Palette(Path.Combine(Work, "no-atlas"), "0123456789ab");
        Check(none.Key == "atlas-0123456789ab-v1" && none.ColourOf == null && none.Water == 0, "map colours: atlas folder missing -> key only, built-in colours");
        var other = MapColours.Palette(r.Dir, "0123456789ab");
        Check(other.ColourOf == null, "map colours: atlas of another key -> not used");
        File.WriteAllBytes(Path.Combine(r.Dir, "atlas.png"), new byte[] { 1, 2, 3 });
        File.Delete(file);
        var broken = MapColours.Palette(r.Dir, r.Key);
        Check(broken.Key == p.Key && broken.ColourOf == null && !File.Exists(file), "map colours: unreadable atlas.png -> key only, nothing cached");

    }

    static byte[] Zip(params KeyValuePair<string, byte[]>[] entries)
    {
        var ms = new MemoryStream();
        using (var z = new ZipArchive(ms, ZipArchiveMode.Create, true))
            foreach (var e in entries)
            {
                var entry = z.CreateEntry(e.Key);
                using (var s = entry.Open()) s.Write(e.Value, 0, e.Value.Length);
            }
        return ms.ToArray();
    }

    static void ZipTests()
    {
        // The same pack as a zip with a top folder (like the bedrock-samples download), plus entries that must be ignored.
        var entries = new List<KeyValuePair<string, byte[]>>();
        foreach (var f in Directory.GetFiles(PackDir, "*", SearchOption.AllDirectories))
            entries.Add(new KeyValuePair<string, byte[]>("bedrock-samples-v9.9/resource_pack/" + f.Substring(PackDir.Length + 1).Replace('\\', '/'), File.ReadAllBytes(f)));
        entries.Add(new KeyValuePair<string, byte[]>("bedrock-samples-v9.9/behavior_pack/blocks.json", Encoding.UTF8.GetBytes("{}")));
        entries.Add(new KeyValuePair<string, byte[]>("../outside/blocks.json", Encoding.UTF8.GetBytes("{}")));
        var zipPath = Path.Combine(Work, "pack.zip");
        File.WriteAllBytes(zipPath, Zip(entries.ToArray()));
        var folder = AtlasBuilder.Build(PackDir, Path.Combine(Work, "world3d-zip"), null);
        var zipped = AtlasBuilder.Build(zipPath, Path.Combine(Work, "world3d-zip"), null);
        Check(zipped.Reused && zipped.Key == folder.Key, "zip with a top folder: same key as the folder, atlas reused");
        var fresh = AtlasBuilder.Build(zipPath, Path.Combine(Work, "world3d-zip2"), null);
        var a = File.ReadAllBytes(Path.Combine(Path.Combine(Path.Combine(Work, @"world3d-zip\atlas"), folder.Key), "atlas.png"));
        var b = File.ReadAllBytes(Path.Combine(Path.Combine(Path.Combine(Work, @"world3d-zip2\atlas"), fresh.Key), "atlas.png"));
        Check(!fresh.Reused && a.SequenceEqual(b), "zip and folder give the same atlas picture");
        // Zip slip: names with .., rooted names and backslashes are never used as the pack.
        File.WriteAllBytes(Path.Combine(Work, "slip.zip"), Zip(new KeyValuePair<string, byte[]>("../x/blocks.json", Encoding.UTF8.GetBytes("{}")),
            new KeyValuePair<string, byte[]>("../x/textures/terrain_texture.json", Encoding.UTF8.GetBytes("{\"texture_data\":{}}")),
            new KeyValuePair<string, byte[]>("y\\blocks.json", Encoding.UTF8.GetBytes("{}")),
            new KeyValuePair<string, byte[]>("y\\textures\\terrain_texture.json", Encoding.UTF8.GetBytes("{\"texture_data\":{}}"))));
        Throws<PackException>(() => PackSource.Open(Path.Combine(Work, "slip.zip")).Dispose(), "zip with only .. / backslash names: no pack root");
        Check(!PackSource.SafeRelative("../a") && !PackSource.SafeRelative("/a") && !PackSource.SafeRelative("a\\b") && !PackSource.SafeRelative("c:/a")
            && !PackSource.SafeRelative("a//b") && !PackSource.SafeRelative("a/./b") && PackSource.SafeRelative("textures/blocks/stone.png"), "SafeRelative rules");
        File.WriteAllText(Path.Combine(Work, "not-a-zip.zip"), "hello");
        Throws<PackException>(() => PackSource.Open(Path.Combine(Work, "not-a-zip.zip")).Dispose(), "a file that is not a zip -> PackException");
        Check(!File.Exists(Path.Combine(Work, @"world3d-zip\outside.png")) && !Directory.Exists(Path.Combine(Work, "x")), "nothing written outside the output folder");
    }

    static void ToolTests()
    {
        var o = new StringWriter();
        var outDir = Path.Combine(Work, "world3d-tool");
        Check(World3DTool.Run(new[] { "--world3d-atlas", "--pack", PackDir, "--out", outDir }, o) == 0, "--world3d-atlas: exit 0");
        var run = MinimapWorker.ReadKeyValues(Path.Combine(outDir, "atlas-run.txt"));
        Check(run["result"] == "ok" && run["pack"] == PackDir && run["key"].Length == 12 && int.Parse(run["count"]) > 5 && run["reused"] == "0" && run.ContainsKey("ms"),
            "--world3d-atlas: atlas-run.txt result ok, pack, key, count");
        Check(File.Exists(Path.Combine(Path.Combine(Path.Combine(outDir, "atlas"), run["key"]), MapColours.FileName)), "--world3d-atlas: the 2D map colours (" + MapColours.FileName + ") prepared next to the atlas");
        Check(World3DTool.Run(new[] { "--world3d-atlas", "--pack", Path.Combine(Work, "nope"), "--out", outDir }, o) == 1, "--world3d-atlas missing pack: exit 1");
        run = MinimapWorker.ReadKeyValues(Path.Combine(outDir, "atlas-run.txt"));
        Check(run["result"] == "error" && run["error"].StartsWith("not found"), "--world3d-atlas missing pack: result error with the reason");
        Check(World3DTool.Run(new[] { "--world3d-atlas", "--pack" }, o) == 2 && World3DTool.Run(new[] { "--world3d-atlas", "--x", "1" }, o) == 2, "--world3d-atlas bad arguments: exit 2");
    }
}
