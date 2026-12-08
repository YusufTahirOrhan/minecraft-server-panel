// Sync folder detection (app\src\BackupFolders.cs) with a fake IEnv: no registry, environment or drive of this computer is read.
using System;
using System.Collections.Generic;
using System.Linq;
using MinecraftServerPanel.Backup;

static class ProbeBackupFolders
{
    static int good, bad;

    static void Check(bool ok, string name, object detail)
    {
        if (ok) { good++; Console.WriteLine("  ok   " + name); }
        else { bad++; Console.WriteLine("  BAD  " + name + (detail == null ? "" : "  -> " + detail)); }
    }

    sealed class FakeEnv : IEnv
    {
        public Dictionary<string, string> Reg = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, string> Vars = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, string> Files = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> Dirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        public List<DriveEntry> Drives = new List<DriveEntry>();
        public bool Throw;

        public string RegistryValue(bool machine, string key, string name)
        {
            if (Throw) throw new UnauthorizedAccessException("no");
            string v;
            return Reg.TryGetValue((machine ? "HKLM\\" : "HKCU\\") + key + "|" + name, out v) ? v : null;
        }
        public string Variable(string name) { string v; return Vars.TryGetValue(name, out v) ? v : null; }
        public string ReadText(string path) { string v; return Files.TryGetValue(path, out v) ? v : null; }
        public bool DirectoryExists(string path) { return Dirs.Contains(path.TrimEnd('\\')) || Dirs.Contains(path); }
        public string[] Directories(string path)
        {
            var p = path.TrimEnd('\\') + "\\";
            return Dirs.Where(d => d.StartsWith(p, StringComparison.OrdinalIgnoreCase) && d.Length > p.Length && d.IndexOf('\\', p.Length) < 0).ToArray();
        }
        public DriveEntry[] ReadyDrives() { return Drives.ToArray(); }
    }

    static DriveEntry Drive(string root, string label) { var d = new DriveEntry(); d.Root = root; d.Label = label; return d; }

    static string Show(List<SyncFolder> l) { return string.Join(" | ", l.Select(f => f.Kind + "=" + f.Root + (f.Available ? "" : " (missing)")).ToArray()); }

