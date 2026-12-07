// Minecraft Server Panel - 3D world view, server side.
// Textures are never shipped with the panel. The user points it at their own copy of the vanilla Bedrock resource pack (a folder
// or a .zip, e.g. the official bedrock-samples download or an installed game's resource_packs\vanilla); from it this file builds a
// texture atlas on the user's own disk (app\world3d\atlas\<pack key>\atlas.png + atlas.json). The panel serves it only to the
// user's own signed-in devices. The pack is only read.
//   ServerPanel.exe --world3d-atlas --pack <folder or zip> --out <app\world3d folder>   builds (or reuses) the atlas of a pack.
// This file depends only on Minimap.cs (not on the panel); the tests compile both on their own.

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
using MinecraftServerPanel.Minimap;

namespace MinecraftServerPanel.World3D
{
    // A pack that cannot be used (the message is shown to the user as the reason).
    sealed class PackException : Exception
    {
        public PackException(string message) : base(message) { }
    }

    // JSON with // and /* */ comments and trailing commas, as in Mojang's pack files. Objects -> Dictionary<string, object>
    // (ordinal keys; a repeated key keeps the last value), arrays -> List<object>, numbers -> double, true/false, null, strings.
    static class Jsonc
    {
        internal static object Parse(string s)
        {
            int p = 0;
            var v = Value(s, ref p, 0);
            Skip(s, ref p);
            if (p != s.Length) throw new PackException("unexpected text after the JSON value at " + p);
            return v;
        }

        static void Skip(string s, ref int p)
        {
            while (p < s.Length)
            {
                char c = s[p];
                if (c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '﻿') p++;
                else if (c == '/' && p + 1 < s.Length && s[p + 1] == '/') { while (p < s.Length && s[p] != '\n') p++; }
                else if (c == '/' && p + 1 < s.Length && s[p + 1] == '*')
                {
                    int e = s.IndexOf("*/", p + 2, StringComparison.Ordinal);
                    if (e < 0) throw new PackException("unterminated comment");
                    p = e + 2;
                }
                else return;
            }
        }

        static object Value(string s, ref int p, int depth)
        {
            if (depth > 64) throw new PackException("JSON nested too deep");
            Skip(s, ref p);
            if (p >= s.Length) throw new PackException("unexpected end of JSON");
            char c = s[p];
            if (c == '{')
            {
                p++;
                var d = new Dictionary<string, object>(StringComparer.Ordinal);
                while (true)
                {
                    Skip(s, ref p);
                    if (p < s.Length && s[p] == '}') { p++; return d; }
                    if (p >= s.Length || s[p] != '"') throw new PackException("expected a property name at " + p);
                    var k = Str(s, ref p);
                    Skip(s, ref p);
                    if (p >= s.Length || s[p] != ':') throw new PackException("expected ':' at " + p);
                    p++;
                    d[k] = Value(s, ref p, depth + 1);
                    Skip(s, ref p);
                    if (p < s.Length && s[p] == ',') { p++; continue; }
                    if (p < s.Length && s[p] == '}') { p++; return d; }
                    throw new PackException("expected ',' or '}' at " + p);
                }
            }
            if (c == '[')
            {
                p++;
                var l = new List<object>();
                while (true)
                {
                    Skip(s, ref p);
                    if (p < s.Length && s[p] == ']') { p++; return l; }
                    l.Add(Value(s, ref p, depth + 1));
                    Skip(s, ref p);
                    if (p < s.Length && s[p] == ',') { p++; continue; }
                    if (p < s.Length && s[p] == ']') { p++; return l; }
                    throw new PackException("expected ',' or ']' at " + p);
                }
            }
            if (c == '"') return Str(s, ref p);
            if (Word(s, ref p, "true")) return true;
            if (Word(s, ref p, "false")) return false;
            if (Word(s, ref p, "null")) return null;
            int start = p;
            while (p < s.Length && "+-0123456789.eE".IndexOf(s[p]) >= 0) p++;
            double n;
            if (p == start || !double.TryParse(s.Substring(start, p - start), NumberStyles.Float, CultureInfo.InvariantCulture, out n))
                throw new PackException("bad JSON value at " + start);
            return n;
        }

        static bool Word(string s, ref int p, string w)
        {
            if (string.CompareOrdinal(s, p, w, 0, w.Length) != 0) return false;
            p += w.Length;
            return true;
        }

        static string Str(string s, ref int p)
        {
            p++;
            var sb = new StringBuilder();
            while (true)
            {
                if (p >= s.Length) throw new PackException("unterminated string");
                char c = s[p++];
                if (c == '"') return sb.ToString();
                if (c != '\\') { sb.Append(c); continue; }
                if (p >= s.Length) throw new PackException("unterminated string");
                char e = s[p++];
                switch (e)
                {
                    case 'n': sb.Append('\n'); break;
                    case 'r': sb.Append('\r'); break;
                    case 't': sb.Append('\t'); break;
                    case 'b': sb.Append('\b'); break;
                    case 'f': sb.Append('\f'); break;
                    case 'u':
                        if (p + 4 > s.Length) throw new PackException("bad \\u escape");
                        sb.Append((char)Convert.ToInt32(s.Substring(p, 4), 16));
                        p += 4;
                        break;
                    default: sb.Append(e); break;
                }
            }
        }

        // JSON string literal (for the files this code writes).
        internal static string Quote(string s)
        {
            var sb = new StringBuilder("\"");
            foreach (char c in s ?? "")
            {
                if (c == '"' || c == '\\') sb.Append('\\').Append(c);
                else if (c < 32 || c > 126) sb.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                else sb.Append(c);
            }
            return sb.Append('"').ToString();
        }

