// Player statistics (the panel's "Player statistics" card). Built from what the server manager writes: stats\sessions.jsonl
// (one finished session per line), stats\open-sessions.json (sessions in progress) and players.json (lifetime totals, which
// also cover the time before the statistics existed). Only aggregates leave this class: minutes per day, per hour of the day,
// per player; player ids are replaced by opaque keys. Compiles on its own (tests give it text and times); ServerPanel.cs reads
// the files. JavaPlayerFiles reads the Java server's own advancement and statistics files of each player.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Web.Script.Serialization;

namespace MinecraftServerPanel.Stats
{
    public sealed class Session
    {
        public string World, Id, Name;
        public DateTime Start, End;
        public bool Open;        // still in progress (the player is online)
    }

    // A players.json entry.
    public sealed class KnownPlayer
    {
        public string Id, Name;
        public double TotalMinutes;
        public int Sessions;
        public DateTime? FirstJoin, LastLeave;
    }

    public static class PlayerStats
    {
        public static readonly int[] RangeOptions = { 7, 30, 90 };
        public const int ColorCount = 8;   // players 9+ (in order of first appearance) share the "others" colour

        const string TimeFormat = "yyyy-MM-ddTHH:mm:ss";

        public static DateTime? ParseTime(object o)
        {
            var s = o as string;
            DateTime t;
            if (s != null && DateTime.TryParseExact(s, TimeFormat, CultureInfo.InvariantCulture, DateTimeStyles.None, out t)) return t;
            return null;
        }

        static string Text(Dictionary<string, object> d, string key)
        {
            object o;
            return d != null && d.TryGetValue(key, out o) && o is string ? (string)o : null;
        }

        // sessions.jsonl: a line that is not valid JSON, has no name or has invalid times is skipped; an end before the start
        // (the clock moved backwards) counts as zero minutes.
        public static List<Session> ParseLog(string text)
        {
            var list = new List<Session>();
            if (string.IsNullOrEmpty(text)) return list;
            var json = new JavaScriptSerializer();
            foreach (var raw in text.Split('\n'))
            {
                var line = raw.Trim();
                if (line.Length == 0) continue;
                Dictionary<string, object> d;
                try { d = json.DeserializeObject(line) as Dictionary<string, object>; }
                catch { continue; }
                var s = FromRecord(d, "E");
                if (s != null) list.Add(s);
            }
            return list;
        }

        // open-sessions.json. While the server manager runs, these players are online and their sessions count up to now;
        // otherwise they are leftovers of a manager that did not finish (the next start closes them) and end at LastSeen.
        public static List<Session> ParseOpen(string text, bool hostRunning, DateTime now)
        {
            var list = new List<Session>();
            if (string.IsNullOrEmpty(text)) return list;
            object data;
            try { data = new JavaScriptSerializer().DeserializeObject(text); }
            catch { return list; }
            var items = data as object[] ?? (data is Dictionary<string, object> ? new object[] { data } : new object[0]);
            foreach (var o in items)
            {
                var s = FromRecord(o as Dictionary<string, object>, "LastSeen");
                if (s == null || s.Start > now) continue;
                if (hostRunning) { s.End = now; s.Open = true; }
                else if (s.End > now) s.End = now;
                list.Add(s);
            }
            return list;
        }

        static Session FromRecord(Dictionary<string, object> d, string endKey)
        {
            if (d == null) return null;
            var name = Text(d, "N");
            var start = ParseTime(Text(d, "S"));
            var end = ParseTime(Text(d, endKey));
            if (string.IsNullOrEmpty(name) || !start.HasValue) return null;
            if (!end.HasValue || end.Value < start.Value) end = start;
            return new Session { World = Text(d, "W") ?? "", Id = Text(d, "Id") ?? "", Name = name, Start = start.Value, End = end.Value };
        }

        // Players without an id (e.g. an empty xuid) are counted by name.
        public static string PlayerKey(string id, string name) { return string.IsNullOrEmpty(id) ? "name:" + name : id; }

        // The key the panel sees: stable, but not the xuid / uuid itself.
        public static string OpaqueKey(string key)
        {
            using (var sha = SHA1.Create())
            {
                var h = sha.ComputeHash(Encoding.UTF8.GetBytes(key));
                var b = new StringBuilder("p");
                for (int i = 0; i < 6; i++) b.Append(h[i].ToString("x2", CultureInfo.InvariantCulture));
                return b.ToString();
            }
        }

