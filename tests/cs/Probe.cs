// HTTP probe for the language and power plan settings (v3 port of i18n\csharp\Prob.cs): loads a compiled copy of the panel
// from a fake install (k1\app), makes it listen on a random 127.0.0.x:port (never 19150) and sends requests. Writes only to this folder.
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

static class Probe
{
    const BindingFlags SF = BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.Public;
    static Type P, DI;
    static IPAddress address;
    static int port;
    static int good, bad;
    static string AppDir, SettingsFile;

    // The fake install must live under a test work folder (marked by .msp-test-work, written by tests\test-paths.ps1)
    // and never under a real server folder.
    static bool InsideTestWork(string dir)
    {
        if (dir.IndexOf("mcserver", StringComparison.OrdinalIgnoreCase) >= 0) return false;
        for (var d = new DirectoryInfo(dir); d != null; d = d.Parent)
            if (File.Exists(Path.Combine(d.FullName, ".msp-test-work"))) return true;
        return false;
    }

    static int Main(string[] args)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        var exe = Path.GetFullPath(args[0]);
        AppDir = Path.GetDirectoryName(exe);
        if (!InsideTestWork(AppDir)) { Console.WriteLine("safety: " + AppDir); return 2; }
        SettingsFile = Path.Combine(AppDir, "management-settings.json");
        var A = Assembly.LoadFrom(exe);
        P = A.GetType("ServerPanel.Program", true);
        DI = A.GetType("ServerPanel.Listener", true);
        if (!string.Equals((string)P.GetField("AppDir", SF).GetValue(null), AppDir, StringComparison.OrdinalIgnoreCase)) { Console.WriteLine("safety: path"); return 2; }
        // Never touch %LOCALAPPDATA% or the Startup folder.
        P.GetField("internetDataDir", SF).SetValue(null, Path.Combine(AppDir, "fake-playit"));
        P.GetField("startupShortcut", SF).SetValue(null, Path.Combine(AppDir, "fake.lnk"));
        Setup();
        try { Tests(); }
        catch (Exception e) { bad++; Console.WriteLine("EXCEPTION " + e); }
        Console.WriteLine("RESULT good=" + good + " bad=" + bad);
        return bad == 0 ? 0 : 1;
    }

    static void Setup()
    {
        var rnd = new Random();
        for (int i = 0; i < 20; i++)
        {
            address = IPAddress.Parse("127.0.0." + rnd.Next(40, 250));
            port = rnd.Next(20000, 60000);
            if (port == 19150) continue;
            var d = DI.GetConstructor(new[] { typeof(IPAddress), typeof(IPAddress), typeof(int) }).Invoke(new object[] { address, IPAddress.Parse("127.0.0.1"), port });
            if ((string)DI.GetMethod("Configure").Invoke(d, new object[] { false }) != null) continue;
            var handler = (WaitCallback)Delegate.CreateDelegate(typeof(WaitCallback), P.GetMethod("HandleClient", SF));
            var t = new Thread(() => { try { DI.GetMethod("AcceptLoop").Invoke(d, new object[] { handler }); } catch { } });
            t.IsBackground = true;
            t.Start();
            Console.WriteLine("listener " + address + ":" + port);
            return;
        }
        throw new Exception("could not set up the listener");
    }

    static string Send(string request)
    {
        using (var c = new TcpClient(AddressFamily.InterNetwork))
        {
            c.Connect(address, port);
            c.ReceiveTimeout = 30000;
            var ns = c.GetStream();
            var b = Encoding.UTF8.GetBytes(request);
            ns.Write(b, 0, b.Length);
            var ms = new MemoryStream();
            var t = new byte[8192];
            int n;
            try { while ((n = ns.Read(t, 0, t.Length)) > 0) ms.Write(t, 0, n); } catch (IOException) { }
            return Encoding.UTF8.GetString(ms.ToArray());
        }
    }

    static string Get(string path) { return Send("GET " + path + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nConnection: close\r\n\r\n"); }
    static string Post(string path, string json)
    {
        return Send("POST " + path + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nX-Panel: 1\r\nContent-Type: application/json\r\nContent-Length: "
            + Encoding.UTF8.GetByteCount(json) + "\r\nConnection: close\r\n\r\n" + json);
    }
    static string Body(string y) { int i = y.IndexOf("\r\n\r\n"); return i < 0 ? "" : y.Substring(i + 4); }
    static Dictionary<string, object> J(string y) { return new JavaScriptSerializer().DeserializeObject(Body(y)) as Dictionary<string, object>; }
    static object D(Dictionary<string, object> d, params string[] keys)
    {
        object o = d;
        foreach (var k in keys) { var x = o as Dictionary<string, object>; if (x == null || !x.TryGetValue(k, out o)) return null; }
        return o;
    }
    static void Check(bool condition, string name, object extra)
    {
        if (condition) good++; else bad++;
        Console.WriteLine((condition ? "  ok   " : "  BAD  ") + name + (condition ? "" : "  -> " + (extra is string ? (string)extra : new JavaScriptSerializer().Serialize(extra))));
    }
    static void Equal(object a, object b, string name, object extra) { Check(object.Equals(a, b), name + " [" + a + "]", extra ?? a); }
    static void WriteSettings(string m) { File.WriteAllText(SettingsFile, m, new UTF8Encoding(false)); Thread.Sleep(30); }
    static string ReadSettings() { return File.Exists(SettingsFile) ? File.ReadAllText(SettingsFile) : null; }
    static string Message(string y) { return (string)D(J(y), "message"); }

    const string TrDefault = "Hoş geldin {ad}! Şu an sunucuda {sayi} kişi var.";
    const string EnDefault = "Welcome, {ad}! Players online: {sayi}.";

    static void Tests()
    {
        if (File.Exists(SettingsFile)) File.Delete(SettingsFile);
        Console.WriteLine("== no file: Turkish");
        Equal(D(J(Get("/api/session")), "language"), "tr", "session language tr", null);
        var y = J(Get("/api/management"));
        Equal(D(y, "values", "language"), "tr", "management language tr", y);
        Equal(D(y, "values", "Language"), "tr", "management Language tr", y);
        Equal(D(y, "values", "changePowerPlan"), false, "changePowerPlan false when missing", y);
        Equal(D(y, "values", "ChangePowerPlan"), false, "ChangePowerPlan false when missing", y);
        Equal(D(y, "values", "welcomeText"), TrDefault, "welcome tr default", y);
        Equal(Message(Post("/api/command", "{\"command\":\"\"}")), "Komut boş.", "empty command tr", null);
        var r = Get("/yok");
        Check(r.StartsWith("HTTP/1.1 404") && Body(r) == "Bulunamadı", "404 tr", r);
        Equal(Message(Post("/api/settings", "{\"values\":{\"max-players\":\"99\"}}")), "En fazla oyuncu 1 ile 30 arasında olmalı.", "setting range tr", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"language\":\"EN\"}}")), "Dil \"tr\" ya da \"en\" olmalı.", "language EN rejected (tr)", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"language\":5}}")), "Dil \"tr\" ya da \"en\" olmalı.", "language 5 rejected", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"language\":null}}")), "Dil \"tr\" ya da \"en\" olmalı.", "language null rejected", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"changePowerPlan\":\"evet\"}}")), "Geçersiz değer.", "power plan invalid (tr)", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"xyz\":1}}")), "\"xyz\" panelden değiştirilemez.", "unknown key tr", null);
        Check(!File.Exists(SettingsFile), "rejected requests write no file", ReadSettings());

        Console.WriteLine("== saving autoShutdownMinutes: Language/ChangePowerPlan are not added");
        var m = Message(Post("/api/management", "{\"values\":{\"autoShutdownMinutes\":30}}"));
        Check(m == "Kaydedildi." || m == "Kaydedildi. Sunucu birkaç saniye içinde yeni ayarı kullanır.", "saved tr", m);
        var file = ReadSettings();
        Check(file.Contains("\"AutoShutdownMinutes\":30") && !file.Contains("Language") && !file.Contains("ChangePowerPlan"), "file has no Language/ChangePowerPlan", file);

        Console.WriteLine("== language switches to en");
        r = Post("/api/management", "{\"values\":{\"language\":\"en\"}}");
        m = Message(r);
        Check(m == "Saved." || m == "Saved. The server picks up the new setting in a few seconds.", "save response in the new language", m);
        file = ReadSettings();
        Check(file.Contains("\"Language\":\"en\"") && !file.Contains("ChangePowerPlan") && file.Contains("\"AutoShutdownMinutes\":30"), "file has Language en, others kept", file);
        Equal(D(J(Get("/api/session")), "language"), "en", "session language en", null);
        y = J(Get("/api/management"));
        Equal(D(y, "values", "language"), "en", "management language en", y);
        Equal(D(y, "values", "welcomeText"), EnDefault, "welcome en default", y);
        Equal(Message(Post("/api/command", "{\"command\":\"\"}")), "The command is empty.", "empty command en", null);
        r = Get("/yok");
        Check(r.StartsWith("HTTP/1.1 404") && Body(r) == "Not found", "404 en", r);
        Equal(Message(Post("/api/settings", "{\"values\":{\"max-players\":\"99\"}}")), "Max players must be between 1 and 30.", "setting range en", null);
        Equal(Message(Post("/api/settings", "{\"values\":{\"level-name\":\"x\"}}")), "\"level-name\" can't be changed from the panel.", "setting key en", null);
        Equal(Message(Post("/api/allowlist/add", "{\"name\":\"\"}")), "The player name must be 1 to 32 characters long.", "allowlist name en", null);
        Equal(Message(Post("/api/message", "{\"text\":\"\"}")), "The message is empty.", "empty message en", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"welcomeText\":\"\"}}")), "The welcome message must be 1 to 200 characters long.", "empty welcome en", null);
        Equal(Message(Post("/api/management", "{\"values\":{}}")), "Nothing to change.", "empty values en", null);
        Equal(Message(Post("/api/phone", "{\"pin\":\"12\"}")), "The PIN must be 6 to 10 digits.", "pin en", null);
        Equal(Message(Post("/api/backup/restore", "{\"name\":\"x.zip\",\"world\":\"a\"}")), "Invalid backup name.", "backup name en", null);
        Equal(Message(Post("/api/internet", "{\"on\":\"x\"}")), "Invalid request.", "internet invalid en", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"language\":\"fr\"}}")), "The language must be \"tr\" or \"en\".", "language fr rejected (en)", null);

        Console.WriteLine("== power plan setting");
        m = Message(Post("/api/management", "{\"values\":{\"changePowerPlan\":true}}"));
        Check(m == "Saved." || m == "Saved. The power plan setting takes effect the next time the server starts.", "power plan saved", m);
        file = ReadSettings();
        Check(file.Contains("\"ChangePowerPlan\":true"), "file has ChangePowerPlan true", file);
        y = J(Get("/api/management"));
        Equal(D(y, "values", "changePowerPlan"), true, "changePowerPlan true", y);
        Equal(D(y, "values", "ChangePowerPlan"), true, "ChangePowerPlan true", y);
        m = Message(Post("/api/management", "{\"values\":{\"ChangePowerPlan\":false,\"Language\":\"tr\"}}"));
        Check(m == "Kaydedildi." || m.StartsWith("Kaydedildi. "), "PascalCase keys accepted too; response in Turkish", m);
        file = ReadSettings();
        Check(file.Contains("\"ChangePowerPlan\":false") && file.Contains("\"Language\":\"tr\""), "file has false and tr", file);
        Equal(D(J(Get("/api/management")), "values", "changePowerPlan"), false, "changePowerPlan false", null);

        Console.WriteLine("== scheduled nightly stop setting");
        y = J(Get("/api/management"));
        Equal(D(y, "values", "scheduledStopEnabled"), false, "scheduledStopEnabled off by default", y);
        Equal(D(y, "values", "scheduledStopTime"), "23:00", "scheduledStopTime default 23:00", y);
        Equal(Message(Post("/api/management", "{\"values\":{\"scheduledStopTime\":\"24:00\"}}")), "Planlı kapanış saati SS:DD biçiminde olmalı (örn. 23:00).", "scheduled time 24:00 rejected (tr)", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"scheduledStopTime\":\"7:30\"}}")), "Planlı kapanış saati SS:DD biçiminde olmalı (örn. 23:00).", "scheduled time 7:30 rejected", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"scheduledStopTime\":2300}}")), "Planlı kapanış saati SS:DD biçiminde olmalı (örn. 23:00).", "scheduled time number rejected", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"scheduledStopEnabled\":\"evet\"}}")), "Geçersiz değer.", "scheduled enabled invalid", null);
        Check(!ReadSettings().Contains("\"ScheduledStopEnabled\":true"), "rejected scheduled values not written", ReadSettings());
        m = Message(Post("/api/management", "{\"values\":{\"scheduledStopEnabled\":true,\"scheduledStopTime\":\"01:45\"}}"));
        Check(m == "Kaydedildi." || m.StartsWith("Kaydedildi. "), "scheduled stop saved", m);
        file = ReadSettings();
        Check(file.Contains("\"ScheduledStopEnabled\":true") && file.Contains("\"ScheduledStopTime\":\"01:45\""), "file has ScheduledStopEnabled true and 01:45", file);
        y = J(Get("/api/management"));
        Equal(D(y, "values", "scheduledStopEnabled"), true, "scheduledStopEnabled true", y);
        Equal(D(y, "values", "scheduledStopTime"), "01:45", "scheduledStopTime 01:45", y);
        Check(D(J(Get("/api/status")), "scheduledStop") == null, "status scheduledStop null while no server manager runs", null);
        m = Message(Post("/api/management", "{\"values\":{\"scheduledStopEnabled\":false}}"));
        file = ReadSettings();
        Check(file.Contains("\"ScheduledStopEnabled\":false") && file.Contains("\"ScheduledStopTime\":\"01:45\""), "turned off, time kept", file);

        Console.WriteLine("== file written from outside");
        WriteSettings("{\"Language\":\"en\",\"PinHash\":\"abc\",\"Other\":1,\"WelcomeText\":\"" + TrDefault.Replace("ş", "\\u015f").Replace("Ş", "\\u015e") + "\"}");
        Equal(D(J(Get("/api/session")), "language"), "en", "en written from outside is read at once", null);
        Equal(D(J(Get("/api/management")), "values", "welcomeText"), EnDefault, "stored tr default + en -> en default", null);
        WriteSettings("{\"Language\":\"EN\"}");
        Equal(D(J(Get("/api/session")), "language"), "tr", "EN invalid -> tr", null);
        WriteSettings("{\"language\":\"en\"}");
        Equal(D(J(Get("/api/session")), "language"), "en", "lower-case key language -> en", null);
        WriteSettings("{\"Language\":\"en\",\"WelcomeText\":\"Selam {ad}\"}");
        Equal(D(J(Get("/api/management")), "values", "welcomeText"), "Selam {ad}", "user text kept", null);
        WriteSettings("{bozuk");
        Equal(D(J(Get("/api/session")), "language"), "tr", "corrupt file -> tr", null);
        WriteSettings("{\"Language\":\"en\",\"ChangePowerPlan\":\"true\",\"PinHash\":null}");
        Equal(D(J(Get("/api/management")), "values", "changePowerPlan"), false, "string \"true\" invalid -> false", null);
        Post("/api/management", "{\"values\":{\"welcomeEnabled\":false}}");
        file = ReadSettings();
        Check(file.Contains("\"ChangePowerPlan\":false") && file.Contains("\"Language\":\"en\"") && file.Contains("\"WelcomeEnabled\":false"), "invalid ChangePowerPlan corrected to false on write", file);
        WriteSettings("{\"Language\":\"en\"}");
        Equal(D(J(Get("/api/session")), "language"), "en", "en", null);
        File.Delete(SettingsFile);
        Thread.Sleep(30);
        Equal(D(J(Get("/api/session")), "language"), "tr", "tr after the file is deleted", null);
    }
}
