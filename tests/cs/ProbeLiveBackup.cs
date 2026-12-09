// Backups while the server runs, through the panel: the RunningBackupHours setting (off by default, numbers only, server computer
// only), "Back up now" (POST /api/backup/now: server computer only, only while the server is ready; writes __BACKUP_NOW__ for the
// server manager), the liveBackup record in the status and the kind of each backup in the list (backup-info.json in the zip).
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;

static partial class ProbeFeatures
{
    static void LiveBackupTests()
    {
        Console.WriteLine("== backups while the server runs");
        WriteSettings("{}");
        Equal(Convert.ToInt32(D(J(Get("/api/management")), "values", "runningBackupHours")), 0, "runningBackupHours off (0) by default", null);
        foreach (var v in new[] { "\"2\"", "true", "3", "1.5", "-1", "null", "[1]" })
        {
            WriteSettings("{\"RunningBackupHours\":" + v + "}");
            Equal(Convert.ToInt32(D(J(Get("/api/management")), "values", "runningBackupHours")), 0, "invalid in the file -> 0 (like common.ps1): " + v, null);
        }
        WriteSettings("{\"RunningBackupHours\":4.0}");
        Equal(Convert.ToInt32(D(J(Get("/api/management")), "values", "runningBackupHours")), 4, "4.0 in the file -> 4", null);
        WriteSettings("{}");
        foreach (var v in new[] { "\"2\"", "3", "true", "1.5", "null" })
            Equal(Message(Post("/api/management", "{\"values\":{\"runningBackupHours\":" + v + "}}")), "Geçersiz değer.", "invalid value refused: " + v, null);
        Check(!(ReadSettings() ?? "").Contains("RunningBackupHours"), "nothing written after the invalid values", ReadSettings());
        var pv = new Dictionary<string, object>();
        pv["runningBackupHours"] = 2;
        var pg = new Dictionary<string, object>();
        pg["values"] = pv;
        var pr = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { pg, false });
        Equal(pr["message"], "Çalışırken yedek ayarı yalnızca sunucu bilgisayarından değiştirilebilir.", "phone request refused", pr);
        Check(!(ReadSettings() ?? "").Contains("RunningBackupHours"), "nothing written after the phone request", ReadSettings());
        foreach (var h in new[] { 1, 2, 4, 6, 0 })
        {
            Equal(Message(Post("/api/management", "{\"values\":{\"runningBackupHours\":" + h + "}}")), "Kaydedildi.", "local POST " + h + ": saved", null);
            Check((ReadSettings() ?? "").Contains("\"RunningBackupHours\":" + h), "file has RunningBackupHours " + h, ReadSettings());
            Equal(Convert.ToInt32(D(J(Get("/api/management")), "values", "runningBackupHours")), h, "read back as " + h, null);
        }
        WriteSettings("{}");