        static double Round(double minutes) { return Math.Round(minutes, 1); }

        // Adds the minutes of [start, end) that fall into [from, to) to buckets of the given size (a day or an hour), starting at from.
        static void Spread(DateTime start, DateTime end, DateTime from, DateTime to, bool hours, double[] buckets, double[] hourOfDay)
        {
            if (start < from) start = from;
            if (end > to) end = to;
            while (start < end)
            {
                var next = hours ? new DateTime(start.Year, start.Month, start.Day, start.Hour, 0, 0).AddHours(1) : start.Date.AddDays(1);
                var stop = next < end ? next : end;
                var minutes = (stop - start).TotalMinutes;
                if (buckets != null)
                {
                    int i = (int)Math.Floor((start.Date - from.Date).TotalDays);
                    if (i >= 0 && i < buckets.Length) buckets[i] += minutes;
                }
                if (hourOfDay != null) hourOfDay[start.Hour] += minutes;
                start = stop;
            }
        }

        sealed class PlayerAcc
        {
            public string Key, Id, Name;
            public int Color;
            public bool Online;
            public double[] Days, Hours;
            public double RangeMinutes, WorldMinutes, Longest;
            public int RangeSessions, WorldSessions;
            public DateTime FirstSeen = DateTime.MaxValue, LastSeen = DateTime.MinValue, LastNameTime = DateTime.MinValue;
        }

