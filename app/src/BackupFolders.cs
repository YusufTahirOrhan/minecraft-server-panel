// Backup folders: finds the folders of cloud sync apps on this computer (OneDrive, Google Drive for desktop, Dropbox, iCloud for
// Windows) so the panel can offer them as backup folders. Only reads the registry, environment variables, two small JSON files and
// folder names; never writes anything. The paths come from client behaviour that is mostly not documented (only Dropbox's info.json
// is), so the panel always shows the path and the user ticks it. Compiles on its own (tests use a fake IEnv).
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Web.Script.Serialization;
using Microsoft.Win32;

namespace MinecraftServerPanel.Backup
{
    // What detection reads; tests replace it.
    public interface IEnv
    {
        // HKEY_CURRENT_USER (machine = false) or HKEY_LOCAL_MACHINE value as text; null if missing.
        string RegistryValue(bool machine, string key, string name);
        string Variable(string name);
        string ReadText(string path);           // null if missing or unreadable
        bool DirectoryExists(string path);
        string[] Directories(string path);      // full paths of the subfolders; empty if unreadable
        DriveEntry[] ReadyDrives();
    }

    public sealed class DriveEntry
    {
        public string Root;    // e.g. G:\
        public string Label;   // volume label
    }

    public sealed class SyncFolder
    {
        public string Kind;        // oneDrive | oneDriveBusiness | dropbox | dropboxBusiness | googleDrive | iCloud
        public string Label;       // e.g. "OneDrive - Contoso" (shown with the path)
        public string Root;        // the sync folder
        public string Suggested;   // Root\Minecraft Server Panel (created when the user ticks it)
        public bool Available;     // Root exists right now
    }

    public static class SyncFolders
    {
        public const string SubfolderName = "Minecraft Server Panel";
        // Known names of Google Drive's "My Drive" folder (English and Turkish; other languages: the single subfolder of the drive).
        static readonly string[] MyDriveNames = { "My Drive", "Drive'\u0131m" };

        public static List<SyncFolder> Detect(IEnv env)
        {
            var list = new List<SyncFolder>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            Action<string, string, string> add = (kind, label, root) =>
            {
                if (string.IsNullOrEmpty(root)) return;
                root = root.Trim();
                if (root.Length < 3 || root[1] != ':' || root[2] != '\\') return;   // drive-letter paths only (the backup folder rule)
                var key = root.TrimEnd('\\');
                if (key.Length == 2) key += "\\";
                if (!seen.Add(key)) return;
                var f = new SyncFolder();
                f.Kind = kind;
                f.Label = label;
                f.Root = key;
                f.Suggested = Path.Combine(key, SubfolderName);
                bool exists = false;
                try { exists = env.DirectoryExists(key); } catch { }
                f.Available = exists;
                list.Add(f);
            };
            const string oneDrive = @"Software\Microsoft\OneDrive\Accounts\";

            // OneDrive (personal, then work or school accounts Business1..9); environment variables as a fallback.
            add("oneDrive", "OneDrive", Safe(() => env.RegistryValue(false, oneDrive + "Personal", "UserFolder")));
            bool business = false;
            for (int i = 1; i <= 9; i++)
            {
                var folder = Safe(() => env.RegistryValue(false, oneDrive + "Business" + i, "UserFolder"));
                if (string.IsNullOrEmpty(folder)) continue;
                var name = Safe(() => env.RegistryValue(false, oneDrive + "Business" + i, "DisplayName"));
                add("oneDriveBusiness", string.IsNullOrEmpty(name) ? "OneDrive" : "OneDrive - " + name, folder);
                business = true;
            }
            add("oneDrive", "OneDrive", Safe(() => env.Variable("OneDriveConsumer")));
            if (!business) add("oneDriveBusiness", "OneDrive", Safe(() => env.Variable("OneDriveCommercial")));
            if (!list.Any(x => x.Kind.StartsWith("oneDrive", StringComparison.Ordinal))) add("oneDrive", "OneDrive", Safe(() => env.Variable("OneDrive")));

            // Dropbox: info.json in %APPDATA%\Dropbox or %LOCALAPPDATA%\Dropbox (documented by Dropbox).
            foreach (var baseVar in new[] { "APPDATA", "LOCALAPPDATA" })
            {
                var dir = Safe(() => env.Variable(baseVar));
                if (string.IsNullOrEmpty(dir)) continue;
                var text = Safe(() => env.ReadText(Path.Combine(Path.Combine(dir, "Dropbox"), "info.json")));
                if (string.IsNullOrEmpty(text)) continue;
                Dictionary<string, object> info = null;
                try { info = new JavaScriptSerializer().DeserializeObject(text) as Dictionary<string, object>; } catch { }
                if (info == null) continue;
                foreach (var part in new[] { "personal", "business" })
                {
                    object o;
                    var d = info.TryGetValue(part, out o) ? o as Dictionary<string, object> : null;
                    object p;
                    var path = d != null && d.TryGetValue("path", out p) ? p as string : null;
                    add(part == "personal" ? "dropbox" : "dropboxBusiness", part == "personal" ? "Dropbox" : "Dropbox (business)", path);
                }
            }

            // Google Drive for desktop: a drive labelled "Google Drive" (stream mode), the configured mount point, or mirrored folders.
            var drives = new DriveEntry[0];
            try { drives = env.ReadyDrives() ?? new DriveEntry[0]; } catch { }
            foreach (var d in drives)
                if (d != null && string.Equals((d.Label ?? "").Trim(), "Google Drive", StringComparison.OrdinalIgnoreCase))
                    add("googleDrive", "Google Drive", MyDrive(env, d.Root));
            foreach (var machine in new[] { false, true })
            {
                var mount = Safe(() => env.RegistryValue(machine, machine ? @"Software\Policies\Google\DriveFS" : @"Software\Google\DriveFS", "DefaultMountPoint"));
                if (string.IsNullOrEmpty(mount)) continue;
                mount = mount.Trim();
                if (mount.Length == 1 || (mount.Length == 2 && mount[1] == ':')) mount = mount.Substring(0, 1) + ":\\";
                if (mount.Length >= 3 && mount[1] == ':' && mount[2] == '\\' && Exists(env, mount)) add("googleDrive", "Google Drive", MyDrive(env, mount));
            }
            var profile = Safe(() => env.Variable("USERPROFILE"));
            if (!string.IsNullOrEmpty(profile))
            {
                foreach (var n in MyDriveNames)
                {
                    var p = Path.Combine(profile, n);
                    if (Exists(env, p)) add("googleDrive", "Google Drive", p);
                }
                // iCloud for Windows (default folder).
                var icloud = Path.Combine(profile, "iCloudDrive");
                if (Exists(env, icloud)) add("iCloud", "iCloud Drive", icloud);
            }
            return list;
        }

