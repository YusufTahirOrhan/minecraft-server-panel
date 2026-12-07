// World map in the panel (k2 fake install): settings (MinimapEnabled, MinimapIntervalMinutes) and the world key rule shared with
// common.ps1. Part of ProbeFeatures (same listener, same helpers).
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

static partial class ProbeFeatures
{
    static void MinimapSettingsTests()
    {
        Console.WriteLine("== world map: settings");
        if (File.Exists(SettingsFile)) File.Delete(SettingsFile);
        var y = J(Get("/api/management"));
        Equal(D(y, "values", "minimapEnabled"), false, "map off by default", y);
        Equal(D(y, "values", "minimapIntervalMinutes"), 15, "interval 15 minutes by default", y);
        foreach (var raw in new[] { "{\"MinimapEnabled\":\"true\",\"MinimapIntervalMinutes\":7}", "{\"MinimapEnabled\":1,\"MinimapIntervalMinutes\":\"5\"}",
            "{\"MinimapIntervalMinutes\":0}", "{\"MinimapIntervalMinutes\":15.5}", "{\"MinimapIntervalMinutes\":1e30}" })
        {
            WriteSettings(raw);
            var v = J(Get("/api/management"));
            Check(object.Equals(D(v, "values", "minimapEnabled"), false) && object.Equals(D(v, "values", "minimapIntervalMinutes"), 15), "invalid values in the file -> defaults: " + raw, v);
        }
        WriteSettings("{\"MinimapEnabled\":true,\"MinimapIntervalMinutes\":60.0}");
        y = J(Get("/api/management"));
        Check(object.Equals(D(y, "values", "minimapEnabled"), true) && object.Equals(D(y, "values", "minimapIntervalMinutes"), 60), "valid values read (60.0 = 60)", y);
        File.Delete(SettingsFile);
        var m = Message(Post("/api/management", "{\"values\":{\"minimapEnabled\":true,\"minimapIntervalMinutes\":5}}"));
        Check(m == "Kaydedildi." || (m ?? "").StartsWith("Kaydedildi. "), "local POST: saved", m);
        var file = ReadSettings() ?? "";
        Check(file.Contains("\"MinimapEnabled\":true") && file.Contains("\"MinimapIntervalMinutes\":5"), "file has MinimapEnabled true, MinimapIntervalMinutes 5", file);
        foreach (var bad in new[] { "7", "0", "\"15\"", "15.5", "null" })
            Equal(Message(Post("/api/management", "{\"values\":{\"minimapIntervalMinutes\":" + bad + "}}")), "Harita yenileme aralığı geçersiz.", "interval " + bad + " refused", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"minimapEnabled\":\"yes\"}}")), "Geçersiz değer.", "invalid on/off refused", null);
        Check((ReadSettings() ?? "") == file, "refused values change nothing", ReadSettings());
        foreach (var key in new[] { "minimapEnabled", "minimapIntervalMinutes" })
        {
            var g = new Dictionary<string, object>();
            var v = new Dictionary<string, object>();
            v[key] = key == "minimapEnabled" ? (object)false : 30;
            g["values"] = v;
            var r = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { g, false });
            Equal(r["message"], "Dünya haritası ayarları yalnızca sunucu bilgisayarından değiştirilebilir.", "phone request refused: " + key, r);
        }
        Check((ReadSettings() ?? "") == file, "settings unchanged after the phone requests", ReadSettings());
        File.Delete(SettingsFile);
    }
}
