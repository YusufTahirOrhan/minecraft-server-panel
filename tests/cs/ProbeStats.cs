// Player statistics (app\src\Stats.cs): parsing the sessions log and open sessions, day / hour buckets, a session across
// midnight, the world filter, range vs lifetime minutes, colours and opaque keys; progress and heatmap; Java advancements and
// statistics. Synthetic text, a synthetic jar and a fixed clock only.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using MinecraftServerPanel.Stats;

static class ProbeStats
{
    static int good, bad;

    static void Check(bool ok, string name, object detail)
    {
        if (ok) { good++; Console.WriteLine("  ok   " + name); }
        else { bad++; Console.WriteLine("  BAD  " + name + (detail == null ? "" : "  -> " + detail)); }
    }

    static DateTime T(string s) { return PlayerStats.ParseTime(s).Value; }

    static string Line(string w, string id, string n, string s, string e)
    {
        return "{\"W\":\"" + w + "\",\"Id\":\"" + id + "\",\"N\":\"" + n + "\",\"S\":\"" + s + "\",\"E\":\"" + e + "\",\"How\":\"leave\"}";
    }

    static Dictionary<string, object> Player(Dictionary<string, object> r, string name)
    {
        return ((List<object>)r["players"]).Cast<Dictionary<string, object>>().FirstOrDefault(p => (string)p["name"] == name);
    }

    static double Minutes(Dictionary<string, object> r, int day, string key)
    {
        var d = (Dictionary<string, object>)((List<object>)r["series"])[day];
        var by = (Dictionary<string, object>)d["byPlayer"];
        object v;
        return by.TryGetValue(key, out v) ? (double)v : 0;
    }

