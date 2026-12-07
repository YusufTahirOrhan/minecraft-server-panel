// Panel update notice (UpdateCheckEnabled, app-update.json): version rules, release page rule, the 24-hour cache, the setting and the
// notice in GET /api/management. The GitHub request is replaced by a fake (AppUpdateFetch) before anything else runs; the real
// request function is only called against a loopback TcpListener started here (never the network).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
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
}