        // world: the world asked for ("" or unknown: the server's current world if it has data, else the most recent one).
        public static Dictionary<string, object> Build(List<Session> sessions, List<KnownPlayer> known, string world, string currentWorld, int days, DateTime now)
        {
            if (!RangeOptions.Contains(days)) days = 7;
            sessions = (sessions ?? new List<Session>()).Where(s => s.Start <= now).ToList();
            foreach (var s in sessions) if (s.End > now) s.End = now;
            known = known ?? new List<KnownPlayer>();

            // Worlds with data, the most recently played first.
            var worlds = sessions.GroupBy(s => s.World).OrderByDescending(g => g.Max(s => s.End)).Select(g => g.Key).ToList();
            string selected = world != null && worlds.Contains(world) ? world
                : currentWorld != null && worlds.Contains(currentWorld) ? currentWorld
                : worlds.Count > 0 ? worlds[0] : (currentWorld ?? "");

            // Colours follow the player (first appearance in the whole log), never the rank in a range.
            var colour = new Dictionary<string, int>();
            foreach (var s in sessions.OrderBy(s => s.Start))
            {
                var k = PlayerKey(s.Id, s.Name);
                if (!colour.ContainsKey(k)) colour[k] = colour.Count < ColorCount ? colour.Count + 1 : 0;
            }

            var today = now.Date;
            var from = today.AddDays(-(days - 1));
            var players = new Dictionary<string, PlayerAcc>();
            var dayTotal = new double[days];
            var hourTotal = new double[24];
            var events = new List<KeyValuePair<DateTime, int>>();
            foreach (var s in sessions.Where(x => x.World == selected))
            {
                var k = PlayerKey(s.Id, s.Name);
                PlayerAcc p;
                if (!players.TryGetValue(k, out p))
                {
                    p = new PlayerAcc { Key = k, Id = s.Id, Name = s.Name, Color = colour[k], Days = new double[days], Hours = new double[24] };
                    players[k] = p;
                }
                if (s.Start >= p.LastNameTime) { p.Name = s.Name; p.LastNameTime = s.Start; }   // the latest name wins
                var minutes = (s.End - s.Start).TotalMinutes;
                p.WorldMinutes += minutes;
                p.WorldSessions++;
                if (minutes > p.Longest) p.Longest = minutes;
                if (s.Start < p.FirstSeen) p.FirstSeen = s.Start;
                if (s.End > p.LastSeen) p.LastSeen = s.End;
                if (s.Open) p.Online = true;
                if (s.End > from || s.Start >= from)
                {
                    var before = p.Days.Sum();
                    Spread(s.Start, s.End, from, now, false, p.Days, null);
                    Spread(s.Start, s.End, from, now, true, null, p.Hours);
                    p.RangeMinutes += p.Days.Sum() - before;
                    p.RangeSessions++;
                    var a = s.Start < from ? from : s.Start;
                    events.Add(new KeyValuePair<DateTime, int>(a, 1));
                    events.Add(new KeyValuePair<DateTime, int>(s.End, -1));
                }
            }
            foreach (var p in players.Values)
            {
                for (int i = 0; i < days; i++) dayTotal[i] += p.Days[i];
                for (int i = 0; i < 24; i++) hourTotal[i] += p.Hours[i];
            }

            // Most players online at the same time in the range (a session ending when another starts does not overlap it).
            int peak = 0, current = 0;
            DateTime? peakAt = null;
            foreach (var e in events.OrderBy(e => e.Key).ThenBy(e => e.Value))
            {
                current += e.Value;
                if (current > peak) { peak = current; peakAt = e.Key; }
            }

            var series = new List<object>();
            for (int i = 0; i < days; i++)
            {
                var d = new Dictionary<string, object>();
                d["date"] = from.AddDays(i).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
                d["minutes"] = Round(dayTotal[i]);
                var by = new Dictionary<string, object>();
                foreach (var p in players.Values) if (p.Days[i] >= 0.05) by[OpaqueKey(p.Key)] = Round(p.Days[i]);
                d["byPlayer"] = by;
                series.Add(d);
            }

            // Lifetime totals: players.json (all worlds, including the time before the statistics) when the player is in it.
            var byId = new Dictionary<string, KnownPlayer>();
            foreach (var k in known) if (!string.IsNullOrEmpty(k.Id)) byId[k.Id] = k;
            var list = new List<object>();
            foreach (var p in players.Values.OrderByDescending(x => x.RangeMinutes).ThenByDescending(x => x.LastSeen))
            {
                var r = new Dictionary<string, object>();
                r["key"] = OpaqueKey(p.Key);
                r["name"] = p.Name;
                r["color"] = p.Color;
                r["online"] = p.Online;
                r["firstSeen"] = p.FirstSeen.ToString(TimeFormat, CultureInfo.InvariantCulture);
                r["lastSeen"] = p.LastSeen.ToString(TimeFormat, CultureInfo.InvariantCulture);
                r["rangeMinutes"] = Round(p.RangeMinutes);
                r["rangeSessions"] = p.RangeSessions;
                r["avgSessionMinutes"] = p.RangeSessions > 0 ? Round(p.RangeMinutes / p.RangeSessions) : 0.0;
                r["worldMinutes"] = Round(p.WorldMinutes);
                r["worldSessions"] = p.WorldSessions;
                r["longestSessionMinutes"] = Round(p.Longest);
                KnownPlayer kp;
                var all = sessions.Where(s => PlayerKey(s.Id, s.Name) == p.Key).ToList();
                double logMinutes = all.Sum(s => (s.End - s.Start).TotalMinutes);
                if (!string.IsNullOrEmpty(p.Id) && byId.TryGetValue(p.Id, out kp))
                {
                    r["lifetimeMinutes"] = Round(Math.Max(kp.TotalMinutes + all.Where(s => s.Open).Sum(s => (s.End - s.Start).TotalMinutes), logMinutes));
                    r["lifetimeSessions"] = Math.Max(kp.Sessions, all.Count);
                    if (kp.FirstJoin.HasValue && kp.FirstJoin.Value < p.FirstSeen) r["firstSeen"] = kp.FirstJoin.Value.ToString(TimeFormat, CultureInfo.InvariantCulture);
                }
                else
                {
                    r["lifetimeMinutes"] = Round(logMinutes);
                    r["lifetimeSessions"] = all.Count;
                }
                var hours = new List<object>();
                foreach (var h in p.Hours) hours.Add(Round(h));
                r["hours"] = hours;
                list.Add(r);
            }

            var hoursAll = new List<object>();
            foreach (var h in hourTotal) hoursAll.Add(Round(h));
            var result = new Dictionary<string, object>();
            result["world"] = selected;
            result["worlds"] = worlds.ToArray();
            result["days"] = days;
            result["today"] = today.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
            result["now"] = now.ToString(TimeFormat, CultureInfo.InvariantCulture);
            result["since"] = sessions.Count > 0 ? sessions.Min(s => s.Start).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) : null;
            result["series"] = series;
            result["hours"] = hoursAll;
            result["totalMinutes"] = Round(dayTotal.Sum());
            result["activeDays"] = dayTotal.Count(m => m >= 0.05);
            result["peakPlayers"] = peak;
            result["peakAt"] = peakAt.HasValue ? peakAt.Value.ToString(TimeFormat, CultureInfo.InvariantCulture) : null;
            result["players"] = list;
            return result;
        }

