// Crash auto-restart through the panel: the CrashRestartEnabled setting (off by default, server computer only) and the
// 'restarting' status with the restart count and the last crash from status.json.
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

static partial class ProbeFeatures
{
    static void CrashRestartTests()
    {
        Console.WriteLine("== crash auto-restart");
        WriteSettings("{}");
        Equal(D(J(Get("/api/management")), "values", "crashRestartEnabled"), false, "crashRestartEnabled off by default", null);
        WriteSettings("{\"CrashRestartEnabled\":\"true\"}");
        Equal(D(J(Get("/api/management")), "values", "crashRestartEnabled"), false, "a string in the file -> off (like common.ps1)", null);
        WriteSettings("{\"CrashRestartEnabled\":1}");
        Equal(D(J(Get("/api/management")), "values", "crashRestartEnabled"), false, "a number in the file -> off", null);
        WriteSettings("{}");
        Equal(Message(Post("/api/management", "{\"values\":{\"crashRestartEnabled\":\"yes\"}}")), "Geçersiz değer.", "an invalid value refused", null);
        var pv = new Dictionary<string, object>();
        pv["crashRestartEnabled"] = true;
        var pg = new Dictionary<string, object>();
        pg["values"] = pv;
        var pr = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { pg, false });
        Equal(pr["message"], "Çökünce yeniden başlatma ayarı yalnızca sunucu bilgisayarından değiştirilebilir.", "phone request refused", pr);
        Check(!(ReadSettings() ?? "").Contains("CrashRestartEnabled"), "nothing written after the phone request", ReadSettings());
        Equal(Message(Post("/api/management", "{\"values\":{\"crashRestartEnabled\":true}}")), "Kaydedildi.", "local POST: saved", null);
        Check((ReadSettings() ?? "").Contains("\"CrashRestartEnabled\":true"), "file has CrashRestartEnabled true", ReadSettings());
        Equal(D(J(Get("/api/management")), "values", "crashRestartEnabled"), true, "read back as on", null);
        WriteSettings("{}");

        var st = J(Get("/api/status"));
        Check(Convert.ToInt32(D(st, "restarts")) == 0 && D(st, "lastCrash") == null, "status: no restarts while no server manager runs", st);
        var statusPath = Path.Combine(AppDir, "status.json");
        WithServerRunning(() =>
        {
            File.WriteAllText(statusPath, "{\"Status\":\"restarting\",\"HostPid\":1,\"Restarts\":2,\"LastCrash\":{\"Time\":\"2026-12-09T10:00:00\",\"ExitCode\":-1073741819},\"PlayerDetails\":[]}", new UTF8Encoding(false));
            try
            {
                var rs = J(Get("/api/status"));
                Check((string)D(rs, "status") == "restarting" && Convert.ToInt32(D(rs, "restarts")) == 2 && Convert.ToInt64(D(rs, "lastCrash", "ExitCode")) == -1073741819 && (string)D(rs, "lastCrash", "Time") == "2026-12-09T10:00:00",
                    "status: restarting, restart count and last crash from status.json", rs);
                File.WriteAllText(statusPath, "{\"Status\":\"starting\",\"HostPid\":1,\"Restarts\":\"x\",\"PlayerDetails\":[]}", new UTF8Encoding(false));
                rs = J(Get("/api/status"));
                Check((string)D(rs, "status") == "starting" && Convert.ToInt32(D(rs, "restarts")) == 0, "status: an invalid restart count reads as 0", rs);
            }
            finally { File.Delete(statusPath); }
        });
    }
}
