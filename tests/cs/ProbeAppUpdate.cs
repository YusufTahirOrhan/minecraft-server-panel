// Panel update notice (UpdateCheckEnabled, app-update.json): version rules, release page rule, the 24-hour cache, the setting and the
// notice in GET /api/management. The GitHub request is replaced by a fake (AppUpdateFetch) before anything else runs; the real
// request function is only called against a loopback TcpListener started here (never the network).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Threading;

static partial class ProbeFeatures
{
    static int fakeCalls;
    static string fakeUrl;
    static Func<string, string> fakeAnswer = u => { throw new Exception("no fake answer set"); };

    // Called right after the panel assembly is loaded: from then on the panel can never reach GitHub in this process.
    static void InstallFakeFetch()
    {
        var f = P.GetField("AppUpdateFetch", SF);
        var real = (Delegate)f.GetValue(null);
        Check(real != null && real.Method.Name == "FetchAppUpdate", "update check: the real fetch is FetchAppUpdate (replaced now)", real == null ? null : real.Method.Name);
        f.SetValue(null, (Func<string, string>)(u => { fakeCalls++; fakeUrl = u; return fakeAnswer(u); }));
    }

    static string AppUpdateFile { get { return Path.Combine(AppDir, "app-update.json"); } }
    static string ErrorLog { get { return Path.Combine(AppDir, "panel-error.log"); } }
    static void ResetDue() { P.GetField("appUpdateDueUtc", SF).SetValue(null, DateTime.MinValue); }
    static bool RunCheck(DateTime nowUtc) { return (bool)P.GetMethod("CheckForAppUpdate", SF).Invoke(null, new object[] { nowUtc }); }
    static Dictionary<string, object> UpdateRecord()
    {
        if (!File.Exists(AppUpdateFile)) return null;
        return new System.Web.Script.Serialization.JavaScriptSerializer().DeserializeObject(File.ReadAllText(AppUpdateFile)) as Dictionary<string, object>;
    }
    static string Release(string tag, string name, string url)
    {
        return "{\"tag_name\":" + JsonString(tag) + ",\"name\":" + JsonString(name) + ",\"html_url\":" + JsonString(url)
            + ",\"draft\":false,\"prerelease\":false,\"assets\":[{\"browser_download_url\":\"https://github.com/x.zip\"}],\"body\":\"notes\"}";
    }
    const string Page = "https://github.com/YusufTahirOrhan/minecraft-server-panel/releases/tag/";