        // ------------------------------------------------------------ How far they got (progress-<world key>.json)
        // The server manager samples the positions of the players online (every PositionSampleMs) and keeps, per world and
        // player, only aggregates: per dimension the first visit, the farthest horizontal distance from 0,0, the lowest and
        // highest Y and the sampled time, the Java XP level, and the time spent per 16 x 16 block cell (the heatmap). Never a
        // position trail. All of it is approximate: it depends on the sampling interval.
        //   { "W": "<world>", "Players": { "<id or name:Name>": { "N": "Steve", "At": "<time>", "Xp": 30, "XpAt": "<time>",
        //     "Dim": { "0": { "First": "<time>", "Far": 1234.5, "MinY": -50.0, "MaxY": 140.0, "Sec": 3600.0 } },
        //     "Heat": { "0": { "<cx>,<cz>": <seconds> } } } } }
        public const int HeatCell = 16;      // blocks per heatmap cell side (the same as server-host.ps1 $StatsHeatCell)
        public const int HeatMaxCells = 40000;   // cells sent at most (the ones with the most time)

        // The progress file of a world (the same key as the map's minimap\<key>: SHA-1 of the name, 12 hex digits).
        public static string WorldKey(string world)
        {
            using (var sha = SHA1.Create())
            {
                var h = sha.ComputeHash(new UTF8Encoding(false).GetBytes(world ?? ""));
                var b = new StringBuilder();
                for (int i = 0; i < 6; i++) b.Append(h[i].ToString("x2", CultureInfo.InvariantCulture));
                return b.ToString();
            }
        }

        public static string ProgressFileName(string world) { return "progress-" + WorldKey(world) + ".json"; }

        static Dictionary<string, object> Obj(Dictionary<string, object> d, string key)
        {
            object o;
            return d != null && d.TryGetValue(key, out o) ? o as Dictionary<string, object> : null;
        }

        static double? Number(Dictionary<string, object> d, string key)
        {
            object o;
            if (d == null || !d.TryGetValue(key, out o) || o == null || o is string || o is bool) return null;
            try
            {
                var v = Convert.ToDouble(o, CultureInfo.InvariantCulture);
                return double.IsNaN(v) || double.IsInfinity(v) ? (double?)null : v;
            }
            catch { return null; }
        }

        // The players of a progress file (key -> record); empty for a missing or corrupt file.
        public static Dictionary<string, Dictionary<string, object>> ParseProgress(string text)
        {
            var result = new Dictionary<string, Dictionary<string, object>>();
            if (string.IsNullOrEmpty(text)) return result;
            Dictionary<string, object> root;
            try
            {
                var json = new JavaScriptSerializer();
                json.MaxJsonLength = int.MaxValue;
                root = json.DeserializeObject(text) as Dictionary<string, object>;
            }
            catch { return result; }
            var players = Obj(root, "Players");
            if (players == null) return result;
            foreach (var kv in players)
            {
                var p = kv.Value as Dictionary<string, object>;
                if (p != null && !string.IsNullOrEmpty(kv.Key)) result[kv.Key] = p;
            }
            return result;
        }

        static int? DimOf(string key)
        {
            int d;
            return int.TryParse(key, NumberStyles.Integer, CultureInfo.InvariantCulture, out d) && d >= 0 && d <= 2 ? d : (int?)null;
        }

