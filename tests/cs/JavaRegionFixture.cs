// Synthetic Java Edition region files for the tests (app\src\JavaMap.cs): a small big-endian NBT writer, chunk compounds with block
// sections (palette + packed longs, both packings) and an Anvil region writer (r.<x>.<z>.mca). Every world here is made up in code;
// nothing is read from a real world.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;

// A TAG_Byte value for the writer (a plain int is written as TAG_Int).
sealed class NbtByte { public sbyte V; public NbtByte(int v) { V = (sbyte)v; } }
sealed class NbtShort { public short V; public NbtShort(int v) { V = (short)v; } }

// An ordered compound for the writer.
sealed class NbtCompound : List<KeyValuePair<string, object>>
{
    public NbtCompound Put(string k, object v) { Add(new KeyValuePair<string, object>(k, v)); return this; }
}

// A list with an explicit element type (an empty list, or a list of compounds).
sealed class NbtList
{
    public byte Type;
    public List<object> Items = new List<object>();
    public NbtList(byte type, IEnumerable<object> items) { Type = type; Items.AddRange(items); }
}

static class NbtWriter
{
    public static byte[] Root(NbtCompound c)
    {
        var ms = new MemoryStream();
        ms.WriteByte(10);
        Str(ms, "");
        Payload(ms, c);
        return ms.ToArray();
    }

    static void U16(Stream s, int v) { s.WriteByte((byte)(v >> 8)); s.WriteByte((byte)v); }
    static void I32(Stream s, int v) { s.WriteByte((byte)(v >> 24)); s.WriteByte((byte)(v >> 16)); s.WriteByte((byte)(v >> 8)); s.WriteByte((byte)v); }
    static void I64(Stream s, long v) { I32(s, (int)(v >> 32)); I32(s, (int)v); }

    // Java's modified UTF-8: U+0000 as C0 80; UTF-16 code units one by one (a surrogate pair is two 3-byte sequences).
    public static byte[] ModifiedUtf8(string text)
    {
        var o = new List<byte>();
        foreach (char ch in text)
        {
            int c = ch;
            if (c >= 1 && c < 0x80) o.Add((byte)c);
            else if (c < 0x800) { o.Add((byte)(0xC0 | (c >> 6))); o.Add((byte)(0x80 | (c & 0x3F))); }
            else { o.Add((byte)(0xE0 | (c >> 12))); o.Add((byte)(0x80 | ((c >> 6) & 0x3F))); o.Add((byte)(0x80 | (c & 0x3F))); }
        }
        return o.ToArray();
    }

    static void Str(Stream s, string v) { var b = ModifiedUtf8(v); U16(s, b.Length); s.Write(b, 0, b.Length); }

    public static byte TypeOf(object v)
    {
        if (v is NbtByte) return 1;
        if (v is NbtShort) return 2;
        if (v is int) return 3;
        if (v is long) return 4;
        if (v is float) return 5;
        if (v is double) return 6;
        if (v is byte[]) return 7;
        if (v is string) return 8;
        if (v is NbtList) return 9;
        if (v is NbtCompound) return 10;
        if (v is int[]) return 11;
        if (v is long[]) return 12;
        throw new ArgumentException("no NBT type for " + (v == null ? "null" : v.GetType().Name));
    }

    static void Payload(Stream s, object v)
    {
        switch (TypeOf(v))
        {
            case 1: s.WriteByte((byte)((NbtByte)v).V); break;
            case 2: U16(s, ((NbtShort)v).V); break;
            case 3: I32(s, (int)v); break;
            case 4: I64(s, (long)v); break;
            case 5: I32(s, BitConverter.ToInt32(BitConverter.GetBytes((float)v), 0)); break;
            case 6: I64(s, BitConverter.DoubleToInt64Bits((double)v)); break;
            case 7: { var a = (byte[])v; I32(s, a.Length); s.Write(a, 0, a.Length); break; }
            case 8: Str(s, (string)v); break;
            case 9:
                {
                    var l = (NbtList)v;
                    s.WriteByte(l.Type);
                    I32(s, l.Items.Count);
                    foreach (var x in l.Items) Payload(s, x);
                    break;
                }
            case 10:
                foreach (var kv in (NbtCompound)v)
                {
                    s.WriteByte(TypeOf(kv.Value));
                    Str(s, kv.Key);
                    Payload(s, kv.Value);
                }
                s.WriteByte(0);
                break;
            case 11: { var a = (int[])v; I32(s, a.Length); foreach (var x in a) I32(s, x); break; }
            case 12: { var a = (long[])v; I32(s, a.Length); foreach (var x in a) I64(s, x); break; }
        }
    }
}

