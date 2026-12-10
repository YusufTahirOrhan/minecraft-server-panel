// World map in the panel (k2 fake install): settings (MinimapEnabled, MinimapIntervalMinutes) and the world key rule shared with
// common.ps1. Part of ProbeFeatures (same listener, same helpers).
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

static partial class ProbeFeatures
{
    static void MinimapSettingsTests()
    {
        Console.WriteLine("== world map: settings");
        if (File.Exists(SettingsFile)) File.Delete(SettingsFile);
        var y = J(Get("/api/management"));
        Equal(D(y, "values", "minimapEnabled"), false, "map off by default", y);
        Equal(D(y, "values", "minimapIntervalMinutes"), 15, "interval 15 minutes by default", y);
        foreach (var raw in new[] { "{\"MinimapEnabled\":\"true\",\"MinimapIntervalMinutes\":7}", "{\"MinimapEnabled\":1,\"MinimapIntervalMinutes\":\"5\"}",
            "{\"MinimapIntervalMinutes\":0}", "{\"MinimapIntervalMinutes\":15.5}", "{\"MinimapIntervalMinutes\":1e30}" })
        {
            WriteSettings(raw);
            var v = J(Get("/api/management"));
            Check(object.Equals(D(v, "values", "minimapEnabled"), false) && object.Equals(D(v, "values", "minimapIntervalMinutes"), 15), "invalid values in the file -> defaults: " + raw, v);
        }
        WriteSettings("{\"MinimapEnabled\":true,\"MinimapIntervalMinutes\":60.0}");
        y = J(Get("/api/management"));
        Check(object.Equals(D(y, "values", "minimapEnabled"), true) && object.Equals(D(y, "values", "minimapIntervalMinutes"), 60), "valid values read (60.0 = 60)", y);
        File.Delete(SettingsFile);
        var m = Message(Post("/api/management", "{\"values\":{\"minimapEnabled\":true,\"minimapIntervalMinutes\":5}}"));
        Check(m == "Kaydedildi." || (m ?? "").StartsWith("Kaydedildi. "), "local POST: saved", m);
        var file = ReadSettings() ?? "";
        Check(file.Contains("\"MinimapEnabled\":true") && file.Contains("\"MinimapIntervalMinutes\":5"), "file has MinimapEnabled true, MinimapIntervalMinutes 5", file);
        foreach (var bad in new[] { "7", "0", "\"15\"", "15.5", "null" })
            Equal(Message(Post("/api/management", "{\"values\":{\"minimapIntervalMinutes\":" + bad + "}}")), "Harita yenileme aralığı geçersiz.", "interval " + bad + " refused", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"minimapEnabled\":\"yes\"}}")), "Geçersiz değer.", "invalid on/off refused", null);
        Check((ReadSettings() ?? "") == file, "refused values change nothing", ReadSettings());
        foreach (var key in new[] { "minimapEnabled", "minimapIntervalMinutes" })
        {
            var g = new Dictionary<string, object>();
            var v = new Dictionary<string, object>();
            v[key] = key == "minimapEnabled" ? (object)false : 30;
            g["values"] = v;
            var r = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { g, false });
            Equal(r["message"], "Dünya haritası ayarları yalnızca sunucu bilgisayarından değiştirilebilir.", "phone request refused: " + key, r);
        }
        Check((ReadSettings() ?? "") == file, "settings unchanged after the phone requests", ReadSettings());
        File.Delete(SettingsFile);
    }

    static string Header(string y, string name)
    {
        int end = y.IndexOf("\r\n\r\n");
        foreach (var line in (end < 0 ? y : y.Substring(0, end)).Split(new[] { "\r\n" }, StringSplitOptions.None))
            if (line.StartsWith(name + ": ", StringComparison.OrdinalIgnoreCase)) return line.Substring(name.Length + 2);
        return null;
    }
    static int Code(string y) { var p = y.Split(' '); int c; return p.Length > 1 && int.TryParse(p[1], out c) ? c : 0; }
    static object Tick(DateTime now) { return P.GetMethod("MinimapTick", SF).Invoke(null, new object[] { now }); }

    // A request as from a phone (not this computer) without a session, straight into Route.
    static int PhoneCode(string method, string path, string query)
    {
        var rt = P.Assembly.GetType("ServerPanel.Request", true);
        var r = Activator.CreateInstance(rt, true);
        rt.GetField("Method").SetValue(r, method);
        rt.GetField("Path").SetValue(r, path);
        rt.GetField("Query").SetValue(r, query);
        rt.GetField("IsLocal").SetValue(r, false);
        rt.GetField("RemoteIp").SetValue(r, "192.168.1.50");
        var h = (Dictionary<string, string>)rt.GetField("Headers").GetValue(r);
        h["Host"] = "127.0.0.1:19150";
        h["X-Panel"] = "1";
        var y = P.GetMethod("Route", SF).Invoke(null, new[] { r });
        return (int)y.GetType().GetField("Code").GetValue(y);
    }

    // GET /api/minimap, GET /api/minimap/tile, POST /api/minimap/refresh and the scheduler (the worker start is replaced).
    static void MinimapApiTests()
    {
        Console.WriteLine("== world map: endpoints and scheduler");
        var starts = new List<string>();
        P.GetField("minimapStarter", SF).SetValue(null, new Func<string, bool, bool>((world, force) => { lock (starts) starts.Add(world + (force ? " force" : "")); return true; }));
        if (File.Exists(SettingsFile)) File.Delete(SettingsFile);
        var key = (string)P.GetMethod("MinimapWorldKey", SF).Invoke(null, new object[] { "Alpha" });
        var dir = Path.Combine(Path.Combine(AppDir, "minimap"), key);
        Check(System.Text.RegularExpressions.Regex.IsMatch(key, "^[0-9a-f]{12}$"), "world key has 12 hex digits", key);
        Equal((string)P.GetMethod("MinimapWorldKey", SF).Invoke(null, new object[] { "Test" }), "640ab2bae07b", "world key of \"Test\" (same as common.ps1)", null);
        var png = new byte[] { 0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, 1, 2, 3 };
        Directory.CreateDirectory(Path.Combine(dir, @"tiles\0\0"));
        Directory.CreateDirectory(Path.Combine(dir, @"tiles\0\1"));
        File.WriteAllBytes(Path.Combine(dir, @"tiles\0\0\0_0.png"), png);
        File.WriteAllBytes(Path.Combine(dir, @"tiles\0\0\-1_2.png"), png);
        File.WriteAllBytes(Path.Combine(dir, @"tiles\0\1\0_0.png"), png);
        // The Nether and the End (tiles\1, tiles\2).
        var pngNether = new byte[] { 0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, 4, 5 };
        var pngEnd = new byte[] { 0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, 6, 7, 8 };
        Directory.CreateDirectory(Path.Combine(dir, @"tiles\1\0"));
        Directory.CreateDirectory(Path.Combine(dir, @"tiles\2\0"));
        File.WriteAllBytes(Path.Combine(dir, @"tiles\1\0\0_0.png"), pngNether);
        File.WriteAllBytes(Path.Combine(dir, @"tiles\2\0\3_-4.png"), pngEnd);
        File.WriteAllText(Path.Combine(dir, "tiles.txt"), "0 0 -1 2 4\r\n0 0 0 0 3\r\n0 1 0 0 3\r\n1 0 0 0 1\r\n2 0 3 -4 2\r\n2 1 1 -2 2\r\nbad line\r\n");
        File.WriteAllText(Path.Combine(dir, "state.json"), "{\"generation\":4,\"mode\":\"hold\",\"time\":\"2026-12-07T10:00:00Z\",\"bounds\":{\"minRx\":-1,\"maxRx\":0,\"minRz\":0,\"maxRz\":2},"
            + "\"dimensions\":{\"0\":{\"bounds\":{\"minRx\":-1,\"maxRx\":0,\"minRz\":0,\"maxRz\":2},\"tiles\":3},\"1\":{\"bounds\":{\"minRx\":0,\"maxRx\":0,\"minRz\":0,\"maxRz\":0},\"tiles\":1},"
            + "\"2\":{\"bounds\":{\"minRx\":3,\"maxRx\":3,\"minRz\":-4,\"maxRz\":-4},\"tiles\":2}}}");
        File.WriteAllText(Path.Combine(dir, "run.txt"), "mode=hold\r\nresult=rendered\r\ntime=2026-12-07T10:00:00Z\r\nms=120\r\nworld=Alpha\r\n");

        // Off: no tiles, nothing served.
        var y = J(Get("/api/minimap"));
        Check(object.Equals(y["enabled"], false) && ((object[])y["tiles"]).Length == 0 && y["state"] == null && ((object[])y["dimensions"]).Length == 0
            && ((Dictionary<string, object>)y["dimensionTiles"]).Count == 0 && D(y, "dimensionBounds", "0") == null, "off: enabled false, no tiles in any dimension", y);
        Equal(Code(Get("/api/minimap/tile?d=0&l=0&x=0&z=0&v=3")), 404, "off: tile 404", null);

        WriteSettings("{\"MinimapEnabled\":true,\"MinimapIntervalMinutes\":15}");
        var raw = Get("/api/minimap");
        y = J(raw);
        var tiles = ((object[])y["tiles"]).Select(t => string.Join(" ", ((object[])t).Select(v => v.ToString()))).OrderBy(s => s, StringComparer.Ordinal).ToArray();
        Check(object.Equals(y["enabled"], true) && object.Equals(y["world"], "Alpha") && object.Equals(y["interval"], 15) && object.Equals(y["tileBlocks"], 512)
            && string.Join(",", tiles) == "0 -1 2 4,0 0 0 3,1 0 0 3", "on: world, interval, overworld tiles [l,x,z,v] (" + string.Join(",", tiles) + ")", y);
        Check(object.Equals(D(y, "state", "generation"), 4) && object.Equals(D(y, "run", "result"), "rendered") && object.Equals(D(y, "run", "locked"), false)
            && object.Equals(D(y, "run", "ms"), "120"), "on: state.json and run.txt", y);
        // The Nether and the End: their own tile lists, the dimensions that have tiles, bounds per dimension (from tiles.txt and state.json).
        Func<string, string> dimTiles = d => string.Join(",", ((object[])D(y, "dimensionTiles", d)).Select(t => string.Join(" ", ((object[])t).Select(v => v.ToString()))).OrderBy(s => s, StringComparer.Ordinal));
        Check(string.Join(",", ((object[])y["dimensions"]).Select(v => v.ToString())) == "0,1,2" && dimTiles("1") == "0 0 0 1" && dimTiles("2") == "0 3 -4 2,1 1 -2 2"
            && D(y, "dimensionTiles", "0") == null, "on: tiles of the Nether and the End listed apart (" + dimTiles("1") + " / " + dimTiles("2") + "), dimensions 0, 1, 2", y);
        Check(object.Equals(D(y, "dimensionBounds", "0", "minRx"), -1) && object.Equals(D(y, "dimensionBounds", "0", "maxRz"), 2) && object.Equals(D(y, "dimensionBounds", "1", "maxRx"), 0)
            && object.Equals(D(y, "dimensionBounds", "2", "minRx"), 3) && object.Equals(D(y, "dimensionBounds", "2", "minRz"), -4) && object.Equals(D(y, "dimensionBounds", "2", "maxRz"), -4),
            "on: bounds per dimension (level 0 tiles)", y);
        Check(object.Equals(D(y, "state", "bounds", "minRx"), -1) && object.Equals(D(y, "state", "dimensions", "2", "bounds", "minRz"), -4) && object.Equals(D(y, "state", "dimensions", "1", "tiles"), 1),
            "on: state.json's overworld bounds and bounds per dimension passed on", y);
        Equal(Header(raw, "Cache-Control"), "no-store", "/api/minimap is no-store", null);
        var k = y["key"] as string;
        Check(k != null && System.Text.RegularExpressions.Regex.IsMatch(k, "^[0-9a-f]{12}$"), "on: the map folder's key (part of the tile URLs)", y);

        var bytes = SendBytes(Encoding.ASCII.GetBytes("GET /api/minimap/tile?d=0&l=0&x=0&z=0&v=3&k=" + k + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nConnection: close\r\n\r\n"));
        raw = Encoding.GetEncoding(28591).GetString(bytes);
        Check(Code(raw) == 200 && Header(raw, "Content-Type") == "image/png" && BodyBytes(bytes).SequenceEqual(png),
            "tile: 200 image/png, the file's bytes", raw.Substring(0, Math.Min(200, raw.Length)));
        Equal(Header(raw, "Cache-Control"), "private, max-age=31536000, immutable", "tile with the current version: cached", null);
        Equal(Header(Get("/api/minimap/tile?d=0&l=0&x=-1&z=2&v=4&k=" + k), "Cache-Control"), "private, max-age=31536000, immutable", "negative x, version 4: cached", null);
        foreach (var t in new[] { Tuple.Create("d=1&l=0&x=0&z=0&v=1", pngNether, "Nether"), Tuple.Create("d=2&l=0&x=3&z=-4&v=2", pngEnd, "End") })
        {
            bytes = SendBytes(Encoding.ASCII.GetBytes("GET /api/minimap/tile?" + t.Item1 + "&k=" + k + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nConnection: close\r\n\r\n"));
            raw = Encoding.GetEncoding(28591).GetString(bytes);
            Check(Code(raw) == 200 && BodyBytes(bytes).SequenceEqual(t.Item2) && Header(raw, "Cache-Control") == "private, max-age=31536000, immutable",
                "tile of the " + t.Item3 + " (" + t.Item1 + "): its own file, cached", raw.Substring(0, Math.Min(200, raw.Length)));
        }
        Equal(Header(Get("/api/minimap/tile?d=1&l=0&x=0&z=0&v=3&k=" + k), "Cache-Control"), "no-store", "Nether tile with the overworld tile's version: no-store", null);
        Equal(Code(Get("/api/minimap/tile?d=2&l=0&x=0&z=0&v=3")), 404, "End tile that does not exist (the overworld has one there): 404", null);
        Equal(Header(Get("/api/minimap/tile?d=0&l=0&x=0&z=0&v=3"), "Cache-Control"), "no-store", "the current version without the folder key: no-store", null);
        Equal(Header(Get("/api/minimap/tile?d=0&l=0&x=0&z=0&v=3&k=0123456789ab"), "Cache-Control"), "no-store", "the key of another world's map (Bedrock and Java share places and versions): no-store", null);
        Equal(Header(Get("/api/minimap/tile?d=0&l=0&x=0&z=0&v=2&k=" + k), "Cache-Control"), "no-store", "tile with an old version: no-store", null);
        Equal(Header(Get("/api/minimap/tile?d=0&l=0&x=0&z=0"), "Cache-Control"), "no-store", "tile without a version: no-store", null);
        Equal(Header(Get("/api/minimap/tile?d=0&l=1&x=0&z=0&v=3&k=" + k), "Cache-Control"), "private, max-age=31536000, immutable", "overview tile (level 1) cached", null);
        Equal(Code(Get("/api/minimap/tile?d=0&l=0&x=5&z=5&v=1")), 404, "missing tile: 404", null);
        foreach (var q in new[] { "d=0&l=0&x=abc&z=0", "d=0&l=0&x=1.5&z=0", "d=0&l=0&x=4001&z=0", "d=0&l=0&x=0&z=-4001", "d=0&l=5&x=0&z=0", "d=3&l=0&x=0&z=0",
            "d=0&l=0&x=0", "d=0&l=0&x=0&z=0&v=-1", "d=0&l=0&x=0&z=0&v=x", "d=0&l=0&x=0x1&z=0", "d=0&l=0&x=%2E%2E&z=0", "d=0&l=0&x=99999999999&z=0", "d=-0&l=0&x=0&z=0&v=", "d=0&l=0&x=0&z=0&v=3&k=ABCDEF012345", "d=0&l=0&x=0&z=0&v=3&k=..%5C..", "d=0&l=0&x=0&z=0&v=3&k=" })
        {
            var r = Get("/api/minimap/tile?" + q);
            Check(Code(r) == 400 && Header(r, "Cache-Control") == "no-store", "bad numbers -> 400: " + q, r.Substring(0, Math.Min(80, r.Length)));
        }

        // Phones need a session for all three; the refresh needs X-Panel.
        Equal(PhoneCode("GET", "/api/minimap", ""), 401, "phone without a session: /api/minimap 401", null);
        Equal(PhoneCode("GET", "/api/minimap/tile", "d=0&l=0&x=0&z=0&v=3"), 401, "phone without a session: tile 401", null);
        Equal(PhoneCode("POST", "/api/minimap/refresh", ""), 401, "phone without a session: refresh 401", null);
        var noHeader = Send("POST /api/minimap/refresh HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}");
        Check(Code(noHeader) == 403 && starts.Count == 0, "refresh without X-Panel: 403, nothing started", noHeader);

        // Scheduler and refresh (only while no real server manager or maintenance runs on this computer).
        var hostRunning = (bool)P.GetMethod("IsHostRunning", SF).Invoke(null, null) || (bool)P.GetMethod("IsMaintenanceRunning", SF).Invoke(null, null)
            || (bool)P.GetMethod("IsUpdateRunning", SF).Invoke(null, null);
        if (hostRunning) { Console.WriteLine("  SKIP scheduler checks: a server manager, restore or update is running on this computer"); }
        else
        {
            var now = new DateTime(2026, 12, 7, 12, 0, 0, DateTimeKind.Utc);
            P.GetField("minimapLastStart", SF).SetValue(null, null);
            P.GetField("minimapLastRefresh", SF).SetValue(null, DateTime.MinValue);
            var db = Path.Combine(Path.Combine(Path.Combine(BedrockDir, "worlds"), "Alpha"), "db");
            if (Directory.Exists(db)) Directory.Delete(db, true);
            Equal(Tick(now), "no world", "tick: world without a db folder -> not started", null);
            Directory.CreateDirectory(db);
            Check(Tick(now) == null && starts.Count == 1 && starts[0] == "Alpha", "tick: first round starts the worker for the selected world", string.Join("|", starts));
            Equal(Tick(now.AddMinutes(14)), "not due", "tick: 14 minutes later -> not due", null);
            Equal(Tick(now.AddMinutes(15)), "idle", "tick: 15 minutes later but nothing changed and nobody played -> not started", null);
            // New map colours (World3D.cs MapColours): regions left to redraw, or tiles drawn with other colours than the current ones
            // (cache.txt "colours") -> started although nothing else changed; tiles in the current colours -> idle as before.
            var lastStart = P.GetField("minimapLastStart", SF).GetValue(null);
            File.WriteAllText(Path.Combine(dir, "recolour.txt"), "0 0\r\n");
            Check(Tick(now.AddMinutes(15)) == null && starts.Count == 2, "tick: regions left to redraw with new map colours -> started although idle", null);
            File.Delete(Path.Combine(dir, "recolour.txt"));
            P.GetField("minimapLastStart", SF).SetValue(null, lastStart);
            File.WriteAllText(Path.Combine(dir, "recolour.2.txt"), "0 0\r\n");
            Check(Tick(now.AddMinutes(15)) == null && starts.Count == 3, "tick: End regions left to redraw (recolour.2.txt) -> started although idle", null);
            File.Delete(Path.Combine(dir, "recolour.2.txt"));
            P.GetField("minimapLastStart", SF).SetValue(null, lastStart);
            File.WriteAllText(Path.Combine(dir, "cache.txt"), "format=2\r\ncolours=atlas-0123456789ab-v1\r\n");
            Check(Tick(now.AddMinutes(15)) == null && starts.Count == 4, "tick: tiles drawn with a pack's colours, no pack chosen now -> started", null);
            P.GetField("minimapLastStart", SF).SetValue(null, lastStart);
            File.WriteAllText(Path.Combine(dir, "cache.txt"), "format=2\r\ncolours=builtin\r\n");
            Equal(Tick(now.AddMinutes(15)), "idle", "tick: tiles in the current (built-in) colours -> idle", null);
            File.WriteAllText(Path.Combine(dir, "cache.txt"), "format=2\r\n");
            Equal(Tick(now.AddMinutes(15)), "idle", "tick: tiles of a version without the colours key count as built-in -> idle", null);
            File.Delete(Path.Combine(dir, "cache.txt"));
            starts.RemoveRange(1, 3);
            int change = 0;
            Action touch = () => File.WriteAllText(Path.Combine(db, "000001.log"), new string('x', ++change));
            touch();
            Check(Tick(now.AddMinutes(15)) == null && starts.Count == 2, "tick: the world's files changed -> started", null);
            WriteSettings("{\"MinimapEnabled\":true,\"MinimapIntervalMinutes\":1}");
            touch();
            Check(Tick(now.AddMinutes(16)) == null && starts.Count == 3, "tick: interval 1 minute -> started a minute later", null);
            touch();
            P.GetField("restoreRunning", SF).SetValue(null, true);
            Equal(Tick(now.AddMinutes(30)), "busy", "tick: during a restore -> not started", null);
            P.GetField("restoreRunning", SF).SetValue(null, false);
            File.WriteAllText(Path.Combine(AppDir, "status.json"), "{\"Status\":\"starting\",\"World\":\"Alpha\"}");
            WithServerRunning(() =>
            {
                Equal(Tick(now.AddMinutes(31)), "server busy", "tick: server starting -> not started", null);
                File.WriteAllText(Path.Combine(AppDir, "status.json"), "{\"Status\":\"running\",\"World\":\"Beta\"}");
                Equal(Tick(now.AddMinutes(32)), "world switch", "tick: another world running than selected -> not started", null);
                File.WriteAllText(Path.Combine(AppDir, "status.json"), "{\"Status\":\"running\",\"World\":\"Alpha\"}");
                Check(Tick(now.AddMinutes(33)) == null && starts.Count == 4, "tick: server running -> started (the worker asks the host)", null);
                Equal(Tick(now.AddMinutes(34)), "idle", "tick: server running, nobody online, files as after the run -> not started", null);
                File.WriteAllText(Path.Combine(AppDir, "status.json"), "{\"Status\":\"running\",\"World\":\"Alpha\",\"Players\":[\"Steve\"]}");
                Check(Tick(now.AddMinutes(34.5)) == null && starts.Count == 5, "tick: a player online -> started", null);
                Equal(Tick(now.AddMinutes(34.8)), "not due", "tick: a player online is noticed even when not due", null);
                File.WriteAllText(Path.Combine(AppDir, "status.json"), "{\"Status\":\"running\",\"World\":\"Alpha\",\"Players\":[]}");
                Check(Tick(now.AddMinutes(35.6)) == null && starts.Count == 6, "tick: a player was online since the last run (gone now) -> started", null);
                // Interval stretching: the last run took 10 minutes -> at most one run per 50 minutes.
                File.WriteAllText(Path.Combine(dir, "run.txt"), "ms=600000\r\nresult=rendered\r\n");
                Equal(Tick(now.AddMinutes(85.5)), "not due", "tick: last run took 10 min -> not due before 5 x 10 min", null);
                touch();   // (the files are recorded at the first round after a run while the server runs)
                Check(Tick(now.AddMinutes(85.6)) == null && starts.Count == 7, "tick: started 50 minutes after the long run", null);
                File.WriteAllText(Path.Combine(dir, "run.txt"), "ms=120\r\nresult=rendered\r\n");
            });
            File.Delete(Path.Combine(AppDir, "status.json"));
            WriteSettings("{\"MinimapEnabled\":false,\"MinimapIntervalMinutes\":1}");
            Equal(Tick(now.AddHours(1)), "off", "tick: map off -> not started", null);
            Equal(Message(Post("/api/minimap/refresh", "{}")), "Dünya haritası kapalı.", "refresh while off: refused", null);
            WriteSettings("{\"MinimapEnabled\":true,\"MinimapIntervalMinutes\":60}");
            P.GetField("minimapLastStart", SF).SetValue(null, (DateTime?)DateTime.UtcNow);
            int before = starts.Count;
            var r = Post("/api/minimap/refresh", "{}");
            Check(Code(r) == 200 && object.Equals(D(J(r), "done"), true) && starts.Count == before + 1, "refresh: started at once although not due", r);
            r = Post("/api/minimap/refresh", "{}");
            Check(Code(r) == 429 && starts.Count == before + 1, "second refresh within a minute: 429, nothing started", r);
            P.GetField("minimapLastRefresh", SF).SetValue(null, DateTime.UtcNow.AddMinutes(-2));
            P.GetField("minimapLastStart", SF).SetValue(null, (DateTime?)DateTime.UtcNow);
            Directory.Delete(db, true);
            r = Post("/api/minimap/refresh", "{}");
            Check(Code(r) == 200 && starts.Count == before + 1 && (bool)P.GetField("minimapRunNow", SF).GetValue(null), "refresh while it cannot run: remembered for the next round", r);
            Directory.CreateDirectory(db);
            Check(Tick(DateTime.UtcNow) == null && starts.Count == before + 2 && !(bool)P.GetField("minimapRunNow", SF).GetValue(null), "next round runs the remembered refresh", null);
            Directory.Delete(db, true);
        }
        File.Delete(SettingsFile);
        Directory.Delete(Path.Combine(AppDir, "minimap"), true);

        // The page served by the panel carries the map card and the settings, under the strict CSP.
        var page = Get("/");
        Check(Code(page) == 200 && page.Contains("id=\"cardMap\"") && page.Contains("id=\"mapCanvas\"") && page.Contains("name=\"minimapEnabled\"")
            && page.Contains("name=\"minimapIntervalMinutes\"") && (Header(page, "Content-Security-Policy") ?? "").Contains("script-src 'self'"),
            "index.html: map card, canvas and settings served with the CSP", null);
    }
}