        // The "progress" of one player for the panel (null if the player was never sampled).
        public static Dictionary<string, object> ProgressView(Dictionary<string, object> p)
        {
            if (p == null) return null;
            var dims = new List<object>();
            var dimData = Obj(p, "Dim");
            if (dimData != null)
                foreach (var kv in dimData.OrderBy(k => k.Key, StringComparer.Ordinal))
                {
                    var dim = DimOf(kv.Key);
                    var d = kv.Value as Dictionary<string, object>;
                    if (!dim.HasValue || d == null) continue;
                    var o = new Dictionary<string, object>();
                    o["dim"] = dim.Value;
                    var first = ParseTime(Text(d, "First"));
                    o["first"] = first.HasValue ? first.Value.ToString(TimeFormat, CultureInfo.InvariantCulture) : null;
                    var far = Number(d, "Far");
                    o["far"] = far.HasValue ? (object)Math.Round(far.Value) : null;
                    var minY = Number(d, "MinY");
                    var maxY = Number(d, "MaxY");
                    o["minY"] = minY.HasValue ? (object)Math.Floor(minY.Value) : null;
                    o["maxY"] = maxY.HasValue ? (object)Math.Floor(maxY.Value) : null;
                    var sec = Number(d, "Sec");
                    o["minutes"] = sec.HasValue ? Round(Math.Max(0, sec.Value) / 60) : 0.0;
                    dims.Add(o);
                }
            if (dims.Count == 0) return null;
            var r = new Dictionary<string, object>();
            r["dims"] = dims;
            var xp = Number(p, "Xp");
            r["xpLevel"] = xp.HasValue && xp.Value >= 0 ? (object)(int)Math.Min(int.MaxValue, Math.Floor(xp.Value)) : null;
            var xpAt = ParseTime(Text(p, "XpAt"));
            r["xpAt"] = xpAt.HasValue ? xpAt.Value.ToString(TimeFormat, CultureInfo.InvariantCulture) : null;
            var at = ParseTime(Text(p, "At"));
            r["sampledAt"] = at.HasValue ? at.Value.ToString(TimeFormat, CultureInfo.InvariantCulture) : null;
            return r;
        }

        // Adds "progress" to each player of a Build() result from the progress file of its world (matched by opaque key).
        public static void AttachProgress(Dictionary<string, object> result, string progressText)
        {
            var progress = ParseProgress(progressText);
            var byKey = new Dictionary<string, Dictionary<string, object>>();
            foreach (var kv in progress) byKey[OpaqueKey(kv.Key)] = kv.Value;
            var players = result != null ? result["players"] as List<object> : null;
            if (players == null) return;
            foreach (var o in players)
            {
                var r = o as Dictionary<string, object>;
                if (r == null) continue;
                Dictionary<string, object> p;
                r["progress"] = byKey.TryGetValue((string)r["key"], out p) ? ProgressView(p) : null;
            }
        }

        // GET /api/stats/heat: time per 16 x 16 block cell in one dimension, for one player (opaque key) or everyone ("").
        // cells: [cx, cz, seconds] (cell cx covers x = cx*16 .. cx*16+15); the ones with the most time first when cut.
        public static Dictionary<string, object> Heat(string progressText, string world, string player, int dim)
        {
            var progress = ParseProgress(progressText);
            var sum = new Dictionary<long, double>();
            var players = new List<object>();
            var dimsSeen = new SortedSet<int>();
            foreach (var kv in progress.OrderBy(k => Text(k.Value, "N") ?? k.Key, StringComparer.CurrentCultureIgnoreCase))
            {
                var key = OpaqueKey(kv.Key);
                var heat = Obj(kv.Value, "Heat");
                if (heat == null) continue;
                bool any = false;
                foreach (var h in heat)
                {
                    var d = DimOf(h.Key);
                    var cells = h.Value as Dictionary<string, object>;
                    if (!d.HasValue || cells == null || cells.Count == 0) continue;
                    any = true;
                    if (string.IsNullOrEmpty(player) || player == key) dimsSeen.Add(d.Value);
                    if (d.Value != dim || !(string.IsNullOrEmpty(player) || player == key)) continue;
                    foreach (var c in cells)
                    {
                        int comma = c.Key.IndexOf(',');
                        int cx, cz;
                        if (comma <= 0 || !int.TryParse(c.Key.Substring(0, comma), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out cx)
                            || !int.TryParse(c.Key.Substring(comma + 1), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out cz)) continue;
                        double s;
                        try { s = Convert.ToDouble(c.Value, CultureInfo.InvariantCulture); } catch { continue; }
                        if (double.IsNaN(s) || s <= 0 || double.IsInfinity(s)) continue;
                        long k = ((long)cx << 32) ^ (uint)cz;
                        double v;
                        sum.TryGetValue(k, out v);
                        sum[k] = v + s;
                    }
                }
                if (!any) continue;
                var pl = new Dictionary<string, object>();
                pl["key"] = key;
                pl["name"] = Text(kv.Value, "N") ?? "";
                players.Add(pl);
            }
            var list = new List<object>();
            double max = 0, total = 0;
            foreach (var kv in sum.OrderByDescending(x => x.Value).Take(HeatMaxCells))
            {
                int cx = (int)(kv.Key >> 32), cz = (int)(uint)(kv.Key & 0xffffffffL);
                list.Add(new object[] { cx, cz, Round(kv.Value) });
                if (kv.Value > max) max = kv.Value;
            }
            foreach (var v in sum.Values) total += v;
            var r = new Dictionary<string, object>();
            r["world"] = world ?? "";
            r["dim"] = dim;
            r["player"] = player ?? "";
            r["cell"] = HeatCell;
            r["dims"] = dimsSeen.ToArray();
            r["players"] = players;
            r["cells"] = list;
            r["cellCount"] = sum.Count;
            r["maxSeconds"] = Round(max);
            r["totalSeconds"] = Round(total);
            return r;
        }