    static void AppUpdateTests()
    {
        Console.WriteLine("== update check: version");
        var version = (string)P.GetField("PanelVersion", SF).GetValue(null);
        var product = FileVersionInfo.GetVersionInfo(Path.Combine(AppDir, "ServerPanel.exe")).ProductVersion;
        Check(System.Text.RegularExpressions.Regex.IsMatch(version ?? "", @"^[0-9]+\.[0-9]+\.[0-9]+$") && version == product, "PanelVersion " + version + " = exe ProductVersion " + product, version);
        Check(Body(Get("/api/ping")).Contains("panel " + version), "ping reports the version", null);

        var parse = P.GetMethod("ParseAppVersion", SF);
        Func<string, string> p = s => { var parts0 = (int[])parse.Invoke(null, new object[] { s }); return parts0 == null ? "null" : string.Join(".", parts0); };
        foreach (var c in new[] { new[] { "3.0.0", "3.0.0" }, new[] { "v3.1", "3.1.0" }, new[] { "v10.2.3", "10.2.3" }, new[] { "0.0", "0.0.0" }, new[] { "v99999.0.1", "99999.0.1" },
            new[] { "", "null" }, new[] { "3", "null" }, new[] { "v3", "null" }, new[] { "3.0.0.0", "null" }, new[] { "v3.1-beta", "null" }, new[] { "V3.1", "null" },
            new[] { " v3.1", "null" }, new[] { "v3.1 ", "null" }, new[] { "v3.1.", "null" }, new[] { "x3.1", "null" }, new[] { "v123456.0", "null" }, new[] { "v3.1\n", "null" }, new[] { "v٣.1", "null" } })
            Equal(p(c[0]), c[1], "parse \"" + c[0].Replace("\n", "\\n") + "\"", null);
        Equal(p(null), "null", "parse null", null);

        var newer = P.GetMethod("IsNewerAppVersion", SF);
        Func<string, string, bool> n = (a, b) => (bool)newer.Invoke(null, new object[] { a, b });
        foreach (var c in new[] { new[] { "v3.0", "3.0.0", "False" }, new[] { "v3.0.0", "3.0.0", "False" }, new[] { "v3.0.1", "3.0.0", "True" }, new[] { "v3.1", "3.0.0", "True" },
            new[] { "v4.0", "3.9.9", "True" }, new[] { "v2.9.9", "3.0.0", "False" }, new[] { "v3.10", "3.9.0", "True" }, new[] { "v3.9", "3.10.0", "False" },
            new[] { "v3.1-beta", "3.0.0", "False" }, new[] { "latest", "3.0.0", "False" }, new[] { "v3.1", "garbage", "False" }, new[] { "3.0.2", "v3.0.1", "True" } })
            Equal(n(c[0], c[1]).ToString(), c[2], "newer(" + c[0] + ", " + c[1] + ")", null);
        Equal(n(null, "3.0.0"), false, "newer(null, 3.0.0)", null);

        Console.WriteLine("== update check: release page rule");
        var urlRule = P.GetMethod("IsAllowedReleaseUrl", SF);
        Func<string, bool> u = s => (bool)urlRule.Invoke(null, new object[] { s });
        foreach (var s in new[] { Page + "v3.1", Page + "v3.0.2", Page + "3.1" }) Check(u(s), "url allowed: " + s, s);
        foreach (var s in new[] { "http://github.com/YusufTahirOrhan/minecraft-server-panel/releases/tag/v3.1", "https://github.com/Other/minecraft-server-panel/releases/tag/v3.1",
            "https://github.com/yusuftahirorhan/minecraft-server-panel/releases/tag/v3.1", "https://github.com/YusufTahirOrhan/other/releases/tag/v3.1",
            "https://github.com.evil.example/YusufTahirOrhan/minecraft-server-panel/releases/tag/v3.1", "https://evil.example/?https://github.com/YusufTahirOrhan/minecraft-server-panel/releases/tag/v3.1",
            Page, Page + "v3.1/../../x", Page + "v3.1?x=1", Page + "v3.1#a", Page + "v3.1\n", Page + "v 3", Page + new string('a', 65),
            "https://github.com/YusufTahirOrhan/minecraft-server-panel/releases/download/v3.1/x.zip", "javascript:alert(1)", "", null })
            Check(!u(s), "url refused: " + (s ?? "null").Replace("\n", "\\n"), s);

        // ---- cache logic (fake fetch)
        Console.WriteLine("== update check: 24-hour cache");
        if (File.Exists(SettingsFile)) File.Delete(SettingsFile);
        if (File.Exists(AppUpdateFile)) File.Delete(AppUpdateFile);
        var t0 = new DateTime(2027, 3, 1, 12, 0, 0, DateTimeKind.Utc);
        fakeCalls = 0;
        fakeAnswer = x => Release("v9.1", "Minecraft Server Panel 9.1", Page + "v9.1");
        ResetDue();
        Check(RunCheck(t0), "no cache, setting missing (= on): a check is made", null);
        Equal(fakeCalls, 1, "one request", null);
        Equal(fakeUrl, "https://api.github.com/repos/YusufTahirOrhan/minecraft-server-panel/releases/latest", "request URL", null);
        var rec = UpdateRecord();
        Check(rec != null && (bool)rec["ok"] && (string)rec["tag"] == "v9.1" && (string)rec["url"] == Page + "v9.1" && (string)rec["checkedAt"] == "2027-03-01T12:00:00Z"
            && (string)rec["name"] == "Minecraft Server Panel 9.1" && rec.Count == 5, "cache file: ok, tag, name, url, checkedAt only", rec);
        Check(!RunCheck(t0.AddHours(1)), "1 h later: no check (in-memory due time)", null);
        ResetDue();
        Check(!RunCheck(t0.AddHours(23).AddMinutes(59)), "23:59 later after a restart: no check (cache time)", null);
        Equal(fakeCalls, 1, "still one request", null);
        ResetDue();
        Check(RunCheck(t0.AddHours(24)), "24 h later: checked again", null);
        Equal(fakeCalls, 2, "two requests", null);
        ResetDue();
        Check(RunCheck(t0.AddDays(-3)), "clock moved back 3 days (cache time in the future): checked again", null);
        Equal(fakeCalls, 3, "three requests", null);

        var y = J(Get("/api/management"));
        var notice = D(y, "appUpdate") as Dictionary<string, object>;
        Check(notice != null && (string)notice["tag"] == "v9.1" && (string)notice["url"] == Page + "v9.1" && (string)notice["name"] == "Minecraft Server Panel 9.1" && (string)notice["current"] == version,
            "GET /api/management: appUpdate notice for v9.1", y);
        Equal(D(y, "values", "updateCheckEnabled"), true, "updateCheckEnabled on by default", y);
        Equal(D(y, "appVersion"), version, "appVersion", y);

        // Failures: logged, recorded as a check (no retry for 24 h), the release known before stays.
        Console.WriteLine("== update check: failures");
        var logBefore = File.Exists(ErrorLog) ? File.ReadAllText(ErrorLog).Length : 0;
        fakeAnswer = x => { throw new WebException("The operation has timed out"); };
        ResetDue();
        Check(RunCheck(t0.AddDays(2)), "network error: counts as a check", null);
        rec = UpdateRecord();
        Check(rec != null && !(bool)rec["ok"] && (string)rec["tag"] == "v9.1" && (string)rec["checkedAt"] == "2027-03-03T12:00:00Z", "network error: ok=false, earlier release kept, time recorded", rec);
        var log = File.Exists(ErrorLog) ? File.ReadAllText(ErrorLog).Substring(logBefore) : "";
        Check(log.Contains("Panel güncellemesi denetlenemedi") && log.Contains("timed out"), "network error: one log line", log);
        Check(D(J(Get("/api/management")), "appUpdate") != null, "network error: the notice stays", null);
        int calls = fakeCalls;
        ResetDue();
        Check(!RunCheck(t0.AddDays(2).AddHours(1)), "after a failure: no retry within 24 h", null);
        Equal(fakeCalls, calls, "no extra request", null);

        foreach (var bad in new[] {
            new[] { "not json", "<html>rate limited</html>" },
            new[] { "pre-release tag", Release("v9.2-beta", "beta", Page + "v9.2-beta") },
            new[] { "other host url", Release("v9.2", "x", "https://evil.example/YusufTahirOrhan/minecraft-server-panel/releases/tag/v9.2") },
            new[] { "missing tag", "{\"name\":\"x\",\"html_url\":\"" + Page + "v9.2\"}" },
            new[] { "array", "[1,2]" } })
        {
            File.Delete(AppUpdateFile);
            fakeAnswer = x => bad[1];
            ResetDue();
            RunCheck(t0.AddDays(10));
            rec = UpdateRecord();
            Check(rec != null && !(bool)rec["ok"] && !rec.ContainsKey("tag") && !rec.ContainsKey("url"), "invalid response (" + bad[0] + "): ok=false, nothing kept", rec);
            Check(D(J(Get("/api/management")), "appUpdate") == null, "invalid response (" + bad[0] + "): no notice", null);
        }

        Console.WriteLine("== update check: notice");
        Func<string, string, string, object> noticeFor = (tag, name, url) =>
        {
            File.WriteAllText(AppUpdateFile, "{\"checkedAt\":\"2027-03-01T12:00:00Z\",\"ok\":true,\"tag\":" + JsonString(tag) + ",\"name\":" + JsonString(name) + ",\"url\":" + JsonString(url) + "}");
            return D(J(Get("/api/management")), "appUpdate");
        };
        Check(noticeFor("v" + version, "same", Page + "v" + version) == null, "same version: no notice", null);
        var parts = version.Split('.');
        Check(noticeFor("v" + parts[0] + "." + parts[1], "same, short tag", Page + "v" + parts[0] + "." + parts[1]) == null, "same version as vX.Y: no notice", null);
        Check(noticeFor("v0.9", "older", Page + "v0.9") == null, "older version: no notice", null);
        Check(noticeFor("v99.0", "hand-edited", "https://evil.example/x") == null, "newer but the file's url is not a release page: no notice", null);
        var nb = noticeFor("v" + parts[0] + "." + parts[1] + "." + (int.Parse(parts[2]) + 1), "", Page + "vX") as Dictionary<string, object>;
        Check(nb != null && (string)nb["name"] == (string)nb["tag"], "patch release, empty name: notice, name = tag", nb);
        nb = noticeFor("v99.0", "Line1\r\nLine2\t" + new string('x', 300), Page + "v99.0") as Dictionary<string, object>;
        var nm = nb == null ? "" : (string)nb["name"];
        Check(nb != null && nm.StartsWith("Line1Line2xxx") && nm.Length <= 101 && !nm.Any(char.IsControl), "name: one line, at most 100 characters (+ …)", nm);

        Console.WriteLine("== update check: setting");
        WriteSettings("{\"UpdateCheckEnabled\":false}");
        Check(D(J(Get("/api/management")), "appUpdate") == null, "setting off: no notice (even with a newer release cached)", null);
        Equal(D(J(Get("/api/management")), "values", "updateCheckEnabled"), false, "setting off: GET shows false", null);
        calls = fakeCalls;
        ResetDue();
        Check(!RunCheck(t0.AddDays(30)), "setting off: no check", null);
        Equal(fakeCalls, calls, "setting off: no request", null);
        foreach (var raw in new[] { "\"false\"", "0", "null", "\"\"", "[]" })
        {
            WriteSettings("{\"UpdateCheckEnabled\":" + raw + "}");
            Equal(D(J(Get("/api/management")), "values", "updateCheckEnabled"), true, "invalid value " + raw + " in the file -> on", null);
        }
        File.Delete(SettingsFile);
        var m = Message(Post("/api/management", "{\"values\":{\"updateCheckEnabled\":false}}"));
        Check(m == "Kaydedildi.", "local POST false: saved (no 'server picks up' text)", m);
        Check((ReadSettings() ?? "").Contains("\"UpdateCheckEnabled\":false"), "file has UpdateCheckEnabled false", ReadSettings());
        Equal(Message(Post("/api/management", "{\"values\":{\"updateCheckEnabled\":\"yes\"}}")), "Geçersiz değer.", "invalid value refused", null);
        var g = new Dictionary<string, object>();
        var v = new Dictionary<string, object>();
        v["updateCheckEnabled"] = true;
        g["values"] = v;
        var r = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { g, false });
        Equal(r["message"], "Güncelleme denetimi yalnızca sunucu bilgisayarından değiştirilebilir.", "phone request refused", r);
        Check((ReadSettings() ?? "").Contains("\"UpdateCheckEnabled\":false"), "setting unchanged after the phone request", ReadSettings());
        m = Message(Post("/api/management", "{\"values\":{\"updateCheckEnabled\":true}}"));
        Check(m == "Kaydedildi.", "local POST true: saved", m);
        Check((ReadSettings() ?? "").Contains("\"UpdateCheckEnabled\":true"), "file has UpdateCheckEnabled true", ReadSettings());
        File.Delete(SettingsFile);
        File.Delete(AppUpdateFile);

