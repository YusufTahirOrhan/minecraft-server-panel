using System;
using System.IO;
using System.Threading;
using System.Windows.Forms;
// Throwaway stand-in for ServerPanel.exe: logs its working directory and arguments next to itself,
// stays alive 3 s (so "already running" checks can see it), then exits. Opens no window, no network.
class Probe {
    [STAThread]
    static int Main(string[] args) {
        string dir = Path.GetDirectoryName(Application.ExecutablePath);
        string log = Path.Combine(dir, "probe-log.txt");
        File.AppendAllText(log, "CWD=" + Environment.CurrentDirectory + "|ARGS=" + string.Join(" ", args) + "|\r\n");
        Thread.Sleep(3000);
        return 0;
    }
}