        // Reads a file the server manager may be appending to; null if missing or unreadable.
        public static string ReadShared(string path)
        {
            try
            {
                if (!File.Exists(path)) return null;
                using (var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                using (var r = new StreamReader(f, new UTF8Encoding(false)))
                    return r.ReadToEnd();
            }
            catch { return null; }
        }
    }

    // ---------------------------------------------------------------- Java: advancements and vanilla statistics
    // The Java server keeps, per world and player, <world>\players\advancements\<uuid>.json and <world>\players\stats\<uuid>.json
    // (older versions: <world>\advancements and <world>\stats). They are read as they are (shared, never written); a file the
    // server is just writing is replaced by the last version read correctly. The number of advancements comes from the server jar
    // (data/minecraft/advancement/<category>/*.json, recipes excluded); only ids are shown, made readable ("story/mine_stone" ->
    // "Mine stone"), never the game's own titles.
    public static class JavaPlayerFiles
    {
        public static readonly string[] Categories = { "story", "nether", "end", "adventure", "husbandry" };
        const int RecentCount = 5;
        static readonly object sync = new object();
        static readonly Dictionary<string, object[]> lastGood = new Dictionary<string, object[]>(StringComparer.OrdinalIgnoreCase);   // path -> { parsed }: the last good read of each file

        // Advancements per category in a server jar (zip); recipes and anything outside a category folder are not counted.
        public static Dictionary<string, int> CountAdvancements(string jarPath)
        {
            var r = new Dictionary<string, int>(StringComparer.Ordinal);
            using (var z = ZipFile.OpenRead(jarPath))
                foreach (var e in z.Entries)
                {
                    var n = e.FullName.Replace('\\', '/');
                    string rest = null;
                    foreach (var prefix in new[] { "data/minecraft/advancement/", "data/minecraft/advancements/" })
                        if (n.StartsWith(prefix, StringComparison.Ordinal)) rest = n.Substring(prefix.Length);
                    if (rest == null || !rest.EndsWith(".json", StringComparison.Ordinal)) continue;
                    int slash = rest.IndexOf('/');
                    if (slash <= 0) continue;
                    var cat = rest.Substring(0, slash);
                    if (cat == "recipes") continue;
                    int c;
                    r.TryGetValue(cat, out c);
                    r[cat] = c + 1;
                }
            return r;
        }

        // "story/mine_stone" -> "Mine stone"; "minecraft:diamond_ore" -> "Diamond ore".
        public static string Humanize(string id)
        {
            if (string.IsNullOrEmpty(id)) return "";
            var s = id;
            int i = s.LastIndexOf('/');
            if (i >= 0) s = s.Substring(i + 1);
            i = s.IndexOf(':');
            if (i >= 0) s = s.Substring(i + 1);
            s = s.Replace('_', ' ').Trim();
            if (s.Length == 0) return "";
            return char.ToUpperInvariant(s[0]) + s.Substring(1);
        }

        // "2026-12-01 10:00:00 +0100" (the time a criterion was met) -> local time.
        static DateTime? CriterionTime(object o)
        {
            var s = o as string;
            DateTimeOffset t;
            if (s != null && DateTimeOffset.TryParseExact(s, "yyyy-MM-dd HH:mm:ss zzz", CultureInfo.InvariantCulture, DateTimeStyles.None, out t)) return t.LocalDateTime;
            return null;
        }

        static Dictionary<string, object> Deserialize(string text)
        {
            if (string.IsNullOrEmpty(text)) return null;
            try
            {
                var json = new JavaScriptSerializer();
                json.MaxJsonLength = int.MaxValue;
                return json.DeserializeObject(text) as Dictionary<string, object>;
            }
            catch { return null; }
        }