        RealFetchTests(version);
        AppSelfUpdateTests(version);
    }

    // Automatic server updates before a start (AutoUpdateEnabled, app\auto-update.ps1 started through the autoUpdateStarter seam: never
    // a real script here). The AutoUpdate lock is held by this process to stand for a running auto-update.ps1.
    static void AutoUpdateTests()
    {
        Console.WriteLine("== automatic updates: setting");
        File.Delete(SettingsFile);
        Equal(D(J(Get("/api/management")), "values", "autoUpdateEnabled"), false, "autoUpdateEnabled off by default", null);
        foreach (var raw in new[] { "\"true\"", "1", "null", "[]" })
        {
            WriteSettings("{\"AutoUpdateEnabled\":" + raw + "}");
            Equal(D(J(Get("/api/management")), "values", "autoUpdateEnabled"), false, "invalid value " + raw + " in the file -> off", null);
        }
        File.Delete(SettingsFile);
        Equal(Message(Post("/api/management", "{\"values\":{\"autoUpdateEnabled\":\"yes\"}}")), "Geçersiz değer.", "invalid value refused", null);
        var g = new Dictionary<string, object>();
        var v = new Dictionary<string, object>();
        v["autoUpdateEnabled"] = true;
        g["values"] = v;
        var r = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { g, false });
        Equal(r["message"], "Otomatik güncelleme yalnızca sunucu bilgisayarından değiştirilebilir.", "phone request refused", r);
        Check(!(ReadSettings() ?? "").Contains("AutoUpdateEnabled"), "nothing written after the phone request", ReadSettings());
        Equal(Message(Post("/api/management", "{\"values\":{\"autoUpdateEnabled\":true}}")), "Kaydedildi.", "local POST true: saved", null);
        Check((ReadSettings() ?? "").Contains("\"AutoUpdateEnabled\":true"), "file has AutoUpdateEnabled true", ReadSettings());
        var st = J(Get("/api/status"));
        Check((bool?)D(st, "autoUpdate", "enabled") == true && (bool?)D(st, "autoUpdate", "running") == false && D(st, "autoUpdate", "last") == null && (bool?)D(st, "updateRunning") == false,
            "status: autoUpdate enabled, not running, no last result", st);

        Console.WriteLine("== automatic updates: idle restart setting");
        Equal(D(J(Get("/api/management")), "values", "autoUpdateRestartEnabled"), false, "autoUpdateRestartEnabled off by default", null);
        Equal(D(J(Get("/api/management")), "values", "autoUpdateRestartMinutes"), 10, "autoUpdateRestartMinutes 10 by default", null);
        foreach (var raw in new[] { "7", "\"30\"", "null", "5.5", "-10" })
        {
            WriteSettings("{\"AutoUpdateEnabled\":true,\"AutoUpdateRestartEnabled\":\"true\",\"AutoUpdateRestartMinutes\":" + raw + "}");
            var vals = D(J(Get("/api/management")), "values") as Dictionary<string, object>;
            Check(vals != null && Equals(vals["autoUpdateRestartMinutes"], 10) && Equals(vals["autoUpdateRestartEnabled"], false), "invalid minutes " + raw + " (and a string for the switch) in the file -> 10, off", vals);
        }
        WriteSettings("{\"AutoUpdateEnabled\":true,\"AutoUpdateRestartMinutes\":5}");
        Equal(D(J(Get("/api/management")), "values", "autoUpdateRestartMinutes"), 5, "5 minutes read from the file", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"autoUpdateRestartMinutes\":7}}")), "Geçersiz değer.", "7 minutes refused", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"autoUpdateRestartEnabled\":1}}")), "Geçersiz değer.", "a number for the switch refused", null);
        foreach (var key in new[] { "autoUpdateRestartEnabled", "autoUpdateRestartMinutes" })
        {
            var pv = new Dictionary<string, object>();
            pv[key] = key == "autoUpdateRestartEnabled" ? (object)true : 30;
            var pg = new Dictionary<string, object>();
            pg["values"] = pv;
            var pr = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { pg, false });
            Equal(pr["message"], "Otomatik güncelleme yalnızca sunucu bilgisayarından değiştirilebilir.", "phone request refused: " + key, pr);
        }
        Check(!(ReadSettings() ?? "").Contains("AutoUpdateRestartEnabled") && (ReadSettings() ?? "").Contains("\"AutoUpdateRestartMinutes\":5"), "nothing written after the phone requests", ReadSettings());
        Equal(Message(Post("/api/management", "{\"values\":{\"autoUpdateRestartEnabled\":true,\"autoUpdateRestartMinutes\":30}}")), "Kaydedildi.", "local POST: saved", null);
        Check((ReadSettings() ?? "").Contains("\"AutoUpdateRestartEnabled\":true") && (ReadSettings() ?? "").Contains("\"AutoUpdateRestartMinutes\":30") && (ReadSettings() ?? "").Contains("\"AutoUpdateEnabled\":true"),
            "file has AutoUpdateRestartEnabled true, 30 minutes; AutoUpdateEnabled kept", ReadSettings());
        st = J(Get("/api/status"));
        Check(D(st, "updatePending") == null && D(st, "updateRestartAt") == null, "status: no pending idle restart while no server manager runs", st);
        var statusPath = Path.Combine(AppDir, "status.json");
        WithServerRunning(() =>
        {
            File.WriteAllText(statusPath, "{\"Status\":\"running\",\"HostPid\":1,\"UpdatePending\":\"1.26.70.3\",\"UpdateRestartAt\":\"2027-03-01T12:10:00\",\"PlayerDetails\":[]}", new UTF8Encoding(false));
            try
            {
                var rs = J(Get("/api/status"));
                Check((string)D(rs, "updatePending") == "1.26.70.3" && (string)D(rs, "updateRestartAt") == "2027-03-01T12:10:00", "status: updatePending / updateRestartAt from status.json while the server manager runs", rs);
            }
            finally { File.Delete(statusPath); }
        });
        WriteSettings("{\"AutoUpdateEnabled\":true}");

        var script = Path.Combine(AppDir, "auto-update.ps1");
        var cancel = Path.Combine(AppDir, "auto-update.cancel");
        var record = Path.Combine(AppDir, "auto-update.json");
        var starterField = P.GetField("autoUpdateStarter", SF);
        var waitField = P.GetField("updateStartWaitSeconds", SF);
        var oldStarter = starterField.GetValue(null);
        var oldWait = waitField.GetValue(null);
        Check(oldStarter != null && ((Delegate)oldStarter).Method.Name == "StartAutoUpdateScript", "the real starter is StartAutoUpdateScript (replaced now)", null);
        var calls = new List<string>();
        bool starterResult = true;
        starterField.SetValue(null, new Func<string, bool>(a => { lock (calls) calls.Add(a); return starterResult; }));
        waitField.SetValue(null, 0);
        try
        {
            Console.WriteLine("== automatic updates: start");
            File.WriteAllText(script, "# stand-in: never run", new UTF8Encoding(true));
            var y = J(Post("/api/start", "{}"));
            Check((bool)D(y, "done") && ((string)D(y, "message")).StartsWith("Önce güncellemeler denetleniyor") && calls.Count == 1 && calls[0] == " -Start",
                "Start with the setting on runs auto-update.ps1 -Start (not the host)", new object[] { y, calls });
            starterResult = false;
            y = J(Post("/api/start", "{}"));
            Check(!(bool)D(y, "done") && (string)D(y, "message") == "Otomatik güncelleme başlatılamadı." && calls.Count == 2, "starter failure reported", y);
            starterResult = true;

            File.WriteAllText(record, "{\"Last\":{\"Time\":\"2027-03-01T12:00:00\",\"Result\":\"failed\",\"Message\":\"x\",\"Old\":\"1.0\",\"New\":\"1.1\"},\"Failures\":{}}", new UTF8Encoding(false));
            Equal(D(J(Get("/api/status")), "autoUpdate", "last", "Result"), "failed", "status: last result from auto-update.json", null);
            File.WriteAllText(record, "[1,2]", new UTF8Encoding(false));
            Check(D(J(Get("/api/status")), "autoUpdate", "last") == null, "status: an invalid auto-update.json gives no last result", null);
            File.Delete(record);

            Console.WriteLine("== automatic updates: while auto-update.ps1 runs");
            bool created;
            using (var m = new Mutex(true, MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.AutoUpdate"), out created))
            {
                try
                {
                    Check(created, "AutoUpdate lock taken by the probe", null);
                    st = J(Get("/api/status"));
                    Check((bool?)D(st, "autoUpdate", "running") == true && (bool?)D(st, "updateRunning") == true, "status: autoUpdate running; updateRunning true (Start and every update guard blocked)", st);
                    var updateJson = Path.Combine(AppDir, "update.json");
                    var hadUpdateJson = File.Exists(updateJson);
                    if (!hadUpdateJson) File.WriteAllText(updateJson, "{\"Status\":\"done\",\"Old\":\"1.0\",\"New\":\"1.1\"}", new UTF8Encoding(false));
                    var u = (Dictionary<string, object>)P.GetMethod("GetUpdateStatus", SF).Invoke(null, null);
                    if (!hadUpdateJson) File.Delete(updateJson);
                    Check(u != null && (bool)u["running"] == false, "the update card's own 'running' stays false (only the Update lock; no stuck progress bar)", u);
                    y = J(Post("/api/start", "{}"));
                    Check((bool)D(y, "done") && ((string)D(y, "message")).StartsWith("Otomatik güncelleme sürüyor") && calls.Count == 2, "Start while it runs: nothing started, told the server opens by itself", y);
                    y = J(Post("/api/update", "{\"upgrade\":false}"));
                    Check(((string)D(y, "message") ?? "").Contains("zaten sürüyor"), "a manual update is refused while it runs", y);
                    y = J(Post("/api/stop", "{}"));
                    Check((bool)D(y, "done") && ((string)D(y, "message")).StartsWith("Bekleyen başlatma iptal edildi") && File.Exists(cancel), "Stop while it runs: the pending start is cancelled (auto-update.cancel written)", y);
                    Check(!Directory.Exists(Path.Combine(AppDir, "commands")) || Directory.GetFiles(Path.Combine(AppDir, "commands")).Length == 0, "no stop command written while no server runs", null);
                }
                finally { m.ReleaseMutex(); }
            }
            File.Delete(cancel);
            Check((bool?)D(J(Get("/api/status")), "autoUpdate", "running") == false, "lock released: not running", null);
        }
        finally
        {
            starterField.SetValue(null, oldStarter);
            waitField.SetValue(null, oldWait);
            File.Delete(script);
            File.Delete(cancel);
            File.Delete(record);
            File.Delete(SettingsFile);
        }
    }

    // The real request function against a loopback server: only a generic User-Agent, no cookies or other identifying headers,
    // redirects not followed, large answers refused.
    static void RealFetchTests(string version)
    {
        Console.WriteLine("== update check: real request function (loopback only)");
        var fetch = P.GetMethod("FetchAppUpdate", SF);
        Func<string, Tuple<string, string>> serve = answer =>
        {
            var l = new TcpListener(IPAddress.Loopback, 0);
            l.Start();
            int port = ((IPEndPoint)l.LocalEndpoint).Port;
            string head = null;
            var t = new Thread(() =>
            {
                try
                {
                    using (var c = l.AcceptTcpClient())
                    {
                        c.ReceiveTimeout = 5000;
                        var ns = c.GetStream();
                        var sb = new StringBuilder();
                        var b = new byte[1];
                        while (!sb.ToString().EndsWith("\r\n\r\n") && ns.Read(b, 0, 1) == 1) sb.Append((char)b[0]);
                        head = sb.ToString();
                        var bytes = Encoding.UTF8.GetBytes(answer);
                        ns.Write(bytes, 0, bytes.Length);
                    }
                }
                catch { }
            });
            t.IsBackground = true;
            t.Start();
            string result;
            try { result = (string)fetch.Invoke(null, new object[] { "http://127.0.0.1:" + port + "/repos/x/releases/latest" }); }
            catch (TargetInvocationException e) { result = "EXCEPTION " + e.InnerException.Message; }
            t.Join(5000);
            l.Stop();
            return Tuple.Create(result, head);
        };
        var body = "{\"tag_name\":\"v3.1\"}";
        var a = serve("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " + body.Length + "\r\nConnection: close\r\n\r\n" + body);
        Equal(a.Item1, body, "200: body returned", a);
        var headers = (a.Item2 ?? "").Split(new[] { "\r\n" }, StringSplitOptions.RemoveEmptyEntries).Skip(1).Select(x => x.Substring(0, x.IndexOf(':')).ToLowerInvariant()).OrderBy(x => x).ToList();
        Check((a.Item2 ?? "").Contains("\r\nUser-Agent: MinecraftServerPanel/" + version + "\r\n"), "User-Agent: MinecraftServerPanel/" + version, a.Item2);
        Check(headers.All(h => new[] { "user-agent", "accept", "host", "connection" }.Contains(h)), "only User-Agent, Accept, Host, Connection headers: " + string.Join(",", headers), a.Item2);
        Check(!(a.Item2 ?? "").Contains(Environment.UserName) && !(a.Item2 ?? "").Contains(Environment.MachineName), "no user or computer name in the request", a.Item2);
        a = serve("HTTP/1.1 302 Found\r\nLocation: https://evil.example/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
        Check(a.Item1.StartsWith("EXCEPTION"), "302: not followed (error)", a.Item1);
        a = serve("HTTP/1.1 404 Not Found\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}");
        Check(a.Item1.StartsWith("EXCEPTION"), "404: error", a.Item1);
        var big = new string(' ', 1100000);
        a = serve("HTTP/1.1 200 OK\r\nContent-Length: " + big.Length + "\r\nConnection: close\r\n\r\n" + big);
        Check(a.Item1.StartsWith("EXCEPTION"), "answer over 1 MB: refused", a.Item1.Length > 80 ? a.Item1.Substring(0, 80) : a.Item1);
    }

    // ---- "Update now" (POST /api/app-update/install): fakes for the release request, the downloads and the updater start.
    static string SelfUpdateVersion = "99.0.0";
    static byte[] ReleaseZip(Action<Dictionary<string, byte[]>> change)
    {
        var files = new Dictionary<string, byte[]>(StringComparer.Ordinal);
        foreach (var f in new[] { "Setup.cmd", "setup.ps1", "Uninstall.cmd", "README.md", "README.tr.md", "PRIVACY.md" }) files[f] = Encoding.UTF8.GetBytes("# " + f);
        foreach (var f in (string[])P.GetField("ReleaseRequiredFiles", SF).GetValue(null)) files["app/" + f.Replace('\\', '/')] = Encoding.UTF8.GetBytes("# " + f);
        files["app/VERSION"] = Encoding.ASCII.GetBytes(SelfUpdateVersion + "\r\n");
        if (change != null) change(files);
        var ms = new MemoryStream();
        using (var z = new ZipArchive(ms, ZipArchiveMode.Create, true))
            foreach (var kv in files)
                using (var s = z.CreateEntry(kv.Key).Open()) s.Write(kv.Value, 0, kv.Value.Length);
        return ms.ToArray();
    }
    static string Hex(byte[] data)
    {
        using (var h = System.Security.Cryptography.SHA256.Create())
            return string.Concat(h.ComputeHash(data).Select(x => x.ToString("x2")));
    }
    const string DownloadPrefix = "https://github.com/YusufTahirOrhan/minecraft-server-panel/releases/download/";
    static string SelfUpdateRelease(string tag, byte[] zip, string digest, Action<Dictionary<string, object>> change)
    {
        var version = tag.TrimStart('v');
        if (version.Split('.').Length == 2) version += ".0";   // v99.0 -> 99.0.0 (the X.Y.Z of app\\VERSION)
        var zipName = "minecraft-server-panel-" + version + ".zip";
        var d = new Dictionary<string, object>();
        d["tag_name"] = tag; d["name"] = "Minecraft Server Panel " + version; d["html_url"] = Page + tag; d["draft"] = false; d["prerelease"] = false;
        var za = new Dictionary<string, object>();
        za["name"] = zipName; za["browser_download_url"] = DownloadPrefix + tag + "/" + zipName; za["size"] = zip.Length;
        if (digest != null) za["digest"] = digest;
        var sa = new Dictionary<string, object>();
        sa["name"] = zipName + ".sha256"; sa["browser_download_url"] = DownloadPrefix + tag + "/" + zipName + ".sha256"; sa["size"] = 100;
        d["assets"] = new object[] { za, sa };
        if (change != null) change(d);
        return new System.Web.Script.Serialization.JavaScriptSerializer().Serialize(d);
    }

    static void AppSelfUpdateTests(string version)
    {
        Console.WriteLine("== update now: download address rule");
        var rule = P.GetMethod("IsAllowedReleaseDownload", SF);
        Func<string, bool> allowed = s => (bool)rule.Invoke(null, new object[] { s });
        foreach (var s in new[] { DownloadPrefix + "v3.4/x.zip", "https://objects.githubusercontent.com/github-production-release-asset/1?x=y", "https://release-assets.githubusercontent.com/github-production-release-asset/1/2?sp=r" })
            Check(allowed(s), "download address allowed: " + s, s);
        foreach (var s in new[] { "http://github.com/x", "https://github.com:8443/x", "https://user@github.com/x", "https://evil.example/x", "https://github.com.evil.example/x", "https://objects.githubusercontent.com.evil.example/x",
            "https://evilgithub.com/x", "https://127.0.0.1/x", "ftp://github.com/x", "github.com/x", "", null })
            Check(!allowed(s), "download address refused: " + (s ?? "null"), s);

        Console.WriteLine("== update now: release layout");
        var layout = P.GetMethod("CheckReleaseLayout", SF);
        Func<byte[], string> check = bytes => { using (var z = new ZipArchive(new MemoryStream(bytes))) return (string)layout.Invoke(null, new object[] { z, SelfUpdateVersion }); };
        Check(check(ReleaseZip(null)) == null, "a make-release layout passes", check(ReleaseZip(null)));
        foreach (var c in new[] {
            Tuple.Create("an exe", (Action<Dictionary<string, byte[]>>)(f => f["app/ServerPanel.exe"] = new byte[] { 1 })),
            Tuple.Create("a dll", (Action<Dictionary<string, byte[]>>)(f => f["app/src/x.dll"] = new byte[] { 1 })),
            Tuple.Create("a json file", (Action<Dictionary<string, byte[]>>)(f => f["app/status.json"] = new byte[] { 1 })),
            Tuple.Create("a .bat", (Action<Dictionary<string, byte[]>>)(f => f["app/run.bat"] = new byte[] { 1 })),
            Tuple.Create("an unknown top-level file", (Action<Dictionary<string, byte[]>>)(f => f["evil.ps1"] = new byte[] { 1 })),
            Tuple.Create("a folder other than app", (Action<Dictionary<string, byte[]>>)(f => f["tools/make-release.ps1"] = new byte[] { 1 })),
            Tuple.Create("a backslash name", (Action<Dictionary<string, byte[]>>)(f => f["app\\x.ps1"] = new byte[] { 1 })),
            Tuple.Create("setup.ps1 missing", (Action<Dictionary<string, byte[]>>)(f => f.Remove("setup.ps1"))),
            Tuple.Create("app/app-update.ps1 missing", (Action<Dictionary<string, byte[]>>)(f => f.Remove("app/app-update.ps1"))),
            Tuple.Create("app/src/ServerPanel.cs missing", (Action<Dictionary<string, byte[]>>)(f => f.Remove("app/src/ServerPanel.cs"))),
            Tuple.Create("another version in app/VERSION", (Action<Dictionary<string, byte[]>>)(f => f["app/VERSION"] = Encoding.ASCII.GetBytes("99.0.1"))) })
        {
            var e = check(ReleaseZip(c.Item2));
            Check(e != null, "layout refused: " + c.Item1, e);
        }

        Console.WriteLine("== update now: install");
        var script = Path.Combine(AppDir, "app-update.ps1");
        var workDir = Path.Combine(AppDir, "app-update");
        var resultFile = Path.Combine(AppDir, "app-update-result.json");
        var downloadField = P.GetField("AppUpdateDownload", SF);
        var starterField = P.GetField("appUpdateStarter", SF);
        var waitField = P.GetField("updateStartWaitSeconds", SF);
        var startedField = P.GetField("appUpdateStarted", SF);
        var oldDownload = downloadField.GetValue(null);
        var oldStarter = starterField.GetValue(null);
        var oldWait = waitField.GetValue(null);
        Check(((Delegate)oldDownload).Method.Name == "DownloadReleaseFile" && ((Delegate)oldStarter).Method.Name == "StartAppUpdateScript", "the real download and starter are DownloadReleaseFile / StartAppUpdateScript (replaced now)", null);
        Check((bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/app-update/install" }), "server computer only: /api/app-update/install", null);
        var served = new Dictionary<string, byte[]>(StringComparer.Ordinal);
        var downloads = new List<string>();
        string downloadError = null;
        downloadField.SetValue(null, (Func<string, long, string, string>)((url, max, dest) =>
        {
            lock (downloads) downloads.Add(url);
            if (downloadError != null) return downloadError;
            byte[] b;
            if (!served.TryGetValue(url, out b)) return "HTTP 404";
            if (b.Length > max) return "too large";
            using (var fs = new FileStream(dest, FileMode.CreateNew)) fs.Write(b, 0, b.Length);
            return null;
        }));
        var starts = new List<string>();
        bool starterResult = true;
        starterField.SetValue(null, (Func<string, bool>)(a => { lock (starts) starts.Add(a); return starterResult; }));
        waitField.SetValue(null, 0);
        File.WriteAllText(script, "# stand-in: never run", new UTF8Encoding(true));
        var tag = "v99.0";
        var zipName = "minecraft-server-panel-99.0.0.zip";
        Action<byte[], string> serve = (zip, shaText) =>
        {
            served.Clear();
            served[DownloadPrefix + tag + "/" + zipName] = zip;
            served[DownloadPrefix + tag + "/" + zipName + ".sha256"] = Encoding.ASCII.GetBytes(shaText);
        };
        Func<string, Dictionary<string, object>> install = t => J(Post("/api/app-update/install", "{\"tag\":" + JsonString(t) + "}"));
        Func<bool> workClean = () => !Directory.Exists(workDir) || (Directory.GetDirectories(workDir, "x_*").Length == 0 && Directory.GetFiles(workDir).Length == 0);
        try
        {
            var good = ReleaseZip(null);
            var goodSha = Hex(good) + "  " + zipName + "\n";
            foreach (var digest in new[] { "sha256:" + Hex(good), null })
            {
                fakeAnswer = u => SelfUpdateRelease(tag, good, digest, null);
                serve(good, goodSha);
                downloads.Clear(); starts.Clear();
                var y = install(tag);
                var args0 = starts.Count == 1 ? starts[0] : "";
                var m = System.Text.RegularExpressions.Regex.Match(args0, "^-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + System.Text.RegularExpressions.Regex.Escape(script)
                    + "\" -SourceFolder \"(" + System.Text.RegularExpressions.Regex.Escape(workDir) + "\\\\x_[0-9a-f]{32})\" -ToVersion 99\\.0\\.0 -FromVersion " + System.Text.RegularExpressions.Regex.Escape(version) + " -PanelProcessId " + Process.GetCurrentProcess().Id + "$");
                Check((bool)D(y, "done") && (bool?)D(y, "restarting") == true && (string)D(y, "to") == "99.0.0" && (string)D(y, "from") == version && m.Success,
                    "install (" + (digest == null ? "no GitHub digest" : "GitHub digest matches") + "): done, restarting, app-update.ps1 started with the unpacked release", new object[] { y, args0 });
                Check(downloads.Count == 2 && downloads[0] == DownloadPrefix + tag + "/" + zipName + ".sha256" && downloads[1] == DownloadPrefix + tag + "/" + zipName, "exactly the two release assets were downloaded (from the fixed address)", downloads);
                var x = m.Success ? m.Groups[1].Value : "";
                Check(m.Success && File.Exists(Path.Combine(x, "setup.ps1")) && File.ReadAllText(Path.Combine(x, @"app\VERSION")).Trim() == "99.0.0" && File.Exists(Path.Combine(x, @"app\app-update.ps1")),
                    "the release is unpacked into app\\app-update\\x_<id>", x);
                Check(Directory.GetFiles(workDir).Length == 0, "the downloaded files are deleted", Directory.GetFiles(workDir));
                var again = install(tag);
                Check(!(bool)D(again, "done") && ((string)D(again, "message")).Contains("zaten sürüyor") && starts.Count == 1, "a second click while the update runs: refused", again);
                startedField.SetValue(null, false);
                if (m.Success) Directory.Delete(x, true);
            }

            Console.WriteLine("== update now: refused");
            Func<Func<string, string>, Action, string, Dictionary<string, object>> refused = (answer, setup, requested) =>
            {
                fakeAnswer = answer;
                serve(good, goodSha);
                downloadError = null;
                if (setup != null) setup();
                downloads.Clear(); starts.Clear();
                return install(requested ?? tag);
            };
            var cases = new List<Tuple<string, Func<string, string>, Action, string, string>> {
                Tuple.Create("another tag requested (the release changed)", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, null)), (Action)null, "v98.0", "değişti"),
                Tuple.Create("not newer", (Func<string, string>)(u => SelfUpdateRelease("v" + version, good, null, null)), (Action)null, "v" + version, "bulunamadı"),
                Tuple.Create("draft", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, d => d["draft"] = true)), (Action)null, (string)null, "bulunamadı"),
                Tuple.Create("prerelease", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, d => d["prerelease"] = true)), (Action)null, (string)null, "bulunamadı"),
                Tuple.Create("pre-release tag", (Func<string, string>)(u => SelfUpdateRelease("v99.0-beta", good, null, null)), (Action)null, "v99.0-beta", "bulunamadı"),
                Tuple.Create("GitHub unreachable", (Func<string, string>)(u => { throw new WebException("timed out"); }), (Action)null, (string)null, "GitHub'a ulaşılamadı"),
                Tuple.Create("no .sha256 asset", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, d => d["assets"] = ((object[])d["assets"]).Take(1).ToArray())), (Action)null, (string)null, "beklenen biçimde değil"),
                Tuple.Create("zip address in another repository", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, d => ((Dictionary<string, object>)((object[])d["assets"])[0])["browser_download_url"] = "https://github.com/Other/minecraft-server-panel/releases/download/v99.0/" + zipName)), (Action)null, (string)null, "beklenen biçimde değil"),
                Tuple.Create("zip address elsewhere", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, d => ((Dictionary<string, object>)((object[])d["assets"])[0])["browser_download_url"] = "https://evil.example/" + zipName)), (Action)null, (string)null, "beklenen biçimde değil"),
                Tuple.Create("zip over 20 MB", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, d => ((Dictionary<string, object>)((object[])d["assets"])[0])["size"] = 21 * 1048576)), (Action)null, (string)null, "beklenen biçimde değil"),
                Tuple.Create("two zip assets with the name", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, d => d["assets"] = ((object[])d["assets"]).Concat(((object[])d["assets"]).Take(1)).ToArray())), (Action)null, (string)null, "beklenen biçimde değil"),
                Tuple.Create("GitHub digest differs", (Func<string, string>)(u => SelfUpdateRelease(tag, good, "sha256:" + new string('0', 64), null)), (Action)null, (string)null, "doğrulanamadı"),
                Tuple.Create("GitHub digest malformed", (Func<string, string>)(u => SelfUpdateRelease(tag, good, "sha256:xyz", null)), (Action)null, (string)null, "geçersiz"),
                Tuple.Create(".sha256 of other content", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, null)), (Action)(() => serve(good, Hex(new byte[] { 1 }) + "  " + zipName + "\n")), (string)null, "doğrulanamadı"),
                Tuple.Create(".sha256 naming another file", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, null)), (Action)(() => serve(good, Hex(good) + "  other.zip\n")), (string)null, "doğrulanamadı"),
                Tuple.Create(".sha256 in upper case", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, null)), (Action)(() => serve(good, Hex(good).ToUpperInvariant() + "  " + zipName + "\n")), (string)null, "doğrulanamadı"),
                Tuple.Create("download fails", (Func<string, string>)(u => SelfUpdateRelease(tag, good, null, null)), (Action)(() => downloadError = "HTTP 503"), (string)null, "HTTP 503"),
                Tuple.Create("release with an exe", (Func<string, string>)(u => SelfUpdateRelease(tag, ReleaseZip(f => f["app/ServerPanel.exe"] = new byte[] { 1 }), null, null)), (Action)(() => { var z = ReleaseZip(f => f["app/ServerPanel.exe"] = new byte[] { 1 }); serve(z, Hex(z) + "  " + zipName + "\n"); }), (string)null, "beklenmeyen bir dosya"),
                Tuple.Create("not a zip", (Func<string, string>)(u => SelfUpdateRelease(tag, new byte[] { 1, 2, 3 }, null, null)), (Action)(() => { var z = new byte[] { 1, 2, 3 }; serve(z, Hex(z) + "  " + zipName + "\n"); }), (string)null, "zip olarak açılamadı"),
            };
            foreach (var c in cases)
            {
                var y = refused(c.Item2, c.Item3, c.Item4);
                var msg = (string)D(y, "message") ?? "";
                Check(!(bool)D(y, "done") && msg.Contains(c.Item5) && starts.Count == 0 && workClean(), "refused: " + c.Item1 + " (nothing started, nothing left)", msg);
            }
            WithServerRunning(() =>
            {
                var y = refused(u => SelfUpdateRelease(tag, good, null, null), null, null);
                Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("sunucuyu kapatın") && starts.Count == 0 && downloads.Count == 0, "refused while the server runs (nothing downloaded)", y);
            });
            bool created;
            using (var lockHeld = new Mutex(true, MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.AppUpdate"), out created))
            {
                try
                {
                    Check(created, "AppUpdate lock taken by the probe", null);
                    var y = refused(u => SelfUpdateRelease(tag, good, null, null), null, null);
                    Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("zaten sürüyor") && downloads.Count == 0, "refused while app-update.ps1 runs", y);
                    var st = J(Get("/api/status"));
                    Check((bool?)D(st, "updateRunning") == true, "status: updateRunning while the panel updates (Start and every update guard blocked)", st);
                    var s = J(Post("/api/start", "{}"));
                    Check(!(bool)D(s, "done"), "Start refused while the panel updates", s);
                }
                finally { lockHeld.ReleaseMutex(); }
            }
            starterResult = false;
            var failedStart = refused(u => SelfUpdateRelease(tag, good, null, null), null, null);
            Check(!(bool)D(failedStart, "done") && starts.Count == 1 && workClean() && !(bool)startedField.GetValue(null), "starter failure: reported, the unpacked release removed", failedStart);
            starterResult = true;
            File.Delete(script);
            var noScript = refused(u => SelfUpdateRelease(tag, good, null, null), null, null);
            Check(!(bool)D(noScript, "done") && ((string)D(noScript, "message")).Contains("app-update.ps1") && downloads.Count == 0, "app-update.ps1 missing: refused before downloading", noScript);

            Console.WriteLine("== update now: result notice");
            Check(D(J(Get("/api/management")), "appUpdateResult") == null, "no result file: appUpdateResult null", null);
            File.WriteAllText(resultFile, "{\"ok\":true,\"from\":\"3.3.1\",\"to\":\"99.0.0\",\"time\":\"2027-03-01T12:00:00\",\"reason\":\"\",\"log\":\"app-update_2027-03-01_12-00-00.log\"}", new UTF8Encoding(false));
            var res = D(J(Get("/api/management")), "appUpdateResult") as Dictionary<string, object>;
            Check(res != null && (bool)res["ok"] && (string)res["to"] == "99.0.0" && (string)res["from"] == "3.3.1" && (string)res["log"] == "app-update_2027-03-01_12-00-00.log" && (string)res["time"] == "2027-03-01T12:00:00", "result file: appUpdateResult ok, from, to, time, log", res);
            File.WriteAllText(resultFile, "{\"ok\":false,\"from\":\"x\",\"to\":\"99.0.0\",\"time\":\"t\",\"reason\":\"" + new string('r', 400) + "\",\"log\":\"..\\\\..\\\\secret.txt\"}", new UTF8Encoding(false));
            res = D(J(Get("/api/management")), "appUpdateResult") as Dictionary<string, object>;
            Check(res != null && !(bool)res["ok"] && (string)res["from"] == "" && (string)res["log"] == "" && ((string)res["reason"]).Length <= 301, "failed result: invalid version and log name dropped, reason shortened", res);
            File.SetLastWriteTimeUtc(resultFile, DateTime.UtcNow.AddDays(-2));
            Check(D(J(Get("/api/management")), "appUpdateResult") == null, "a result older than a day is not shown", null);
            File.WriteAllText(resultFile, "[1]", new UTF8Encoding(false));
            Check(D(J(Get("/api/management")), "appUpdateResult") == null, "an invalid result file is not shown", null);
        }
        finally
        {
            downloadField.SetValue(null, oldDownload);
            starterField.SetValue(null, oldStarter);
            waitField.SetValue(null, oldWait);
            startedField.SetValue(null, false);
            File.Delete(script);
            File.Delete(resultFile);
            if (Directory.Exists(workDir)) Directory.Delete(workDir, true);
        }
        RealDownloadTests();
    }

    // The real download function against a loopback server (the address rule is widened to it; the real rule refuses it).
    static void RealDownloadTests()
    {
        Console.WriteLine("== update now: real download function (loopback only)");
        var l = new TcpListener(IPAddress.Loopback, 0);
        l.Start();
        int port = ((IPEndPoint)l.LocalEndpoint).Port;
        var root = "http://127.0.0.1:" + port;
        int requests = 0;
        var heads = new List<string>();
        var t = new Thread(() =>
        {
            while (true)
            {
                TcpClient c;
                try { c = l.AcceptTcpClient(); } catch { return; }
                try
                {
                    using (c)
                    {
                        Interlocked.Increment(ref requests);
                        c.ReceiveTimeout = 5000;
                        var ns = c.GetStream();
                        var sb = new StringBuilder();
                        var b = new byte[1];
                        while (!sb.ToString().EndsWith("\r\n\r\n") && ns.Read(b, 0, 1) == 1) sb.Append((char)b[0]);
                        var head = sb.ToString();
                        lock (heads) heads.Add(head);
                        var path = head.Split(' ')[1];
                        string answer;
                        if (path == "/ok") answer = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello";
                        else if (path == "/r1") answer = "HTTP/1.1 302 Found\r\nLocation: /r2\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                        else if (path == "/r2") answer = "HTTP/1.1 301 Moved\r\nLocation: " + root + "/ok\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                        else if (path == "/evil") answer = "HTTP/1.1 302 Found\r\nLocation: https://evil.example/x.zip\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                        else if (path == "/loop") answer = "HTTP/1.1 302 Found\r\nLocation: /loop\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                        else if (path == "/big") answer = "HTTP/1.1 200 OK\r\nContent-Length: 2000\r\nConnection: close\r\n\r\n" + new string('x', 2000);
                        else if (path == "/chunked") answer = "HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n" + new string('x', 2000);
                        else answer = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                        var bytes = Encoding.ASCII.GetBytes(answer);
                        ns.Write(bytes, 0, bytes.Length);
                    }
                }
                catch { }
            }
        });
        t.IsBackground = true;
        t.Start();
        var ruleField = P.GetField("releaseDownloadRule", SF);
        var oldRule = ruleField.GetValue(null);
        var download = P.GetMethod("DownloadReleaseFile", SF);
        var dir = Path.Combine(Work, "real-download");
        Directory.CreateDirectory(dir);
        int n = 0;
        Func<string, long, Tuple<string, string>> get = (path, max) =>
        {
            var dest = Path.Combine(dir, "f" + (n++));
            var e = (string)download.Invoke(null, new object[] { root + path, max, dest });
            return Tuple.Create(e, File.Exists(dest) ? File.ReadAllText(dest) : null);
        };
        try
        {
            var r = get("/ok", 1000);
            Check(r.Item1 != null && r.Item1.Contains("Beklenmeyen indirme adresi") && requests == 0, "the real address rule refuses http://127.0.0.1 (no request made)", r.Item1);
            ruleField.SetValue(null, (Func<string, bool>)(u => u.StartsWith(root + "/", StringComparison.Ordinal)));
            r = get("/ok", 1000);
            Check(r.Item1 == null && r.Item2 == "hello", "200: saved", r);
            var h = heads.Count > 0 ? heads[heads.Count - 1] : "";
            Check(h.Contains("\r\nUser-Agent: MinecraftServerPanel/") && !h.Contains(Environment.UserName) && !h.Contains(Environment.MachineName), "generic User-Agent, no user or computer name", h);
            int before = requests;
            r = get("/r1", 1000);
            Check(r.Item1 == null && r.Item2 == "hello" && requests - before == 3, "redirects followed by hand (relative and absolute)", r);
            before = requests;
            r = get("/evil", 1000);
            Check(r.Item1 != null && r.Item1.Contains("Beklenmeyen indirme adresi") && r.Item2 == null && requests - before == 1, "redirect to another host: refused before connecting", r.Item1);
            before = requests;
            r = get("/loop", 1000);
            Check(r.Item1 != null && r.Item1.Contains("Çok fazla yönlendirme") && requests - before == 4, "at most 3 redirects", r.Item1);
            r = get("/big", 1000);
            Check(r.Item1 != null && r.Item1.Contains("beklenenden büyük") && r.Item2 == null, "Content-Length over the limit: refused, nothing saved", r.Item1);
            r = get("/chunked", 1000);
            Check(r.Item1 != null && r.Item1.Contains("beklenenden büyük"), "body over the limit without a length: refused", r.Item1);
            r = get("/missing", 1000);
            Check(r.Item1 == "HTTP 404" && r.Item2 == null, "404: error", r.Item1);
        }
        finally
        {
            ruleField.SetValue(null, oldRule);
            l.Stop();
            try { Directory.Delete(dir, true); } catch { }
        }
    }
}