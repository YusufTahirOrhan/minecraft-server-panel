// Player statistics through the panel: GET /api/stats and /api/stats/heat (phones too), POST /api/stats/reset (server
// computer only), GET /api/positions (the live dots) and the PlayerStatsEnabled and PositionSampleMs settings. Synthetic
// session, progress and position files in the fake install only.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;

static partial class ProbeFeatures
{
    static void StatsApiTests()
    {
        Console.WriteLine("== player statistics");
        var dir = Path.Combine(AppDir, "stats");
        if (Directory.Exists(dir)) Directory.Delete(dir, true);
        WriteSettings("{}");
        var r = J(Get("/api/stats"));
        Check(r != null && (string)D(r, "world") == "Alpha" && ((object[])D(r, "players")).Length == 0 && (int)D(r, "days") == 7 && (bool)D(r, "enabled") && (string)D(r, "edition") == "bedrock",
            "no statistics yet: the current world, no players, 7 days, collecting on", r);
        Check(!(bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/stats" }), "GET /api/stats is allowed for phones", null);
        Check((bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/stats/reset" }), "reset is for the server computer only", null);

        Directory.CreateDirectory(dir);
        var now = DateTime.Now;
        Func<DateTime, string> s = x => x.ToString("yyyy-MM-ddTHH:mm:ss");
        var start = now.Date.AddDays(-1).AddHours(10);
        var log = "{\"W\":\"Alpha\",\"Id\":\"2535400000000001\",\"N\":\"Steve\",\"S\":\"" + s(start) + "\",\"E\":\"" + s(start.AddMinutes(90)) + "\",\"How\":\"leave\"}\n" +
                  "{\"W\":\"Beta\",\"Id\":\"2535400000000001\",\"N\":\"Steve\",\"S\":\"" + s(start.AddDays(-1)) + "\",\"E\":\"" + s(start.AddDays(-1).AddMinutes(30)) + "\",\"How\":\"stop\"}\n" +
                  "broken line\n";
        File.WriteAllText(Path.Combine(dir, "sessions.jsonl"), log, new UTF8Encoding(false));
        var open = "[{\"W\":\"Alpha\",\"Id\":\"\",\"N\":\"Kid\",\"S\":\"" + s(now.AddMinutes(-40)) + "\",\"LastSeen\":\"" + s(now.AddMinutes(-30)) + "\"}]";
        File.WriteAllText(Path.Combine(dir, "open-sessions.json"), open, new UTF8Encoding(false));
        r = J(Get("/api/stats?days=30"));
        var players = ((object[])D(r, "players")).Cast<Dictionary<string, object>>().ToList();
        var steve = players.FirstOrDefault(p => (string)p["name"] == "Steve");
        var kid = players.FirstOrDefault(p => (string)p["name"] == "Kid");
        Check((int)D(r, "days") == 30 && players.Count == 2 && steve != null && Convert.ToDouble(steve["rangeMinutes"]) == 90, "30 days in Alpha: Steve 90 minutes (Beta not counted), broken line skipped", r);
        Check(kid != null && !(bool)kid["online"] && Math.Abs(Convert.ToDouble(kid["rangeMinutes"]) - 10) < 0.1, "a leftover open session without a running server: ends at its last heartbeat, not online", kid);
        Check(!Body(Get("/api/stats?days=30")).Contains("2535400000000001"), "the xuid never leaves the panel (opaque keys)", null);
        var worlds = (object[])D(r, "worlds");
        Check(worlds.Length == 2, "both worlds listed", worlds.Length);
        r = J(Get("/api/stats?world=Beta&days=7"));
        Check((string)D(r, "world") == "Beta" && Convert.ToDouble(D(r, "totalMinutes")) == 30, "world=Beta: Steve's 30 minutes there", r);
        Check((int)D(J(Get("/api/stats?days=abc")), "days") == 7, "invalid days -> 7", null);
        WithServerRunning(() =>
        {
            var live = ((object[])D(J(Get("/api/stats")), "players")).Cast<Dictionary<string, object>>().FirstOrDefault(p => (string)p["name"] == "Kid");
            Check(live != null && (bool)live["online"] && Convert.ToDouble(live["rangeMinutes"]) >= 39.9, "while the server manager runs: the open session is online and counts up to now", live);
        });

        // The setting: on by default; only the server computer changes it.
        Equal(D(J(Get("/api/management")), "values", "playerStatsEnabled"), true, "playerStatsEnabled on by default", null);
        WriteSettings("{\"PlayerStatsEnabled\":\"false\"}");
        Equal(D(J(Get("/api/management")), "values", "playerStatsEnabled"), true, "a string in the file -> on (like common.ps1)", null);
        WriteSettings("{}");
        Equal(Message(Post("/api/management", "{\"values\":{\"playerStatsEnabled\":\"no\"}}")), "Geçersiz değer.", "an invalid value refused", null);
        var pv = new Dictionary<string, object>();
        pv["playerStatsEnabled"] = false;
        var pg = new Dictionary<string, object>();
        pg["values"] = pv;
        var pr = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { pg, false });
        Equal(pr["message"], "Oyuncu istatistikleri ayarı yalnızca sunucu bilgisayarından değiştirilebilir.", "phone request refused", pr);
        Check(!(ReadSettings() ?? "").Contains("PlayerStatsEnabled"), "nothing written after the phone request", ReadSettings());
        Equal(Message(Post("/api/management", "{\"values\":{\"playerStatsEnabled\":false}}")), "Kaydedildi.", "local POST: saved", null);
        Check((ReadSettings() ?? "").Contains("\"PlayerStatsEnabled\":false"), "file has PlayerStatsEnabled false", ReadSettings());
        Check(!(bool)D(J(Get("/api/stats")), "enabled"), "/api/stats reports collecting off", null);

        // How far they got and the heatmap: progress-<world key>.json from the server manager; opaque keys only.
        var stats = P.Assembly.GetType("MinecraftServerPanel.Stats.PlayerStats");
        var progressName = (string)stats.GetMethod("ProgressFileName").Invoke(null, new object[] { "Alpha" });
        File.WriteAllText(Path.Combine(dir, progressName), "{\"W\":\"Alpha\",\"Players\":{\"2535400000000001\":{\"N\":\"Steve\",\"At\":\"" + s(now) + "\","
            + "\"Dim\":{\"0\":{\"First\":\"" + s(start) + "\",\"Far\":321.4,\"MinY\":-40.5,\"MaxY\":120,\"Sec\":600},\"1\":{\"Far\":12,\"MinY\":40,\"MaxY\":60,\"Sec\":30}},"
            + "\"Heat\":{\"0\":{\"2,-3\":400,\"0,0\":200},\"1\":{\"0,0\":30}}}}}", new UTF8Encoding(false));
        r = J(Get("/api/stats?days=30"));
        steve = ((object[])D(r, "players")).Cast<Dictionary<string, object>>().FirstOrDefault(p => (string)p["name"] == "Steve");
        var prog = steve != null ? steve["progress"] as Dictionary<string, object> : null;
        Check(prog != null && ((object[])prog["dims"]).Length == 2 && Convert.ToDouble(((Dictionary<string, object>)((object[])prog["dims"])[0])["far"]) == 321
            && Convert.ToDouble(((Dictionary<string, object>)((object[])prog["dims"])[0])["minY"]) == -41 && Convert.ToInt32(D(r, "sampleMs")) == 1000, "/api/stats: Steve's progress (far 321, deepest Y -41) and the sampling interval", prog);
        var heat = J(Get("/api/stats/heat?world=Alpha&dim=0"));
        var cells = (object[])D(heat, "cells");
        Check(cells.Length == 2 && Convert.ToInt32(((object[])cells[0])[0]) == 2 && Convert.ToInt32(((object[])cells[0])[1]) == -3 && Convert.ToDouble(((object[])cells[0])[2]) == 400 && (int)D(heat, "cell") == 16,
            "/api/stats/heat: the cells of the Overworld, busiest first", heat);
        Check(!Body(Get("/api/stats/heat?world=Alpha&dim=0")).Contains("2535400000000001"), "/api/stats/heat: no xuid", null);
        Check(((object[])D(J(Get("/api/stats/heat?world=Alpha&dim=1")), "cells")).Length == 1 && (int)D(J(Get("/api/stats/heat?dim=9")), "dim") == 0, "/api/stats/heat: the Nether; an invalid dimension -> Overworld; the current world by default", null);
        var key = (string)((Dictionary<string, object>)((object[])D(heat, "players"))[0])["key"];
        Check(((object[])D(J(Get("/api/stats/heat?world=Alpha&dim=0&player=" + key)), "cells")).Length == 2 && ((object[])D(J(Get("/api/stats/heat?world=Alpha&dim=0&player=pnobody")), "cells")).Length == 0, "/api/stats/heat: one player by opaque key", key);
        Check(!(bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/stats/heat" }) && !(bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/positions" }), "heatmap and live positions are allowed for phones", null);

        // Live positions (GET /api/positions): only while the server manager runs; the sampling interval with them.
        var positionsFile = Path.Combine(AppDir, "positions.json");
        File.WriteAllText(positionsFile, "{\"Time\":\"" + s(DateTime.Now) + "\",\"Players\":[{\"Name\":\"Steve\",\"Dimension\":0,\"X\":1.5,\"Y\":64,\"Z\":-2.5,\"Yaw\":90}]}", new UTF8Encoding(false));
        var pos = J(Get("/api/positions"));
        Check(((object[])D(pos, "players")).Length == 0 && Convert.ToInt32(D(pos, "sampleMs")) == 1000, "/api/positions without a running server manager: none; interval 1000 ms", pos);
        WithServerRunning(() =>
        {
            var lp = J(Get("/api/positions"));
            var one = ((object[])D(lp, "players")).Cast<Dictionary<string, object>>().FirstOrDefault();
            Check(one != null && (string)one["name"] == "Steve" && Convert.ToDouble(one["x"]) == 1.5 && Convert.ToDouble(one["yaw"]) == 90 && !one.ContainsKey("time"), "/api/positions while it runs: name, dimension, x, y, z, yaw", lp);
            File.WriteAllText(positionsFile, "{\"Time\":\"" + s(DateTime.Now.AddMinutes(-5)) + "\",\"Players\":[{\"Name\":\"Steve\",\"X\":1,\"Y\":2,\"Z\":3}]}", new UTF8Encoding(false));
            Check(((object[])D(J(Get("/api/positions")), "players")).Length == 0, "/api/positions: an old file is ignored", null);
        });
        File.Delete(positionsFile);

        // The sampling interval: a number among the choices, server computer only.
        WriteSettings("{}");
        Equal(D(J(Get("/api/management")), "values", "positionSampleMs"), 1000, "positionSampleMs 1000 by default", null);
        WriteSettings("{\"PositionSampleMs\":\"250\"}");
        Equal(D(J(Get("/api/management")), "values", "positionSampleMs"), 1000, "a string in the file -> 1000 (like common.ps1)", null);
        WriteSettings("{\"PositionSampleMs\":300}");
        Equal(D(J(Get("/api/management")), "values", "positionSampleMs"), 1000, "a value not among the choices -> 1000", null);
        WriteSettings("{}");
        Equal(Message(Post("/api/management", "{\"values\":{\"positionSampleMs\":\"250\"}}")), "Geçersiz değer.", "a string refused", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"positionSampleMs\":300}}")), "Geçersiz değer.", "an interval not among the choices refused", null);
        var sv = new Dictionary<string, object>();
        sv["positionSampleMs"] = 250;
        var sg = new Dictionary<string, object>();
        sg["values"] = sv;
        var sr = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { sg, false });
        Equal(sr["message"], "Oyuncu istatistikleri ayarı yalnızca sunucu bilgisayarından değiştirilebilir.", "interval: phone request refused", sr);
        Check(!(ReadSettings() ?? "").Contains("PositionSampleMs"), "nothing written after the phone request", ReadSettings());
        Equal(Message(Post("/api/management", "{\"values\":{\"positionSampleMs\":250}}")), "Kaydedildi.", "local POST: 250 ms saved", null);
        Check((ReadSettings() ?? "").Contains("\"PositionSampleMs\":250") && Convert.ToInt32(D(J(Get("/api/positions")), "sampleMs")) == 250, "file has PositionSampleMs 250; /api/positions reports it", ReadSettings());
        WriteSettings("{}");