        // An advancements file: done per category (vanilla ones only, recipes excluded) and the latest done ones; null if invalid.
        public static Dictionary<string, object> ParseAdvancements(string text)
        {
            var root = Deserialize(text);
            if (root == null) return null;
            var done = new Dictionary<string, int>(StringComparer.Ordinal);
            var recent = new List<KeyValuePair<string, DateTime>>();
            foreach (var kv in root)
            {
                if (!kv.Key.StartsWith("minecraft:", StringComparison.Ordinal)) continue;
                var path = kv.Key.Substring(10);
                int slash = path.IndexOf('/');
                if (slash <= 0) continue;
                var cat = path.Substring(0, slash);
                if (cat == "recipes") continue;
                var d = kv.Value as Dictionary<string, object>;
                object v;
                if (d == null || !d.TryGetValue("done", out v) || !(v is bool) || !(bool)v) continue;
                int c;
                done.TryGetValue(cat, out c);
                done[cat] = c + 1;
                DateTime? at = null;
                object criteria;
                if (d.TryGetValue("criteria", out criteria) && criteria is Dictionary<string, object>)
                    foreach (var cv in (Dictionary<string, object>)criteria)
                    {
                        var t = CriterionTime(cv.Value);
                        if (t.HasValue && (!at.HasValue || t.Value > at.Value)) at = t;
                    }
                if (at.HasValue) recent.Add(new KeyValuePair<string, DateTime>(path, at.Value));
            }
            var r = new Dictionary<string, object>();
            r["done"] = done;
            r["recent"] = recent.OrderByDescending(x => x.Value).ThenBy(x => x.Key, StringComparer.Ordinal).Take(RecentCount)
                .Select(x => (object)new Dictionary<string, object> { { "id", x.Key }, { "name", Humanize(x.Key) }, { "at", x.Value.ToString("yyyy-MM-ddTHH:mm:ss", CultureInfo.InvariantCulture) } }).ToList();
            return r;
        }

        static double Sum(Dictionary<string, object> d)
        {
            double s = 0;
            if (d != null)
                foreach (var kv in d)
                    try { var v = Convert.ToDouble(kv.Value, CultureInfo.InvariantCulture); if (v > 0 && !double.IsInfinity(v)) s += v; } catch { }
            return s;
        }

        static double Value(Dictionary<string, object> d, string key)
        {
            object o;
            if (d == null || !d.TryGetValue(key, out o) || o == null || o is string || o is bool) return 0;
            try { var v = Convert.ToDouble(o, CultureInfo.InvariantCulture); return v > 0 && !double.IsInfinity(v) ? v : 0; } catch { return 0; }
        }

        // A statistics file: a few vanilla numbers; null if invalid.
        public static Dictionary<string, object> ParseStats(string text)
        {
            var root = Deserialize(text);
            if (root == null) return null;
            object o;
            var stats = root.TryGetValue("stats", out o) ? o as Dictionary<string, object> : null;
            if (stats == null) return null;
            Func<string, Dictionary<string, object>> group = k => { object g; return stats.TryGetValue(k, out g) ? g as Dictionary<string, object> : null; };
            var custom = group("minecraft:custom");
            double cm = 0;
            if (custom != null)
                foreach (var kv in custom)
                    if (kv.Key.EndsWith("_one_cm", StringComparison.Ordinal)) cm += Value(custom, kv.Key);
            var ticks = Value(custom, "minecraft:play_time");
            if (ticks == 0) ticks = Value(custom, "minecraft:play_one_minute");   // the name before 1.17
            var mined = group("minecraft:mined");
            string top = null;
            double topCount = 0;
            if (mined != null)
                foreach (var kv in mined.OrderBy(x => x.Key, StringComparer.Ordinal))
                {
                    var v = Value(mined, kv.Key);
                    if (v > topCount) { topCount = v; top = kv.Key; }
                }
            var r = new Dictionary<string, object>();
            r["playMinutes"] = Math.Round(ticks / 20 / 60, 1);
            r["distanceKm"] = Math.Round(cm / 100000, 2);
            r["deaths"] = Value(custom, "minecraft:deaths");
            r["mobKills"] = Value(custom, "minecraft:mob_kills");
            r["playerKills"] = Value(custom, "minecraft:player_kills");
            r["jumps"] = Value(custom, "minecraft:jump");
            r["mined"] = Sum(mined);
            r["crafted"] = Sum(group("minecraft:crafted"));
            r["topMined"] = top == null ? null : Humanize(top);
            r["topMinedCount"] = topCount;
            return r;
        }