        // "My Drive" inside a Google Drive drive: a known name, otherwise the single subfolder that is not a system folder, otherwise
        // the drive itself.
        static string MyDrive(IEnv env, string root)
        {
            if (string.IsNullOrEmpty(root)) return null;
            foreach (var n in MyDriveNames)
            {
                var p = Path.Combine(root, n);
                if (Exists(env, p)) return p;
            }
            string[] subs = new string[0];
            try { subs = env.Directories(root) ?? new string[0]; } catch { }
            var user = subs.Where(s =>
            {
                var n = Path.GetFileName(s.TrimEnd('\\'));
                return !n.StartsWith(".", StringComparison.Ordinal) && !n.StartsWith("$", StringComparison.Ordinal)
                    && !string.Equals(n, "System Volume Information", StringComparison.OrdinalIgnoreCase)
                    && !string.Equals(n, "Other computers", StringComparison.OrdinalIgnoreCase);
            }).ToList();
            return user.Count == 1 ? user[0] : root;
        }

        static bool Exists(IEnv env, string path) { try { return env.DirectoryExists(path); } catch { return false; } }

        static string Safe(Func<string> f) { try { return f(); } catch { return null; } }
    }

    // The real computer: registry, environment, files and drives (no waiting for slow drives: only ready drives are listed).
    public sealed class RealEnv : IEnv
    {
        public string RegistryValue(bool machine, string key, string name)
        {
            using (var k = (machine ? Registry.LocalMachine : Registry.CurrentUser).OpenSubKey(key, false))
            {
                var v = k == null ? null : k.GetValue(name);
                return v == null ? null : Convert.ToString(v);
            }
        }

        public string Variable(string name) { return Environment.GetEnvironmentVariable(name); }

        public string ReadText(string path)
        {
            try
            {
                var info = new FileInfo(path);
                if (!info.Exists || info.Length > 65536) return null;
                return File.ReadAllText(path);
            }
            catch { return null; }
        }

        public bool DirectoryExists(string path) { return Directory.Exists(path); }

        public string[] Directories(string path) { try { return Directory.GetDirectories(path); } catch { return new string[0]; } }

        public DriveEntry[] ReadyDrives()
        {
            var list = new List<DriveEntry>();
            foreach (var d in DriveInfo.GetDrives())
            {
                try
                {
                    if (d.DriveType == DriveType.Network || d.DriveType == DriveType.CDRom || !d.IsReady) continue;
                    var e = new DriveEntry();
                    e.Root = d.RootDirectory.FullName;
                    e.Label = d.VolumeLabel;
                    list.Add(e);
                }
                catch { }
            }
            return list.ToArray();
        }
    }
}
