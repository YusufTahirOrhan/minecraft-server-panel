// Minecraft Server Panel - world map for Java worlds: a read-only reader for Anvil region files (r.<x>.<z>.mca) and the parts of
// the map that differ from Bedrock (Minimap.cs): big-endian NBT, the chunk sections (block palettes + packed longs), Java block
// names and states mapped onto the Bedrock names that the map colours (MinimapColors, MapPalette) and the 3D view's block models
// (World3D.cs BlockResolver) know, the region-file renderer (the same tiles, cache and shading as Bedrock), the 3D view's areas and
// the snapshot copy of the region files. Nothing here writes into a world folder: region files are opened with
// FileShare.ReadWrite | FileShare.Delete and only read. Like Minimap.cs it does not depend on the panel; the tests compile it
// together with Minimap.cs.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace MinecraftServerPanel.Minimap
{
    // ------------------------------------------------------------------------------------------------ NBT (big-endian)
    // Java Edition NBT. Values: TAG_Byte/Short/Int -> int, TAG_Long -> long, TAG_Float -> float, TAG_Double -> double, TAG_Byte_Array
    // -> byte[], TAG_String -> string (modified UTF-8), TAG_List -> List<object>, TAG_Compound -> Dictionary<string, object>,
    // TAG_Int_Array -> int[], TAG_Long_Array -> long[]. Compound entries whose name is in `skip` are stepped over without being
    // built (light, heightmaps, entities, ...: the map does not need them).
    static class Nbt
    {
        internal const int MaxDepth = 64;

        internal static Dictionary<string, object> ReadRoot(byte[] b, int pos, int end, HashSet<string> skip)
        {
            if (pos >= end || b[pos] != 10) throw new InvalidDataException("NBT root is not a compound");
            pos++;
            ReadString(b, ref pos, end);
            return ReadCompound(b, ref pos, end, 0, skip);
        }

        static void Need(int pos, long n, int end) { if (n < 0 || pos + n > end) throw new InvalidDataException("truncated NBT"); }

        internal static int I32(byte[] b, int p) { return (b[p] << 24) | (b[p + 1] << 16) | (b[p + 2] << 8) | b[p + 3]; }
        static long I64(byte[] b, int p) { return ((long)(uint)I32(b, p) << 32) | (uint)I32(b, p + 4); }

        static string ReadString(byte[] b, ref int pos, int end)
        {
            Need(pos, 2, end);
            int n = (b[pos] << 8) | b[pos + 1];
            pos += 2;
            Need(pos, n, end);
            var s = ModifiedUtf8(b, pos, n);
            pos += n;
            return s;
        }

        // Java's modified UTF-8: U+0000 as C0 80, characters outside the BMP as two 3-byte surrogates. Bad bytes become U+FFFD.
        internal static string ModifiedUtf8(byte[] b, int pos, int n)
        {
            bool ascii = true;
            for (int i = 0; i < n; i++) if (b[pos + i] >= 0x80) { ascii = false; break; }
            if (ascii) return Encoding.ASCII.GetString(b, pos, n);
            var sb = new StringBuilder(n);
            int end = pos + n;
            while (pos < end)
            {
                int c = b[pos];
                if (c < 0x80) { sb.Append((char)c); pos++; }
                else if ((c & 0xE0) == 0xC0 && pos + 1 < end && (b[pos + 1] & 0xC0) == 0x80) { sb.Append((char)(((c & 0x1F) << 6) | (b[pos + 1] & 0x3F))); pos += 2; }
                else if ((c & 0xF0) == 0xE0 && pos + 2 < end && (b[pos + 1] & 0xC0) == 0x80 && (b[pos + 2] & 0xC0) == 0x80)
                { sb.Append((char)(((c & 0x0F) << 12) | ((b[pos + 1] & 0x3F) << 6) | (b[pos + 2] & 0x3F))); pos += 3; }
                else { sb.Append('\uFFFD'); pos++; }
            }
            return sb.ToString();
        }

        static Dictionary<string, object> ReadCompound(byte[] b, ref int pos, int end, int depth, HashSet<string> skip)
        {
            if (depth > MaxDepth) throw new InvalidDataException("NBT too deep");
            var d = new Dictionary<string, object>(StringComparer.Ordinal);
            while (true)
            {
                Need(pos, 1, end);
                byte type = b[pos++];
                if (type == 0) return d;
                var name = ReadString(b, ref pos, end);
                if (skip != null && skip.Contains(name)) { Skip(b, ref pos, end, type, depth); continue; }
                d[name] = ReadPayload(b, ref pos, end, type, depth, skip);
            }
        }

        static int Count(byte[] b, ref int pos, int end, long unit)
        {
            Need(pos, 4, end);
            int n = I32(b, pos);
            pos += 4;
            if (n < 0) throw new InvalidDataException("negative NBT length");
            Need(pos, unit * n, end);
            return n;
        }

        static object ReadPayload(byte[] b, ref int pos, int end, byte type, int depth, HashSet<string> skip)
        {
            switch (type)
            {
                case 1: Need(pos, 1, end); return (int)(sbyte)b[pos++];
                case 2: Need(pos, 2, end); pos += 2; return (int)(short)((b[pos - 2] << 8) | b[pos - 1]);
                case 3: Need(pos, 4, end); pos += 4; return I32(b, pos - 4);
                case 4: Need(pos, 8, end); pos += 8; return I64(b, pos - 8);
                case 5: Need(pos, 4, end); pos += 4; return BitConverter.ToSingle(BitConverter.GetBytes(I32(b, pos - 4)), 0);
                case 6: Need(pos, 8, end); pos += 8; return BitConverter.Int64BitsToDouble(I64(b, pos - 8));
                case 7:
                    {
                        int n = Count(b, ref pos, end, 1);
                        var a = new byte[n];
                        Buffer.BlockCopy(b, pos, a, 0, n);
                        pos += n;
                        return a;
                    }
                case 8: return ReadString(b, ref pos, end);
                case 9:
                    {
                        Need(pos, 1, end);
                        byte et = b[pos++];
                        int n = Count(b, ref pos, end, 0);
                        if (n > 0 && (et == 0 || et > 12)) throw new InvalidDataException("bad NBT list type");
                        if (depth >= MaxDepth) throw new InvalidDataException("NBT too deep");
                        var l = new List<object>(Math.Min(n, 4096));
                        for (int i = 0; i < n; i++)
                        {
                            var v = ReadPayload(b, ref pos, end, et, depth + 1, skip);
                            // A list of mixed types (newer versions) stores its elements as compounds; one that is not a
                            // compound is wrapped in a compound with a single entry named "".
                            var c = v as Dictionary<string, object>;
                            object inner;
                            if (c != null && c.Count == 1 && c.TryGetValue("", out inner)) v = inner;
                            l.Add(v);
                        }
                        return l;
                    }
                case 10: return ReadCompound(b, ref pos, end, depth + 1, skip);
                case 11:
                    {
                        int n = Count(b, ref pos, end, 4);
                        var a = new int[n];
                        for (int i = 0; i < n; i++) { a[i] = I32(b, pos); pos += 4; }
                        return a;
                    }
                case 12:
                    {
                        int n = Count(b, ref pos, end, 8);
                        var a = new long[n];
                        for (int i = 0; i < n; i++) { a[i] = I64(b, pos); pos += 8; }
                        return a;
                    }
                default: throw new InvalidDataException("unknown NBT tag type " + type);
            }
        }

        static void Skip(byte[] b, ref int pos, int end, byte type, int depth)
        {
            if (depth > MaxDepth) throw new InvalidDataException("NBT too deep");
            switch (type)
            {
                case 1: Need(pos, 1, end); pos += 1; return;
                case 2: Need(pos, 2, end); pos += 2; return;
                case 3: case 5: Need(pos, 4, end); pos += 4; return;
                case 4: case 6: Need(pos, 8, end); pos += 8; return;
                case 7: { int n = Count(b, ref pos, end, 1); pos += n; return; }
                case 8: { Need(pos, 2, end); int n = (b[pos] << 8) | b[pos + 1]; pos += 2; Need(pos, n, end); pos += n; return; }
                case 9:
                    {
                        Need(pos, 1, end);
                        byte et = b[pos++];
                        int n = Count(b, ref pos, end, 0);
                        if (n > 0 && (et == 0 || et > 12)) throw new InvalidDataException("bad NBT list type");
                        for (int i = 0; i < n; i++) Skip(b, ref pos, end, et, depth + 1);
                        return;
                    }
                case 10:
                    while (true)
                    {
                        Need(pos, 1, end);
                        byte t = b[pos++];
                        if (t == 0) return;
                        Need(pos, 2, end);
                        int n = (b[pos] << 8) | b[pos + 1];
                        pos += 2;
                        Need(pos, n, end);
                        pos += n;
                        Skip(b, ref pos, end, t, depth + 1);
                    }
                case 11: { int n = Count(b, ref pos, end, 4); pos += 4 * n; return; }
                case 12: { int n = Count(b, ref pos, end, 8); pos += 8 * n; return; }
                default: throw new InvalidDataException("unknown NBT tag type " + type);
            }
        }

        internal static object Get(Dictionary<string, object> d, string key) { object v; return d != null && d.TryGetValue(key, out v) ? v : null; }
    }

    // ------------------------------------------------------------------------------------------------ region files
    // r.<x>.<z>.mca: 32 x 32 chunks. Header: 1024 locations (u24 offset in 4 KiB sectors, u8 sector count), 1024 timestamps (u32).
    // A chunk: u32 length (of what follows), u8 compression (1 gzip, 2 zlib, 3 none, 4 LZ4; +128: stored in c.<x>.<z>.mca outside),
    // then the compressed NBT. Chunk index i = (z & 31) * 32 + (x & 31), the same as RegionData's chunk index.
    sealed class RegionFile
    {
        internal const int HeaderBytes = 8192, SectorBytes = 4096;
        public int X, Z;
        public byte[] Data;

        internal static RegionFile Read(string path, int x, int z)
        {
            return new RegionFile { X = x, Z = z, Data = Bin.ReadAllShared(path) };
        }

        internal int Offset(int i) { return Data.Length < HeaderBytes ? 0 : (Data[4 * i] << 16) | (Data[4 * i + 1] << 8) | Data[4 * i + 2]; }
        internal int Sectors(int i) { return Data.Length < HeaderBytes ? 0 : Data[4 * i + 3]; }
        internal int Timestamp(int i) { return Data.Length < HeaderBytes ? 0 : Nbt.I32(Data, 4096 + 4 * i); }

        // A chunk is stored (its location is set). A location pointing into the header or past the end counts as stored but
        // damaged (Payload says why).
        internal bool Present(int i) { return Offset(i) != 0 || Sectors(i) != 0; }

        // The stored bytes of chunk i: start of the compression byte and the length (compression byte + data). False (error set)
        // if the location or the length is out of range.
        internal bool Payload(int i, out int start, out int length, out string error)
        {
            start = length = 0;
            error = null;
            int off = Offset(i), sectors = Sectors(i);
            long at = (long)off * SectorBytes;
            if (off < 2 || sectors == 0 || at + 5 > Data.Length) { error = "chunk location out of range"; return false; }
            int n = Nbt.I32(Data, (int)at);
            if (n < 1 || at + 4 + n > Data.Length || n > sectors * SectorBytes) { error = "chunk length out of range"; return false; }
            start = (int)at + 4;
            length = n;
            return true;
        }

        // FNV-1a 64 over the stored bytes of chunk i (compression byte and data); 0 when the location is damaged. A changed chunk is
        // always stored again (new bytes), so an equal hash means the chunk did not change.
        internal ulong Hash(int i)
        {
            int start, length;
            string error;
            if (!Payload(i, out start, out length, out error)) return 0;
            ulong h = 14695981039346656037ul;
            var d = Data;
            for (int p = start, e = start + length; p < e; p++) { h ^= d[p]; h = unchecked(h * 1099511628211ul); }
            return h == 0 ? 1 : h;
        }

        // The decompressed NBT of chunk i; null with a reason ("lz4", "external", or an error text) when it cannot be read.
        internal byte[] Inflate(int i, out string why)
        {
            why = null;
            int start, length;
            if (!Payload(i, out start, out length, out why)) return null;
            int compression = Data[start];
            if ((compression & 0x80) != 0) { why = "external"; return null; }
            if (compression == 4) { why = "lz4"; return null; }
            try
            {
                if (compression == 3)
                {
                    var raw = new byte[length - 1];
                    Buffer.BlockCopy(Data, start + 1, raw, 0, raw.Length);
                    return raw;
                }
                Stream z;
                if (compression == 1) z = new GZipStream(new MemoryStream(Data, start + 1, length - 1, false), CompressionMode.Decompress);
                else if (compression == 2)
                {
                    if (length < 3 || (Data[start + 1] & 0x0F) != 8) { why = "bad zlib header"; return null; }
                    z = new DeflateStream(new MemoryStream(Data, start + 3, length - 3, false), CompressionMode.Decompress);   // 2-byte zlib header skipped
                }
                else { why = "unknown compression " + compression; return null; }
                using (z)
                {
                    var o = new MemoryStream(Math.Max(1024, length * 4));
                    var buffer = new byte[65536];
                    int n;
                    while ((n = z.Read(buffer, 0, buffer.Length)) > 0)
                    {
                        o.Write(buffer, 0, n);
                        if (o.Length > (64 << 20)) { why = "chunk larger than 64 MB"; return null; }
                    }
                    return o.ToArray();
                }
            }
            catch (InvalidDataException e) { why = "bad compressed data: " + e.Message; return null; }
            catch (IOException e) { why = "bad compressed data: " + e.Message; return null; }
        }
    }

    // ------------------------------------------------------------------------------------------------ world layout
    static class JavaWorld
    {
        static readonly Regex RegionName = new Regex(@"^r\.(-?[0-9]{1,7})\.(-?[0-9]{1,7})\.mca$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        static readonly string[] ModernNames = { "overworld", "the_nether", "the_end" };
        static readonly string[] ClassicNames = { null, "DIM-1", "DIM1" };
        static readonly string[] BukkitSuffixes = { null, "_nether", "_the_end" };

        internal static bool IsRegionFileName(string name) { int x, z; return ParseRegionName(name, out x, out z); }

        internal static bool ParseRegionName(string name, out int x, out int z)
        {
            x = z = 0;
            var m = RegionName.Match(name ?? "");
            return m.Success && int.TryParse(m.Groups[1].Value, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out x)
                && int.TryParse(m.Groups[2].Value, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out z)
                && Math.Abs(x) <= 60000 && Math.Abs(z) <= 60000;
        }

        // The 26.x layout: <world>\dimensions\minecraft\<overworld | the_nether | the_end>\region.
        internal static string ModernRegionDir(string worldDir, int dimension)
        {
            return Path.Combine(Path.Combine(Path.Combine(Path.Combine(Path.Combine(worldDir, "dimensions"), "minecraft"), ModernNames[dimension]), "region"));
        }

        // Region folder of a dimension (0 overworld, 1 Nether, 2 End) of a Java world folder, the first that exists of: the 26.x
        // layout, the classic one (<world>\region, <world>\DIM-1\region, <world>\DIM1\region) and Bukkit's separate dimension
        // worlds (<world>_nether\DIM-1\region, <world>_the_end\DIM1\region). Null if there is none.
        internal static string RegionDir(string worldDir, int dimension)
        {
            if (dimension < 0 || dimension > 2) return null;
            var candidates = new List<string> { ModernRegionDir(worldDir, dimension) };
            if (dimension == 0) candidates.Add(Path.Combine(worldDir, "region"));
            else
            {
                candidates.Add(Path.Combine(Path.Combine(worldDir, ClassicNames[dimension]), "region"));
                var parent = Path.GetDirectoryName(worldDir.TrimEnd('\\'));
                if (parent != null) candidates.Add(Path.Combine(Path.Combine(Path.Combine(parent, Path.GetFileName(worldDir.TrimEnd('\\')) + BukkitSuffixes[dimension]), ClassicNames[dimension]), "region"));
            }
            foreach (var c in candidates) if (Directory.Exists(c)) return c;
            return null;
        }

        // The world folder of an overworld region folder (<world>\region or <world>\dimensions\minecraft\overworld\region); null
        // if the folder is neither (e.g. the map's snapshot).
        internal static string WorldOfRegionDir(string regionDir)
        {
            var dir = regionDir.TrimEnd('\\');
            if (!string.Equals(Path.GetFileName(dir), "region", StringComparison.OrdinalIgnoreCase)) return null;
            var parent = Path.GetDirectoryName(dir);
            if (parent == null) return null;
            var candidates = new List<string> { parent };
            var dims = Path.GetDirectoryName(Path.GetDirectoryName(parent) ?? "");
            if (dims != null && string.Equals(Path.GetFileName(dims), "dimensions", StringComparison.OrdinalIgnoreCase) && Path.GetDirectoryName(dims) != null)
                candidates.Insert(0, Path.GetDirectoryName(dims));
            foreach (var w in candidates)
            {
                var r = RegionDir(w, 0);
                if (r != null && string.Equals(Path.GetFullPath(r).TrimEnd('\\'), Path.GetFullPath(dir), StringComparison.OrdinalIgnoreCase)) return w;
            }
            return null;
        }

        // Region files of a folder (r.<x>.<z>.mca); empty if the folder does not exist.
        internal static List<FileInfo> RegionFiles(string dir)
        {
            var l = new List<FileInfo>();
            if (dir == null || !Directory.Exists(dir)) return l;
            foreach (var f in new DirectoryInfo(dir).GetFiles("r.*.mca"))
                if (IsRegionFileName(f.Name)) l.Add(f);
            return l;
        }
    }

    // ------------------------------------------------------------------------------------------------ block names
    // One Java palette entry, mapped: the Bedrock-style state the map and the 3D view use, and whether the block holds water
    // (waterlogged, or a block that is always under water: seagrass, kelp, bubble columns).
    sealed class JavaBlock
    {
        public BlockState State;
        public bool Water;
    }

    // Java block names and states -> the names and states of Bedrock's palette, which the built-in map colours, the atlas colours
    // and the 3D block models are written for. Most names are the same in both editions since the flattening; the table below holds
    // those that differ. States: axis -> pillar_axis, facing -> minecraft:cardinal_direction (stairs: weirdo_direction),
    // half -> upside_down_bit (stairs) or upper_block_bit (doors, tall plants), slab type -> minecraft:vertical_half or the
    // *_double_slab name, snow layers -> height, lit -> the lit_* names, age kept; everything else is dropped (it does not change the
    // look). Unknown names stay as they are (the map gives them a stable colour from their name).
    sealed class JavaBlocks
    {
        internal static readonly Dictionary<string, string> Renamed = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            { "grass", "short_grass" },              // before 1.20.3 Java's "grass" was the plant (Bedrock's "grass" is the grass block)
            { "snow", "snow_layer" }, { "snow_block", "snow" }, { "magma_block", "magma" }, { "melon", "melon_block" }, { "cobweb", "web" },
            { "sugar_cane", "reeds" }, { "lily_pad", "waterlily" }, { "dirt_path", "grass_path" },
            { "terracotta", "hardened_clay" }, { "dead_bush", "deadbush" }, { "nether_quartz_ore", "quartz_ore" }, { "jack_o_lantern", "lit_pumpkin" },
            { "slime_block", "slime" }, { "spawner", "mob_spawner" }, { "nether_bricks", "nether_brick" }, { "red_nether_bricks", "red_nether_brick" },
            { "end_stone_bricks", "end_bricks" }, { "bricks", "brick_block" }, { "note_block", "noteblock" }, { "rooted_dirt", "dirt_with_roots" },
            { "frogspawn", "frog_spawn" }, { "powered_rail", "golden_rail" }, { "tripwire", "trip_wire" }, { "moving_piston", "moving_block" },
            { "piston_head", "piston_arm_collision" }, { "light", "light_block" }, { "attached_pumpkin_stem", "pumpkin_stem" },
            { "attached_melon_stem", "melon_stem" }, { "kelp_plant", "kelp" }, { "wall_torch", "torch" }, { "soul_wall_torch", "soul_torch" },
            { "redstone_wall_torch", "redstone_torch" }, { "copper_wall_torch", "copper_torch" }, { "cave_vines_plant", "cave_vines" },
            { "weeping_vines_plant", "weeping_vines" }, { "twisting_vines_plant", "twisting_vines" }, { "water_cauldron", "cauldron" },
            { "lava_cauldron", "cauldron" }, { "powder_snow_cauldron", "cauldron" }, { "nether_portal", "portal" }, { "beetroots", "beetroot" },
            { "chipped_anvil", "anvil" }, { "damaged_anvil", "anvil" }, { "stone_slab", "normal_stone_slab" },
            { "oak_sign", "standing_sign" }, { "oak_wall_sign", "wall_sign" }, { "big_dripleaf_stem", "big_dripleaf" },
            { "tall_seagrass", "seagrass" }
        };

        // Blocks with a "lit" state whose lit form has its own Bedrock name.
        static readonly Dictionary<string, string> litNames = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            { "furnace", "lit_furnace" }, { "blast_furnace", "lit_blast_furnace" }, { "smoker", "lit_smoker" }, { "redstone_lamp", "lit_redstone_lamp" },
            { "redstone_ore", "lit_redstone_ore" }, { "deepslate_redstone_ore", "lit_deepslate_redstone_ore" }
        };

        static readonly HashSet<string> alwaysWater = new HashSet<string>(StringComparer.Ordinal) { "seagrass", "tall_seagrass", "kelp", "kelp_plant", "bubble_column" };

        // Mapped states, by the Java state's key, and the Bedrock states by their key (one object per distinct state: palettes that map
        // two Java states onto one are merged by reference).
        readonly Dictionary<string, JavaBlock> byJava = new Dictionary<string, JavaBlock>(StringComparer.Ordinal);
        readonly Dictionary<string, BlockState> byBedrock = new Dictionary<string, BlockState>(StringComparer.Ordinal);

        internal int Count { get { return byJava.Count; } }

        // A palette entry of a section: a compound {Name, Properties} (26.x: {id, properties}) or, for a block without states, its
        // name; a string with states "minecraft:name[key=value,...]" is read as well.
        internal JavaBlock Map(object entry)
        {
            string k, name;
            SortedDictionary<string, string> p = null;
            JavaBlock b;
            var text = entry as string;
            if (text != null)
            {
                k = "s" + text;
                if (byJava.TryGetValue(k, out b)) return b;
                name = ParseStateString(text, out p);
            }
            else
            {
                // {Name, Properties}; newer versions write a state with properties as {id, properties}.
                var c = entry as Dictionary<string, object>;
                name = c != null ? (Nbt.Get(c, "Name") ?? Nbt.Get(c, "id")) as string : null;
                var props = c != null ? (Nbt.Get(c, "Properties") ?? Nbt.Get(c, "properties")) as Dictionary<string, object> : null;
                if (props != null && props.Count > 0)
                {
                    p = new SortedDictionary<string, string>(StringComparer.Ordinal);
                    foreach (var kv in props)
                    {
                        if (kv.Value is string) p[kv.Key] = (string)kv.Value;
                        else if (kv.Value is int || kv.Value is long) p[kv.Key] = Convert.ToString(kv.Value, CultureInfo.InvariantCulture);
                    }
                }
                var key = new StringBuilder("c").Append(name);
                if (p != null) foreach (var kv in p) key.Append('|').Append(kv.Key).Append('=').Append(kv.Value);
                k = key.ToString();
                if (byJava.TryGetValue(k, out b)) return b;
            }
            if (string.IsNullOrEmpty(name)) name = "minecraft:air";
            b = Map(name, p);
            var bk = World3DKey(b.State);
            BlockState same;
            if (byBedrock.TryGetValue(bk, out same)) b.State = same; else byBedrock[bk] = b.State;
            if (byJava.Count < 65536) byJava[k] = b;
            return b;
        }

        // "minecraft:oak_stairs[facing=east,half=bottom]" -> the name and its states (null without any); a name without a
        // namespace gets "minecraft:".
        internal static string ParseStateString(string s, out SortedDictionary<string, string> props)
        {
            props = null;
            s = s.Trim();
            int open = s.IndexOf('[');
            var name = open >= 0 ? s.Substring(0, open) : s;
            if (name.Length > 0 && name.IndexOf(':') < 0) name = "minecraft:" + name;
            if (open >= 0)
            {
                int close = s.LastIndexOf(']');
                var body = s.Substring(open + 1, (close > open ? close : s.Length) - open - 1);
                foreach (var part in body.Split(','))
                {
                    int e = part.IndexOf('=');
                    if (e <= 0) continue;
                    if (props == null) props = new SortedDictionary<string, string>(StringComparer.Ordinal);
                    props[part.Substring(0, e).Trim()] = part.Substring(e + 1).Trim();
                }
            }
            return name;
        }

        static string World3DKey(BlockState s)
        {
            var sb = new StringBuilder(s.FullName);
            foreach (var kv in s.States) sb.Append('|').Append(kv.Key).Append('=').Append(kv.Value);
            return sb.ToString();
        }

        // The mapping itself (no cache). fullName: "minecraft:stone" (another namespace is kept as it is); props may be null.
        internal static JavaBlock Map(string fullName, IDictionary<string, string> props)
        {
            string ns = "minecraft:", name = fullName;
            if (fullName.StartsWith("minecraft:", StringComparison.Ordinal)) name = fullName.Substring(10);
            else if (fullName.IndexOf(':') >= 0) ns = "";
            Func<string, string> prop = k => { string v; return props != null && props.TryGetValue(k, out v) ? v : null; };
            var r = new JavaBlock();
            r.Water = alwaysWater.Contains(name) || prop("waterlogged") == "true";
            var states = new SortedDictionary<string, string>(StringComparer.Ordinal);
            string lit;
            if (prop("lit") == "true" && litNames.TryGetValue(name, out lit)) name = lit;
            else if (name == "redstone_torch" && prop("lit") == "false" || name == "redstone_wall_torch" && prop("lit") == "false") name = "unlit_redstone_torch";
            else if (name.StartsWith("potted_", StringComparison.Ordinal)) name = "flower_pot";
            else
            {
                string renamed;
                if (Renamed.TryGetValue(name, out renamed)) name = renamed;
            }
            var axis = prop("axis");
            if (axis == "x" || axis == "y" || axis == "z") states["pillar_axis"] = axis;
            var facing = prop("facing");
            var half = prop("half");
            bool stairs = name.EndsWith("_stairs", StringComparison.Ordinal);
            if (stairs)
            {
                // weirdo_direction: 0 east, 1 west, 2 south, 3 north (the high side, like Java's facing).
                int w = Array.IndexOf(new[] { "east", "west", "south", "north" }, facing);
                if (w >= 0) states["weirdo_direction"] = w.ToString(CultureInfo.InvariantCulture);
                if (half == "top") states["upside_down_bit"] = "1";
            }
            else
            {
                if (facing == "north" || facing == "south" || facing == "east" || facing == "west") states["minecraft:cardinal_direction"] = facing;
                if (half == "upper") states["upper_block_bit"] = "1";
                else if (half == "lower") states["upper_block_bit"] = "0";
            }
            var type = prop("type");
            if (name.EndsWith("_slab", StringComparison.Ordinal))
            {
                if (type == "double") name = name.Substring(0, name.Length - 5) + "_double_slab";
                else if (type == "top") states["minecraft:vertical_half"] = "top";
                else states["minecraft:vertical_half"] = "bottom";
            }
            if (name == "snow_layer")
            {
                int layers;
                if (int.TryParse(prop("layers"), NumberStyles.None, CultureInfo.InvariantCulture, out layers) && layers >= 1 && layers <= 8)
                    states["height"] = (layers - 1).ToString(CultureInfo.InvariantCulture);
            }
            var age = prop("age");
            if (age != null && age.Length <= 2 && age.All(char.IsDigit)) states["age"] = age;
            r.State = new BlockState { Name = ns.Length > 0 ? name : fullName, FullName = ns + name, States = states };
            return r;
        }
    }

    // ------------------------------------------------------------------------------------------------ chunk sections
    // One section (16 x 16 x 16 blocks) of a chunk as stored: its palette (NBT compounds) and packed block indices. Since 1.18 the
    // chunk's root has "sections" with "block_states" {palette, data}; 1.13 to 1.17 have "Level"."Sections" with "Palette" and
    // "BlockStates". Index of a block: (y << 8) | (z << 4) | x. Bits per block: max(4, ceil(log2(palette size))); a palette of one
    // entry has no data. From 20w17a (data version 2529) an index never spans two longs; before, the indices are packed tightly.
    sealed class JavaSection
    {
        internal const int TightPackingBefore = 2529;
        public int Y;
        public List<object> Palette;
        public long[] Data;
        public int DataVersion;

        // Palette indices in Java order (YZX); an index outside the palette becomes 0.
        internal ushort[] Indices()
        {
            var r = new ushort[4096];
            int n = Palette.Count;
            if (n <= 1 || Data == null || Data.Length == 0)
            {
                if (n > 1) throw new InvalidDataException("section without block data");
                return r;
            }
            int bits = 4;
            while ((1 << bits) < n) bits++;
            int perLong = 64 / bits;
            int spread = (4096 + perLong - 1) / perLong, tight = (4096 * bits + 63) / 64;
            bool tightPacking;
            if (Data.Length == spread && (DataVersion >= TightPackingBefore || Data.Length != tight)) tightPacking = false;
            else if (Data.Length == tight) tightPacking = true;
            else
            {
                // A palette that lists more entries than the bits used (seen in converted worlds): the bits follow the data length.
                bits = Data.Length * 64 / 4096;
                if (bits < 4 || bits > 16 || (4096 + 64 / bits - 1) / (64 / bits) != Data.Length) throw new InvalidDataException("block data has " + Data.Length + " longs for " + n + " palette entries");
                perLong = 64 / bits;
                tightPacking = false;
            }
            ulong mask = (1ul << bits) - 1;
            if (!tightPacking)
            {
                int i = 0;
                for (int w = 0; w < Data.Length && i < 4096; w++)
                {
                    ulong v = (ulong)Data[w];
                    for (int k = 0; k < perLong && i < 4096; k++, i++)
                    {
                        int x = (int)((v >> (k * bits)) & mask);
                        r[i] = x < n ? (ushort)x : (ushort)0;
                    }
                }
            }
            else
            {
                for (int i = 0; i < 4096; i++)
                {
                    long bit = (long)i * bits;
                    int w = (int)(bit >> 6), s = (int)(bit & 63);
                    ulong v = (ulong)Data[w] >> s;
                    if (s + bits > 64) v |= (ulong)Data[w + 1] << (64 - s);
                    int x = (int)(v & mask);
                    r[i] = x < n ? (ushort)x : (ushort)0;
                }
            }
            return r;
        }

        // The section as a Bedrock-style subchunk: palette mapped (JavaBlocks; equal states merged), indices in Bedrock's XZY order.
        // keepStorages (3D view): the block storage packed as Bedrock stores it (SubChunk.Storages[0]) and, if any block holds water,
        // a water layer (Storages[1]: air / water), as Bedrock keeps waterlogged blocks.
        internal SubChunk Decode(JavaBlocks blocks, bool keepStorages)
        {
            var java = Indices();
            int n = Palette.Count;
            var mapped = new JavaBlock[n];
            var local = new List<BlockState>();
            var remap = new ushort[n];
            bool anyWater = false;
            for (int i = 0; i < n; i++)
            {
                mapped[i] = blocks.Map(Palette[i]);
                int at = -1;
                for (int k = 0; k < local.Count; k++) if (ReferenceEquals(local[k], mapped[i].State)) { at = k; break; }
                if (at < 0) { at = local.Count; local.Add(mapped[i].State); }
                remap[i] = (ushort)at;
                if (mapped[i].Water) anyWater = true;
            }
            var s = new SubChunk { Version = 9, StorageCount = 1, YIndex = Y, Palette = local.ToArray(), BitsPerBlock = 0 };
            var idx = new ushort[4096];
            bool[] water = anyWater && keepStorages ? new bool[4096] : null;
            for (int y = 0; y < 16; y++)
                for (int z = 0; z < 16; z++)
                    for (int x = 0; x < 16; x++)
                    {
                        int j = java[(y << 8) | (z << 4) | x];
                        int b = SubChunkDecoder.BlockIndex(x, y, z);
                        idx[b] = remap[j];
                        if (water != null && mapped[j].Water) water[b] = true;
                    }
            s.Indices = idx;
            if (keepStorages)
            {
                s.Storages.Add(Pack(idx, s.Palette));
                if (water != null)
                {
                    var w = new ushort[4096];
                    for (int i = 0; i < 4096; i++) if (water[i]) w[i] = 1;
                    s.Storages.Add(Pack(w, new[] { blocks.Map(AirEntry).State, blocks.Map(WaterEntry).State }));
                    s.StorageCount = 2;
                }
            }
            s.BitsPerBlock = s.Storages.Count > 0 ? s.Storages[0].Bits : 0;
            return s;
        }

        static readonly Dictionary<string, object> AirEntry = new Dictionary<string, object> { { "Name", "minecraft:air" } };
        static readonly Dictionary<string, object> WaterEntry = new Dictionary<string, object> { { "Name", "minecraft:water" } };

        // Bedrock's storage form: the fewest valid bits per block for the palette, indices packed into little-endian u32 words
        // (floor(32 / bits) per word, from the low bits up).
        internal static StorageData Pack(ushort[] indices, BlockState[] palette)
        {
            int bits = 0;
            if (palette.Length > 1)
                foreach (var b in SubChunkDecoder.ValidBits)
                    if (b > 0 && (1 << b) >= palette.Length) { bits = b; break; }
            var d = new StorageData { Bits = bits, Palette = palette, Words = new byte[4 * SubChunkDecoder.WordCount(bits)] };
            if (bits == 0) return d;
            int perWord = 32 / bits;
            for (int i = 0; i < 4096; i++)
            {
                uint v = (uint)indices[i] << ((i % perWord) * bits);
                int p = 4 * (i / perWord);
                d.Words[p] |= (byte)v; d.Words[p + 1] |= (byte)(v >> 8); d.Words[p + 2] |= (byte)(v >> 16); d.Words[p + 3] |= (byte)(v >> 24);
            }
            return d;
        }
    }

    static class JavaChunk
    {
        // Parts of the chunk NBT the map never needs (stepped over while reading).
        internal static readonly HashSet<string> Skip = new HashSet<string>(StringComparer.Ordinal)
        {
            "block_entities", "Heightmaps", "structures", "PostProcessing", "block_ticks", "fluid_ticks", "blending_data", "CarvingMasks", "Lights",
            "Entities", "TileEntities", "TileTicks", "LiquidTicks", "Structures", "BlockLight", "SkyLight", "biomes", "Biomes", "ToBeTicked",
            "LiquidsToBeTicked", "UpgradeData", "below_zero_retrogen", "ChunkBukkitValues", "PublicBukkitValues", "isLightOn"
        };

        // The sections with blocks of a chunk (root compound of its NBT). legacy: the chunk is from before 1.13 (numeric block ids,
        // not read). Sections without block states (light only, above and below the world) are left out.
        internal static List<JavaSection> Sections(Dictionary<string, object> root, out bool legacy)
        {
            legacy = false;
            var l = new List<JavaSection>();
            int version = Nbt.Get(root, "DataVersion") is int ? (int)Nbt.Get(root, "DataVersion") : 0;
            var list = Nbt.Get(root, "sections") as List<object>;
            bool old = false;
            if (list == null)
            {
                var level = Nbt.Get(root, "Level") as Dictionary<string, object>;
                list = Nbt.Get(level, "Sections") as List<object>;
                old = true;
            }
            if (list == null) return l;
            foreach (var o in list)
            {
                var c = o as Dictionary<string, object>;
                if (c == null || !(Nbt.Get(c, "Y") is int)) continue;
                var s = new JavaSection { Y = (int)Nbt.Get(c, "Y"), DataVersion = version };
                if (!old)
                {
                    var bs = Nbt.Get(c, "block_states") as Dictionary<string, object>;
                    if (bs == null) continue;
                    s.Palette = Nbt.Get(bs, "palette") as List<object>;
                    s.Data = Nbt.Get(bs, "data") as long[];
                }
                else
                {
                    s.Palette = Nbt.Get(c, "Palette") as List<object>;
                    s.Data = Nbt.Get(c, "BlockStates") as long[];
                    if (s.Palette == null && Nbt.Get(c, "Blocks") is byte[]) { legacy = true; continue; }
                }
                if (s.Palette == null || s.Palette.Count == 0 || s.Y < -64 || s.Y > 63) continue;
                l.Add(s);
            }
            return l;
        }

        // Generation of the chunk is finished (Status "minecraft:full"; 1.13: "postprocessed" or "fullchunk"; no Status: assumed).
        // Unfinished chunks at the edge of the explored area have no surface yet (bare stone): the map leaves them out, as Bedrock
        // does not store them.
        internal static bool Finished(Dictionary<string, object> root)
        {
            var status = Nbt.Get(root, "Status") as string ?? Nbt.Get(Nbt.Get(root, "Level") as Dictionary<string, object>, "Status") as string;
            if (status == null) return true;
            if (status.StartsWith("minecraft:", StringComparison.Ordinal)) status = status.Substring(10);
            return status == "full" || status == "postprocessed" || status == "fullchunk";
        }

        // Reads chunk i of a region file: its sections, or null (the stats say why; unfinished: a chunk still being generated).
        internal static List<JavaSection> Read(RegionFile f, int i, RenderStats stats, out bool unfinished)
        {
            unfinished = false;
            string why;
            var nbt = f.Inflate(i, out why);
            if (nbt == null)
            {
                if (why == "lz4") stats.Lz4Chunks++;
                else if (why == "external") stats.ExternalChunks++;
                else Error(stats, f, i, why);
                return null;
            }
            List<JavaSection> sections;
            bool legacy;
            try
            {
                var root = Nbt.ReadRoot(nbt, 0, nbt.Length, Skip);
                if (!Finished(root)) { unfinished = true; return null; }
                sections = Sections(root, out legacy);
            }
            catch (InvalidDataException e) { Error(stats, f, i, e.Message); return null; }
            if (legacy) { stats.OldChunks++; return null; }
            return sections;
        }

        static void Error(RenderStats stats, RegionFile f, int i, string why)
        {
            stats.ChunkErrors++;
            if (stats.FirstError == null)
                stats.FirstError = "r." + f.X.ToString(CultureInfo.InvariantCulture) + "." + f.Z.ToString(CultureInfo.InvariantCulture) + ".mca chunk "
                    + (i & 31).ToString(CultureInfo.InvariantCulture) + "," + (i >> 5).ToString(CultureInfo.InvariantCulture) + ": " + why;
        }
    }

    // ------------------------------------------------------------------------------------------------ renderer
    // Renders the region files of the three dimensions (the snapshot: its own files are the overworld, DIM-1\ the Nether and DIM1\
    // the End; JavaSnapshot) into the same tiles as Minimap.cs MinimapWorker: tiles\<d>\<level>\<x>_<z>.png, the region data (.dat
    // with a hash per chunk), tiles.txt, state.json, cache.txt (format "java-1", the colours, a stamp per region file: "regions" for
    // the overworld, "regions.1" and "regions.2" for the others). Incremental: a region file whose length and time are those of the
    // last run is not read; in a changed one only the chunks whose stored bytes changed are decoded. A Java region (32 x 32 chunks)
    // is exactly one tile. New map colours redraw a few regions per dimension and run (WorkerOptions.RecolourRegions), as for
    // Bedrock. A cache from before the Nether and the End were drawn stays as it is: their files are simply all new.
    static class JavaRender
    {
        internal const string CacheFormat = "java-1";

        // Region folders of the dimensions for a render source (index = dimension; null: none). The snapshot keeps the Nether and
        // the End in subfolders; a world's own overworld region folder (manual mode) finds them with JavaWorld.RegionDir.
        internal static string[] DimensionDirs(string source)
        {
            var dirs = new string[MinimapWorker.Dimensions];
            dirs[0] = source;
            string world = null;
            bool snapshot = false;
            for (int d = 1; d < dirs.Length; d++) if (Directory.Exists(JavaSnapshot.DimensionDir(source, d))) snapshot = true;
            if (!snapshot) world = JavaWorld.WorldOfRegionDir(source);
            for (int d = 1; d < dirs.Length; d++)
            {
                if (snapshot) { var sub = JavaSnapshot.DimensionDir(source, d); if (Directory.Exists(sub)) dirs[d] = sub; }
                else if (world != null) dirs[d] = JavaWorld.RegionDir(world, d);
            }
            return dirs;
        }

        static Dictionary<long, FileInfo> RegionFilesOf(string dir)
        {
            var files = new Dictionary<long, FileInfo>();
            foreach (var f in JavaWorld.RegionFiles(dir))
            {
                int x, z;
                if (JavaWorld.ParseRegionName(f.Name, out x, out z) && Math.Abs(x) <= 4000 && Math.Abs(z) <= 4000) files[RegionKey.Of(x, z)] = f;
            }
            return files;
        }

        static string StampKey(int dimension) { return dimension == 0 ? "regions" : "regions." + dimension.ToString(CultureInfo.InvariantCulture); }

        sealed class Stamp { public long Length, Ticks; public int Chunks; }

        static Dictionary<long, Stamp> ParseStamps(string s)
        {
            var d = new Dictionary<long, Stamp>();
            if (string.IsNullOrEmpty(s)) return d;
            foreach (var part in s.Split(';'))
            {
                var p = part.Split(',');
                int x, z, n;
                long len, ticks;
                if (p.Length == 5 && int.TryParse(p[0], NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out x) && int.TryParse(p[1], NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out z)
                    && long.TryParse(p[2], NumberStyles.None, CultureInfo.InvariantCulture, out len) && long.TryParse(p[3], NumberStyles.None, CultureInfo.InvariantCulture, out ticks)
                    && int.TryParse(p[4], NumberStyles.None, CultureInfo.InvariantCulture, out n))
                    d[RegionKey.Of(x, z)] = new Stamp { Length = len, Ticks = ticks, Chunks = n };
            }
            return d;
        }

        static string StampList(Dictionary<long, Stamp> d)
        {
            return string.Join(";", d.OrderBy(k => k.Key).Select(k => RegionKey.X(k.Key).ToString(CultureInfo.InvariantCulture) + "," + RegionKey.Z(k.Key).ToString(CultureInfo.InvariantCulture) + ","
                + k.Value.Length.ToString(CultureInfo.InvariantCulture) + "," + k.Value.Ticks.ToString(CultureInfo.InvariantCulture) + "," + k.Value.Chunks.ToString(CultureInfo.InvariantCulture)));
        }

        internal static string Signature(List<FileInfo> files)
        {
            var parts = files.Select(f => f.Name + ":" + f.Length.ToString(CultureInfo.InvariantCulture) + ":" + f.LastWriteTimeUtc.Ticks.ToString(CultureInfo.InvariantCulture)).ToList();
            parts.Sort(StringComparer.OrdinalIgnoreCase);
            return "java|" + string.Join("|", parts);
        }

        internal static WorkerResult Render(WorkerOptions o)
        {
            var sw = System.Diagnostics.Stopwatch.StartNew();
            var result = new WorkerResult();
            result.Mode = o.Mode;
            var source = Path.GetFullPath(o.Source);
            var outDir = Path.GetFullPath(o.Out);
            Directory.CreateDirectory(outDir);
            var cachePath = Path.Combine(outDir, "cache.txt");
            var cache = MinimapWorker.ReadKeyValues(cachePath);
            var dirs = DimensionDirs(source);
            var allFiles = new Dictionary<long, FileInfo>[dirs.Length];
            for (int d = 0; d < dirs.Length; d++) allFiles[d] = RegionFilesOf(dirs[d]);
            // The overworld's part is the signature an older cache has; the other dimensions are added only when they have files.
            var signature = Signature(allFiles[0].Values.ToList());
            for (int d = 1; d < dirs.Length; d++)
                if (allFiles[d].Count > 0) signature += " " + d.ToString(CultureInfo.InvariantCulture) + Signature(allFiles[d].Values.ToList());
            string s;
            int generation = cache.TryGetValue("generation", out s) ? int.Parse(s, CultureInfo.InvariantCulture) : 0;
            bool formatOk = cache.TryGetValue("format", out s) && s == CacheFormat;
            var colours = o.Palette != null && !string.IsNullOrEmpty(o.Palette.Key) ? o.Palette.Key : MapPalette.BuiltinKey;
            var oldColours = cache.TryGetValue("colours", out s) ? s : MapPalette.BuiltinKey;
            bool recolour = colours != oldColours || MinimapWorker.RecolourPending(outDir);
            bool dimensionsOk = cache.TryGetValue("dimensions", out s) && s == MinimapWorker.DimensionsDrawn;
            result.Colours = colours;
            if (!o.Force && !recolour && formatOk && dimensionsOk && cache.TryGetValue("signature", out s) && s == signature && Directory.Exists(MinimapWorker.TileDir(outDir, 0)))
            {
                result.Unchanged = true;
                result.Generation = generation;
                result.Milliseconds = sw.ElapsedMilliseconds;
                return result;
            }

            var stats = new RenderStats();
            result.Render = stats;
            // A cache of another format (a Bedrock cache, an older Java one) is drawn again from scratch.
            result.FullRebuild = !formatOk;
            if (result.FullRebuild && Directory.Exists(Path.Combine(outDir, "tiles"))) Directory.Delete(Path.Combine(outDir, "tiles"), true);
            generation++;
            result.Generation = generation;
            var versions = result.FullRebuild ? new Dictionary<string, int>(StringComparer.Ordinal) : MinimapWorker.ReadVersions(Path.Combine(outDir, "tiles.txt"));
            var blocks = new JavaBlocks();
            long chunks = 0;
            for (int d = 0; d < dirs.Length; d++)
            {
                var stamps = RenderDimension(o, d, outDir, allFiles[d], cache, colours, oldColours, versions, generation, blocks, stats, result);
                chunks += stamps.Values.Sum(x => (long)x.Chunks);
                if (d == 0 || stamps.Count > 0) cache[StampKey(d)] = StampList(stamps);
                else cache.Remove(StampKey(d));
            }

            result.ChunksChecked = stats.Chunks;
            result.ChunksDecoded = stats.ChunksDecoded;
            result.Chunks = chunks;
            result.Filtered = result.DirtyChunks < allFiles.Sum(x => x.Count);
            MinimapWorker.WriteVersions(Path.Combine(outDir, "tiles.txt"), versions);
            result.Milliseconds = sw.ElapsedMilliseconds;
            MinimapWorker.WriteState(Path.Combine(outDir, "state.json"), result, versions);
            cache["format"] = CacheFormat;
            cache["colours"] = colours;
            cache["generation"] = generation.ToString(CultureInfo.InvariantCulture);
            cache["signature"] = signature;
            cache["dimensions"] = MinimapWorker.DimensionsDrawn;
            foreach (var k in new[] { "tables", "manifest", "maxFile" }) cache.Remove(k);
            MinimapWorker.WriteKeyValues(cachePath, cache);
            return result;
        }

        // One dimension of a run: its regions drawn, its recolour list written; returns the stamps of its region files.
        static Dictionary<long, Stamp> RenderDimension(WorkerOptions o, int dimension, string outDir, Dictionary<long, FileInfo> files, Dictionary<string, string> cache,
            string colours, string oldColours, Dictionary<string, int> versions, int generation, JavaBlocks blocks, RenderStats stats, WorkerResult result)
        {
            string s;
            var oldStamps = result.FullRebuild ? new Dictionary<long, Stamp>() : ParseStamps(cache.TryGetValue(StampKey(dimension), out s) ? s : null);
            var existing = MinimapWorker.ExistingRegions(outDir, dimension);
            var recolourPath = MinimapWorker.DimensionFile(outDir, "recolour", ".txt", dimension);
            var stale = MinimapWorker.Compose.NewDirty();
            if (!result.FullRebuild)
            {
                if (colours != oldColours) stale.UnionWith(existing);
                else foreach (var k in MinimapWorker.ReadRegionList(recolourPath)) if (existing.Contains(k)) stale.Add(k);
            }
            var forced = new HashSet<long>(stale.Take(Math.Max(1, o.RecolourRegions)));

            // Region files to read: new or changed since the last run (length, time), every one after a forced run, and the
            // regions being redrawn for new colours. Regions with tiles but no file any more are cleared.
            var stamps = new Dictionary<long, Stamp>();
            var toRead = new HashSet<long>();
            foreach (var kv in files)
            {
                Stamp old;
                bool same = oldStamps.TryGetValue(kv.Key, out old) && old.Length == kv.Value.Length && old.Ticks == kv.Value.LastWriteTimeUtc.Ticks && existing.Contains(kv.Key);
                if (same && !o.Force && !forced.Contains(kv.Key)) stamps[kv.Key] = old;
                else toRead.Add(kv.Key);
            }
            var dirty = MinimapWorker.Compose.NewDirty();
            foreach (var k in toRead) dirty.Add(k);
            foreach (var k in existing) if (!files.ContainsKey(k)) dirty.Add(k);
            result.DirtyChunks += toRead.Count;
            var compose = new MinimapWorker.Compose { OutDir = outDir, Dimension = dimension, Existing = existing, Dirty = dirty, Versions = versions, Generation = generation, Result = result };
            while (dirty.Count > 0)
            {
                long key = dirty.Min;
                dirty.Remove(key);
                Throttle.Tick();
                int rx = RegionKey.X(key), rz = RegionKey.Z(key);
                var r = existing.Contains(key) ? RegionData.Load(MinimapWorker.TilePath(outDir, dimension, 0, rx, rz, ".dat"), rx, rz, false) : null;
                var oldBottom = r != null ? r.BottomRow() : null;
                if (r == null) r = RegionData.Empty(rx, rz);
                bool modified = false;
                FileInfo file;
                bool hasFile = files.TryGetValue(key, out file);
                if (!hasFile)
                {
                    for (int ci = 0; ci < 1024; ci++) if (r.IsPresent(ci)) { r.Clear(ci); result.ChunksDeleted++; modified = true; }
                }
                else if (toRead.Contains(key))
                {
                    RegionFile rf = null;
                    long length = file.Length, ticks = file.LastWriteTimeUtc.Ticks;
                    try { rf = RegionFile.Read(file.FullName, rx, rz); }
                    catch (IOException e) { if (stats.FirstError == null) stats.FirstError = file.Name + ": " + e.Message; }
                    catch (UnauthorizedAccessException e) { if (stats.FirstError == null) stats.FirstError = file.Name + ": " + e.Message; }
                    if (rf != null)
                    {
                        int present = 0;
                        for (int ci = 0; ci < 1024; ci++)
                        {
                            if (!rf.Present(ci))
                            {
                                if (r.IsPresent(ci)) { r.Clear(ci); result.ChunksDeleted++; modified = true; }
                                continue;
                            }
                            present++;
                            stats.Chunks++;
                            ulong hash = rf.Hash(ci);
                            if (hash != 0 && r.IsPresent(ci) && r.Hash[ci] == hash && !forced.Contains(key)) continue;
                            Throttle.Tick();
                            bool unfinished;
                            var sections = JavaChunk.Read(rf, ci, stats, out unfinished);
                            if (unfinished)
                            {
                                present--;
                                stats.Chunks--;
                                if (r.IsPresent(ci)) { r.Clear(ci); result.ChunksDeleted++; modified = true; }
                                continue;
                            }
                            if (sections == null) continue;   // kept as it was drawn last time (if at all)
                            var list = new List<KeyValuePair<int, Func<SubChunk>>>();
                            foreach (var sec in sections)
                            {
                                var one = sec;
                                list.Add(new KeyValuePair<int, Func<SubChunk>>(one.Y, () => one.Decode(blocks, false)));
                            }
                            var cr = ColumnScanner.ScanSections(rx * 32 + (ci & 31), rz * 32 + (ci >> 5), dimension, list, stats);
                            cr.Hash = hash;
                            r.Apply(cr);
                            stats.ChunksDecoded++;
                            modified = true;
                        }
                        stamps[key] = new Stamp { Length = length, Ticks = ticks, Chunks = present };
                    }
                }
                MinimapWorker.FinishRegion(compose, r, oldBottom, modified);
            }
            MinimapWorker.WriteOverviews(compose);

            result.Recoloured += forced.Count;
            stale.ExceptWith(forced);
            stale.RemoveWhere(k => !existing.Contains(k));
            result.RecolourPending += stale.Count;
            MinimapWorker.WriteRegionList(recolourPath, stale);
            return stamps;
        }
    }

    // ------------------------------------------------------------------------------------------------ 3D view areas
    static class JavaArea
    {
        // Subchunks (with Bedrock-style storages) of the chunks x0 .. x0 + size - 1, z0 .. z0 + size - 1 from the region files in
        // snapDir; index (z - z0) * size + (x - x0). Chunks that cannot be read are counted in skipped and left empty.
        internal static SortedDictionary<int, SubChunk>[] Read(string snapDir, int x0, int z0, int size, JavaBlocks blocks, out int skipped)
        {
            skipped = 0;
            var chunks = new SortedDictionary<int, SubChunk>[size * size];
            var files = new Dictionary<long, RegionFile>();
            var stats = new RenderStats();
            for (int j = 0; j < size; j++)
                for (int i = 0; i < size; i++)
                {
                    var d = new SortedDictionary<int, SubChunk>();
                    chunks[j * size + i] = d;
                    int cx = x0 + i, cz = z0 + j, rx = cx >> 5, rz = cz >> 5;
                    long key = RegionKey.Of(rx, rz);
                    RegionFile f;
                    if (!files.TryGetValue(key, out f))
                    {
                        var path = Path.Combine(snapDir, "r." + rx.ToString(CultureInfo.InvariantCulture) + "." + rz.ToString(CultureInfo.InvariantCulture) + ".mca");
                        f = File.Exists(path) ? RegionFile.Read(path, rx, rz) : null;
                        files[key] = f;
                    }
                    int ci = (cz & 31) * 32 + (cx & 31);
                    if (f == null || !f.Present(ci)) continue;
                    bool unfinished;
                    var sections = JavaChunk.Read(f, ci, stats, out unfinished);
                    if (unfinished) continue;
                    if (sections == null) { skipped++; continue; }
                    foreach (var s in sections)
                    {
                        if (s.Y < -4 || s.Y > 19) continue;
                        try { d[s.Y] = s.Decode(blocks, true); }
                        catch (InvalidDataException) { skipped++; }
                    }
                }
            return chunks;
        }
    }

    // ------------------------------------------------------------------------------------------------ snapshot
    // The map's copy of a Java world: the overworld's region files in minimap\<key>\snapshot, the Nether's in snapshot\DIM-1 and
    // the End's in snapshot\DIM1 (Minimap.cs SnapshotManager with SnapshotOptions.Java; the 3D view reads only the overworld's).
    // Region files change in place, so a file is copied when its length or its 8 KiB header (chunk locations and save times: every
    // chunk write changes them) differs from the copy. Without a hold, changed files are first copied slowly to <folder>\incoming
    // (a server writing meanwhile is caught later: its header then differs), and moved into the snapshot under the snapshot lock;
    // the server manager (server-host.ps1, save-off / save-all flush / save-on) or the stopped-server copy then copies whatever
    // still differs. Listed names (the host's answer, the stopped-server listing) are "r.<x>.<z>.mca" for the overworld and
    // "DIM-1/r.<x>.<z>.mca", "DIM1/r.<x>.<z>.mca" for the others.
    static class JavaSnapshot
    {
        internal const string Incoming = "incoming";
        internal static readonly string[] DimensionFolders = { null, "DIM-1", "DIM1" };

        internal static string DimensionDir(string snap, int dimension) { return dimension == 0 ? snap : Path.Combine(snap, DimensionFolders[dimension]); }

        internal static string ListedName(int dimension, string file) { return dimension == 0 ? file : DimensionFolders[dimension] + "/" + file; }

        // A listed name: its dimension and region file name; false for anything else (other folders, "..", backslashes).
        internal static bool ParseListedName(string name, out int dimension, out string file)
        {
            dimension = 0;
            file = name ?? "";
            int slash = file.IndexOf('/');
            if (slash >= 0)
            {
                var folder = file.Substring(0, slash);
                dimension = Array.IndexOf(DimensionFolders, folder);
                if (dimension <= 0) return false;
                file = file.Substring(slash + 1);
            }
            return JavaWorld.IsRegionFileName(file);
        }

        // Path of a listed name inside the snapshot (null if the name is not one).
        internal static string SnapshotPath(string snap, string name)
        {
            int d;
            string file;
            return ParseListedName(name, out d, out file) ? Path.Combine(DimensionDir(snap, d), file) : null;
        }

        // The live region folder of a dimension (null: none).
        internal static string LiveDir(SnapshotOptions o, int dimension)
        {
            if (dimension == 0) return o.LiveDb;
            return o.LiveDimensions != null && dimension < o.LiveDimensions.Length ? o.LiveDimensions[dimension] : null;
        }

        // Region files of all live dimensions: listed name -> "length:last write ticks".
        internal static SortedDictionary<string, string> Listing(SnapshotOptions o)
        {
            var d = new SortedDictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            for (int dim = 0; dim < DimensionFolders.Length; dim++)
                foreach (var f in JavaWorld.RegionFiles(LiveDir(o, dim)))
                    d[ListedName(dim, f.Name)] = f.Length.ToString(CultureInfo.InvariantCulture) + ":" + f.LastWriteTimeUtc.Ticks.ToString(CultureInfo.InvariantCulture);
            return d;
        }

        // The live file of a listed name.
        internal static string LivePath(SnapshotOptions o, string name)
        {
            int d;
            string file;
            if (!ParseListedName(name, out d, out file)) return null;
            var dir = LiveDir(o, d);
            return dir != null ? Path.Combine(dir, file) : null;
        }

        // Same length and the same header (the first 8 KiB, or the whole file if shorter); false if either is missing.
        internal static bool SameRegionFile(string a, string b)
        {
            try
            {
                if (!File.Exists(a) || !File.Exists(b)) return false;
                using (var fa = Bin.OpenShared(a))
                using (var fb = Bin.OpenShared(b))
                {
                    if (fa.Length != fb.Length) return false;
                    int n = (int)Math.Min(RegionFile.HeaderBytes, fa.Length);
                    var ba = new byte[n];
                    var bb = new byte[n];
                    if (ReadFully(fa, ba) != n || ReadFully(fb, bb) != n) return false;
                    for (int i = 0; i < n; i++) if (ba[i] != bb[i]) return false;
                    return true;
                }
            }
            catch (IOException) { return false; }
            catch (UnauthorizedAccessException) { return false; }
        }

        static int ReadFully(Stream s, byte[] b)
        {
            int got = 0, k;
            while (got < b.Length && (k = s.Read(b, got, b.Length - got)) > 0) got += k;
            return got;
        }

        internal static void PreCopy(SnapshotOptions o, string snap, SnapshotResult r)
        {
            for (int d = 0; d < DimensionFolders.Length; d++)
            {
                var dir = DimensionDir(snap, d);
                var incoming = Path.Combine(dir, Incoming);
                foreach (var f in JavaWorld.RegionFiles(LiveDir(o, d)))
                {
                    var staged = Path.Combine(incoming, f.Name);
                    try
                    {
                        if (SameRegionFile(f.FullName, File.Exists(staged) ? staged : Path.Combine(dir, f.Name))) continue;
                        Directory.CreateDirectory(incoming);
                        if (SnapshotManager.CopyFile(f.FullName, staged, -1, o.CopyBytesPerSecond, false)) r.PreCopied++;
                    }
                    catch (IOException) { }                    // removed or locked meanwhile: the copy under the hold decides
                    catch (UnauthorizedAccessException) { }
                }
            }
        }

        // Puts the pre-copied files in place (called with the snapshot lock held) and removes the incoming folders.
        internal static void MoveIncoming(string snap)
        {
            for (int d = 0; d < DimensionFolders.Length; d++)
            {
                var dir = DimensionDir(snap, d);
                var incoming = Path.Combine(dir, Incoming);
                if (!Directory.Exists(incoming)) continue;
                foreach (var f in new DirectoryInfo(incoming).GetFiles())
                {
                    try
                    {
                        if (!JavaWorld.IsRegionFileName(f.Name)) { f.Delete(); continue; }
                        var target = Path.Combine(dir, f.Name);
                        if (File.Exists(target)) File.Delete(target);
                        File.Move(f.FullName, target);
                    }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                }
                try { Directory.Delete(incoming, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
        }
    }
}