        // Reads and parses a player file; the last good result of that path if the file cannot be read or parsed now.
        static Dictionary<string, object> ReadCached(string path, Func<string, Dictionary<string, object>> parse)
        {
            var text = PlayerStats.ReadShared(path);
            var parsed = text == null ? null : parse(text);
            lock (sync)
            {
                object[] old;
                if (parsed != null) { lastGood[path] = new object[] { parsed }; return parsed; }
                return lastGood.TryGetValue(path, out old) ? (Dictionary<string, object>)old[0] : null;
            }
        }

        // uuid (lower case) -> { "adv": ParseAdvancements, "stats": ParseStats } for the players of a world folder.
        public static Dictionary<string, Dictionary<string, object>> ReadWorld(string worldDir)
        {
            var r = new Dictionary<string, Dictionary<string, object>>(StringComparer.OrdinalIgnoreCase);
            if (string.IsNullOrEmpty(worldDir) || !Directory.Exists(worldDir)) return r;
            foreach (var kind in new[] { "advancements", "stats" })
                foreach (var dir in new[] { Path.Combine(worldDir, "players", kind), Path.Combine(worldDir, kind) })
                {
                    string[] files;
                    try { files = Directory.Exists(dir) ? Directory.GetFiles(dir, "*.json") : new string[0]; } catch { continue; }
                    foreach (var f in files)
                    {
                        var uuid = Path.GetFileNameWithoutExtension(f).ToLowerInvariant();
                        Guid g;
                        if (!Guid.TryParse(uuid, out g)) continue;
                        Dictionary<string, object> e;
                        if (!r.TryGetValue(uuid, out e)) { e = new Dictionary<string, object>(); r[uuid] = e; }
                        var key = kind == "advancements" ? "adv" : "stats";
                        if (e.ContainsKey(key)) continue;   // players\ wins over the older place
                        var parsed = kind == "advancements" ? ReadCached(f, ParseAdvancements) : ReadCached(f, ParseStats);
                        if (parsed != null) e[key] = parsed;
                    }
                }
            return r;
        }

        // Adds "java" to each player of a Build() result: advancements done / total per category, the latest ones and statistics.
        public static void Attach(Dictionary<string, object> result, Dictionary<string, Dictionary<string, object>> files, Dictionary<string, int> totals)
        {
            var byKey = new Dictionary<string, Dictionary<string, object>>();
            foreach (var kv in files) byKey[PlayerStats.OpaqueKey(kv.Key)] = kv.Value;
            int all = 0;
            if (totals != null) foreach (var c in Categories) { int n; if (totals.TryGetValue(c, out n)) all += n; }
            result["advancementTotal"] = totals != null && all > 0 ? (object)all : null;
            var players = result["players"] as List<object>;
            if (players == null) return;
            foreach (var o in players)
            {
                var p = o as Dictionary<string, object>;
                if (p == null) continue;
                Dictionary<string, object> f;
                if (!byKey.TryGetValue((string)p["key"], out f)) { p["java"] = null; continue; }
                var j = new Dictionary<string, object>();
                object adv;
                if (f.TryGetValue("adv", out adv))
                {
                    var a = (Dictionary<string, object>)adv;
                    var done = (Dictionary<string, int>)a["done"];
                    var cats = new List<object>();
                    int sum = 0;
                    foreach (var c in Categories)
                    {
                        int d, t = 0;
                        done.TryGetValue(c, out d);
                        bool hasTotal = totals != null && totals.TryGetValue(c, out t);
                        sum += d;
                        cats.Add(new Dictionary<string, object> { { "id", c }, { "done", d }, { "total", hasTotal ? (object)t : null } });
                    }
                    j["advancements"] = new Dictionary<string, object> { { "done", sum }, { "total", result["advancementTotal"] }, { "categories", cats }, { "recent", a["recent"] } };
                }
                object st;
                if (f.TryGetValue("stats", out st)) j["stats"] = st;
                p["java"] = j.Count > 0 ? j : null;
            }
        }
    }
}
