// Java Edition (Paper) support in the panel: edition setting, status/management fields and (later) the Java endpoints.
// Runs inside ProbeFeatures against the fake install k2 (no Java, no network; only files below the test work folder).
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;

static partial class ProbeFeatures
{
    static void SetEdition(string e) { P.GetField("currentEdition", SF).SetValue(null, e); }
    static string CurrentEdition() { return (string)P.GetField("currentEdition", SF).GetValue(null); }

    // ================================================================ edition setting (commit 1)
    static void JavaSettingsTests()
    {
        Console.WriteLine("--- Java: edition setting");
        var saved = ReadSettings();
        try
        {
            SetEdition("bedrock");
            if (File.Exists(SettingsFile)) File.Delete(SettingsFile);
            var s = J(Get("/api/status"));
            Equal(D(s, "edition"), "bedrock", "status: edition bedrock by default", null);
            var m = J(Get("/api/management"));
            Equal(D(m, "values", "serverEdition"), "bedrock", "management: serverEdition bedrock by default", null);
            Equal(D(m, "values", "javaMemoryMB"), 4096, "management: javaMemoryMB 4096 by default", null);

            WriteSettings("{\"ServerEdition\":\"java\",\"JavaMemoryMB\":3072,\"Language\":\"en\",\"Other\":\"kept\"}");
            m = J(Get("/api/management"));
            Equal(D(m, "values", "serverEdition"), "java", "management: java read from the file", null);
            Equal(D(m, "values", "javaMemoryMB"), 3072, "management: 3072 read from the file", null);
            Equal(D(J(Get("/api/status")), "edition"), "bedrock", "status: the panel's current edition changes only on refresh/switch", null);

            var y = J(Post("/api/management", "{\"values\":{\"javaMemoryMB\":2048}}"));
            Equal(D(y, "done"), true, "POST javaMemoryMB 2048 saved", y);
            var text = ReadSettings();
            Check(text.Contains("\"JavaMemoryMB\":2048") && text.Contains("\"ServerEdition\":\"java\"") && text.Contains("\"Other\":\"kept\""), "round trip: memory written, edition and unknown keys kept", text);
            foreach (var bad in new[] { "5000", "\"4096\"", "null", "-2048", "4096.5", "true" })
            {
                y = J(Post("/api/management", "{\"values\":{\"javaMemoryMB\":" + bad + "}}"));
                Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("memory"), "POST javaMemoryMB " + bad + " refused", y);
            }
            y = J(Post("/api/management", "{\"values\":{\"serverEdition\":\"bedrock\"}}"));
            Check(!(bool)D(y, "done"), "POST serverEdition through /api/management refused (only /api/edition switches)", y);
            Check(ReadSettings().Contains("\"ServerEdition\":\"java\""), "edition unchanged after the refused request", ReadSettings());

            WriteSettings("{\"ServerEdition\":\"Java\",\"JavaMemoryMB\":\"8192\"}");
            m = J(Get("/api/management"));
            Check((string)D(m, "values", "serverEdition") == "bedrock" && (int)D(m, "values", "javaMemoryMB") == 4096, "invalid values in the file -> bedrock / 4096", m);
            WriteSettings("{\"ServerEdition\":5}");
            Equal(D(J(Get("/api/management")), "values", "serverEdition"), "bedrock", "number -> bedrock", null);

            // RefreshEdition: without a server manager the setting decides.
            WriteSettings("{\"ServerEdition\":\"java\"}");
            P.GetMethod("RefreshEdition", SF).Invoke(null, null);
            Equal(CurrentEdition(), "java", "RefreshEdition: setting java -> java", null);
            Equal(D(J(Get("/api/status")), "edition"), "java", "status: edition java after the refresh", null);
            WriteSettings("{}");
            P.GetMethod("RefreshEdition", SF).Invoke(null, null);
            Equal(CurrentEdition(), "bedrock", "RefreshEdition: missing -> bedrock", null);
        }
        finally
        {
            SetEdition("bedrock");
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
        }
    }
}