        // Back up now
        Check((bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/backup/now" }), "server computer only: /api/backup/now", null);
        var commands = Path.Combine(AppDir, "commands");
        Func<int> backupNowFiles = () => !Directory.Exists(commands) ? 0
            : Directory.GetFiles(commands, "*.cmd.txt").Count(f => File.ReadAllText(f).Trim() == "__BACKUP_NOW__");
        var r = J(Post("/api/backup/now", "{}"));
        Check(!(bool)D(r, "done") && (string)D(r, "message") == "Sunucu çalışmıyor." && backupNowFiles() == 0, "server off: refused, no command written", r);
        var st = J(Get("/api/status"));
        Check(st.ContainsKey("liveBackup") && D(st, "liveBackup") == null, "status: liveBackup null while no server manager runs", st);
        var statusPath = Path.Combine(AppDir, "status.json");
        WithServerRunning(() =>
        {
            try
            {
                File.WriteAllText(statusPath, "{\"Status\":\"starting\",\"HostPid\":1,\"PlayerDetails\":[]}", new UTF8Encoding(false));
                r = J(Post("/api/backup/now", "{}"));
                Check(!(bool)D(r, "done") && backupNowFiles() == 0, "server starting: refused", r);
                File.WriteAllText(statusPath, "{\"Status\":\"running\",\"HostPid\":1,\"PlayerDetails\":[],\"LiveBackup\":{\"State\":\"holding\",\"Next\":null,\"Last\":null,\"LastOk\":null,\"LastMessage\":null,\"Locked\":false}}", new UTF8Encoding(false));
                r = J(Post("/api/backup/now", "{}"));
                Check(!(bool)D(r, "done") && (string)D(r, "message") == "Bir yedek zaten alınıyor." && backupNowFiles() == 0, "a backup in progress: refused", r);
                var rs = J(Get("/api/status"));
                Check((string)D(rs, "liveBackup", "State") == "holding" && (bool)D(rs, "liveBackup", "Locked") == false, "status: liveBackup from status.json", rs);
                File.WriteAllText(statusPath, "{\"Status\":\"running\",\"HostPid\":1,\"PlayerDetails\":[],\"LiveBackup\":{\"State\":null,\"Next\":\"2026-12-09T14:00:00\",\"Last\":\"2026-12-09T12:00:00\",\"LastOk\":true,\"LastMessage\":null,\"Locked\":false}}", new UTF8Encoding(false));
                rs = J(Get("/api/status"));
                Check((string)D(rs, "liveBackup", "Next") == "2026-12-09T14:00:00" && (bool)D(rs, "liveBackup", "LastOk"), "status: next time and last result", rs);
                r = J(Post("/api/backup/now", "{}"));
                Check((bool)D(r, "done") && backupNowFiles() == 1, "server ready: __BACKUP_NOW__ written for the server manager", r);
                File.WriteAllText(statusPath, "{\"Status\":\"running\",\"HostPid\":1,\"PlayerDetails\":[],\"LiveBackup\":\"x\"}", new UTF8Encoding(false));
                rs = J(Get("/api/status"));
                Check(D(rs, "liveBackup") == null, "status: an invalid liveBackup reads as null", rs);
            }
            finally
            {
                File.Delete(statusPath);
                if (Directory.Exists(commands)) foreach (var f in Directory.GetFiles(commands, "*.cmd.txt")) File.Delete(f);
            }
        });

        // The kind of each backup in the list
        var backups = Path.Combine(BedrockDir, "backups");
        Directory.CreateDirectory(backups);
        var made = new List<string>();
        Action<string, string> zip = (name, info) =>
        {
            var p = Path.Combine(backups, name);
            using (var z = ZipFile.Open(p, ZipArchiveMode.Create))
            {
                using (var w = new StreamWriter(z.CreateEntry("worlds/K/level.dat").Open())) w.Write("x");
                if (info != null) using (var w = new StreamWriter(z.CreateEntry("backup-info.json").Open())) w.Write(info);
            }
            made.Add(p);
        };
        try
        {
            zip("backup_2031-03-01_10-00-00.zip", null);
            zip("backup_2031-03-01_11-00-00.zip", "{\"Kind\":\"running\",\"Edition\":\"bedrock\",\"Time\":\"2031-03-01T11:00:00\"}");
            zip("backup_2031-03-01_12-00-00.zip", "{\"Kind\":\"crash\"}");
            zip("backup_2031-03-01_13-00-00.zip", "{\"Kind\":\"other\"}");
            zip("backup_2031-03-01_14-00-00.zip", "not json");
            var list = (D(J(Get("/api/backups")), "backups") as object[] ?? new object[0]).Cast<Dictionary<string, object>>().ToList();
            Func<string, string> kindOf = n => list.Where(x => (string)x["name"] == n).Select(x => (string)x["kind"]).FirstOrDefault();
            Check(kindOf("backup_2031-03-01_10-00-00.zip") == "stop" && kindOf("backup_2031-03-01_11-00-00.zip") == "running" && kindOf("backup_2031-03-01_12-00-00.zip") == "crash"
                && kindOf("backup_2031-03-01_13-00-00.zip") == "stop" && kindOf("backup_2031-03-01_14-00-00.zip") == "stop",
                "backups: kind from backup-info.json (stop when missing, unknown or unreadable)", list);
        }
        finally { foreach (var p in made) File.Delete(p); }
    }
}