        // Reset: the statistics files only.
        File.WriteAllText(Path.Combine(dir, "progress-alpha.json"), "{}");
        var playersFile = Path.Combine(AppDir, "players.json");
        var hadPlayers = File.Exists(playersFile);
        if (!hadPlayers) File.WriteAllText(playersFile, "[]");
        var keep = File.ReadAllText(playersFile);
        var done = J(Post("/api/stats/reset", "{}"));
        Check(done != null && (bool)D(done, "done") && (string)D(done, "message") == "İstatistikler silindi.", "reset: done", done);
        Check(Directory.GetFiles(dir).Length == 0, "reset: sessions.jsonl, open-sessions.json and progress files deleted", string.Join(",", Directory.GetFiles(dir)));
        Check(File.Exists(playersFile) && File.ReadAllText(playersFile) == keep, "reset: players.json kept", null);
        Check(((object[])D(J(Get("/api/stats")), "players")).Length == 0, "after the reset: no players", null);
        if (!hadPlayers) File.Delete(playersFile);
        Directory.Delete(dir, true);
        WriteSettings("{}");
    }

    // Java: advancements and statistics from the world's player files; the total from the server jar (synthetic files only).
    static void JavaStatsApiTests()
    {
        Console.WriteLine("== player statistics: Java advancements and statistics");
        var javaRoot = Path.Combine(RootDir, "java");
        var javaState = Path.Combine(AppDir, "java");
        try
        {
            SetEdition("java");
            Directory.CreateDirectory(javaRoot);
            File.WriteAllText(Path.Combine(javaRoot, "server.properties"), "level-name=world\r\n", new UTF8Encoding(false));
            File.WriteAllText(Path.Combine(javaRoot, "paper.json"), "{\"MinecraftVersion\":\"26.3\",\"Build\":1}", new UTF8Encoding(false));
            var uuid = "0f8fad5b-d9cb-469f-a165-70867728950e";
            var statsDir = Path.Combine(javaState, "stats");
            Directory.CreateDirectory(statsDir);
            var now = DateTime.Now.AddHours(-2);
            File.WriteAllText(Path.Combine(statsDir, "sessions.jsonl"), "{\"W\":\"world\",\"Id\":\"" + uuid + "\",\"N\":\"Steve\",\"S\":\"" + now.ToString("yyyy-MM-ddTHH:mm:ss") + "\",\"E\":\"" + now.AddMinutes(30).ToString("yyyy-MM-ddTHH:mm:ss") + "\",\"How\":\"leave\"}\n", new UTF8Encoding(false));
            var players = Path.Combine(javaRoot, "worlds", "world", "players");
            Directory.CreateDirectory(Path.Combine(players, "advancements"));
            Directory.CreateDirectory(Path.Combine(players, "stats"));
            File.WriteAllText(Path.Combine(players, "advancements", uuid + ".json"), "{\"minecraft:story/root\":{\"criteria\":{\"a\":\"2026-12-01 10:00:00 +0000\"},\"done\":true},\"minecraft:nether/root\":{\"done\":false},\"DataVersion\":1}", new UTF8Encoding(false));
            File.WriteAllText(Path.Combine(players, "stats", uuid + ".json"), "{\"stats\":{\"minecraft:custom\":{\"minecraft:play_time\":36000,\"minecraft:deaths\":2}}}", new UTF8Encoding(false));
            var r = J(Get("/api/stats"));
            var steve = ((object[])D(r, "players")).Cast<Dictionary<string, object>>().FirstOrDefault(p => (string)p["name"] == "Steve");
            var java = steve != null ? steve["java"] as Dictionary<string, object> : null;
            Check(java != null && (int)D(java, "advancements", "done") == 1 && D(java, "advancements", "total") == null && D(r, "advancementTotal") == null && Convert.ToDouble(D(java, "stats", "playMinutes")) == 30,
                "Java /api/stats: 1 advancement done, no total without the server jar, 30 minutes played", r);
            var jarDir = Path.Combine(javaRoot, "versions", "26.3");
            Directory.CreateDirectory(jarDir);
            using (var z = System.IO.Compression.ZipFile.Open(Path.Combine(jarDir, "paper-26.3.jar"), System.IO.Compression.ZipArchiveMode.Create))
                foreach (var n in new[] { "data/minecraft/advancement/story/root.json", "data/minecraft/advancement/story/one.json", "data/minecraft/advancement/nether/root.json", "data/minecraft/advancement/recipes/x.json" })
                    using (var w = new StreamWriter(z.CreateEntry(n).Open())) w.Write("{}");
            r = J(Get("/api/stats"));
            steve = ((object[])D(r, "players")).Cast<Dictionary<string, object>>().FirstOrDefault(p => (string)p["name"] == "Steve");
            var story = ((object[])D((Dictionary<string, object>)steve["java"], "advancements", "categories")).Cast<Dictionary<string, object>>().First();
            Check(Convert.ToInt32(D(r, "advancementTotal")) == 3 && (int)story["done"] == 1 && (int)story["total"] == 2, "with the server jar: 1 of 3 (recipes not counted), story 1 of 2", r);
            var cache = Path.Combine(statsDir, "advancement-total.json");
            Check(File.Exists(cache) && File.ReadAllText(cache).Contains("\"story\":2"), "the totals are cached in app\\java\\stats", null);
            Check(!Body(Get("/api/stats")).Contains(uuid), "no uuid in the answer", null);
        }
        finally
        {
            SetEdition("bedrock");
            try { if (Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true); } catch { }
            try { if (Directory.Exists(javaState)) Directory.Delete(javaState, true); } catch { }
        }
        var b = J(Get("/api/stats"));
        Check((string)D(b, "edition") == "bedrock" && !Body(Get("/api/stats")).Contains("advancementTotal"), "Bedrock: no advancements (they live on the Xbox account)", null);
    }
}
