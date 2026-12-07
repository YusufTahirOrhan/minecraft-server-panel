using System;
using System.IO;
using System.Reflection;
using System.Threading;
[assembly: AssemblyVersion("1.21.0.1")]
[assembly: AssemblyFileVersion("1.21.0.1")]
// Throwaway stand-in used by the migration tests, copied as bedrock_server.exe / playitd.exe / SunucuPaneli.exe in scratch
// folders: does nothing but stay alive (so "is it running?" checks can see it) until a sleeper.stop file appears next to it
// or 60 s have passed. No window, no network, no files written. Its FileVersion (1.21.0.1) stands in for a BDS version.
class Sleeper {
    static int Main(string[] args) {
        string stop = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "sleeper.stop");
        for (int i = 0; i < 600; i++) {
            if (File.Exists(stop)) return 0;
            Thread.Sleep(100);
        }
        return 0;
    }
}