    static int Main()
    {
        var now = T("2027-03-10T12:00:00");
        var log = string.Join("\n", new[] {
            Line("Alpha", "x1", "Steve", "2027-03-09T23:30:00", "2027-03-10T00:30:00"),     // over midnight: 30 + 30
            Line("Alpha", "x1", "Steve", "2027-03-10T08:00:00", "2027-03-10T09:00:00"),
            Line("Alpha", "", "Çağrı", "2027-03-10T08:30:00", "2027-03-10T08:45:00"),        // no xuid: by name
            Line("Beta", "x1", "Steve", "2027-03-08T10:00:00", "2027-03-08T12:00:00"),      // another world
            Line("Alpha", "x2", "Alex", "2027-02-01T10:00:00", "2027-02-01T11:00:00"),      // before the range
            "this is not json {",
            "{\"W\":\"Alpha\",\"N\":\"\",\"S\":\"2027-03-10T08:00:00\",\"E\":\"2027-03-10T09:00:00\"}",   // no name
            "{\"W\":\"Alpha\",\"N\":\"Bad\",\"S\":\"yesterday\",\"E\":\"2027-03-10T09:00:00\"}",          // bad time
            Line("Alpha", "x3", "Clock", "2027-03-10T10:00:00", "2027-03-10T09:00:00"),     // end before start: 0 minutes
            "" });
        var sessions = PlayerStats.ParseLog(log);
        Check(sessions.Count == 6, "log: 6 valid lines, broken ones skipped", sessions.Count);
        Check(sessions.First(s => s.Name == "Clock").End == T("2027-03-10T10:00:00"), "end before the start counts as zero minutes", null);
        Check(PlayerStats.ParseLog(null).Count == 0 && PlayerStats.ParseLog("").Count == 0, "empty log: no sessions", null);

        var r = PlayerStats.Build(sessions, new List<KnownPlayer>(), null, "Alpha", 7, now);
        Check((string)r["world"] == "Alpha", "current world selected", r["world"]);
        var worlds = (string[])r["worlds"];
        Check(worlds.Length == 2 && worlds.Contains("Alpha") && worlds.Contains("Beta"), "worlds with data listed", string.Join(",", worlds));
        var series = (List<object>)r["series"];
        Check(series.Count == 7 && (string)((Dictionary<string, object>)series[0])["date"] == "2027-03-04" && (string)((Dictionary<string, object>)series[6])["date"] == "2027-03-10", "7 days ending today", null);
        var steve = Player(r, "Steve");
        var steveKey = (string)steve["key"];
        Check(Math.Abs(Minutes(r, 5, steveKey) - 30) < 0.01 && Math.Abs(Minutes(r, 6, steveKey) - 90) < 0.01, "a session over midnight is split at midnight (30 + 30, plus 60 today)", Minutes(r, 5, steveKey) + " / " + Minutes(r, 6, steveKey));
        Check(Math.Abs((double)steve["rangeMinutes"] - 120) < 0.01 && (int)steve["rangeSessions"] == 2, "Steve in Alpha: 120 minutes, 2 sessions (the Beta session not counted)", steve["rangeMinutes"]);
        Check(Math.Abs((double)steve["longestSessionMinutes"] - 60) < 0.01 && Math.Abs((double)steve["avgSessionMinutes"] - 60) < 0.01, "longest and average session", null);
        Check(Math.Abs((double)steve["lifetimeMinutes"] - 240) < 0.01 && (int)steve["lifetimeSessions"] == 3, "without players.json: lifetime from the log, all worlds (240 minutes)", steve["lifetimeMinutes"]);
        Check(!steveKey.Contains("x1") && steveKey.StartsWith("p") && steveKey.Length == 13 && steveKey == PlayerStats.OpaqueKey("x1"), "opaque key: stable, not the xuid", steveKey);
        var cagri = Player(r, "Çağrı");
        Check(cagri != null && Math.Abs((double)cagri["rangeMinutes"] - 15) < 0.01 && (string)cagri["key"] == PlayerStats.OpaqueKey("name:Çağrı"), "a player without an xuid is counted by name", cagri);
        var alex = Player(r, "Alex");
        Check(alex != null && (double)alex["rangeMinutes"] == 0 && (int)alex["rangeSessions"] == 0 && Math.Abs((double)alex["worldMinutes"] - 60) < 0.01, "a player only before the range: listed with 0 minutes in the range", alex);
        Check(Math.Abs((double)r["totalMinutes"] - 135) < 0.01 && (int)r["activeDays"] == 2, "range total 135 minutes on 2 days", r["totalMinutes"]);
        Check((int)r["peakPlayers"] == 2 && (string)r["peakAt"] == "2027-03-10T08:30:00", "most at once: 2 (Steve and Çağrı at 08:30)", r["peakAt"]);
        var hours = ((List<object>)r["hours"]).Cast<double>().ToArray();
        Check(hours.Length == 24 && Math.Abs(hours[23] - 30) < 0.01 && Math.Abs(hours[0] - 30) < 0.01 && Math.Abs(hours[8] - 75) < 0.01, "hours of the day: 23:00 30, 00:00 30, 08:00 75 minutes", string.Join(",", hours));
        Check((string)r["since"] == "2027-02-01", "since: the first day in the log", r["since"]);
        var colours = ((List<object>)r["players"]).Cast<Dictionary<string, object>>().ToDictionary(p => (string)p["name"], p => (int)p["color"]);
        Check(colours["Alex"] == 1 && colours["Steve"] == 2 && colours["Çağrı"] == 3, "colours follow the first appearance in the whole log", string.Join(",", colours.Select(k => k.Key + "=" + k.Value)));

        var beta = PlayerStats.Build(sessions, null, "Beta", "Alpha", 7, now);
        Check((string)beta["world"] == "Beta" && ((List<object>)beta["players"]).Count == 1 && Math.Abs((double)beta["totalMinutes"] - 120) < 0.01, "world filter: Beta has only Steve's 120 minutes", beta["totalMinutes"]);
        var betaColour = (int)Player(beta, "Steve")["color"];
        Check(betaColour == colours["Steve"], "the same colour in another world", betaColour);
        var unknown = PlayerStats.Build(sessions, null, "Nowhere", "Gone", 7, now);
        Check((string)unknown["world"] == "Alpha", "unknown world and current world without data: the most recent world", unknown["world"]);
        var odd = PlayerStats.Build(sessions, null, "Alpha", "Alpha", 5, now);
        Check((int)odd["days"] == 7, "invalid range -> 7 days", odd["days"]);
        var month = PlayerStats.Build(sessions, null, "Alpha", "Alpha", 90, now);
        Check(((List<object>)month["series"]).Count == 90 && Math.Abs((double)Player(month, "Alex")["rangeMinutes"] - 60) < 0.01, "90 days: Alex's February session counted", null);
        var empty = PlayerStats.Build(new List<Session>(), null, null, "Alpha", 7, now);
        Check((string)empty["world"] == "Alpha" && ((List<object>)empty["players"]).Count == 0 && empty["since"] == null && (int)empty["peakPlayers"] == 0, "no data: empty result for the current world", null);

        // players.json: lifetime totals that include the time before the statistics.
        var known = new List<KnownPlayer> { new KnownPlayer { Id = "x1", Name = "Steve", TotalMinutes = 5000, Sessions = 200, FirstJoin = T("2025-01-01T10:00:00") } };
        var withKnown = PlayerStats.Build(sessions, known, "Alpha", "Alpha", 7, now);
        var s2 = Player(withKnown, "Steve");
        Check(Math.Abs((double)s2["lifetimeMinutes"] - 5000) < 0.01 && (int)s2["lifetimeSessions"] == 200 && (string)s2["firstSeen"] == "2025-01-01T10:00:00", "players.json: lifetime 5000 minutes, 200 sessions, first seen from it", s2["lifetimeMinutes"]);

        // Open sessions: online while the server manager runs (up to now), otherwise leftovers that end at LastSeen.
        var open = "[{\"W\":\"Alpha\",\"Id\":\"x2\",\"N\":\"Alex\",\"S\":\"2027-03-10T11:00:00\",\"LastSeen\":\"2027-03-10T11:30:00\"},{\"W\":\"Alpha\",\"Id\":\"x9\",\"N\":\"Later\",\"S\":\"2027-03-10T13:00:00\",\"LastSeen\":\"2027-03-10T13:00:00\"}]";
        var running = PlayerStats.ParseOpen(open, true, now);
        Check(running.Count == 1 && running[0].Open && running[0].End == now, "open sessions while the manager runs: online, counted up to now (a future start skipped)", running.Count);
        var stopped = PlayerStats.ParseOpen(open, false, now);
        Check(stopped.Count == 1 && !stopped[0].Open && stopped[0].End == T("2027-03-10T11:30:00"), "leftover open sessions: end at LastSeen, not online", null);
        Check(PlayerStats.ParseOpen("{\"W\":\"Alpha\",\"Id\":\"x2\",\"N\":\"Alex\",\"S\":\"2027-03-10T11:00:00\",\"LastSeen\":\"2027-03-10T11:30:00\"}", false, now).Count == 1, "a single open session (not in an array)", null);
        Check(PlayerStats.ParseOpen("junk", true, now).Count == 0 && PlayerStats.ParseOpen(null, true, now).Count == 0, "corrupt or missing open sessions: none", null);
        var all = new List<Session>(sessions);
        all.AddRange(running);
        var live = PlayerStats.Build(all, known, "Alpha", "Alpha", 7, now);
        var a2 = Player(live, "Alex");
        Check((bool)a2["online"] && Math.Abs((double)a2["rangeMinutes"] - 60) < 0.01 && (string)a2["lastSeen"] == "2027-03-10T12:00:00", "online player: counted up to now, online", a2["rangeMinutes"]);
        Check(!(bool)Player(live, "Steve")["online"], "others not online", null);

        // Many players: the ninth and later share colour 0 ("others").
        var many = new List<Session>();
        for (int i = 0; i < 10; i++) many.Add(new Session { World = "Alpha", Id = "id" + i, Name = "P" + i, Start = now.AddHours(-10 + i), End = now.AddHours(-10 + i).AddMinutes(5) });
        var crowd = PlayerStats.Build(many, null, "Alpha", "Alpha", 7, now);
        Check((int)Player(crowd, "P0")["color"] == 1 && (int)Player(crowd, "P7")["color"] == 8 && (int)Player(crowd, "P8")["color"] == 0 && (int)Player(crowd, "P9")["color"] == 0, "eight colours, then 'others'", null);

        // How far they got and the heatmap (progress-<world key>.json, written by the server manager).
        Check(PlayerStats.WorldKey("Alpha") == "58061aa54439", "world key: first 12 hex digits of SHA-1 (the same as Get-MinimapWorldKey)", PlayerStats.WorldKey("Alpha"));
        Check(PlayerStats.ProgressFileName("Alpha") == "progress-" + PlayerStats.WorldKey("Alpha") + ".json" && PlayerStats.WorldKey("Alpha") != PlayerStats.WorldKey("Beta"), "progress file name per world", PlayerStats.ProgressFileName("Alpha"));
        var progress = "{\"W\":\"Alpha\",\"Players\":{"
            + "\"x1\":{\"N\":\"Steve\",\"At\":\"2027-03-10T11:59:00\",\"Dim\":{\"0\":{\"First\":\"2027-03-01T10:00:00\",\"Far\":1234.56,\"MinY\":-52.3,\"MaxY\":141.9,\"Sec\":3600},\"1\":{\"First\":\"2027-03-05T10:00:00\",\"Far\":80.2,\"MinY\":31,\"MaxY\":90,\"Sec\":120},\"7\":{\"Far\":1}},"
            + "\"Heat\":{\"0\":{\"0,0\":100,\"-1,2\":50.5,\"bad\":3,\"3,x\":4,\"4,4\":-1},\"1\":{\"5,5\":10}}},"
            + "\"name:Çağrı\":{\"N\":\"Çağrı\",\"Xp\":30,\"XpAt\":\"2027-03-10T11:00:00\",\"Dim\":{\"0\":{\"Far\":\"far\",\"MinY\":10,\"MaxY\":20,\"Sec\":60}},\"Heat\":{\"0\":{\"0,0\":25}}},"
            + "\"x2\":{\"N\":\"Alex\",\"Dim\":{}},"
            + "\"\":{\"N\":\"Nobody\"},"
            + "\"x3\":\"not an object\"}}";
        var parsed = PlayerStats.ParseProgress(progress);
        Check(parsed.Count == 3 && parsed.ContainsKey("x1") && parsed.ContainsKey("name:Çağrı") && parsed.ContainsKey("x2"), "progress parsed: records only (no empty key, no non-objects)", parsed.Count);
        Check(PlayerStats.ParseProgress("junk {").Count == 0 && PlayerStats.ParseProgress(null).Count == 0 && PlayerStats.ParseProgress("[1,2]").Count == 0, "corrupt or missing progress: none", null);
        var view = PlayerStats.ProgressView(parsed["x1"]);
        var dims = (List<object>)view["dims"];
        var d0 = (Dictionary<string, object>)dims[0];
        Check(dims.Count == 2 && (int)d0["dim"] == 0 && (double)d0["far"] == 1235 && (double)d0["minY"] == -53 && (double)d0["maxY"] == 141 && (double)d0["minutes"] == 60 && (string)d0["first"] == "2027-03-01T10:00:00",
            "progress view: Overworld far 1235 (rounded), Y -53 .. 141 (blocks), 60 minutes; unknown dimension skipped", null);
        Check(view["xpLevel"] == null && (string)view["sampledAt"] == "2027-03-10T11:59:00", "progress view: no XP level on Bedrock; last sample time", null);
        var cv = PlayerStats.ProgressView(parsed["name:Çağrı"]);
        Check((int)cv["xpLevel"] == 30 && ((Dictionary<string, object>)((List<object>)cv["dims"])[0])["far"] == null, "progress view: XP level (Java); a non-number distance -> none", null);
        Check(PlayerStats.ProgressView(parsed["x2"]) == null && PlayerStats.ProgressView(null) == null, "progress view: never sampled -> none", null);
        var withProgress = PlayerStats.Build(sessions, null, "Alpha", "Alpha", 7, now);
        PlayerStats.AttachProgress(withProgress, progress);
        var sp = Player(withProgress, "Steve")["progress"] as Dictionary<string, object>;
        var cp = Player(withProgress, "Çağrı")["progress"] as Dictionary<string, object>;
        Check(sp != null && ((List<object>)sp["dims"]).Count == 2 && cp != null && (int)cp["xpLevel"] == 30 && (Player(withProgress, "Alex") == null || Player(withProgress, "Alex")["progress"] == null), "progress attached by player key (id, or name:Name without one)", null);
        PlayerStats.AttachProgress(withProgress, null);
        Check(Player(withProgress, "Steve")["progress"] == null, "no progress file: progress null", null);

        var heat = PlayerStats.Heat(progress, "Alpha", "", 0);
        var cells = (List<object>)heat["cells"];
        var first = (object[])cells[0];
        Check(cells.Count == 2 && (int)first[0] == 0 && (int)first[1] == 0 && (double)first[2] == 125 && (double)heat["maxSeconds"] == 125 && (double)heat["totalSeconds"] == 175.5 && (int)heat["cell"] == 16,
            "heat, everyone: cells summed (0,0 = 100 + 25), invalid cells and negative times skipped, most time first", cells.Count);
        var second = (object[])cells[1];
        Check((int)second[0] == -1 && (int)second[1] == 2, "heat: negative cell coordinates kept", null);
        var hp = (List<object>)heat["players"];
        Check(hp.Count == 2 && (string)((Dictionary<string, object>)hp[0])["name"] == "Çağrı" && (string)((Dictionary<string, object>)hp[1])["key"] == PlayerStats.OpaqueKey("x1"), "heat: players with heat data, by name, opaque keys only", hp.Count);
        var dimsSeen = (int[])heat["dims"];
        Check(dimsSeen.Length == 2 && dimsSeen[0] == 0 && dimsSeen[1] == 1, "heat: dimensions with data", null);
        var steveHeat = PlayerStats.Heat(progress, "Alpha", PlayerStats.OpaqueKey("x1"), 0);
        Check((double)((object[])((List<object>)steveHeat["cells"])[0])[2] == 100 && (double)steveHeat["totalSeconds"] == 150.5, "heat, one player: only that player's time", steveHeat["totalSeconds"]);
        var nether = PlayerStats.Heat(progress, "Alpha", "", 1);
        Check(((List<object>)nether["cells"]).Count == 1 && (int)nether["dim"] == 1, "heat: the Nether", null);
        var none = PlayerStats.Heat(null, "Alpha", "", 0);
        Check(((List<object>)none["cells"]).Count == 0 && (int)none["cellCount"] == 0 && ((List<object>)none["players"]).Count == 0, "heat without a file: empty", null);
        Check(!new System.Web.Script.Serialization.JavaScriptSerializer().Serialize(heat).Contains("x1"), "heat: no player ids in the answer", null);
        var big = new System.Text.StringBuilder("{\"Players\":{\"x1\":{\"N\":\"Steve\",\"Heat\":{\"0\":{");
        for (int i = 0; i < PlayerStats.HeatMaxCells + 10; i++) big.Append(i == 0 ? "" : ",").Append("\"" + i + ",0\":" + (i + 1));
        big.Append("}}}}}");
        var cut = PlayerStats.Heat(big.ToString(), "Alpha", "", 0);
        Check(((List<object>)cut["cells"]).Count == PlayerStats.HeatMaxCells && (int)cut["cellCount"] == PlayerStats.HeatMaxCells + 10 && (double)((object[])((List<object>)cut["cells"])[0])[2] == PlayerStats.HeatMaxCells + 10,
            "heat: at most HeatMaxCells cells, the busiest ones", null);

        // Java: advancements and vanilla statistics (a synthetic jar and synthetic player files only).
        var tmp = Path.Combine(Environment.GetEnvironmentVariable("MSP_TEST_WORK") ?? Path.GetTempPath(), "probe-stats-java-" + Guid.NewGuid().ToString("N").Substring(0, 8));
        Directory.CreateDirectory(tmp);
        try
        {
            var jar = Path.Combine(tmp, "server.jar");
            using (var z = ZipFile.Open(jar, ZipArchiveMode.Create))
                foreach (var n in new[] { "data/minecraft/advancement/story/root.json", "data/minecraft/advancement/story/one.json", "data/minecraft/advancement/nether/two.json",
                    "data/minecraft/advancement/recipes/misc/three.json", "data/minecraft/advancement/adventure/sub/four.json", "data/minecraft/advancement/top.json",
                    "data/minecraft/loot_table/five.json", "data/minecraft/advancement/end/readme.txt", "data/other/advancement/story/six.json" })
                    using (var w = new StreamWriter(z.CreateEntry(n).Open())) w.Write("{}");
            var counts = JavaPlayerFiles.CountAdvancements(jar);
            Check(counts.Count == 3 && counts["story"] == 2 && counts["nether"] == 1 && counts["adventure"] == 1, "jar: advancements per category (recipes, other namespaces, non-json and loose files not counted)", string.Join(",", counts.Select(kv => kv.Key + "=" + kv.Value)));
            var oldJar = Path.Combine(tmp, "old.jar");
            using (var z = ZipFile.Open(oldJar, ZipArchiveMode.Create))
                using (var w = new StreamWriter(z.CreateEntry("data/minecraft/advancements/husbandry/seven.json").Open())) w.Write("{}");
            Check(JavaPlayerFiles.CountAdvancements(oldJar)["husbandry"] == 1, "jar: the older folder name (advancements)", null);

            Check(JavaPlayerFiles.Humanize("story/mine_stone") == "Mine stone" && JavaPlayerFiles.Humanize("minecraft:diamond_ore") == "Diamond ore" && JavaPlayerFiles.Humanize("") == "", "ids made readable", null);
            var advText = "{\"minecraft:story/root\":{\"criteria\":{\"crafting_table\":\"2026-11-30 09:00:00 +0000\"},\"done\":true},"
                + "\"minecraft:story/mine_stone\":{\"criteria\":{\"get_stone\":\"2026-12-01 10:00:00 +0000\"},\"done\":true},"
                + "\"minecraft:nether/find_fortress\":{\"criteria\":{\"a\":\"2026-12-02 10:00:00 +0000\",\"b\":\"2026-12-02 11:00:00 +0000\"},\"done\":true},"
                + "\"minecraft:adventure/kill_all_mobs\":{\"criteria\":{\"zombie\":\"2026-12-03 12:00:00 +0000\"},\"done\":false},"
                + "\"minecraft:recipes/misc/bread\":{\"criteria\":{\"has\":\"2026-12-04 00:00:00 +0000\"},\"done\":true},"
                + "\"custompack:fun/thing\":{\"criteria\":{},\"done\":true},\"minecraft:husbandry/odd\":{\"done\":\"yes\"},\"DataVersion\":4000}";
            var adv = JavaPlayerFiles.ParseAdvancements(advText);
            var done = (Dictionary<string, int>)adv["done"];
            var recent = (List<object>)adv["recent"];
            var r0 = (Dictionary<string, object>)recent[0];
            Check(done.Count == 2 && done["story"] == 2 && done["nether"] == 1, "advancements done per category (not done, recipes, other namespaces, a non-bool done skipped)", string.Join(",", done.Select(kv => kv.Key + "=" + kv.Value)));
            Check(recent.Count == 3 && (string)r0["id"] == "nether/find_fortress" && (string)r0["name"] == "Find fortress" && (string)r0["at"] == new DateTime(2026, 12, 2, 11, 0, 0, DateTimeKind.Utc).ToLocalTime().ToString("yyyy-MM-ddTHH:mm:ss"),
                "latest advancements: newest first, at their last criterion (local time)", r0["at"]);
            Check(JavaPlayerFiles.ParseAdvancements("junk {") == null && JavaPlayerFiles.ParseAdvancements("") == null, "corrupt advancements: none", null);

            var statsText = "{\"stats\":{\"minecraft:custom\":{\"minecraft:play_time\":72000,\"minecraft:walk_one_cm\":150000,\"minecraft:sprint_one_cm\":50000,\"minecraft:deaths\":3,"
                + "\"minecraft:mob_kills\":12,\"minecraft:jump\":40,\"minecraft:player_kills\":\"x\"},\"minecraft:mined\":{\"minecraft:stone\":100,\"minecraft:diamond_ore\":4},"
                + "\"minecraft:crafted\":{\"minecraft:torch\":32}},\"DataVersion\":4000}";
            var st = JavaPlayerFiles.ParseStats(statsText);
            Check((double)st["playMinutes"] == 60 && (double)st["distanceKm"] == 2 && (double)st["deaths"] == 3 && (double)st["mobKills"] == 12 && (double)st["jumps"] == 40 && (double)st["playerKills"] == 0,
                "statistics: play time 60 min (ticks), 2 km (all *_one_cm), deaths, mob kills, jumps; text values ignored", null);
            Check((double)st["mined"] == 104 && (double)st["crafted"] == 32 && (string)st["topMined"] == "Stone" && (double)st["topMinedCount"] == 100, "statistics: blocks mined, crafted, the most mined block (readable id)", null);
            Check((double)JavaPlayerFiles.ParseStats("{\"stats\":{\"minecraft:custom\":{\"minecraft:play_one_minute\":1200}}}")["playMinutes"] == 1, "statistics: the older play time name", null);
            Check(JavaPlayerFiles.ParseStats("{}") == null && JavaPlayerFiles.ParseStats("junk") == null, "statistics without \"stats\" or corrupt: none", null);

            // A world folder: players\advancements (new place) wins over advancements (old place); a corrupt file keeps the last good one.
            var world = Path.Combine(tmp, "world");
            var u1 = "0f8fad5b-d9cb-469f-a165-70867728950e";
            var u2 = "7c9e6679-7425-40de-944b-e07fc1f90ae7";
            Directory.CreateDirectory(Path.Combine(world, "players", "advancements"));
            Directory.CreateDirectory(Path.Combine(world, "players", "stats"));
            Directory.CreateDirectory(Path.Combine(world, "advancements"));
            File.WriteAllText(Path.Combine(world, "players", "advancements", u1 + ".json"), advText);
            File.WriteAllText(Path.Combine(world, "players", "stats", u1 + ".json"), statsText);
            File.WriteAllText(Path.Combine(world, "advancements", u1 + ".json"), "{\"minecraft:story/root\":{\"done\":true}}");
            File.WriteAllText(Path.Combine(world, "advancements", u2.ToUpperInvariant() + ".json"), "{\"minecraft:end/root\":{\"done\":true}}");
            File.WriteAllText(Path.Combine(world, "advancements", "not-a-uuid.json"), "{}");
            var files = JavaPlayerFiles.ReadWorld(world);
            Check(files.Count == 2 && ((Dictionary<string, int>)((Dictionary<string, object>)files[u1]["adv"])["done"])["story"] == 2 && files[u1].ContainsKey("stats")
                && ((Dictionary<string, int>)((Dictionary<string, object>)files[u2]["adv"])["done"])["end"] == 1 && !files[u2].ContainsKey("stats"),
                "world files: new place first, the old place for others, upper-case uuid names, non-uuid names skipped", files.Count);
            File.WriteAllText(Path.Combine(world, "players", "stats", u1 + ".json"), "{\"stats\":{\"minecraft:cus");   // half written
            Check((double)((Dictionary<string, object>)JavaPlayerFiles.ReadWorld(world)[u1]["stats"])["deaths"] == 3, "a half-written file: the last good one", null);
            Check(JavaPlayerFiles.ReadWorld(Path.Combine(tmp, "missing")).Count == 0 && JavaPlayerFiles.ReadWorld(null).Count == 0, "no world folder: nothing", null);

            var javaSessions = new List<Session> {
                new Session { World = "world", Id = u1, Name = "Steve", Start = now.AddHours(-3), End = now.AddHours(-2) },
                new Session { World = "world", Id = "", Name = "Guest", Start = now.AddHours(-3), End = now.AddHours(-2) } };
            var jr = PlayerStats.Build(javaSessions, null, "world", "world", 7, now);
            var totals = new Dictionary<string, int> { { "story", 16 }, { "nether", 24 }, { "end", 9 }, { "adventure", 46 }, { "husbandry", 30 } };
            JavaPlayerFiles.Attach(jr, files, totals);
            var sj = (Dictionary<string, object>)Player(jr, "Steve")["java"];
            var sa = (Dictionary<string, object>)sj["advancements"];
            var cats = (List<object>)sa["categories"];
            var story = (Dictionary<string, object>)cats[0];
            Check((int)sa["done"] == 3 && (int)sa["total"] == 125 && (int)jr["advancementTotal"] == 125 && cats.Count == 5 && (string)story["id"] == "story" && (int)story["done"] == 2 && (int)story["total"] == 16,
                "attached: 3 of 125 advancements, per category", null);
            Check(((Dictionary<string, object>)sj["stats"])["deaths"] != null && Player(jr, "Guest")["java"] == null, "attached: statistics; a player without files: none", null);
            Check(!new System.Web.Script.Serialization.JavaScriptSerializer().Serialize(jr).Contains(u1), "attached: no uuid in the answer", null);
            JavaPlayerFiles.Attach(jr, files, null);
            sa = (Dictionary<string, object>)((Dictionary<string, object>)Player(jr, "Steve")["java"])["advancements"];
            Check(sa["total"] == null && jr["advancementTotal"] == null && ((Dictionary<string, object>)((List<object>)sa["categories"])[0])["total"] == null, "no jar: done counts without totals", null);
        }
        finally { try { Directory.Delete(tmp, true); } catch { } }

        Console.WriteLine("RESULT good=" + good + " bad=" + bad);
        return bad == 0 ? 0 : 1;
    }
}