        internal static Dictionary<string, object> Obj(object o, string key)
        {
            var d = o as Dictionary<string, object>;
            object v;
            return d != null && d.TryGetValue(key, out v) ? v as Dictionary<string, object> : null;
        }

        internal static object Get(object o, string key)
        {
            var d = o as Dictionary<string, object>;
            object v;
            return d != null && d.TryGetValue(key, out v) ? v : null;
        }
    }

    // A resource pack, read only: a folder or a .zip / .mcpack. The pack root is the folder that holds blocks.json and
    // textures\terrain_texture.json (the given folder itself or one up to three levels below it, e.g. the resource_pack folder of
    // bedrock-samples; in a zip the shortest such prefix, e.g. bedrock-samples-v1.26.60.5/resource_pack/). Only the files the
    // atlas needs are read: an image may have at most 1 MB and 1024 x 1024 pixels, everything read together at most 64 MB.
    // Zip entries with "..", a rooted name or a backslash are ignored; paths from the pack's JSON files are checked the same way.
    sealed class PackSource : IDisposable
    {
        internal const long MaxImageBytes = 1L << 20, MaxJsonBytes = 16L << 20, MaxTotalBytes = 64L << 20;
        internal const int MaxImageSide = 1024;

        readonly string dir;
        readonly ZipArchive zip;
        readonly Dictionary<string, ZipArchiveEntry> entries = new Dictionary<string, ZipArchiveEntry>(StringComparer.OrdinalIgnoreCase);
        long used;
        internal long BytesRead { get { return used; } }
        internal bool BudgetExceeded;   // the 64 MB read budget is used up: the whole build fails
        internal string Root;   // shown in logs: the root folder, or zip path + "!" + prefix

        PackSource(string dir, ZipArchive zip) { this.dir = dir; this.zip = zip; }

        internal static bool SafeRelative(string rel)
        {
            if (string.IsNullOrEmpty(rel) || rel.Length > 400 || rel.IndexOf('\\') >= 0 || rel.IndexOf(':') >= 0 || rel[0] == '/') return false;
            foreach (var part in rel.Split('/')) if (part.Length == 0 || part == "." || part == "..") return false;
            return !rel.Any(ch => ch < 32);
        }

        internal static PackSource Open(string path)
        {
            if (string.IsNullOrWhiteSpace(path)) throw new PackException("no pack chosen");
            path = Path.GetFullPath(path);
            if (Directory.Exists(path))
            {
                var root = FindFolderRoot(path);
                if (root == null) throw new PackException("no blocks.json with textures\\terrain_texture.json found in the folder (or up to 3 levels below)");
                var s = new PackSource(root, null);
                s.Root = root;
                return s;
            }
            if (!File.Exists(path)) throw new PackException("not found: " + path);
            ZipArchive z;
            try { z = new ZipArchive(new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read), ZipArchiveMode.Read); }
            catch (InvalidDataException) { throw new PackException("not a folder or a zip file"); }
            catch (IOException e) { throw new PackException(e.Message); }
            try
            {
                var names = new Dictionary<string, ZipArchiveEntry>(StringComparer.OrdinalIgnoreCase);
                foreach (var e in z.Entries)
                {
                    var n = e.FullName;
                    if (n.EndsWith("/", StringComparison.Ordinal) || !SafeRelative(n)) continue;
                    names[n] = e;
                }
                string prefix = null;
                foreach (var n in names.Keys)
                {
                    if (!(n.Equals("blocks.json", StringComparison.OrdinalIgnoreCase) || n.EndsWith("/blocks.json", StringComparison.OrdinalIgnoreCase))) continue;
                    var p = n.Substring(0, n.Length - "blocks.json".Length);
                    if (p.Count(ch => ch == '/') > 4 || !names.ContainsKey(p + "textures/terrain_texture.json")) continue;
                    if (prefix == null || p.Length < prefix.Length || (p.Length == prefix.Length && string.CompareOrdinal(p, prefix) < 0)) prefix = p;
                }
                if (prefix == null) throw new PackException("no blocks.json with textures/terrain_texture.json found in the zip");
                var s = new PackSource(null, z);
                foreach (var kv in names)
                    if (kv.Key.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) s.entries[kv.Key.Substring(prefix.Length)] = kv.Value;
                s.Root = path + "!" + prefix;
                return s;
            }
            catch
            {
                z.Dispose();
                throw;
            }
        }

        static string FindFolderRoot(string start)
        {
            var level = new List<string> { start };
            for (int depth = 0; depth <= 3 && level.Count > 0; depth++)
            {
                var next = new List<string>();
                foreach (var d in level)
                {
                    if (File.Exists(Path.Combine(d, "blocks.json")) && File.Exists(Path.Combine(Path.Combine(d, "textures"), "terrain_texture.json"))) return d;
                    try { next.AddRange(Directory.GetDirectories(d).OrderBy(x => x, StringComparer.OrdinalIgnoreCase)); }
                    catch (UnauthorizedAccessException) { }
                    catch (IOException) { }
                }
                level = next.Take(2000).ToList();
            }
            return null;
        }

        string FolderPath(string rel)
        {
            if (!SafeRelative(rel)) return null;
            var full = Path.GetFullPath(Path.Combine(dir, rel.Replace('/', '\\')));
            return full.StartsWith(dir.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase) ? full : null;
        }

        internal bool Exists(string rel)
        {
            if (!SafeRelative(rel)) return false;
            if (zip != null) return entries.ContainsKey(rel);
            var f = FolderPath(rel);
            return f != null && File.Exists(f);
        }