    static int Main()
    {
        Console.WriteLine("--- sync folder detection");
        var e = new FakeEnv();
        Check(SyncFolders.Detect(e).Count == 0, "nothing installed: no folders", null);

        e.Reg[@"HKCU\Software\Microsoft\OneDrive\Accounts\Personal|UserFolder"] = @"C:\Users\u\OneDrive";
        e.Reg[@"HKCU\Software\Microsoft\OneDrive\Accounts\Business1|UserFolder"] = @"C:\Users\u\OneDrive - Contoso";
        e.Reg[@"HKCU\Software\Microsoft\OneDrive\Accounts\Business1|DisplayName"] = "Contoso";
        e.Vars["OneDrive"] = @"C:\Users\u\OneDrive";
        e.Vars["OneDriveConsumer"] = @"C:\Users\u\OneDrive\";
        e.Dirs.Add(@"C:\Users\u\OneDrive");
        var l = SyncFolders.Detect(e);
        Check(l.Count == 2 && l[0].Kind == "oneDrive" && l[0].Root == @"C:\Users\u\OneDrive" && l[0].Available && l[0].Suggested == @"C:\Users\u\OneDrive\Minecraft Server Panel"
            && l[1].Kind == "oneDriveBusiness" && l[1].Label == "OneDrive - Contoso" && !l[1].Available, "OneDrive personal + work account from the registry; environment duplicates removed; missing folder marked", Show(l));

        e = new FakeEnv();
        e.Vars["OneDriveCommercial"] = @"D:\OneDrive - Firm";
        l = SyncFolders.Detect(e);
        Check(l.Count == 1 && l[0].Kind == "oneDriveBusiness" && l[0].Root == @"D:\OneDrive - Firm", "OneDrive work folder from %OneDriveCommercial% when the registry has none", Show(l));
        e.Vars["OneDrive"] = @"\\server\share\OneDrive";
        Check(SyncFolders.Detect(e).Count == 1, "a network path is never offered", Show(SyncFolders.Detect(e)));

        e = new FakeEnv();
        e.Vars["APPDATA"] = @"C:\Users\u\AppData\Roaming";
        e.Vars["LOCALAPPDATA"] = @"C:\Users\u\AppData\Local";
        e.Files[@"C:\Users\u\AppData\Roaming\Dropbox\info.json"] = "{\"personal\":{\"path\":\"C:\\\\Users\\\\u\\\\Dropbox\",\"host\":1,\"is_team\":false,\"subscription_type\":\"Basic\"}}";
        e.Files[@"C:\Users\u\AppData\Local\Dropbox\info.json"] = "{\"business\":{\"path\":\"E:\\\\Dropbox (Firm)\"},\"personal\":{\"path\":\"C:\\\\Users\\\\u\\\\Dropbox\"}}";
        e.Dirs.Add(@"C:\Users\u\Dropbox");
        l = SyncFolders.Detect(e);
        Check(l.Count == 2 && l[0].Kind == "dropbox" && l[0].Root == @"C:\Users\u\Dropbox" && l[1].Kind == "dropboxBusiness" && l[1].Root == @"E:\Dropbox (Firm)", "Dropbox personal and business from info.json in both places (documented)", Show(l));
        e.Files[@"C:\Users\u\AppData\Roaming\Dropbox\info.json"] = "{not json";
        e.Files[@"C:\Users\u\AppData\Local\Dropbox\info.json"] = "[1,2]";
        Check(SyncFolders.Detect(e).Count == 0, "malformed info.json: ignored, no exception", null);

        e = new FakeEnv();
        e.Drives.Add(Drive(@"C:\", "Windows"));
        e.Drives.Add(Drive(@"G:\", "Google Drive"));
        e.Dirs.Add(@"G:\"); e.Dirs.Add(@"G:\My Drive"); e.Dirs.Add(@"G:\.shortcut-targets-by-id"); e.Dirs.Add(@"G:\Other computers");
        l = SyncFolders.Detect(e);
        Check(l.Count == 1 && l[0].Kind == "googleDrive" && l[0].Root == @"G:\My Drive" && l[0].Available, "Google Drive drive (label) -> My Drive", Show(l));
        e.Dirs.Remove(@"G:\My Drive"); e.Dirs.Add("G:\\Drive'\u0131m");
        l = SyncFolders.Detect(e);
        Check(l.Count == 1 && l[0].Root == "G:\\Drive'\u0131m", "Turkish \"My Drive\" name", Show(l));
        e.Dirs.Remove("G:\\Drive'\u0131m"); e.Dirs.Add(@"G:\Mi unidad");
        l = SyncFolders.Detect(e);
        Check(l.Count == 1 && l[0].Root == @"G:\Mi unidad", "an unknown language: the single user folder (system and dot folders ignored)", Show(l));
        e.Dirs.Add(@"G:\Shared drives");
        l = SyncFolders.Detect(e);
        Check(l.Count == 1 && l[0].Root == @"G:\", "several candidates: the drive itself (the user picks a subfolder)", Show(l));

        e = new FakeEnv();
        e.Reg[@"HKLM\Software\Policies\Google\DriveFS|DefaultMountPoint"] = "H";
        e.Dirs.Add(@"H:\"); e.Dirs.Add(@"H:\My Drive");
        l = SyncFolders.Detect(e);
        Check(l.Count == 1 && l[0].Root == @"H:\My Drive", "Google Drive DefaultMountPoint (admin policy, a drive letter)", Show(l));
        e.Reg[@"HKCU\Software\Google\DriveFS|DefaultMountPoint"] = @"K:\";
        Check(SyncFolders.Detect(e).Count == 1, "a configured mount point that does not exist is ignored", Show(SyncFolders.Detect(e)));

        e = new FakeEnv();
        e.Vars["USERPROFILE"] = @"C:\Users\u";
        e.Dirs.Add(@"C:\Users\u\My Drive"); e.Dirs.Add(@"C:\Users\u\iCloudDrive");
        l = SyncFolders.Detect(e);
        Check(l.Count == 2 && l[0].Kind == "googleDrive" && l[0].Root == @"C:\Users\u\My Drive" && l[1].Kind == "iCloud" && l[1].Root == @"C:\Users\u\iCloudDrive", "Google Drive mirror folder and iCloud Drive in the user profile", Show(l));

        e = new FakeEnv();
        e.Throw = true;
        e.Vars["OneDrive"] = @"C:\Users\u\OneDrive";
        l = SyncFolders.Detect(e);
        Check(l.Count == 1 && l[0].Kind == "oneDrive", "registry errors: ignored, the environment still works", Show(l));

        Console.WriteLine("RESULT good=" + good + " bad=" + bad);
        return bad == 0 ? 0 : 1;
    }
}
