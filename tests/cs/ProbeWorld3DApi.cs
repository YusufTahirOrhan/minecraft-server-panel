// 3D world view in the panel (k2 fake install): the pack setting (World3DPackPath), GET /api/world3d, GET /api/world3d/atlas.
// Part of ProbeFeatures (same listener, same helpers). The atlas builder process is replaced; no pack is read here.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

static partial class ProbeFeatures
{
    static void World3DSettingsTests()
    {
        Console.WriteLine("== 3D view: pack setting");
        var starts = new List<string>();
        P.GetField("world3dAtlasStarter", SF).SetValue(null, new Func<string, bool>(p => { lock (starts) starts.Add(p); return true; }));
        if (File.Exists(SettingsFile)) File.Delete(SettingsFile);
        var y = J(Get("/api/management"));
        Equal(D(y, "values", "world3dPackPath"), "", "no pack by default", y);
        foreach (var raw in new[] { "{\"World3DPackPath\":5}", "{\"World3DPackPath\":\"relative\\\\pack\"}", "{\"World3DPackPath\":\"\\\\\\\\server\\\\share\"}", "{\"World3DPackPath\":\"C:\\\\a\\\\..\\\\b\"}" })
        {
            WriteSettings(raw);
            Equal(D(J(Get("/api/management")), "values", "world3dPackPath"), "", "invalid value in the file -> none: " + raw, null);
        }
        File.Delete(SettingsFile);
        var pack = Path.Combine(Work, "pack folder");
        Directory.CreateDirectory(pack);
        var m = Message(Post("/api/management", "{\"values\":{\"world3dPackPath\":" + JsonString(pack) + "}}"));
        Check((m ?? "").StartsWith("Kaydedildi.") && m.Contains("Doku atlası hazırlanıyor.") && starts.Count == 1 && starts[0] == pack, "local POST: saved, atlas builder started", m);
        Check((ReadSettings() ?? "").Contains("\"World3DPackPath\":" + JsonString(pack).Replace("\\\\", "\\\\")), "file has World3DPackPath", ReadSettings());
        var zip = Path.Combine(Work, "pack.zip");
        File.WriteAllText(zip, "x");
        m = Message(Post("/api/management", "{\"values\":{\"world3dPackPath\":" + JsonString("\"" + zip + "\"") + "}}"));
        Check((m ?? "").StartsWith("Kaydedildi.") && starts.Count == 2 && starts[1] == zip, "a .zip file (quotes around the path removed) is accepted", m);
        var file = ReadSettings();
        foreach (var bad in new[] { Path.Combine(Work, "missing"), Path.Combine(Work, "x.txt"), "pack", "\\\\server\\share\\pack", "C:\\a\\..\\b" })
        {
            if (bad.EndsWith(".txt")) File.WriteAllText(bad, "x");
            var r = Message(Post("/api/management", "{\"values\":{\"world3dPackPath\":" + JsonString(bad) + "}}"));
            Check(r != null && r.StartsWith("Doku paketi") && !r.StartsWith("Kaydedildi"), "refused: " + bad, r);
        }
        Check(ReadSettings() == file && starts.Count == 2, "refused values change nothing and start nothing", ReadSettings());
        var g = new Dictionary<string, object>();
        var v = new Dictionary<string, object>();
        v["world3dPackPath"] = pack;
        g["values"] = v;
        var pr = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { g, false });
        Equal(pr["message"], "3B görünümün doku paketi yalnızca sunucu bilgisayarından seçilebilir.", "phone request refused", pr);
        m = Message(Post("/api/management", "{\"values\":{\"world3dPackPath\":\"\"}}"));
        Check((m ?? "").StartsWith("Kaydedildi.") && starts.Count == 2 && (ReadSettings() ?? "").Contains("\"World3DPackPath\":\"\""), "empty path: no pack, nothing started", m);
        File.Delete(SettingsFile);
    }

    static void World3DApiTests()
    {
        Console.WriteLine("== 3D view: status and atlas endpoints");
        var starts = new List<string>();
        P.GetField("world3dAtlasStarter", SF).SetValue(null, new Func<string, bool>(p => { lock (starts) starts.Add(p); return true; }));
        P.GetField("world3dAtlasTried", SF).SetValue(null, null);
        var w3 = Path.Combine(AppDir, "world3d");
        if (Directory.Exists(w3)) Directory.Delete(w3, true);
        var pack = Path.Combine(Work, "pack folder");
        Directory.CreateDirectory(pack);
        WriteSettings("{\"MinimapEnabled\":false}");
        var y = J(Get("/api/world3d"));
        Check(object.Equals(y["enabled"], false) && object.Equals(y["packSet"], false) && object.Equals(y["packPath"], "") && y["atlas"] == null && starts.Count == 0,
            "map off, no pack: disabled, no atlas, nothing started", y);
        WriteSettings("{\"MinimapEnabled\":true,\"World3DPackPath\":" + JsonString(pack) + "}");
        y = J(Get("/api/world3d"));
        Check(object.Equals(y["enabled"], true) && object.Equals(y["packSet"], true) && y["atlas"] == null && object.Equals(y["building"], true) && starts.Count == 1,
            "pack set without an atlas: the builder is started once", y);
        J(Get("/api/world3d"));
        Check(starts.Count == 1, "not started again in the same panel run", starts.Count);
        Equal(PhoneCode("GET", "/api/world3d", ""), 401, "phone without a session: /api/world3d 401", null);
        Equal(PhoneCode("GET", "/api/world3d/atlas", "a=0123456789ab"), 401, "phone without a session: atlas 401", null);

        // A failed run for this pack: the reason is shown, not retried by itself.
        Directory.CreateDirectory(w3);
        File.WriteAllText(Path.Combine(w3, "atlas-run.txt"), "pack=" + pack + "\r\nresult=error\r\nerror=no blocks.json found\r\n");
        P.GetField("world3dAtlasTried", SF).SetValue(null, null);
        y = J(Get("/api/world3d"));
        Check(object.Equals(y["error"], "no blocks.json found") && y["atlas"] == null && starts.Count == 1, "failed run: error shown, not restarted", y);

        // A built atlas of this pack.
        var key = "0123456789ab";
        var dir = Path.Combine(Path.Combine(w3, "atlas"), key);
        Directory.CreateDirectory(dir);
        var png = new byte[] { 0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, 9, 9 };
        File.WriteAllBytes(Path.Combine(dir, "atlas.png"), png);
        File.WriteAllText(Path.Combine(dir, "atlas.json"), "{}");
        File.WriteAllText(Path.Combine(w3, "atlas-run.txt"), "count=42\r\nkey=" + key + "\r\nname=Synthetic\r\npack=" + pack.ToUpperInvariant() + "\r\nresult=ok\r\nunresolved=3\r\nversion=1.2.3\r\n");
        y = J(Get("/api/world3d"));
        Check(object.Equals(D(y, "atlas", "key"), key) && object.Equals(D(y, "atlas", "count"), 42) && object.Equals(D(y, "atlas", "unresolved"), 3)
            && object.Equals(D(y, "atlas", "name"), "Synthetic") && y["error"] == null, "atlas of the pack: key, count, unresolved, name", y);
        var bytes = SendBytes(Encoding.ASCII.GetBytes("GET /api/world3d/atlas?a=" + key + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nConnection: close\r\n\r\n"));
        var raw = Encoding.GetEncoding(28591).GetString(bytes);
        Check(Code(raw) == 200 && Header(raw, "Content-Type") == "image/png" && Header(raw, "Cache-Control") == "private, max-age=31536000, immutable" && BodyBytes(bytes).SequenceEqual(png),
            "atlas: 200 image/png, private immutable, the file's bytes", raw.Substring(0, Math.Min(200, raw.Length)));
        Equal(Code(Get("/api/world3d/atlas?a=ba9876543210")), 404, "atlas of another key: 404", null);
        foreach (var q in new[] { "", "a=", "a=0123456789AB", "a=0123456789a", "a=..%5C..%5Cx", "a=0123456789abc" })
            Equal(Code(Get("/api/world3d/atlas?" + q)), 400, "atlas bad key -> 400: " + q, null);
        WriteSettings("{\"MinimapEnabled\":true,\"World3DPackPath\":" + JsonString(Path.Combine(Work, "other")) + "}");
        Equal(Code(Get("/api/world3d/atlas?a=" + key)), 404, "atlas of a pack that is no longer chosen: 404", null);
        File.Delete(SettingsFile);
        Directory.Delete(w3, true);
    }
}