        // The file's bytes; null if it does not exist. PackException if it is bigger than max or the read budget is used up.
        internal byte[] Read(string rel, long max)
        {
            if (!Exists(rel)) return null;
            long length;
            if (zip != null) length = entries[rel].Length;
            else length = new FileInfo(FolderPath(rel)).Length;
            if (length > max) throw new PackException(rel + " is too large (" + length + " bytes)");
            if (used + length > MaxTotalBytes) BudgetExceeded = true;
            if (BudgetExceeded) throw new PackException("the pack needs more than " + (MaxTotalBytes >> 20) + " MB to read");
            byte[] b;
            if (zip != null)
            {
                using (var s = entries[rel].Open())
                {
                    var ms = new MemoryStream((int)length);
                    var buf = new byte[65536];
                    int n;
                    while ((n = s.Read(buf, 0, buf.Length)) > 0)
                    {
                        if (ms.Length + n > length) throw new PackException(rel + ": size does not match");
                        ms.Write(buf, 0, n);
                    }
                    b = ms.ToArray();
                }
            }
            else b = Bin.ReadAllShared(FolderPath(rel));
            used += b.Length;
            return b;
        }

        // "name:size" of every file of the pack below textures\ (plus manifest.json), sorted: part of the pack key.
        internal List<string> Listing()
        {
            var l = new List<string>();
            if (zip != null)
            {
                foreach (var kv in entries)
                    if (kv.Key.StartsWith("textures/", StringComparison.OrdinalIgnoreCase) || kv.Key.Equals("manifest.json", StringComparison.OrdinalIgnoreCase))
                        l.Add(kv.Key.ToLowerInvariant() + ":" + kv.Value.Length.ToString(CultureInfo.InvariantCulture));
            }
            else
            {
                var t = Path.Combine(dir, "textures");
                if (Directory.Exists(t))
                    foreach (var f in Directory.GetFiles(t, "*", SearchOption.AllDirectories))
                        l.Add(f.Substring(dir.TrimEnd('\\').Length + 1).Replace('\\', '/').ToLowerInvariant() + ":" + new FileInfo(f).Length.ToString(CultureInfo.InvariantCulture));
                var m = Path.Combine(dir, "manifest.json");
                if (File.Exists(m)) l.Add("manifest.json:" + new FileInfo(m).Length.ToString(CultureInfo.InvariantCulture));
            }
            l.Sort(StringComparer.Ordinal);
            return l;
        }

