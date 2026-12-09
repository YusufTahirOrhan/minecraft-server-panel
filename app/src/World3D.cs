// Minecraft Server Panel - 3D world view, server side.
// Textures are never shipped with the panel. The user points it at their own copy of the vanilla Bedrock resource pack (a folder
// or a .zip, e.g. the official bedrock-samples download or an installed game's resource_packs\vanilla); from it this file builds a
// texture atlas on the user's own disk (app\world3d\atlas\<pack key>\atlas.png + atlas.json). The panel serves it only to the
// user's own signed-in devices. The pack is only read. The 2D map takes its block colours from the same atlas (MapColours, cached in
// the atlas folder as map-colours.txt).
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

    // ------------------------------------------------------------------------------------------------ 2D map colours
    // Colours of the 2D map (Minimap.cs) taken from the atlas, so that the map looks like the 3D view. The colour of an atlas slot is
    // the average of its opaque pixels (alpha >= 128); the atlas already carries the biome tint the 3D view bakes in (TintRules:
    // grass, leaves, vines, water). A block takes the colour of its top-face slot as BlockResolver picks it for the 3D view (variants,
    // aliases, pillar axis); blocks the atlas does not know, and slots without an opaque pixel, keep the built-in map colour.
    // The slot colours are cached next to the atlas in atlas\<pack key>\map-colours.txt. Like the atlas they are derived from the
    // user's own pack: never part of the repository, the tests (they use generated solid-colour pictures) or a release.
    static class MapColours
    {
        internal const int Version = 1;                    // in the palette key: a new rule here redraws the map once
        internal const string FileName = "map-colours.txt";
        internal const int MinAlpha = 128;

        // Palette key (cache.txt "colours" of the map): the atlas key and this version.
        internal static string KeyOf(string atlasKey) { return "atlas-" + atlasKey + "-v" + Version.ToString(CultureInfo.InvariantCulture); }

        // Average colour (ARGB, alpha 255) of each slot of an atlas picture; 0 for a slot without an opaque pixel.
        internal static uint[] SlotColours(Img atlas, int count)
        {
            var c = new uint[count];
            for (int s = 0; s < count; s++)
            {
                int ox = (s % AtlasBuilder.PerRow) * AtlasBuilder.Tile, oy = (s / AtlasBuilder.PerRow) * AtlasBuilder.Tile;
                long r = 0, g = 0, b = 0, n = 0;
                for (int y = oy; y < oy + AtlasBuilder.Tile && y < atlas.H; y++)
                    for (int x = ox; x < ox + AtlasBuilder.Tile && x < atlas.W; x++)
                    {
                        uint p = atlas.P[y * atlas.W + x];
                        if ((p >> 24) < MinAlpha) continue;
                        r += (p >> 16) & 0xFF; g += (p >> 8) & 0xFF; b += p & 0xFF; n++;
                    }
                if (n > 0) c[s] = 0xFF000000u | ((uint)((r + n / 2) / n) << 16) | ((uint)((g + n / 2) / n) << 8) | (uint)((b + n / 2) / n);
            }
            return c;
        }

        // Slot colours of the atlas in <dir>: from map-colours.txt when it belongs to this atlas (same palette key and slot count),
        // else computed from atlas.png and written there (written to a temporary file first; a failed write is tried again next time).
        internal static uint[] Load(AtlasInfo a)
        {
            var path = Path.Combine(a.Dir, FileName);
            Dictionary<string, string> d = null;
            try { d = MinimapWorker.ReadKeyValues(path); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            string key, count, list;
            if (d != null && d.TryGetValue("key", out key) && key == KeyOf(a.Key) && d.TryGetValue("count", out count)
                && count == a.Count.ToString(CultureInfo.InvariantCulture) && d.TryGetValue("colours", out list))
            {
                var parts = list.Length == 0 ? new string[0] : list.Split(',');
                var c = new uint[parts.Length];
                bool ok = parts.Length == a.Count;
                for (int i = 0; ok && i < parts.Length; i++)
                {
                    uint v;
                    if (parts[i] == "-") c[i] = 0;
                    else if (parts[i].Length == 6 && uint.TryParse(parts[i], NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out v)) c[i] = 0xFF000000u | v;
                    else ok = false;
                }
                if (ok) return c;
            }
            var colours = SlotColours(Images.Decode(Bin.ReadAllShared(Path.Combine(a.Dir, "atlas.png")), false), a.Count);
            var o = new Dictionary<string, string>(StringComparer.Ordinal);
            o["key"] = KeyOf(a.Key);
            o["count"] = a.Count.ToString(CultureInfo.InvariantCulture);
            o["colours"] = string.Join(",", colours.Select(x => x == 0 ? "-" : (x & 0xFFFFFF).ToString("x6", CultureInfo.InvariantCulture)));
            try { MinimapWorker.WriteKeyValues(path, o); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            return colours;
        }

        // The map palette of the atlas in <dir> (app\world3d\atlas\<atlasKey>). Never null: when the atlas cannot be read, the palette
        // has the atlas's key but no colours (the built-in ones are used), so the map is not redrawn again and again.
        internal static MapPalette Palette(string dir, string atlasKey)
        {
            var p = new MapPalette { Key = KeyOf(atlasKey) };
            try
            {
                var a = AtlasInfo.Load(dir);
                if (a.Key != atlasKey) return p;
                var slots = Load(a);
                var resolver = new BlockResolver(a);
                Func<BlockState, uint> colourOf = b =>
                {
                    var m = resolver.Resolve(b);
                    if (!m.Known || m.Shape == Shape.Invisible) return 0;
                    int t = m.Tex[0];
                    return t < slots.Length ? slots[t] : 0;   // NoTexture (0xFFFF) is never a slot
                };
                p.ColourOf = colourOf;
                p.Water = colourOf(new BlockState { Name = "water", FullName = "minecraft:water", States = new SortedDictionary<string, string>(StringComparer.Ordinal) });
            }
            catch (PackException) { }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            return p;
        }
    }

    // ------------------------------------------------------------------------------------------------ block models
    // What the browser draws for one palette entry. All Bedrock knowledge lives here (tested); the browser's mesher is generic.
    static class Shape
    {
        internal const byte Cube = 0, SlabBottom = 1, SlabTop = 2, Stairs = 3, Cross = 4, Liquid = 5, Thin = 6, Post = 7, Torch = 8, Box = 9, Invisible = 10;
    }

    static class Layer
    {
        internal const byte Opaque = 0, Cutout = 1, Translucent = 2, Invisible = 3;
    }

    // Flags: bit 0 occludes its neighbours (opaque full cube), bit 1 upside down (stairs), bit 2 emissive (lava, glowing),
    // bits 4..7 height in 1/16 block minus 1 (thin shapes, boxes). Rot: bits 0..1 horizontal direction (0 south, 1 west, 2 north,
    // 3 east: stairs' high side, the side the block faces), bits 2..3 pillar axis (0 y, 1 x, 2 z: the browser turns the
    // side textures). Tex: atlas slot per face (up, down, north, south, east, west), NoTexture without an atlas.
    sealed class BlockModel
    {
        internal const ushort NoTexture = 0xFFFF;
        internal const byte FlagOccludes = 1, FlagUpsideDown = 2, FlagEmissive = 4;
        public byte Shape, Layer, Rot, Flags;
        public readonly ushort[] Tex = { NoTexture, NoTexture, NoTexture, NoTexture, NoTexture, NoTexture };
        public uint Colour;     // ARGB, flat-colour fallback (MinimapColors)
        public bool Known;      // the pack has a texture entry for this block (or there is no pack)

        internal int Height { get { return ((Flags >> 4) & 15) + 1; } }
        internal void SetHeight(int sixteenths) { Flags = (byte)((Flags & 15) | ((Math.Max(1, Math.Min(16, sixteenths)) - 1) << 4)); }
    }

    // Palette entry -> BlockModel. Names: blocks.json key, else an alias (modern name -> legacy key + variant), else the colour only
    // (counted in Unknown). The variant of an array texture comes from the legacy state (stone_type, old_log_type, color, ...) or the
    // growth stage. pillar_axis puts the end texture on the axis faces; cardinal_direction / facing_direction / direction put the
    // blocks.json "south" texture on the facing side.
    sealed class BlockResolver
    {
        readonly AtlasInfo atlas;
        readonly Dictionary<string, BlockModel> cache = new Dictionary<string, BlockModel>(StringComparer.Ordinal);
        public readonly Dictionary<string, int> Unknown = new Dictionary<string, int>(StringComparer.Ordinal);

        internal BlockResolver(AtlasInfo atlas) { this.atlas = atlas; }

        internal static readonly string[] Dyes = { "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray", "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black" };
        static readonly string[] Woods = { "oak", "spruce", "birch", "jungle", "acacia", "dark_oak" };

        // Legacy states whose value selects the element of an array texture.
        static readonly Dictionary<string, string[]> variantStates = new Dictionary<string, string[]>(StringComparer.Ordinal)
        {
            { "stone_type", new[] { "stone", "granite", "granite_smooth", "diorite", "diorite_smooth", "andesite", "andesite_smooth" } },
            { "old_log_type", new[] { "oak", "spruce", "birch", "jungle" } },
            { "new_log_type", new[] { "acacia", "dark_oak" } },
            { "old_leaf_type", new[] { "oak", "spruce", "birch", "jungle" } },
            { "new_leaf_type", new[] { "acacia", "dark_oak" } },
            { "wood_type", Woods },
            { "color", new[] { "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray", "silver", "cyan", "purple", "blue", "brown", "green", "red", "black" } },
            { "sand_type", new[] { "normal", "red" } },
            { "dirt_type", new[] { "normal", "coarse" } },
            { "sand_stone_type", new[] { "default", "heiroglyphs", "cut", "smooth" } },
            { "sandstone_type", new[] { "default", "heiroglyphs", "cut", "smooth" } },
            { "stone_brick_type", new[] { "default", "mossy", "cracked", "chiseled", "smooth" } },
            { "double_plant_type", new[] { "sunflower", "syringa", "grass", "fern", "rose", "paeonia" } },
            { "flower_type", new[] { "poppy", "orchid", "allium", "houstonia", "tulip_red", "tulip_orange", "tulip_white", "tulip_pink", "oxeye", "cornflower", "lily_of_the_valley" } },
            { "sapling_type", Woods },
            { "tall_grass_type", new[] { "default", "tall", "fern", "snow" } },
            { "prismarine_block_type", new[] { "default", "dark", "bricks" } },
            { "chisel_type", new[] { "default", "chiseled", "lines", "smooth" } },
            { "sponge_type", new[] { "dry", "wet" } },
            { "coral_color", new[] { "blue", "pink", "purple", "red", "yellow" } }
        };

        static readonly HashSet<string> invisible = new HashSet<string>(StringComparer.Ordinal) { "air", "cave_air", "void_air", "structure_void", "barrier", "light_block", "moving_block" };
        static readonly HashSet<string> cross = new HashSet<string>(StringComparer.Ordinal)
        {
            "short_grass", "tallgrass", "tall_grass", "fern", "large_fern", "deadbush", "dead_bush", "yellow_flower", "red_flower", "dandelion", "poppy", "blue_orchid",
            "allium", "azure_bluet", "red_tulip", "orange_tulip", "white_tulip", "pink_tulip", "oxeye_daisy", "cornflower", "lily_of_the_valley", "wither_rose",
            "torchflower", "sunflower", "lilac", "rose_bush", "peony", "double_plant", "brown_mushroom", "red_mushroom", "crimson_fungus", "warped_fungus",
            "wheat", "carrots", "potatoes", "beetroot", "reeds", "sugar_cane", "kelp", "kelp_plant", "seagrass", "tall_seagrass", "sweet_berry_bush",
            "crimson_roots", "warped_roots", "nether_sprouts", "hanging_roots", "bush", "firefly_bush", "short_dry_grass", "tall_dry_grass", "web", "cobweb",
            "nether_wart", "melon_stem", "pumpkin_stem", "pitcher_crop", "pitcher_plant", "torchflower_crop", "cave_vines", "cave_vines_head_with_berries",
            "cave_vines_body_with_berries", "weeping_vines", "twisting_vines", "pointed_dripstone", "small_amethyst_bud", "medium_amethyst_bud",
            "large_amethyst_bud", "amethyst_cluster", "bamboo_sapling", "eyeblossom", "open_eyeblossom", "closed_eyeblossom", "cactus_flower", "fire",
            "soul_fire", "spore_blossom", "glow_berries", "mangrove_propagule", "big_dripleaf", "small_dripleaf_block", "sea_pickle", "frog_spawn"
        };
        static readonly HashSet<string> post = new HashSet<string>(StringComparer.Ordinal) { "glass_pane", "iron_bars", "chain", "iron_chain", "end_rod", "lightning_rod", "bamboo", "cobblestone_wall" };
        static readonly HashSet<string> torch = new HashSet<string>(StringComparer.Ordinal) { "torch", "soul_torch", "redstone_torch", "unlit_redstone_torch", "copper_torch", "lantern", "soul_lantern", "candle", "lever", "tripwire_hook" };
        static readonly Dictionary<string, int> box = new Dictionary<string, int>(StringComparer.Ordinal)
        {
            { "chest", 14 }, { "trapped_chest", 14 }, { "ender_chest", 14 }, { "bed", 9 }, { "flower_pot", 6 }, { "cauldron", 16 }, { "anvil", 16 }, { "campfire", 7 },
            { "soul_campfire", 7 }, { "cake", 8 }, { "brewing_stand", 14 }, { "enchanting_table", 12 }, { "lectern", 14 }, { "bell", 14 }, { "grindstone", 12 },
            { "stonecutter_block", 9 }, { "hopper", 16 }, { "decorated_pot", 16 }, { "conduit", 6 }, { "standing_sign", 16 }, { "wall_sign", 8 }, { "standing_banner", 16 },
            { "wall_banner", 14 }, { "skull", 8 }, { "dragon_egg", 16 }, { "end_portal_frame", 13 }, { "daylight_detector", 6 }, { "daylight_detector_inverted", 6 },
            { "composter", 16 }, { "scaffolding", 16 }, { "piston_arm_collision", 16 }, { "azalea", 16 }, { "flowering_azalea", 16 }, { "chorus_flower", 16 }, { "sniffer_egg", 12 }
        };
        static readonly Dictionary<string, int> thin = new Dictionary<string, int>(StringComparer.Ordinal)
        {
            { "carpet", 1 }, { "moss_carpet", 1 }, { "pale_moss_carpet", 1 }, { "rail", 1 }, { "golden_rail", 1 }, { "detector_rail", 1 }, { "activator_rail", 1 },
            { "waterlily", 1 }, { "lily_pad", 1 }, { "redstone_wire", 1 }, { "pink_petals", 1 }, { "leaf_litter", 1 }, { "wildflowers", 1 }, { "tripwire", 1 },
            { "trip_wire", 1 }, { "frogspawn", 1 }, { "sculk_vein", 1 }, { "glow_lichen", 1 }, { "resin_clump", 1 }, { "unpowered_repeater", 2 }, { "powered_repeater", 2 },
            { "unpowered_comparator", 2 }, { "powered_comparator", 2 }, { "snow_layer", 2 }, { "heavy_weighted_pressure_plate", 1 }, { "light_weighted_pressure_plate", 1 }
        };
        static readonly HashSet<string> translucentCubes = new HashSet<string>(StringComparer.Ordinal) { "ice", "frosted_ice", "slime", "honey_block", "stained_glass" };
        static readonly HashSet<string> emissive = new HashSet<string>(StringComparer.Ordinal)
        {
            "lava", "flowing_lava", "glowstone", "sea_lantern", "shroomlight", "magma", "lit_pumpkin", "redstone_lamp_lit", "lit_redstone_lamp", "froglight",
            "ochre_froglight", "verdant_froglight", "pearlescent_froglight", "torch", "lantern", "soul_lantern", "soul_torch", "fire", "soul_fire", "campfire", "end_rod", "beacon"
        };

        internal static string Key(BlockState b)
        {
            if (b.States.Count == 0) return b.FullName;
            var sb = new StringBuilder(b.FullName);
            foreach (var kv in b.States) sb.Append('|').Append(kv.Key).Append('=').Append(kv.Value);
            return sb.ToString();
        }

        internal BlockModel Resolve(BlockState b)
        {
            var key = Key(b);
            BlockModel m;
            if (cache.TryGetValue(key, out m)) return m;
            m = Build(b);
            if (cache.Count < 65536) cache[key] = m;
            return m;
        }

        static string State(BlockState b, string k) { string v; return b.States.TryGetValue(k, out v) ? v : null; }
        static int IntState(BlockState b, string k, int dflt) { int v; return int.TryParse(State(b, k), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out v) ? v : dflt; }

        internal static byte ShapeOf(string n, BlockState b, out int height)
        {
            height = 16;
            if (invisible.Contains(n) || n.StartsWith("light_block", StringComparison.Ordinal)) return Shape.Invisible;
            if (n == "water" || n == "flowing_water" || n == "bubble_column" || n == "lava" || n == "flowing_lava") return Shape.Liquid;
            if (n.Contains("slab"))
            {
                if (n.Contains("double_slab")) return Shape.Cube;
                return State(b, "minecraft:vertical_half") == "top" || State(b, "top_slot_bit") == "1" ? Shape.SlabTop : Shape.SlabBottom;
            }
            if (n.EndsWith("_stairs", StringComparison.Ordinal)) return Shape.Stairs;
            int h;
            if (thin.TryGetValue(n, out h))
            {
                if (n == "snow_layer") h = (IntState(b, "height", 0) + 1) * 2;
                height = h;
                return Shape.Thin;
            }
            if (n.EndsWith("_carpet", StringComparison.Ordinal) || n.EndsWith("_rail", StringComparison.Ordinal) || n.EndsWith("_pressure_plate", StringComparison.Ordinal)
                || n.EndsWith("_button", StringComparison.Ordinal)) { height = 1; return Shape.Thin; }
            if (n.EndsWith("trapdoor", StringComparison.Ordinal)) { height = 3; return Shape.Thin; }
            if (cross.Contains(n) || n.EndsWith("_sapling", StringComparison.Ordinal) || n == "sapling" || n.EndsWith("_tulip", StringComparison.Ordinal)
                || n.EndsWith("_mushroom", StringComparison.Ordinal) || (n.EndsWith("_coral", StringComparison.Ordinal) && !n.EndsWith("_block", StringComparison.Ordinal))
                || n.EndsWith("_coral_fan", StringComparison.Ordinal) || n.EndsWith("_roots", StringComparison.Ordinal) && n != "mangrove_roots" && n != "muddy_mangrove_roots"
                || n.EndsWith("_bud", StringComparison.Ordinal) || n.EndsWith("_vines", StringComparison.Ordinal) || n == "vine") return Shape.Cross;
            if (post.Contains(n) || n.EndsWith("_fence", StringComparison.Ordinal) || n.EndsWith("_fence_gate", StringComparison.Ordinal) || n == "fence_gate"
                || n.EndsWith("_pane", StringComparison.Ordinal) || (n.EndsWith("_wall", StringComparison.Ordinal) && !n.Contains("sign") && !n.Contains("banner") && !n.Contains("torch") && !n.Contains("fan"))
                || n.EndsWith("_chain", StringComparison.Ordinal)) return Shape.Post;
            if (torch.Contains(n) || n.EndsWith("_torch", StringComparison.Ordinal) || n.EndsWith("_lantern", StringComparison.Ordinal) || n.EndsWith("_candle", StringComparison.Ordinal)
                || n.EndsWith("_wall_fan", StringComparison.Ordinal)) return Shape.Torch;
            if (box.TryGetValue(n, out h)) { height = h; return Shape.Box; }
            if (n.EndsWith("_door", StringComparison.Ordinal) || n == "door") return Shape.Box;
            if (n.EndsWith("_bed", StringComparison.Ordinal)) { height = 9; return Shape.Box; }
            if (n.EndsWith("_sign", StringComparison.Ordinal) || n.EndsWith("_banner", StringComparison.Ordinal)) { height = 16; return Shape.Box; }
            if (n.EndsWith("_head", StringComparison.Ordinal) || n.EndsWith("_skull", StringComparison.Ordinal)) { height = 8; return Shape.Box; }
            if (n.EndsWith("_campfire", StringComparison.Ordinal)) { height = 7; return Shape.Box; }
            if (n.EndsWith("_cauldron", StringComparison.Ordinal) || n.EndsWith("_anvil", StringComparison.Ordinal) || n.EndsWith("_pot", StringComparison.Ordinal)) return Shape.Box;
            if (n.EndsWith("_shelf", StringComparison.Ordinal) || n.EndsWith("copper_golem_statue", StringComparison.Ordinal)) return Shape.Box;
            return Shape.Cube;
        }

        // Modern name -> (blocks.json key, variant) for packs that only know the legacy name.
        internal static bool Alias(string n, out string legacy, out int variant)
        {
            legacy = null;
            variant = 0;
            if (n == "grass_block") { legacy = "grass"; return true; }
            if (n == "trip_wire") { legacy = "tripWire"; return true; }
            if (n == "iron_chain") { legacy = "chain"; return true; }
            if (n == "piston_arm_collision") { legacy = "pistonArmCollision"; return true; }
            if (n == "sticky_piston_arm_collision") { legacy = "stickyPistonArmCollision"; return true; }
            if (n == "short_grass") { legacy = "tallgrass"; return true; }
            if (n == "dirt_path") { legacy = "grass_path"; return true; }
            if (n == "lily_pad") { legacy = "waterlily"; return true; }
            if (n == "sugar_cane") { legacy = "reeds"; return true; }
            if (n == "cobweb") { legacy = "web"; return true; }
            if (n == "terracotta") { legacy = "hardened_clay"; return true; }
            if (n == "dead_bush") { legacy = "deadbush"; return true; }
            if (n == "melon") { legacy = "melon_block"; return true; }
            if (n == "magma_block") { legacy = "magma"; return true; }
            string[] stones = { "stone", "granite", "polished_granite", "diorite", "polished_diorite", "andesite", "polished_andesite" };
            int i = Array.IndexOf(stones, n);
            if (i > 0) { legacy = "stone"; variant = i; return true; }
            for (int d = 0; d < Dyes.Length; d++)
            {
                if (!n.StartsWith(Dyes[d] + "_", StringComparison.Ordinal)) continue;
                var rest = n.Substring(Dyes[d].Length + 1);
                if (d == 8 && n.StartsWith("light_gray_", StringComparison.Ordinal)) rest = n.Substring(11);
                var fam = rest == "terracotta" ? "stained_hardened_clay" : rest;
                if (new[] { "wool", "carpet", "concrete", "concrete_powder", "stained_glass", "stained_glass_pane", "stained_hardened_clay", "shulker_box" }.Contains(fam))
                { legacy = fam; variant = d; return true; }
            }
            for (int w = 0; w < Woods.Length; w++)
            {
                if (!n.StartsWith(Woods[w] + "_", StringComparison.Ordinal)) continue;
                var rest = n.Substring(Woods[w].Length + 1);
                if (w == 0 && n.StartsWith("dark_oak_", StringComparison.Ordinal)) continue;
                if (rest == "planks") { legacy = "planks"; variant = w; return true; }
                if (rest == "log") { legacy = w < 4 ? "log" : "log2"; variant = w < 4 ? w : w - 4; return true; }
                if (rest == "leaves") { legacy = w < 4 ? "leaves" : "leaves2"; variant = w < 4 ? w : w - 4; return true; }
                if (rest == "sapling") { legacy = "sapling"; variant = w; return true; }
            }
            return false;
        }

        // Variant index of an array texture from the legacy states (or the growth stage); 0 if none applies.
        internal static int Variant(BlockState b)
        {
            foreach (var kv in variantStates)
            {
                var v = State(b, kv.Key);
                if (v == null) continue;
                int i = Array.IndexOf(kv.Value, v);
                if (i >= 0) return i;
            }
            int g = IntState(b, "growth", -1);
            if (g < 0) g = IntState(b, "age", -1);
            return Math.Max(0, g);
        }

        // Horizontal direction the block faces: 0 south, 1 west, 2 north, 3 east; -1 if it has none.
        internal static int Facing(BlockState b)
        {
            var c = State(b, "minecraft:cardinal_direction") ?? State(b, "minecraft:facing_direction");
            if (c != null)
            {
                int i = Array.IndexOf(new[] { "south", "west", "north", "east" }, c);
                if (i >= 0) return i;
            }
            int f = IntState(b, "facing_direction", -1);
            if (f >= 2 && f <= 5) return new[] { 2, 0, 1, 3 }[f - 2];   // 2 north, 3 south, 4 west, 5 east
            int d = IntState(b, "direction", -1);
            if (d >= 0 && d <= 3) return d;                             // 0 south, 1 west, 2 north, 3 east
            return -1;
        }

        // Stairs: weirdo_direction 0 east, 1 west, 2 south, 3 north (the high side).
        internal static int StairsDirection(BlockState b)
        {
            int w = IntState(b, "weirdo_direction", 0);
            return new[] { 3, 1, 0, 2 }[Math.Max(0, Math.Min(3, w))];
        }

        BlockModel Build(BlockState b)
        {
            var m = new BlockModel();
            var n = b.Name;
            int height;
            m.Shape = ShapeOf(n, b, out height);
            if (height != 16) m.SetHeight(height);
            if (m.Shape == Shape.Box && height == 16) m.SetHeight(box.ContainsKey(n) ? box[n] : 16);
            uint colour;
            bool known;
            int kind = MinimapColors.Builtin(b, out colour, out known);   // the flat colours never use a map palette (that would ask this resolver)
            if (colour == 0) colour = m.Shape == Shape.Cross ? 0xFF5E9D34u : MinimapColors.HashColour(n);
            m.Colour = colour;
            if (m.Shape == Shape.Invisible) { m.Layer = Layer.Invisible; m.Known = true; return m; }
            bool lava = n == "lava" || n == "flowing_lava";
            if (emissive.Contains(n) || n.EndsWith("froglight", StringComparison.Ordinal)) m.Flags |= BlockModel.FlagEmissive;
            if (m.Shape == Shape.Liquid) m.Layer = lava ? Layer.Opaque : Layer.Translucent;
            else if (m.Shape != Shape.Cube) m.Layer = Layer.Cutout;
            else if (translucentCubes.Contains(n) || n.EndsWith("_stained_glass", StringComparison.Ordinal)) m.Layer = Layer.Translucent;
            else if (n.Contains("leaves") || n.Contains("glass") || n == "mob_spawner" || n == "trial_spawner" || n == "vault" || n == "barrier") m.Layer = Layer.Cutout;
            else m.Layer = Layer.Opaque;
            // Textures.
            int variant = Variant(b);
            string[] faces = null;
            if (atlas != null)
            {
                string legacy;
                int aliasVariant;
                if (!atlas.Blocks.TryGetValue(n, out faces) && Alias(n, out legacy, out aliasVariant) && atlas.Blocks.TryGetValue(legacy, out faces)) variant = aliasVariant;
            }
            m.Known = atlas == null || faces != null;
            if (faces != null)
            {
                var slots = new int[6];
                for (int f = 0; f < 6; f++)
                {
                    slots[f] = -1;
                    int[] ids;
                    if (faces[f] != null && atlas.Keys.TryGetValue(faces[f], out ids) && ids.Length > 0) slots[f] = ids[variant < ids.Length ? variant : 0];
                    if (slots[f] < 0 && faces[f] != null && atlas.Keys.TryGetValue(faces[f], out ids) && ids.Length > 0) slots[f] = ids[0];
                }
                if (m.Shape == Shape.Cross)
                {
                    // Plants: one picture; two-block plants use the top or bottom texture of blocks.json.
                    var up = State(b, "upper_block_bit");
                    int s = up == "1" ? slots[0] : up == "0" ? slots[1] : slots[2];
                    if (s < 0) s = slots.FirstOrDefault(x => x >= 0);
                    for (int f = 0; f < 6; f++) slots[f] = s;
                }
                var axis = State(b, "pillar_axis");
                if (axis == "x")
                {
                    m.Rot |= 1 << 2;
                    slots = new[] { slots[2], slots[2], slots[2], slots[3], slots[0], slots[1] };
                }
                else if (axis == "z")
                {
                    m.Rot |= 2 << 2;
                    slots = new[] { slots[4], slots[5], slots[0], slots[1], slots[4], slots[5] };
                }
                int facing = m.Shape == Shape.Stairs ? -1 : Facing(b);
                if (facing > 0)
                {
                    // Sides in the order south, west, north, east; blocks.json's south goes to the facing side.
                    int[] order = { 3, 5, 2, 4 };
                    var rotated = (int[])slots.Clone();
                    for (int i = 0; i < 4; i++) rotated[order[(i + facing) % 4]] = slots[order[i]];
                    slots = rotated;
                }
                if (facing >= 0) m.Rot |= (byte)facing;
                for (int f = 0; f < 6; f++) m.Tex[f] = slots[f] >= 0 && slots[f] < atlas.Count ? (ushort)slots[f] : BlockModel.NoTexture;
                // The pack's alpha decides for full cubes: a cutout or translucent texture makes the cube see-through.
                if (m.Shape == Shape.Cube && m.Layer == Layer.Opaque)
                    foreach (var t in m.Tex)
                    {
                        if (t == BlockModel.NoTexture) continue;
                        if (atlas.Alpha[t] == 't') m.Layer = Layer.Translucent;
                        else if (atlas.Alpha[t] == 'c' && m.Layer == Layer.Opaque) m.Layer = Layer.Cutout;
                    }
            }
            else if (atlas != null)
            {
                int c;
                Unknown.TryGetValue(n, out c);
                Unknown[n] = c + 1;
            }
            if (m.Shape == Shape.Stairs)
            {
                m.Rot = (byte)((m.Rot & ~3) | StairsDirection(b));
                if (State(b, "upside_down_bit") == "1") m.Flags |= BlockModel.FlagUpsideDown;
            }
            else if (m.Shape != Shape.Cube && Facing(b) >= 0) m.Rot = (byte)((m.Rot & ~3) | Facing(b));
            if (m.Shape == Shape.Cube && m.Layer == Layer.Opaque) m.Flags |= BlockModel.FlagOccludes;
            return m;
        }
    }

    // ------------------------------------------------------------------------------------------------ area (MSW3)
    // One section of the world for the browser: 4 x 4 chunks (64 x 64 blocks), the subchunks of a window per chunk, block storages
    // as stored (packed words unchanged) with their palettes mapped to one area palette of render models (BlockResolver).
    // Little-endian. Header: "MSW3", u16 version 1, u16 flags (bit 0 depth reduced to fit the body cap, bit 1 no atlas),
    // i32 sx, i32 sz, i16 y1, u16 depth, u32 generation, u8[12] atlas key (ASCII, zeros without an atlas).
    // Palette: u16 n, n x {u8 shape, u8 layer, u8 rot, u8 flags, u16 tex[6], u32 colour (ARGB), u16 name length, UTF-8 name[states]}.
    // Chunks: 16, row-major (z then x): u8 subchunk count, per subchunk: i8 subchunk y, u8 flags (bit 0 a waterlog layer follows),
    // then the block layer and (flag) the waterlog layer, each: u8 bits per block, u16 local palette size, u16 area id[local size],
    // u32 words[ceil(4096 / floor(32 / bits))] (none for bits 0). Block index inside a subchunk: (x << 8) | (z << 4) | y.
    sealed class AreaStats
    {
        public int Chunks, Subchunks, Skipped, Palette, Depth, Bytes;
        public bool Reduced;
        public long ReadMs, BuildMs;
    }

    static class AreaFormat
    {
        internal const ushort Version = 1;
        internal const ushort FlagReduced = 1, FlagNoAtlas = 2;
        internal const int SectionChunks = 4, MaxSection = 29297, MinY = -64, MaxY = 320;
        internal static int BodyCap = 8 << 20;   // tests lower it
        internal static readonly byte[] Magic = { (byte)'M', (byte)'S', (byte)'W', (byte)'3' };

        internal static bool ValidDepth(int d) { return d >= 16 && d <= 384 && d % 16 == 0; }

        static int FloorDiv(int a, int b) { return a >= 0 ? a / b : -((-a + b - 1) / b); }

        // Subchunk values (overworld) of the section's 16 chunks: index (z - z0) * 4 + (x - x0); subchunk y -> stored value.
        internal static SortedDictionary<int, byte[]>[] Read(DbReader db, int sx, int sz)
        {
            int x0 = sx * SectionChunks, z0 = sz * SectionChunks;
            var chunks = new SortedDictionary<int, byte[]>[SectionChunks * SectionChunks];
            var prefixes = new List<ulong>();
            for (int j = 0; j < SectionChunks; j++)
                for (int i = 0; i < SectionChunks; i++)
                {
                    chunks[j * SectionChunks + i] = new SortedDictionary<int, byte[]>();
                    prefixes.Add(KeyFilter.ChunkPrefix(x0 + i, z0 + j));
                }
            foreach (var e in db.Entries(new KeyFilter(prefixes)))
            {
                ChunkKey c;
                if (!ChunkKey.TryParse(e.Key, out c) || c.Dimension != 0 || c.Tag != ChunkKey.TagSubChunkPrefix) continue;
                int i = c.X - x0, j = c.Z - z0;
                if (i < 0 || i >= SectionChunks || j < 0 || j >= SectionChunks) continue;
                chunks[j * SectionChunks + i][c.SubIndex] = e.Value;
            }
            return chunks;
        }

        sealed class Sub
        {
            public int Y;
            public StorageData Blocks, Water;
        }

        static bool OnlyInvisible(StorageData d, BlockResolver res)
        {
            if (d == null || d.Palette == null) return true;
            foreach (var b in d.Palette) if (res.Resolve(b).Shape != Shape.Invisible) return false;
            return true;
        }

        // The MSW3 body (uncompressed). Window per chunk: from the highest subchunk at or below y1 that is not only air, down
        // depth blocks (whole subchunks). If the body would exceed BodyCap the depth is halved (flag 0) until it fits or is 16.
        internal static byte[] Write(SortedDictionary<int, byte[]>[] chunks, BlockResolver res, int sx, int sz, int y1, int depth, uint generation, string atlasKey, AreaStats st)
        {
            var clock = System.Diagnostics.Stopwatch.StartNew();
            var decoded = new List<Sub>[chunks.Length];
            int skipped = 0;
            for (int c = 0; c < chunks.Length; c++)
            {
                var l = new List<Sub>();
                foreach (var kv in chunks[c])
                {
                    SubChunk s;
                    try { s = SubChunkDecoder.Decode(kv.Value, false, true); }
                    catch (InvalidDataException) { skipped++; continue; }
                    catch (ArgumentException) { skipped++; continue; }
                    if (s.Legacy || s.Runtime) { skipped++; continue; }
                    AddSub(l, kv.Key, s, res);
                }
                decoded[c] = l;
            }
            return Write(decoded, skipped, res, sx, sz, y1, depth, generation, atlasKey, st, clock);
        }

        // The same body from subchunks decoded elsewhere (a Java world: JavaMap.cs JavaArea, with Bedrock-style storages);
        // skipped: subchunks or chunks that could not be read.
        internal static byte[] Write(SortedDictionary<int, SubChunk>[] chunks, int skipped, BlockResolver res, int sx, int sz, int y1, int depth, uint generation, string atlasKey, AreaStats st)
        {
            var clock = System.Diagnostics.Stopwatch.StartNew();
            var decoded = new List<Sub>[chunks.Length];
            for (int c = 0; c < chunks.Length; c++)
            {
                var l = new List<Sub>();
                foreach (var kv in chunks[c]) AddSub(l, kv.Key, kv.Value, res);
                decoded[c] = l;
            }
            return Write(decoded, skipped, res, sx, sz, y1, depth, generation, atlasKey, st, clock);
        }

        static void AddSub(List<Sub> l, int y, SubChunk s, BlockResolver res)
        {
            if (s.Empty || s.Storages.Count == 0) return;
            var sub = new Sub { Y = y, Blocks = s.Storages[0] };
            if (s.Storages.Count > 1 && !OnlyInvisible(s.Storages[1], res)) sub.Water = s.Storages[1];
            if (OnlyInvisible(sub.Blocks, res) && sub.Water == null) return;
            l.Add(sub);
        }

        static byte[] Write(List<Sub>[] decoded, int skipped, BlockResolver res, int sx, int sz, int y1, int depth, uint generation, string atlasKey, AreaStats st,
            System.Diagnostics.Stopwatch clock)
        {
            int topLimit = FloorDiv(y1, 16);
            bool reduced = false;
            byte[] body;
            while (true)
            {
                body = Encode(decoded, res, sx, sz, y1, depth, topLimit, generation, atlasKey, reduced, st);
                if (body.Length <= BodyCap || depth <= 16) break;
                depth = Math.Max(16, depth / 32 * 16);
                reduced = true;
            }
            st.Skipped = skipped;
            st.Depth = depth;
            st.Reduced = reduced;
            st.Bytes = body.Length;
            st.BuildMs = clock.ElapsedMilliseconds;
            return body;
        }

        static byte[] Encode(List<Sub>[] decoded, BlockResolver res, int sx, int sz, int y1, int depth, int topLimit, uint generation, string atlasKey, bool reduced, AreaStats st)
        {
            var ids = new Dictionary<BlockState, int>();                      // per palette object (cheap), then by key
            var byKey = new Dictionary<string, int>(StringComparer.Ordinal);
            var palette = new List<BlockState>();
            var body = new MemoryStream();
            var w = new BinaryWriter(body);
            int chunksWithData = 0, subs = 0;
            Action<StorageData> layer = d =>
            {
                w.Write((byte)d.Bits);
                w.Write((ushort)d.Palette.Length);
                foreach (var b in d.Palette)
                {
                    int id;
                    if (!ids.TryGetValue(b, out id))
                    {
                        var key = BlockResolver.Key(b);
                        if (!byKey.TryGetValue(key, out id))
                        {
                            if (palette.Count >= 65535) throw new InvalidDataException("too many different blocks in one area");
                            id = palette.Count;
                            palette.Add(b);
                            byKey[key] = id;
                        }
                        ids[b] = id;
                    }
                    w.Write((ushort)id);
                }
                w.Write(d.Words);
            };
            foreach (var l in decoded)
            {
                int top = int.MinValue;
                foreach (var s in l) if (s.Y <= topLimit && s.Y > top) top = s.Y;
                var window = top == int.MinValue ? new List<Sub>() : l.Where(s => s.Y <= top && s.Y > top - depth / 16).OrderByDescending(s => s.Y).ToList();
                w.Write((byte)window.Count);
                if (window.Count > 0) chunksWithData++;
                foreach (var s in window)
                {
                    w.Write((sbyte)s.Y);
                    w.Write((byte)(s.Water != null ? 1 : 0));
                    layer(s.Blocks);
                    if (s.Water != null) layer(s.Water);
                    subs++;
                }
            }
            w.Flush();
            var o = new MemoryStream();
            var h = new BinaryWriter(o);
            h.Write(Magic);
            h.Write(Version);
            h.Write((ushort)((reduced ? FlagReduced : 0) | (atlasKey == null ? FlagNoAtlas : 0)));
            h.Write(sx);
            h.Write(sz);
            h.Write((short)y1);
            h.Write((ushort)depth);
            h.Write(generation);
            var k = new byte[12];
            if (atlasKey != null) Encoding.ASCII.GetBytes(atlasKey, 0, Math.Min(12, atlasKey.Length), k, 0);
            h.Write(k);
            h.Write((ushort)palette.Count);
            var utf8 = new UTF8Encoding(false);
            foreach (var b in palette)
            {
                var m = res.Resolve(b);
                h.Write(m.Shape);
                h.Write(m.Layer);
                h.Write(m.Rot);
                h.Write(m.Flags);
                foreach (var t in m.Tex) h.Write(t);
                h.Write(m.Colour);
                var name = b.Name;
                if (b.States.Count > 0) name += "[" + string.Join(",", b.States.Select(kv => kv.Key + "=" + kv.Value)) + "]";
                var nb = utf8.GetBytes(name);
                if (nb.Length > 1024) nb = utf8.GetBytes(b.Name.Length > 512 ? b.Name.Substring(0, 512) : b.Name);
                h.Write((ushort)nb.Length);
                h.Write(nb);
            }
            h.Flush();
            body.Position = 0;
            body.CopyTo(o);
            st.Chunks = chunksWithData;
            st.Subchunks = subs;
            st.Palette = palette.Count;
            return o.ToArray();
        }

        internal static byte[] Gzip(byte[] data)
        {
            var o = new MemoryStream();
            using (var z = new GZipStream(o, CompressionLevel.Fastest, true)) z.Write(data, 0, data.Length);
            return o.ToArray();
        }

        internal static byte[] Gunzip(byte[] data)
        {
            using (var z = new GZipStream(new MemoryStream(data), CompressionMode.Decompress))
            {
                var o = new MemoryStream();
                z.CopyTo(o);
                return o.ToArray();
            }
        }
    }

    // Serves areas to the panel's GET /api/world3d/area: one build at a time (a queue of at most MaxQueue more, else 429), the
    // snapshot mutex held while reading (503 if not free within SnapshotWait), one DbReader kept per snapshot state, the gzipped
    // bodies kept in an LRU of at most CacheLimit bytes. Trim (the panel's watchdog) releases everything after IdleRelease.
    sealed class AreaService
    {
        internal sealed class Result
        {
            public int Code;            // 200, 404 (no snapshot), 429 (queue full), 503 (snapshot busy), 500 (error)
            public byte[] Gzip;
            public uint Generation;
            public bool Cached;
            public string Error;
            public AreaStats Stats;
        }

        public string SnapshotMutex = SnapshotManager.SnapshotMutexName;
        public TimeSpan SnapshotWait = TimeSpan.FromSeconds(2);
        public TimeSpan GateWait = TimeSpan.FromSeconds(30);
        public int MaxQueue = 4;
        public long CacheLimit = 32L << 20;
        public TimeSpan IdleRelease = TimeSpan.FromMinutes(2);
        public Action BeforeBuild;   // tests: runs inside the gate, before the snapshot is read

        readonly object sync = new object();
        readonly System.Threading.SemaphoreSlim gate = new System.Threading.SemaphoreSlim(1);
        int pending;
        DbReader reader;
        string readerDir;
        uint readerGeneration;
        BlockResolver resolver;
        JavaBlocks javaBlocks;      // Java block names mapped (kept between areas)
        string resolverKey = "";
        bool resolverAtlas;
        readonly LinkedList<KeyValuePair<string, byte[]>> lru = new LinkedList<KeyValuePair<string, byte[]>>();
        readonly Dictionary<string, LinkedListNode<KeyValuePair<string, byte[]>>> index = new Dictionary<string, LinkedListNode<KeyValuePair<string, byte[]>>>(StringComparer.Ordinal);
        long cached;
        DateTime lastUsed = DateTime.MinValue;
        public int Builds, ReaderOpens;

        internal long CachedBytes { get { lock (sync) return cached; } }
        internal bool ReaderOpen { get { lock (sync) return reader != null; } }

        static readonly System.Text.RegularExpressions.Regex DbFile = new System.Text.RegularExpressions.Regex(@"^(CURRENT|MANIFEST-[0-9]{1,20}|[0-9]{1,20}\.(ldb|sst|log))$",
            System.Text.RegularExpressions.RegexOptions.IgnoreCase);

        // A Java world's snapshot: region files (r.<x>.<z>.mca) and no database.
        internal static bool IsJava(string snapDir)
        {
            return snapDir != null && !File.Exists(Path.Combine(snapDir, "CURRENT")) && JavaWorld.RegionFiles(snapDir).Count > 0;
        }

        // State of the snapshot: FNV-1a over the database files' names, lengths and times (Java: the region files'); 0 if there is
        // no snapshot (no CURRENT, no region file).
        internal static uint Generation(string snapDir)
        {
            if (snapDir == null || !Directory.Exists(snapDir)) return 0;
            bool java = IsJava(snapDir);
            if (!java && !File.Exists(Path.Combine(snapDir, "CURRENT"))) return 0;
            var parts = new List<string>();
            foreach (var f in new DirectoryInfo(snapDir).GetFiles())
                if (java ? JavaWorld.IsRegionFileName(f.Name) : DbFile.IsMatch(f.Name))
                    parts.Add(f.Name + ":" + f.Length.ToString(CultureInfo.InvariantCulture) + ":" + f.LastWriteTimeUtc.Ticks.ToString(CultureInfo.InvariantCulture));
            parts.Sort(StringComparer.Ordinal);
            uint h = 2166136261;
            foreach (var b in Encoding.UTF8.GetBytes(string.Join("|", parts))) { h ^= b; h = unchecked(h * 16777619); }
            return h == 0 ? 1 : h;
        }

        static string CacheKey(uint g, string atlasKey, int sx, int sz, int y1, int depth)
        {
            return string.Join(" ", g.ToString(CultureInfo.InvariantCulture), atlasKey ?? "-", sx.ToString(CultureInfo.InvariantCulture), sz.ToString(CultureInfo.InvariantCulture),
                y1.ToString(CultureInfo.InvariantCulture), depth.ToString(CultureInfo.InvariantCulture));
        }

        byte[] Lookup(string key)
        {
            lock (sync)
            {
                LinkedListNode<KeyValuePair<string, byte[]>> n;
                if (!index.TryGetValue(key, out n)) return null;
                lru.Remove(n);
                lru.AddFirst(n);
                return n.Value.Value;
            }
        }

        void Store(string key, byte[] gz)
        {
            lock (sync)
            {
                if (index.ContainsKey(key) || gz.Length > CacheLimit) return;
                index[key] = lru.AddFirst(new KeyValuePair<string, byte[]>(key, gz));
                cached += gz.Length;
                while (cached > CacheLimit && lru.Last != null)
                {
                    var last = lru.Last;
                    lru.RemoveLast();
                    index.Remove(last.Value.Key);
                    cached -= last.Value.Value.Length;
                }
            }
        }

        // atlasKey: the current atlas (null: none); loadAtlas reads its description (called when the key changes; null or an
        // exception: drawn without textures).
        internal Result Get(string snapDir, string atlasKey, Func<string, AtlasInfo> loadAtlas, int sx, int sz, int y1, int depth, DateTime now)
        {
            lock (sync) lastUsed = now;
            var g = Generation(snapDir);
            if (g == 0) return new Result { Code = 404 };
            var hit = Lookup(CacheKey(g, atlasKey, sx, sz, y1, depth));
            if (hit != null) return new Result { Code = 200, Gzip = hit, Generation = g, Cached = true };
            if (System.Threading.Interlocked.Increment(ref pending) > MaxQueue + 1)
            {
                System.Threading.Interlocked.Decrement(ref pending);
                return new Result { Code = 429 };
            }
            try
            {
                if (!gate.Wait(GateWait)) return new Result { Code = 503 };
                try { return Build(snapDir, atlasKey, loadAtlas, sx, sz, y1, depth); }
                finally { gate.Release(); }
            }
            finally { System.Threading.Interlocked.Decrement(ref pending); }
        }

        Result Build(string snapDir, string atlasKey, Func<string, AtlasInfo> loadAtlas, int sx, int sz, int y1, int depth)
        {
            if (BeforeBuild != null) BeforeBuild();
            var st = new AreaStats();
            SortedDictionary<int, byte[]>[] chunks = null;
            SortedDictionary<int, SubChunk>[] javaChunks = null;
            int javaSkipped = 0;
            uint g;
            var clock = System.Diagnostics.Stopwatch.StartNew();
            using (var guard = SnapshotLock.Acquire(SnapshotMutex, SnapshotWait))
            {
                if (guard == null) return new Result { Code = 503 };
                g = Generation(snapDir);
                if (g == 0) return new Result { Code = 404 };
                var hit = Lookup(CacheKey(g, atlasKey, sx, sz, y1, depth));   // built while this request waited
                if (hit != null) return new Result { Code = 200, Gzip = hit, Generation = g, Cached = true };
                if (IsJava(snapDir))
                {
                    // Region files are read whole (a few MB each, only while the area is built): no reader is kept open.
                    try
                    {
                        lock (sync) { if (reader != null) reader.Dispose(); reader = null; }
                        if (javaBlocks == null || javaBlocks.Count > 16384) javaBlocks = new JavaBlocks();
                        javaChunks = JavaArea.Read(snapDir, sx * AreaFormat.SectionChunks, sz * AreaFormat.SectionChunks, AreaFormat.SectionChunks, javaBlocks, out javaSkipped);
                    }
                    catch (Exception e) { return new Result { Code = 500, Error = e.GetType().Name + ": " + e.Message }; }
                }
                else try
                {
                    DbReader db;
                    lock (sync)
                    {
                        if (reader != null && (readerDir != snapDir || readerGeneration != g)) { reader.Dispose(); reader = null; }
                        db = reader;
                    }
                    if (db == null)
                    {
                        db = new DbReader(snapDir) { ReuseTables = true };
                        lock (sync) { reader = db; readerDir = snapDir; readerGeneration = g; ReaderOpens++; }
                    }
                    chunks = AreaFormat.Read(db, sx, sz);
                }
                catch (Exception e)
                {
                    lock (sync) { if (reader != null) reader.Dispose(); reader = null; }
                    return new Result { Code = 500, Error = e.GetType().Name + ": " + e.Message };
                }
            }
            st.ReadMs = clock.ElapsedMilliseconds;
            try
            {
                if (resolver == null || resolverKey != (atlasKey ?? ""))
                {
                    AtlasInfo a = null;
                    if (atlasKey != null && loadAtlas != null)
                    {
                        try { a = loadAtlas(atlasKey); } catch (Exception) { a = null; }
                    }
                    resolver = new BlockResolver(a);
                    resolverKey = atlasKey ?? "";
                    resolverAtlas = a != null;   // a description that cannot be read is not tried again until the key changes
                }
                var body = javaChunks != null
                    ? AreaFormat.Write(javaChunks, javaSkipped, resolver, sx, sz, y1, depth, g, resolverAtlas ? resolverKey : null, st)
                    : AreaFormat.Write(chunks, resolver, sx, sz, y1, depth, g, resolverAtlas ? resolverKey : null, st);
                var gz = AreaFormat.Gzip(body);
                Builds++;
                Store(CacheKey(g, atlasKey, sx, sz, y1, depth), gz);
                return new Result { Code = 200, Gzip = gz, Generation = g, Stats = st };
            }
            catch (Exception e) { return new Result { Code = 500, Error = e.GetType().Name + ": " + e.Message }; }
        }

        // Releases the reader, the resolver and the cached bodies when nothing was asked for IdleRelease (or always: force).
        internal void Trim(DateTime now, bool force)
        {
            if (!gate.Wait(0)) return;
            try
            {
                lock (sync)
                {
                    if (!force && now - lastUsed < IdleRelease) return;
                    if (reader != null) reader.Dispose();
                    reader = null;
                    resolver = null;
                    resolverKey = "";
                    resolverAtlas = false;
                    lru.Clear();
                    index.Clear();
                    cached = 0;
                }
            }
            finally { gate.Release(); }
        }
    }

    // ServerPanel.exe --world3d-atlas --pack <path> --out <app\world3d>: builds the atlas (one builder at a time) and records the
    // result in <out>\atlas-run.txt (time, pack, result ok | error, key, name, version, count, unresolved, reused, ms, error).
    static class World3DTool
    {
        internal static readonly string AtlasMutexName = MutexNames.Of(@"Local\MinecraftServerPanel.World3DAtlas");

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
                        MapColours.Palette(r.Dir, r.Key);   // the 2D map's colours of this atlas (map-colours.txt), ready for the map worker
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
