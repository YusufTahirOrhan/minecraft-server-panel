// Player statistics through the panel: GET /api/stats (phones too), POST /api/stats/reset (server computer only) and the
// PlayerStatsEnabled setting. Synthetic session files in the fake install only.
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
}