// One section of a test chunk: palette entries (a block name "minecraft:stone", or a compound for states) and the blocks as
// palette indices in Java order (index (y << 8) | (z << 4) | x).
sealed class JSection
{
    public int Y;
    public List<object> Palette = new List<object>();
    public ushort[] Blocks = new ushort[4096];
    public bool Tight;           // pre-20w17a packing (indices span longs)
    public int ForceBits;        // > 0: more bits than the palette needs

    public JSection(int y, params object[] palette) { Y = y; Palette.AddRange(palette); }
    public JSection Set(int x, int y, int z, int index) { Blocks[(y << 8) | (z << 4) | x] = (ushort)index; return this; }
    public JSection Layer(int y, int index) { for (int z = 0; z < 16; z++) for (int x = 0; x < 16; x++) Set(x, y, z, index); return this; }
}

static class JavaFixture
{
    public const int DataVersion = 4325;   // a 1.21-era data version (any value >= 2529 means "no spanning")

    // Palette entry with states: {Name, Properties} (or the 26.x form {id, properties} with modern = true).
    public static NbtCompound State(string name, params string[] kv)
    {
        var p = new NbtCompound();
        for (int i = 0; i + 1 < kv.Length; i += 2) p.Put(kv[i], kv[i + 1]);
        return new NbtCompound().Put("Name", name).Put("Properties", p);
    }

    public static NbtCompound ModernState(string name, params string[] kv)
    {
        var p = new NbtCompound();
        for (int i = 0; i + 1 < kv.Length; i += 2) p.Put(kv[i], kv[i + 1]);
        return new NbtCompound().Put("id", name).Put("properties", p);
    }

    public static long[] Pack(ushort[] idx, int bits, bool tight)
    {
        if (tight)
        {
            var a = new long[(4096 * bits + 63) / 64];
            for (int i = 0; i < 4096; i++)
            {
                long bit = (long)i * bits;
                int w = (int)(bit >> 6), s = (int)(bit & 63);
                a[w] |= (long)((ulong)idx[i] << s);
                if (s + bits > 64) a[w + 1] |= (long)((ulong)idx[i] >> (64 - s));
            }
            return a;
        }
        int per = 64 / bits;
        var r = new long[(4096 + per - 1) / per];
        for (int i = 0; i < 4096; i++) r[i / per] |= (long)((ulong)idx[i] << ((i % per) * bits));
        return r;
    }

    static object PaletteEntry(object p)
    {
        var s = p as string;
        return s != null ? new NbtCompound().Put("Name", s) : p;
    }

    // modernPalette: the palette as the 26.x server writes it (a list of mixed types: names as strings wrapped in {"": name},
    // states as {id, properties}).
    public static NbtCompound Section(JSection s, bool modernPalette)
    {
        var c = new NbtCompound().Put("Y", new NbtByte(s.Y));
        var bs = new NbtCompound();
        List<object> entries;
        if (modernPalette) entries = s.Palette.Select(p => p is string ? (object)new NbtCompound().Put("", (string)p) : p).ToList();
        else entries = s.Palette.Select(PaletteEntry).ToList();
        bs.Put("palette", new NbtList(10, entries));
        if (s.Palette.Count > 1)
        {
            int bits = 4;
            while ((1 << bits) < s.Palette.Count) bits++;
            if (s.ForceBits > bits) bits = s.ForceBits;
            bs.Put("data", Pack(s.Blocks, bits, s.Tight));
        }
        c.Put("block_states", bs);
        c.Put("biomes", new NbtCompound().Put("palette", new NbtList(8, new object[] { "minecraft:plains" })));
        c.Put("SkyLight", new byte[2048]);
        return c;
    }

    public static byte[] Chunk(int cx, int cz, IEnumerable<JSection> sections, string status = "minecraft:full", int dataVersion = DataVersion, bool modernPalette = false)
    {
        var root = new NbtCompound().Put("DataVersion", dataVersion).Put("xPos", cx).Put("zPos", cz).Put("yPos", -4);
        if (status != null) root.Put("Status", status);
        root.Put("sections", new NbtList(10, sections.Select(s => (object)Section(s, modernPalette))));
        root.Put("Heightmaps", new NbtCompound().Put("WORLD_SURFACE", new long[37]));
        root.Put("block_entities", new NbtList(0, new object[0]));
        return NbtWriter.Root(root);
    }

    // A 1.13 - 1.17 chunk ("Level"."Sections" with "Palette" / "BlockStates").
    public static byte[] OldChunk(int cx, int cz, JSection s, int dataVersion)
    {
        int bits = 4;
        while ((1 << bits) < s.Palette.Count) bits++;
        var sec = new NbtCompound().Put("Y", new NbtByte(s.Y)).Put("Palette", new NbtList(10, s.Palette.Select(PaletteEntry)))
            .Put("BlockStates", Pack(s.Blocks, bits, dataVersion < 2529));
        var level = new NbtCompound().Put("xPos", cx).Put("zPos", cz).Put("Status", "full").Put("Sections", new NbtList(10, new object[] { sec }));
        return NbtWriter.Root(new NbtCompound().Put("DataVersion", dataVersion).Put("Level", level));
    }

