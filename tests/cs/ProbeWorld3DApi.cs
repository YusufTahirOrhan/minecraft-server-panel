// 3D world view in the panel (k2 fake install): the pack setting (World3DPackPath), GET /api/world3d, GET /api/world3d/atlas.
// Part of ProbeFeatures (same listener, same helpers). The atlas builder process is replaced; no pack is read here.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;

static partial class ProbeFeatures
{
    static void World3DSettingsTests()
    {
        Console.WriteLine("== 3D view: pack setting");
        var starts = new List<string>();
        P.GetField("world3dAtlasStarter", SF).SetValue(null, new Func<string, bool>(p => { lock (starts) starts.Add(p); return true; }));
        if (File.Exists(SettingsFile)) File.Delete(SettingsFile);
        var y = J(Get("/api/management"));
        Equal(D(y, "values", "world3dPackPath"), "", "no pack by default", y);
        foreach (var raw in new[] { "{\"World3DPackPath\":5}", "{\"World3DPackPath\":\"relative\\\\pack\"}", "{\"World3DPackPath\":\"\\\\\\\\server\\\\share\"}", "{\"World3DPackPath\":\"C:\\\\a\\\\..\\\\b\"}" })
        {
            WriteSettings(raw);
            Equal(D(J(Get("/api/management")), "values", "world3dPackPath"), "", "invalid value in the file -> none: " + raw, null);
        }
        File.Delete(SettingsFile);
        var pack = Path.Combine(Work, "pack folder");
        Directory.CreateDirectory(pack);
        var m = Message(Post("/api/management", "{\"values\":{\"world3dPackPath\":" + JsonString(pack) + "}}"));
        Check((m ?? "").StartsWith("Kaydedildi.") && m.Contains("Doku atlası hazırlanıyor.") && starts.Count == 1 && starts[0] == pack, "local POST: saved, atlas builder started", m);
        Check((ReadSettings() ?? "").Contains("\"World3DPackPath\":" + JsonString(pack).Replace("\\\\", "\\\\")), "file has World3DPackPath", ReadSettings());
        var zip = Path.Combine(Work, "pack.zip");
        File.WriteAllText(zip, "x");
        m = Message(Post("/api/management", "{\"values\":{\"world3dPackPath\":" + JsonString("\"" + zip + "\"") + "}}"));
        Check((m ?? "").StartsWith("Kaydedildi.") && starts.Count == 2 && starts[1] == zip, "a .zip file (quotes around the path removed) is accepted", m);
        var file = ReadSettings();
        foreach (var bad in new[] { Path.Combine(Work, "missing"), Path.Combine(Work, "x.txt"), "pack", "\\\\server\\share\\pack", "C:\\a\\..\\b" })
        {
            if (bad.EndsWith(".txt")) File.WriteAllText(bad, "x");
            var r = Message(Post("/api/management", "{\"values\":{\"world3dPackPath\":" + JsonString(bad) + "}}"));
            Check(r != null && r.StartsWith("Doku paketi") && !r.StartsWith("Kaydedildi"), "refused: " + bad, r);
        }
        Check(ReadSettings() == file && starts.Count == 2, "refused values change nothing and start nothing", ReadSettings());
        var g = new Dictionary<string, object>();
        var v = new Dictionary<string, object>();
        v["world3dPackPath"] = pack;
        g["values"] = v;
        var pr = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { g, false });
        Equal(pr["message"], "3B görünümün doku paketi yalnızca sunucu bilgisayarından seçilebilir.", "phone request refused", pr);
        m = Message(Post("/api/management", "{\"values\":{\"world3dPackPath\":\"\"}}"));
        Check((m ?? "").StartsWith("Kaydedildi.") && starts.Count == 2 && (ReadSettings() ?? "").Contains("\"World3DPackPath\":\"\""), "empty path: no pack, nothing started", m);
        File.Delete(SettingsFile);
    }

    static void World3DApiTests()
    {
        Console.WriteLine("== 3D view: status and atlas endpoints");
        var starts = new List<string>();
        P.GetField("world3dAtlasStarter", SF).SetValue(null, new Func<string, bool>(p => { lock (starts) starts.Add(p); return true; }));
        P.GetField("world3dAtlasTried", SF).SetValue(null, null);
        var w3 = Path.Combine(AppDir, "world3d");
        if (Directory.Exists(w3)) Directory.Delete(w3, true);
        var pack = Path.Combine(Work, "pack folder");
        Directory.CreateDirectory(pack);
        WriteSettings("{\"MinimapEnabled\":false}");
        var y = J(Get("/api/world3d"));
        Check(object.Equals(y["enabled"], false) && object.Equals(y["packSet"], false) && object.Equals(y["packPath"], "") && y["atlas"] == null && starts.Count == 0,
            "map off, no pack: disabled, no atlas, nothing started", y);
        WriteSettings("{\"MinimapEnabled\":true,\"World3DPackPath\":" + JsonString(pack) + "}");
        y = J(Get("/api/world3d"));
        Check(object.Equals(y["enabled"], true) && object.Equals(y["packSet"], true) && y["atlas"] == null && object.Equals(y["building"], true) && starts.Count == 1,
            "pack set without an atlas: the builder is started once", y);
        J(Get("/api/world3d"));
        Check(starts.Count == 1, "not started again in the same panel run", starts.Count);
        Equal(PhoneCode("GET", "/api/world3d", ""), 401, "phone without a session: /api/world3d 401", null);
        Equal(PhoneCode("GET", "/api/world3d/atlas", "a=0123456789ab"), 401, "phone without a session: atlas 401", null);

        // A failed run for this pack: the reason is shown, not retried by itself.
        Directory.CreateDirectory(w3);
        File.WriteAllText(Path.Combine(w3, "atlas-run.txt"), "pack=" + pack + "\r\nresult=error\r\nerror=no blocks.json found\r\n");
        P.GetField("world3dAtlasTried", SF).SetValue(null, null);
        y = J(Get("/api/world3d"));
        Check(object.Equals(y["error"], "no blocks.json found") && y["atlas"] == null && starts.Count == 1, "failed run: error shown, not restarted", y);

        // A built atlas of this pack.
        var key = "0123456789ab";
        var dir = Path.Combine(Path.Combine(w3, "atlas"), key);
        Directory.CreateDirectory(dir);
        var png = new byte[] { 0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, 9, 9 };
        File.WriteAllBytes(Path.Combine(dir, "atlas.png"), png);
        File.WriteAllText(Path.Combine(dir, "atlas.json"), "{}");
        File.WriteAllText(Path.Combine(w3, "atlas-run.txt"), "count=42\r\nkey=" + key + "\r\nname=Synthetic\r\npack=" + pack.ToUpperInvariant() + "\r\nresult=ok\r\nunresolved=3\r\nversion=1.2.3\r\n");
        y = J(Get("/api/world3d"));
        Check(object.Equals(D(y, "atlas", "key"), key) && object.Equals(D(y, "atlas", "count"), 42) && object.Equals(D(y, "atlas", "unresolved"), 3)
            && object.Equals(D(y, "atlas", "name"), "Synthetic") && y["error"] == null, "atlas of the pack: key, count, unresolved, name", y);
        var bytes = SendBytes(Encoding.ASCII.GetBytes("GET /api/world3d/atlas?a=" + key + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nConnection: close\r\n\r\n"));
        var raw = Encoding.GetEncoding(28591).GetString(bytes);
        Check(Code(raw) == 200 && Header(raw, "Content-Type") == "image/png" && Header(raw, "Cache-Control") == "private, max-age=31536000, immutable" && BodyBytes(bytes).SequenceEqual(png),
            "atlas: 200 image/png, private immutable, the file's bytes", raw.Substring(0, Math.Min(200, raw.Length)));
        Equal(Code(Get("/api/world3d/atlas?a=ba9876543210")), 404, "atlas of another key: 404", null);
        foreach (var q in new[] { "", "a=", "a=0123456789AB", "a=0123456789a", "a=..%5C..%5Cx", "a=0123456789abc" })
            Equal(Code(Get("/api/world3d/atlas?" + q)), 400, "atlas bad key -> 400: " + q, null);
        WriteSettings("{\"MinimapEnabled\":true,\"World3DPackPath\":" + JsonString(Path.Combine(Work, "other")) + "}");
        Equal(Code(Get("/api/world3d/atlas?a=" + key)), 404, "atlas of a pack that is no longer chosen: 404", null);
        File.Delete(SettingsFile);
        Directory.Delete(w3, true);
    }
    static byte[] AreaRequest(string query, bool gzip)
    {
        return SendBytes(Encoding.ASCII.GetBytes("GET /api/world3d/area?" + query + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\n" + (gzip ? "Accept-Encoding: gzip, deflate, br\r\n" : "") + "Connection: close\r\n\r\n"));
    }

    static string Head(byte[] b) { var s = Encoding.GetEncoding(28591).GetString(b); int e = s.IndexOf("\r\n\r\n"); return e < 0 ? s : s.Substring(0, e + 4); }

    // Holds a named mutex on another thread until disposed.
    sealed class MutexHolder : IDisposable
    {
        readonly System.Threading.ManualResetEvent held = new System.Threading.ManualResetEvent(false), release = new System.Threading.ManualResetEvent(false);
        readonly System.Threading.Thread t;
        public MutexHolder(string name)
        {
            t = new System.Threading.Thread(() =>
            {
                using (var m = new System.Threading.Mutex(false, name)) { m.WaitOne(); held.Set(); release.WaitOne(); m.ReleaseMutex(); }
            });
            t.IsBackground = true;
            t.Start();
            held.WaitOne();
        }
        public void Dispose() { release.Set(); t.Join(); }
    }

    // GET /api/world3d/area: the map's snapshot of the selected world (Alpha) as written by the worker, read into MSW3.
    static void World3DAreaApiTests()
    {
        Console.WriteLine("== 3D view: area endpoint");
        var area = P.GetField("world3dArea", SF).GetValue(null);
        var at = area.GetType();
        var mutex = @"Local\MinecraftServerPanel.Test.Area." + System.Diagnostics.Process.GetCurrentProcess().Id;
        at.GetField("SnapshotMutex").SetValue(area, mutex);
        at.GetField("SnapshotWait").SetValue(area, TimeSpan.FromMilliseconds(300));
        at.GetMethod("Trim", BindingFlags.Instance | BindingFlags.NonPublic).Invoke(area, new object[] { DateTime.UtcNow, true });
        var key = (string)P.GetMethod("MinimapWorldKey", SF).Invoke(null, new object[] { "Alpha" });
        var outDir = Path.Combine(Path.Combine(AppDir, "minimap"), key);
        var snap = Path.Combine(outDir, "snapshot");
        if (Directory.Exists(outDir)) Directory.Delete(outDir, true);
        var w3 = Path.Combine(AppDir, "world3d");
        if (Directory.Exists(w3)) Directory.Delete(w3, true);
        WriteSettings("{\"MinimapEnabled\":false}");
        Equal(Code(Head(AreaRequest("d=0&sx=0&sz=0", true))), 404, "map off: 404", null);
        WriteSettings("{\"MinimapEnabled\":true}");
        Equal(Code(Head(AreaRequest("d=0&sx=0&sz=0", true))), 404, "no snapshot yet: 404", null);
        Equal(J(Get("/api/world3d"))["generation"], 0, "no snapshot: generation 0", null);

        var db = new DbBuilder(snap);
        var floor = new SubChunkBuilder("minecraft:air", "minecraft:grass_block");
        floor.Layer(0, 1);
        var stone = new SubChunkBuilder("minecraft:stone");
        db.Table(0, 5, new[] { DbBuilder.Put(Fx.SubKey(0, 0, 4), 1, floor.ToArray()), DbBuilder.Put(Fx.SubKey(-1, 0, 0), 2, stone.ToArray()),
            DbBuilder.Put(Fx.SubKey(5, 5, 0), 3, stone.ToArray()), DbBuilder.Put(Fx.SubKey(9, 9, 0), 4, stone.ToArray()) }, null);
        db.Finish();
        var gen = Convert.ToInt64(J(Get("/api/world3d"))["generation"]);
        Check(gen > 0, "snapshot present: GET /api/world3d has its generation", gen);

        foreach (var q in new[] { "sx=0&sz=0", "d=0&sz=0", "d=0&sx=0", "d=x&sx=0&sz=0", "d=3&sx=0&sz=0", "d=0&sx=29298&sz=0", "d=0&sx=0&sz=-29298", "d=0&sx=1.5&sz=0",
            "d=0&sx=0&sz=0&y1=321", "d=0&sx=0&sz=0&y1=-65", "d=0&sx=0&sz=0&depth=40", "d=0&sx=0&sz=0&depth=8", "d=0&sx=0&sz=0&depth=400", "d=0&sx=0&sz=0&g=-1",
            "d=0&sx=0&sz=0&g=abc", "d=0&sx=0&sz=0&g=4294967296", "d=0&sx=0&sz=0&a=XYZ", "d=0&sx=0&sz=0&a=..%5C.." })
            Equal(Code(Head(AreaRequest(q, true))), 400, "bad request -> 400: " + q, null);
        Equal(Code(Head(AreaRequest("d=1&sx=0&sz=0", true))), 404, "the nether (d=1): 404 in v1", null);
        Equal(PhoneCode("GET", "/api/world3d/area", "d=0&sx=0&sz=0"), 401, "phone without a session: 401", null);

        var b = AreaRequest("d=0&sx=0&sz=0", true);
        var h = Head(b);
        var body = BodyBytes(b);
        Check(Code(h) == 200 && Header(h, "Content-Type") == "application/octet-stream" && Header(h, "Content-Encoding") == "gzip" && Header(h, "Vary") == "Accept-Encoding"
            && Header(h, "Cache-Control") == "no-store" && body.Length > 2 && body[0] == 0x1f && body[1] == 0x8b, "200: gzip, no-store without g", h);
        byte[] raw;
        using (var z = new System.IO.Compression.GZipStream(new MemoryStream(body), System.IO.Compression.CompressionMode.Decompress))
        {
            var ms = new MemoryStream();
            z.CopyTo(ms);
            raw = ms.ToArray();
        }
        Check(Encoding.ASCII.GetString(raw, 0, 4) == "MSW3" && BitConverter.ToUInt32(raw, 20) == (uint)gen && BitConverter.ToInt16(raw, 16) == 320 && BitConverter.ToUInt16(raw, 18) == 64,
            "body: MSW3 with the generation, y1 320, depth 64", BitConverter.ToString(raw, 0, Math.Min(40, raw.Length)));
        b = AreaRequest("d=0&sx=0&sz=0", false);
        h = Head(b);
        Check(Code(h) == 200 && Header(h, "Content-Encoding") == null && BodyBytes(b).SequenceEqual(raw), "without Accept-Encoding: the same body, not compressed", h);
        var wk = J(Get("/api/world3d"))["key"] as string;
        Check(wk != null && wk == J(Get("/api/minimap"))["key"] as string, "/api/world3d: the map folder's key, as in /api/minimap", wk);
        h = Head(AreaRequest("d=0&sx=0&sz=0&g=" + gen + "&a=&k=" + wk, true));
        Equal(Header(h, "Cache-Control"), "private, max-age=31536000, immutable", "g, a and k match: private immutable", h);
        Equal(Header(Head(AreaRequest("d=0&sx=0&sz=0&g=" + gen + "&a=", true)), "Cache-Control"), "no-store", "without the folder key: no-store", null);
        Equal(Header(Head(AreaRequest("d=0&sx=0&sz=0&g=" + gen + "&a=&k=0123456789ab", true)), "Cache-Control"), "no-store", "another world's folder key: no-store", null);
        Equal(Code(Head(AreaRequest("d=0&sx=0&sz=0&g=" + gen + "&k=XYZ", true))), 400, "a bad folder key: 400", null);
        Equal(Header(Head(AreaRequest("d=0&sx=0&sz=0&g=" + (gen + 1), true)), "Cache-Control"), "no-store", "another generation: no-store", null);
        Equal(Header(Head(AreaRequest("d=0&sx=0&sz=0&g=" + gen + "&a=0123456789ab", true)), "Cache-Control"), "no-store", "an atlas key without an atlas: no-store", null);
        b = AreaRequest("d=0&sx=-1&sz=0&y1=15&depth=16", false);
        raw = BodyBytes(b);
        Check(Code(Head(b)) == 200 && BitConverter.ToInt32(raw, 8) == -1 && BitConverter.ToInt16(raw, 16) == 15 && BitConverter.ToUInt16(raw, 18) == 16, "section (-1, 0), y1 15, depth 16", null);

        // The map worker updates the snapshot (mutex held): 503 with Retry-After for an area not in the cache.
        using (new MutexHolder(mutex))
        {
            h = Head(AreaRequest("d=0&sx=1&sz=1", true));
            Check(Code(h) == 503 && Header(h, "Retry-After") == "5", "snapshot being updated: 503, Retry-After 5", h);
            Equal(Code(Head(AreaRequest("d=0&sx=0&sz=0", true))), 200, "a cached area is still served", null);
        }

        // One build at a time, at most 4 waiting: the next one gets 429.
        var open = new System.Threading.ManualResetEvent(false);
        var entered = new System.Threading.ManualResetEvent(false);
        at.GetField("BeforeBuild").SetValue(area, new Action(() => { entered.Set(); open.WaitOne(); }));
        var codes = new List<int>();
        var threads = new List<System.Threading.Thread>();
        try
        {
            for (int i = 0; i < 5; i++)
            {
                int x = 20 + i;
                var t = new System.Threading.Thread(() => { var c = Code(Head(AreaRequest("d=0&sx=" + x + "&sz=0", true))); lock (codes) codes.Add(c); });
                t.Start();
                threads.Add(t);
                if (i == 0) entered.WaitOne(5000);
            }
            System.Threading.Thread.Sleep(500);
            h = Head(AreaRequest("d=0&sx=30&sz=0", true));
        }
        finally
        {
            open.Set();
            foreach (var t in threads) t.Join();
            at.GetField("BeforeBuild").SetValue(area, null);
        }
        Check(Code(h) == 429 && Header(h, "Retry-After") == "2" && codes.Count == 5 && codes.All(c => c == 200), "queue full: 429 with Retry-After 2, the queued ones 200", h + " " + string.Join(",", codes));

        at.GetMethod("Trim", BindingFlags.Instance | BindingFlags.NonPublic).Invoke(area, new object[] { DateTime.UtcNow, true });
        at.GetField("SnapshotMutex").SetValue(area, MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.MinimapSnapshot"));

        // The worker scripts: same origin, JavaScript, with the CSP (a worker takes its policy from its own response).
        foreach (var f in new[] { "/world3d.js", "/world3d-mesh.js", "/world3d-worker.js" })
        {
            h = Head(SendBytes(Encoding.ASCII.GetBytes("GET " + f + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nConnection: close\r\n\r\n")));
            Check(Code(h) == 200 && (Header(h, "Content-Type") ?? "").StartsWith("application/javascript") && (Header(h, "Content-Security-Policy") ?? "").Contains("script-src 'self'"),
                f + ": 200, JavaScript, CSP", h);
            Equal(PhoneCode("GET", f, ""), f == "/world3d.js" ? 200 : 401, f + ": phone without a session " + (f == "/world3d.js" ? "200 (loaded by the page)" : "401"), null);
        }
        // theme.js colours the sign-in page too: served like panel.css, also to a phone without a session.
        h = Head(SendBytes(Encoding.ASCII.GetBytes("GET /theme.js HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nConnection: close\r\n\r\n")));
        Check(Code(h) == 200 && (Header(h, "Content-Type") ?? "").StartsWith("application/javascript"), "/theme.js: 200, JavaScript", h);
        Equal(PhoneCode("GET", "/theme.js", ""), 200, "/theme.js: phone without a session 200 (sign-in page)", null);
        Directory.Delete(outDir, true);
        File.Delete(SettingsFile);
    }
}
