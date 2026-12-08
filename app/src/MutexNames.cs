// Minecraft Server Panel - names of the named mutexes (locks shared between the panel, its worker processes and the scripts).
// Test isolation: tests\run-tests.ps1 sets the environment variable MSP_TEST_MUTEX_SUFFIX so that a test run uses its own lock
// names and never takes or sees the locks of a real install on the same computer (for example a panel that is running while the
// tests run). A value of 1 to 16 characters [A-Za-z0-9-] is appended as "." + value to every mutex name; any other value
// (empty, too long, other characters) is ignored. A real install never sets it, so its names stay exactly as they are.
// The same rule is in app\common.ps1, setup.ps1 and app\migrate.ps1 (Get-MutexNameSuffix); the tests check that they agree.
// Compiles on its own: every file that names a mutex (ServerPanel.cs, Minimap.cs, World3D.cs, Cloud.cs) is built with this file.
using System;
using System.Text.RegularExpressions;

namespace MinecraftServerPanel
{
    public static class MutexNames
    {
        public const string SuffixVariable = "MSP_TEST_MUTEX_SUFFIX";
        public const int MaxSuffixLength = 16;
        static readonly string suffix = SuffixOf(Environment.GetEnvironmentVariable(SuffixVariable));

        // "." + value for a valid value, else "" (the names stay unchanged).
        public static string SuffixOf(string value)
        {
            if (value == null || !Regex.IsMatch(value, @"^[A-Za-z0-9-]{1," + MaxSuffixLength + @"}\z", RegexOptions.CultureInvariant)) return "";
            return "." + value;
        }

        // The suffix of this process (read once from the environment at start).
        public static string Suffix { get { return suffix; } }

        // A mutex name as this process uses it: the real name, plus the test suffix if one is set.
        public static string Of(string name) { return name + suffix; }
    }
}