    // A chunk from before 1.13 (numeric block ids).
    public static byte[] LegacyChunk(int cx, int cz)
    {
        var sec = new NbtCompound().Put("Y", new NbtByte(4)).Put("Blocks", new byte[4096]).Put("Data", new byte[2048]);
        var level = new NbtCompound().Put("xPos", cx).Put("zPos", cz).Put("Sections", new NbtList(10, new object[] { sec }));
        return NbtWriter.Root(new NbtCompound().Put("DataVersion", 1343).Put("Level", level));
    }

    // Stored form: compression byte + data (1 gzip, 2 zlib, 3 none; 4 LZ4 and 130 "external" are only marked, not compressed).
    public static byte[] Store(byte[] nbt, int compression)
    {
        var ms = new MemoryStream();
        ms.WriteByte((byte)compression);
        if (compression == 1)
        {
            using (var g = new GZipStream(ms, CompressionMode.Compress, true)) g.Write(nbt, 0, nbt.Length);
        }
        else if (compression == 2)
        {
            ms.WriteByte(0x78); ms.WriteByte(0x9C);
            using (var d = new DeflateStream(ms, CompressionMode.Compress, true)) d.Write(nbt, 0, nbt.Length);
            uint a = 1, b = 0;
            foreach (var x in nbt) { a = (a + x) % 65521; b = (b + a) % 65521; }
            uint adler = (b << 16) | a;
            ms.WriteByte((byte)(adler >> 24)); ms.WriteByte((byte)(adler >> 16)); ms.WriteByte((byte)(adler >> 8)); ms.WriteByte((byte)adler);
        }
        else if (compression == 3) ms.Write(nbt, 0, nbt.Length);
        else ms.Write(new byte[] { 1, 2, 3, 4 }, 0, 4);
        return ms.ToArray();
    }

    // Region file from stored chunks (index (z & 31) * 32 + (x & 31) -> Store result); time: the save time of every chunk.
    public static byte[] Region(IDictionary<int, byte[]> stored, int time = 1700000000)
    {
        var body = new MemoryStream();
        var header = new byte[8192];
        int sector = 2;
        foreach (var kv in stored.OrderBy(k => k.Key))
        {
            var data = kv.Value;
            int len = data.Length;
            int sectors = (4 + len + 4095) / 4096;
            var block = new byte[sectors * 4096];
            block[0] = (byte)(len >> 24); block[1] = (byte)(len >> 16); block[2] = (byte)(len >> 8); block[3] = (byte)len;
            Buffer.BlockCopy(data, 0, block, 4, len);
            body.Write(block, 0, block.Length);
            int i = kv.Key;
            header[4 * i] = (byte)(sector >> 16); header[4 * i + 1] = (byte)(sector >> 8); header[4 * i + 2] = (byte)sector; header[4 * i + 3] = (byte)sectors;
            header[4096 + 4 * i] = (byte)(time >> 24); header[4096 + 4 * i + 1] = (byte)(time >> 16); header[4096 + 4 * i + 2] = (byte)(time >> 8); header[4096 + 4 * i + 3] = (byte)time;
            sector += sectors;
        }
        var all = new byte[8192 + body.Length];
        Buffer.BlockCopy(header, 0, all, 0, 8192);
        Buffer.BlockCopy(body.ToArray(), 0, all, 8192, (int)body.Length);
        return all;
    }

    public static int Index(int cx, int cz) { return (cz & 31) * 32 + (cx & 31); }

    // A flat test chunk: bedrock at y -64, stone up to `top` - 1, `surface` at `top` (section Y = floor(y / 16)).
    public static List<JSection> Flat(int top, string surface)
    {
        var l = new List<JSection>();
        for (int sy = -4; sy <= (top >> 4); sy++)
        {
            var s = new JSection(sy, "minecraft:air", "minecraft:stone", surface, "minecraft:bedrock");
            for (int y = 0; y < 16; y++)
            {
                int wy = sy * 16 + y;
                int i = wy == -64 ? 3 : wy < top ? 1 : wy == top ? 2 : 0;
                if (i != 0) s.Layer(y, i);
            }
            l.Add(s);
        }
        l.Add(new JSection((top >> 4) + 1, "minecraft:air"));
        return l;
    }

    public static string RegionPath(string dir, int rx, int rz) { return Path.Combine(dir, "r." + rx + "." + rz + ".mca"); }
}