        public void Dispose() { if (zip != null) zip.Dispose(); }
    }

    // A decoded picture: ARGB pixels, rows from the top.
    sealed class Img
    {
        public int W, H;
        public uint[] P;
    }

    static class Images
    {
        internal static Img Decode(byte[] b, bool tga)
        {
            var img = tga ? Tga.Decode(b) : Png(b);
            if (img.W < 1 || img.H < 1 || img.W > PackSource.MaxImageSide || img.H > PackSource.MaxImageSide) throw new PackException("image too large");
            return img;
        }

        static Img Png(byte[] b)
        {
            Bitmap bmp;
            try { bmp = new Bitmap(new MemoryStream(b)); }
            catch (ArgumentException) { throw new PackException("unreadable PNG"); }
            catch (ExternalException) { throw new PackException("unreadable PNG"); }
            using (bmp)
            {
                int w = bmp.Width, h = bmp.Height;
                if (w > PackSource.MaxImageSide || h > PackSource.MaxImageSide) throw new PackException("image too large");
                var img = new Img { W = w, H = h, P = new uint[w * h] };
                var data = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                try
                {
                    var row = new int[w];
                    for (int y = 0; y < h; y++)
                    {
                        Marshal.Copy(new IntPtr(data.Scan0.ToInt64() + (long)y * data.Stride), row, 0, w);
                        for (int x = 0; x < w; x++) img.P[y * w + x] = (uint)row[x];
                    }
                }
                finally { bmp.UnlockBits(data); }
                return img;
            }
        }

        internal static byte[] EncodePng(uint[] argb, int w, int h)
        {
            using (var bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb))
            {
                var data = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                try
                {
                    var row = new int[w];
                    for (int y = 0; y < h; y++)
                    {
                        for (int x = 0; x < w; x++) row[x] = (int)argb[y * w + x];
                        Marshal.Copy(row, 0, new IntPtr(data.Scan0.ToInt64() + (long)y * data.Stride), w);
                    }
                }
                finally { bmp.UnlockBits(data); }
                using (var ms = new MemoryStream())
                {
                    bmp.Save(ms, ImageFormat.Png);
                    return ms.ToArray();
                }
            }
        }
    }

    // Truevision TGA: types 2 (true colour), 10 (true colour, RLE), 3 (grey) and 11 (grey, RLE); 24/32 bit colour, 8/16 bit grey.
    // Descriptor bit 0x20: rows start at the top (else at the bottom); bit 0x10: columns from the right.
    static class Tga
    {
        internal static Img Decode(byte[] b)
        {
            if (b.Length < 18) throw new PackException("TGA too short");
            int idLength = b[0], mapType = b[1], type = b[2];
            int mapLength = b[5] | (b[6] << 8), mapDepth = b[7];
            int w = b[12] | (b[13] << 8), h = b[14] | (b[15] << 8), bpp = b[16], desc = b[17];
            bool grey = type == 3 || type == 11, rle = type == 10 || type == 11;
            if (type != 2 && type != 3 && type != 10 && type != 11) throw new PackException("unsupported TGA type " + type);
            if (grey ? (bpp != 8 && bpp != 16) : (bpp != 24 && bpp != 32)) throw new PackException("unsupported TGA depth " + bpp);
            if (w < 1 || h < 1 || w > PackSource.MaxImageSide || h > PackSource.MaxImageSide) throw new PackException("TGA too large");
            int pos = 18 + idLength + (mapType == 1 ? mapLength * ((mapDepth + 7) / 8) : 0);
            int bytes = bpp / 8, n = w * h;
            var px = new uint[n];
            int i = 0;
            if (!rle)
            {
                if ((long)pos + (long)n * bytes > b.Length) throw new PackException("TGA truncated");
                for (; i < n; i++) px[i] = Pixel(b, pos + i * bytes, bpp, grey);
            }
            else
            {
                while (i < n)
                {
                    if (pos >= b.Length) throw new PackException("TGA truncated");
                    int head = b[pos++], count = (head & 0x7F) + 1;
                    if ((head & 0x80) != 0)
                    {
                        if (pos + bytes > b.Length) throw new PackException("TGA truncated");
                        uint v = Pixel(b, pos, bpp, grey);
                        pos += bytes;
                        for (int k = 0; k < count && i < n; k++) px[i++] = v;
                    }
                    else
                    {
                        if ((long)pos + (long)count * bytes > b.Length) throw new PackException("TGA truncated");
                        for (int k = 0; k < count && i < n; k++, pos += bytes) px[i++] = Pixel(b, pos, bpp, grey);
                    }
                }
            }
            // 32 bit without any alpha (some writers leave it 0): opaque.
            if (bpp == 32 && px.All(p => (p >> 24) == 0)) for (int k = 0; k < n; k++) px[k] |= 0xFF000000u;
            var img = new Img { W = w, H = h, P = new uint[n] };
            bool top = (desc & 0x20) != 0, right = (desc & 0x10) != 0;
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                    img.P[y * w + x] = px[(top ? y : h - 1 - y) * w + (right ? w - 1 - x : x)];
            return img;
        }

        static uint Pixel(byte[] b, int p, int bpp, bool grey)
        {
            if (grey)
            {
                uint g = b[p];
                uint a = bpp == 16 ? b[p + 1] : 255u;
                return (a << 24) | (g << 16) | (g << 8) | g;
            }
            uint alpha = bpp == 32 ? b[p + 3] : 255u;
            return (alpha << 24) | ((uint)b[p + 2] << 16) | ((uint)b[p + 1] << 8) | b[p];
        }
    }

    // One texture of terrain_texture.json: a path without extension and an optional overlay / tint colour (0xRRGGBB, -1 = none).
    sealed class TexRef
    {
        public string Path;
        public int Overlay = -1, Tint = -1;
    }

    // What the atlas needs from a pack: blocks.json (block -> texture key per face) and terrain_texture.json (texture key ->
    // variants), flipbook_textures.json (animated textures) and manifest.json (name and version).
    sealed class PackModel
    {
        internal static readonly string[] FaceNames = { "up", "down", "north", "south", "east", "west" };   // face order everywhere
        public readonly SortedDictionary<string, string[]> Blocks = new SortedDictionary<string, string[]>(StringComparer.Ordinal);
        public readonly Dictionary<string, List<TexRef>> Textures = new Dictionary<string, List<TexRef>>(StringComparer.Ordinal);
        public readonly HashSet<string> Flipbook = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        public string Name = "", Version = "";

        static object ParseFile(byte[] b, string name)
        {
            try { return Jsonc.Parse(new UTF8Encoding(false).GetString(b)); }
            catch (PackException e) { throw new PackException(name + ": " + e.Message); }
        }

        internal static PackModel Read(PackSource src, byte[] blocks, byte[] terrain)
        {
            var m = new PackModel();
            var bj = ParseFile(blocks, "blocks.json") as Dictionary<string, object>;
            if (bj == null) throw new PackException("blocks.json is not an object");
            foreach (var kv in bj)
            {
                var name = kv.Key.StartsWith("minecraft:", StringComparison.Ordinal) ? kv.Key.Substring(10) : kv.Key;
                var t = Jsonc.Get(kv.Value, "textures");
                var faces = new string[6];
                if (t is string) for (int i = 0; i < 6; i++) faces[i] = (string)t;
                else if (t is Dictionary<string, object>)
                {
                    var d = (Dictionary<string, object>)t;
                    Func<string, string> s = k => { object v; return d.TryGetValue(k, out v) ? v as string : null; };
                    var side = s("side") ?? s("north") ?? s("south") ?? s("east") ?? s("west") ?? s("up") ?? s("down");
                    for (int i = 0; i < 6; i++) faces[i] = s(FaceNames[i]) ?? side;
                }
                else continue;
                if (faces.All(f => f == null)) continue;
                m.Blocks[name] = faces;
            }
            var tj = ParseFile(terrain, "terrain_texture.json");
            var data = Jsonc.Obj(tj, "texture_data");
            if (data == null) throw new PackException("terrain_texture.json has no texture_data");
            foreach (var kv in data)
            {
                var list = new List<TexRef>();
                var t = Jsonc.Get(kv.Value, "textures");
                if (t is List<object>) foreach (var e in (List<object>)t) list.Add(Ref(e));
                else list.Add(Ref(t));
                if (list.Count > 0 && list.Any(r => r != null)) m.Textures[kv.Key] = list;
            }
            var fb = src.Read("textures/flipbook_textures.json", PackSource.MaxJsonBytes);
            if (fb != null)
            {
                var fl = ParseFile(fb, "flipbook_textures.json") as List<object>;
                if (fl != null)
                    foreach (var e in fl)
                    {
                        var p = Jsonc.Get(e, "flipbook_texture") as string;
                        if (p != null) m.Flipbook.Add(p);
                    }
            }
            var man = src.Read("manifest.json", PackSource.MaxJsonBytes);
            if (man != null)
            {
                try
                {
                    var header = Jsonc.Obj(Jsonc.Parse(new UTF8Encoding(false).GetString(man)), "header");
                    m.Name = (Jsonc.Get(header, "name") as string) ?? "";
                    var v = Jsonc.Get(header, "version") as List<object>;
                    if (v != null) m.Version = string.Join(".", v.Select(x => Convert.ToString(x, CultureInfo.InvariantCulture)));
                }
                catch (PackException) { }
            }
            return m;
        }

        // A texture entry: "path", { "path", "overlay_color" | "tint_color" } or { "variations": [ { "path" }, ... ] } (first).
        static TexRef Ref(object o)
        {
            if (o is string) return new TexRef { Path = (string)o };
            var d = o as Dictionary<string, object>;
            if (d == null) return null;
            var variations = Jsonc.Get(d, "variations") as List<object>;
            if (variations != null && variations.Count > 0 && !(Jsonc.Get(d, "path") is string)) return Ref(variations[0]);
            var p = Jsonc.Get(d, "path") as string;
            if (p == null) return null;
            return new TexRef { Path = p, Overlay = Colour(Jsonc.Get(d, "overlay_color")), Tint = Colour(Jsonc.Get(d, "tint_color")) };
        }

        internal static int Colour(object o)
        {
            var s = o as string;
            int v;
            if (s == null || !s.StartsWith("#") || (s.Length != 7 && s.Length != 9)) return -1;
            if (!int.TryParse(s.Substring(s.Length - 6), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out v)) return -1;
            return v;
        }
    }

    // Biome tint baked into the atlas (v1: one colour per kind, plains). Rules by the texture's file name.
    static class TintRules
    {
        internal const int None = 0, Grass = 1, Foliage = 2, Evergreen = 3, Birch = 4, Water = 5;
        internal const uint WaterColour = 0x44AFF5, GrassDefault = 0x91BD59, FoliageDefault = 0x77AB2F, EvergreenDefault = 0x619961, BirchDefault = 0x80A755;
        internal const uint WaterlilyDefault = 0x208030;

        internal static int Of(string path)
        {
            var n = path.Substring(path.LastIndexOf('/') + 1).ToLowerInvariant();
            if (n.Contains("carried")) return None;
            if (n.Contains("water") && n.Contains("grey")) return Water;
            if (n.StartsWith("leaves_") || n.StartsWith("mangrove_leaves"))
            {
                if (n.Contains("cherry") || n.Contains("azalea") || n.Contains("pale_oak")) return None;
                if (n.Contains("spruce")) return Evergreen;
                if (n.Contains("birch")) return Birch;
                return Foliage;
            }
            if (n == "vine") return Foliage;
            if (n.StartsWith("grass_top") || (n.StartsWith("grass_side") && !n.Contains("snow"))) return Grass;
            if (n == "tallgrass" || n == "fern" || n.StartsWith("double_plant_grass") || n.StartsWith("double_plant_fern")) return Grass;
            return None;
        }

        // grass_side: the texture's alpha is the tint mask (opaque = the grey grass, tinted with the biome colour; transparent = the
        // dirt, kept as it is); the result is opaque.
        internal static bool IsOverlay(string path, TexRef r)
        {
            var n = path.Substring(path.LastIndexOf('/') + 1).ToLowerInvariant();
            return r.Overlay >= 0 || (n.StartsWith("grass_side") && !n.Contains("snow") && !n.Contains("carried"));
        }
    }

    // Biome colours used by the tint bake (from the pack's colormaps, else the defaults).
    sealed class TintColours
    {
        public uint Grass = TintRules.GrassDefault, Foliage = TintRules.FoliageDefault, Evergreen = TintRules.EvergreenDefault, Birch = TintRules.BirchDefault;
    }

    class AtlasResult
    {
        public string Key, Name, Version, Dir;
        public int Count;
        public bool Reused;
        public long Milliseconds, BytesRead;
        public readonly List<string> Unresolved = new List<string>();
    }

    // Pack -> atlas.png (16 x 16 tiles, 64 per row, at most 4096) + atlas.json:
    //   { v, packKey, packName, version, tile, count,
    //     slots: [[path, "o" | "c" | "t"], ...]     opaque / cutout / translucent (from the baked alpha)
    //     keys: { terrain key: [slot of variant 0, 1, ...] }   (-1: texture file missing)
    //     blocks: { block name: [key up, down, north, south, east, west] },
    //     unresolved: [texture keys or paths that could not be used] }
    // Cache: app\world3d\atlas\<packKey>\ with packKey = first 12 hex digits of SHA-1(builder version, blocks.json,
    // terrain_texture.json, sorted name:size of the textures); an existing atlas of the same key is reused. Written to a temp
    // folder first, then moved in place; atlases of other packs are removed afterwards.
    static class AtlasBuilder
    {
        internal const int BuilderVersion = 1, Tile = 16, PerRow = 64, MaxSlots = 4096;

        internal static string PackKey(byte[] blocks, byte[] terrain, List<string> listing)
        {
            using (var sha = System.Security.Cryptography.SHA1.Create())
            using (var ms = new MemoryStream())
            {
                var head = Encoding.UTF8.GetBytes("world3d-atlas " + BuilderVersion + "\n");
                ms.Write(head, 0, head.Length);
                ms.Write(blocks, 0, blocks.Length);
                ms.WriteByte(0);
                ms.Write(terrain, 0, terrain.Length);
                ms.WriteByte(0);
                var l = Encoding.UTF8.GetBytes(string.Join("\n", listing));
                ms.Write(l, 0, l.Length);
                var h = sha.ComputeHash(ms.ToArray());
                var sb = new StringBuilder();
                for (int i = 0; i < 6; i++) sb.Append(h[i].ToString("x2", CultureInfo.InvariantCulture));
                return sb.ToString();
            }
        }

        internal static AtlasResult Build(string packPath, string outRoot, TextWriter log)
        {
            var sw = System.Diagnostics.Stopwatch.StartNew();
            var r = new AtlasResult();
            using (var src = PackSource.Open(packPath))
            {
                var blocks = src.Read("blocks.json", PackSource.MaxJsonBytes);
                var terrain = src.Read("textures/terrain_texture.json", PackSource.MaxJsonBytes);
                r.Key = PackKey(blocks, terrain, src.Listing());
                var atlasRoot = Path.Combine(outRoot, "atlas");
                r.Dir = Path.Combine(atlasRoot, r.Key);
                var model = PackModel.Read(src, blocks, terrain);
                r.Name = model.Name;
                r.Version = model.Version;
                AtlasInfo existing = null;
                if (File.Exists(Path.Combine(r.Dir, "atlas.png")))
                    try { existing = AtlasInfo.Load(r.Dir); } catch (PackException) { } catch (IOException) { }
                if (existing != null && existing.Key == r.Key)
                {
                    r.Reused = true;
                    r.Count = existing.Count;
                    r.Unresolved.AddRange(existing.Unresolved);
                }
                else
                {
                    var temp = Path.Combine(atlasRoot, r.Key + ".tmp-" + Guid.NewGuid().ToString("N").Substring(0, 8));
                    Directory.CreateDirectory(temp);
                    try
                    {
                        Write(src, model, r, temp);
                        if (Directory.Exists(r.Dir)) Directory.Delete(r.Dir, true);
                        Directory.Move(temp, r.Dir);
                    }
                    finally { if (Directory.Exists(temp)) Directory.Delete(temp, true); }
                }
                r.BytesRead = src.BytesRead;
                // Only the current pack's atlas is kept.
                foreach (var d in Directory.GetDirectories(atlasRoot))
                    if (!string.Equals(Path.GetFileName(d), r.Key, StringComparison.OrdinalIgnoreCase))
                        try { Directory.Delete(d, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
            r.Milliseconds = sw.ElapsedMilliseconds;
            if (log != null)
                log.WriteLine("atlas " + r.Key + (r.Reused ? " (reused)" : "") + ": " + r.Count + " textures, " + r.Unresolved.Count + " unresolved, "
                    + (r.BytesRead >> 10) + " KB read, " + r.Milliseconds + " ms");
            return r;
        }

        // Colour of a colormap at plains (temperature 0.8, downfall 0.4): x = (1 - t) * 255, y = (1 - t * d) * 255 on 256 x 256.
        static uint Sample(PackSource src, string name, uint fallback)
        {
            try
            {
                var b = src.Read("textures/colormap/" + name + ".png", PackSource.MaxImageBytes);
                if (b == null) return fallback;
                var img = Images.Decode(b, false);
                int x = Math.Min(img.W - 1, (int)((1 - 0.8) * 255 * img.W / 256)), y = Math.Min(img.H - 1, (int)((1 - 0.8 * 0.4) * 255 * img.H / 256));
                return img.P[y * img.W + x] & 0xFFFFFF;
            }
            catch (PackException) { return fallback; }
        }

        static void Write(PackSource src, PackModel model, AtlasResult r, string outDir)
        {
            var colours = new TintColours
            {
                Grass = Sample(src, "grass", TintRules.GrassDefault),
                Foliage = Sample(src, "foliage", TintRules.FoliageDefault),
                Evergreen = Sample(src, "evergreen", TintRules.EvergreenDefault),
                Birch = Sample(src, "birch", TintRules.BirchDefault)
            };
            var slotOf = new Dictionary<string, int>(StringComparer.Ordinal);    // path|overlay|tint -> slot
            var slots = new List<KeyValuePair<string, char>>();
            var pixels = new List<uint[]>();
            var keys = new SortedDictionary<string, int[]>(StringComparer.Ordinal);
            var unresolved = new SortedSet<string>(StringComparer.Ordinal);
            var images = new Dictionary<string, Img>(StringComparer.OrdinalIgnoreCase);
            var usedKeys = new SortedSet<string>(StringComparer.Ordinal);
            foreach (var faces in model.Blocks.Values) foreach (var k in faces) if (k != null) usedKeys.Add(k);
            foreach (var key in usedKeys)
            {
                List<TexRef> refs;
                if (!model.Textures.TryGetValue(key, out refs)) { unresolved.Add(key); continue; }
                var ids = new int[refs.Count];
                for (int i = 0; i < refs.Count; i++)
                {
                    ids[i] = -1;
                    var t = refs[i];
                    if (t == null || !PackSource.SafeRelative(t.Path + ".png")) { unresolved.Add(key); continue; }
                    var id = t.Path + "|" + t.Overlay + "|" + t.Tint;
                    int slot;
                    if (slotOf.TryGetValue(id, out slot)) { ids[i] = slot; continue; }
                    Img img;
                    if (!images.TryGetValue(t.Path, out img))
                    {
                        img = Load(src, t.Path);
                        images[t.Path] = img;
                    }
                    if (img == null) { unresolved.Add(t.Path); continue; }
                    if (slots.Count >= MaxSlots) { unresolved.Add(t.Path); continue; }
                    var tile = Bake(Tile16(img), t, colours);
                    slot = slots.Count;
                    slotOf[id] = slot;
                    slots.Add(new KeyValuePair<string, char>(t.Path, AlphaKind(tile)));
                    pixels.Add(tile);
                    ids[i] = slot;
                }
                keys[key] = ids;
            }
            int rows = Math.Max(1, (slots.Count + PerRow - 1) / PerRow), width = PerRow * Tile, height = rows * Tile;
            var atlas = new uint[width * height];
            for (int s = 0; s < pixels.Count; s++)
            {
                int ox = (s % PerRow) * Tile, oy = (s / PerRow) * Tile;
                for (int y = 0; y < Tile; y++) Array.Copy(pixels[s], y * Tile, atlas, (oy + y) * width + ox, Tile);
            }
            File.WriteAllBytes(Path.Combine(outDir, "atlas.png"), Images.EncodePng(atlas, width, height));
            var sb = new StringBuilder();
            sb.Append("{\r\n  \"v\": 1,\r\n  \"packKey\": ").Append(Jsonc.Quote(r.Key)).Append(",\r\n  \"packName\": ").Append(Jsonc.Quote(model.Name))
              .Append(",\r\n  \"version\": ").Append(Jsonc.Quote(model.Version)).Append(",\r\n  \"tile\": ").Append(Tile).Append(",\r\n  \"count\": ").Append(slots.Count)
              .Append(",\r\n  \"slots\": [");
            for (int i = 0; i < slots.Count; i++) sb.Append(i == 0 ? "\r\n    " : ",\r\n    ").Append('[').Append(Jsonc.Quote(slots[i].Key)).Append(", \"").Append(slots[i].Value).Append("\"]");
            sb.Append("\r\n  ],\r\n  \"keys\": {");
            bool first = true;
            foreach (var kv in keys)
            {
                sb.Append(first ? "\r\n    " : ",\r\n    ").Append(Jsonc.Quote(kv.Key)).Append(": [").Append(string.Join(", ", kv.Value)).Append(']');
                first = false;
            }
            sb.Append("\r\n  },\r\n  \"blocks\": {");
            first = true;
            foreach (var kv in model.Blocks)
            {
                sb.Append(first ? "\r\n    " : ",\r\n    ").Append(Jsonc.Quote(kv.Key)).Append(": [").Append(string.Join(", ", kv.Value.Select(x => x == null ? "null" : Jsonc.Quote(x)))).Append(']');
                first = false;
            }
            sb.Append("\r\n  },\r\n  \"unresolved\": [").Append(string.Join(", ", unresolved.Select(Jsonc.Quote))).Append("]\r\n}\r\n");
            File.WriteAllText(Path.Combine(outDir, "atlas.json"), sb.ToString(), new UTF8Encoding(false));
            r.Count = slots.Count;
            r.Unresolved.AddRange(unresolved);
        }

        // path.png, else path.tga; null if neither exists. A broken image counts as missing.
        static Img Load(PackSource src, string path)
        {
            foreach (var ext in new[] { ".png", ".tga" })
            {
                byte[] b;
                try { b = src.Read(path + ext, PackSource.MaxImageBytes); }
                catch (PackException) { if (src.BudgetExceeded) throw; return null; }   // a too large picture counts as missing
                if (b == null) continue;
                try { return Images.Decode(b, ext == ".tga"); }
                catch (PackException) { return null; }
            }
            return null;
        }

        // First frame of an animation strip (the top square), nearest-neighbour resampled to 16 x 16.
        internal static uint[] Tile16(Img img)
        {
            int side = Math.Min(img.W, img.H);
            var t = new uint[Tile * Tile];
            for (int y = 0; y < Tile; y++)
                for (int x = 0; x < Tile; x++)
                    t[y * Tile + x] = img.P[(y * side / Tile) * img.W + (x * side / Tile)];
            return t;
        }

        static uint Mul(uint p, uint c)
        {
            uint r = ((p >> 16) & 0xFF) * ((c >> 16) & 0xFF) / 255, g = ((p >> 8) & 0xFF) * ((c >> 8) & 0xFF) / 255, b = (p & 0xFF) * (c & 0xFF) / 255;
            return (p & 0xFF000000u) | (r << 16) | (g << 8) | b;
        }

        internal static uint[] Bake(uint[] tile, TexRef t, TintColours colours)
        {
            int rule = TintRules.Of(t.Path);
            int c = t.Tint >= 0 ? t.Tint : -1;
            if (c < 0)
                switch (rule)
                {
                    case TintRules.Grass: c = (int)colours.Grass; break;
                    case TintRules.Foliage: c = (int)colours.Foliage; break;
                    case TintRules.Evergreen: c = (int)colours.Evergreen; break;
                    case TintRules.Birch: c = (int)colours.Birch; break;
                    case TintRules.Water: c = (int)TintRules.WaterColour; break;
                }
            var o = (uint[])tile.Clone();
            if (TintRules.IsOverlay(t.Path, t))
            {
                if (c < 0) c = t.Overlay;
                if (c < 0) return o;
                for (int i = 0; i < o.Length; i++)
                {
                    uint p = tile[i], m = Mul(p, (uint)c);
                    double w = (p >> 24) / 255.0;
                    uint r = (uint)Math.Round(((p >> 16) & 0xFF) * (1 - w) + ((m >> 16) & 0xFF) * w), g = (uint)Math.Round(((p >> 8) & 0xFF) * (1 - w) + ((m >> 8) & 0xFF) * w),
                        b = (uint)Math.Round((p & 0xFF) * (1 - w) + (m & 0xFF) * w);
                    o[i] = 0xFF000000u | (r << 16) | (g << 8) | b;
                }
                return o;
            }
            if (c < 0) return o;
            for (int i = 0; i < o.Length; i++) o[i] = Mul(tile[i], (uint)c);
            return o;
        }

        internal static char AlphaKind(uint[] tile)
        {
            bool cut = false;
            foreach (var p in tile)
            {
                uint a = p >> 24;
                if (a == 255) continue;
                if (a <= 8 || a >= 247) cut = true;
                else return 't';
            }
            return cut ? 'c' : 'o';
        }
    }

    // atlas.json of a built atlas, as the block model resolver needs it.
    sealed class AtlasInfo
    {
        public string Key, Name, Version, Dir;
        public int Count;
        public char[] Alpha;                                   // per slot: 'o', 'c', 't'
        public readonly Dictionary<string, int[]> Keys = new Dictionary<string, int[]>(StringComparer.Ordinal);
        public readonly Dictionary<string, string[]> Blocks = new Dictionary<string, string[]>(StringComparer.Ordinal);
        public readonly List<string> Unresolved = new List<string>();

        internal static AtlasInfo Load(string dir)
        {
            var path = Path.Combine(dir, "atlas.json");
            var j = Jsonc.Parse(new UTF8Encoding(false).GetString(Bin.ReadAllShared(path))) as Dictionary<string, object>;
            if (j == null) throw new PackException("atlas.json is not an object");
            var a = new AtlasInfo { Dir = dir };
            a.Key = Jsonc.Get(j, "packKey") as string;
            a.Name = (Jsonc.Get(j, "packName") as string) ?? "";
            a.Version = (Jsonc.Get(j, "version") as string) ?? "";
            var slots = Jsonc.Get(j, "slots") as List<object> ?? new List<object>();
            a.Count = slots.Count;
            a.Alpha = slots.Select(s => { var l = s as List<object>; var f = l != null && l.Count > 1 ? l[1] as string : null; return string.IsNullOrEmpty(f) ? 'o' : f[0]; }).ToArray();
            var keys = Jsonc.Obj(j, "keys");
            if (keys != null)
                foreach (var kv in keys)
                {
                    var l = kv.Value as List<object>;
                    if (l != null) a.Keys[kv.Key] = l.Select(x => x is double ? (int)(double)x : -1).ToArray();
                }
            var blocks = Jsonc.Obj(j, "blocks");
            if (blocks != null)
                foreach (var kv in blocks)
                {
                    var l = kv.Value as List<object>;
                    if (l != null && l.Count == 6) a.Blocks[kv.Key] = l.Select(x => x as string).ToArray();
                }
            var u = Jsonc.Get(j, "unresolved") as List<object>;
            if (u != null) a.Unresolved.AddRange(u.OfType<string>());
            return a;
        }
    }

    // ServerPanel.exe --world3d-atlas --pack <path> --out <app\world3d>: builds the atlas (one builder at a time) and records the
    // result in <out>\atlas-run.txt (time, pack, result ok | error, key, name, version, count, unresolved, reused, ms, error).
    static class World3DTool
    {
        internal const string AtlasMutexName = @"Local\MinecraftServerPanel.World3DAtlas";

        internal static int Run(string[] args, TextWriter o)
        {
            string pack = null, outDir = null;
            for (int i = 1; i < args.Length; i++)
            {
                if (args[i] == "--pack" && i + 1 < args.Length) pack = args[++i];
                else if (args[i] == "--out" && i + 1 < args.Length) outDir = args[++i];
                else { o.WriteLine("unknown argument: " + args[i]); return 2; }
            }
            if (pack == null || outDir == null) { o.WriteLine("usage: ServerPanel.exe --world3d-atlas --pack <folder or zip> --out <folder>"); return 2; }
            outDir = Path.GetFullPath(outDir);
            bool created;
            using (var mutex = new System.Threading.Mutex(true, AtlasMutexName, out created))
            {
                if (!created) { o.WriteLine("another atlas builder is running"); return 3; }
                try
                {
                    NativeMethods.EnterBackgroundMode();
                    Directory.CreateDirectory(outDir);
                    var run = new Dictionary<string, string>(StringComparer.Ordinal);
                    run["time"] = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
                    run["pack"] = pack;
                    int code = 0;
                    try
                    {
                        var r = AtlasBuilder.Build(pack, outDir, o);
                        run["result"] = "ok";
                        run["key"] = r.Key;
                        run["name"] = (r.Name ?? "").Replace('\r', ' ').Replace('\n', ' ');
                        run["version"] = r.Version ?? "";
                        run["count"] = r.Count.ToString(CultureInfo.InvariantCulture);
                        run["unresolved"] = r.Unresolved.Count.ToString(CultureInfo.InvariantCulture);
                        run["reused"] = r.Reused ? "1" : "0";
                        run["ms"] = r.Milliseconds.ToString(CultureInfo.InvariantCulture);
                    }
                    catch (Exception e)
                    {
                        if (!(e is PackException || e is IOException || e is UnauthorizedAccessException || e is InvalidDataException)) throw;
                        run["result"] = "error";
                        run["error"] = e.Message.Replace('\r', ' ').Replace('\n', ' ');
                        o.WriteLine("ERROR " + e.Message);
                        code = 1;
                    }
                    MinimapWorker.WriteKeyValues(Path.Combine(outDir, "atlas-run.txt"), run);
                    return code;
                }
                finally { mutex.ReleaseMutex(); }
            }
        }
    }
}
