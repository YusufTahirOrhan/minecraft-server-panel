// 3D view areas of a Java world (World3D.cs AreaService reading region files through JavaMap.cs JavaArea): a synthetic region file
// from JavaRegionFixture.cs, read back with the MSW3 reader of ProbeWorld3DArea.cs.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using MinecraftServerPanel.Minimap;
using MinecraftServerPanel.World3D;

static partial class ProbeWorld3D
{
    static partial void AddJavaTests() { Tests.Add(JavaAreaTests); }

    static void WriteJavaWorld(string dir, int surfaceY, int time)
    {
        Directory.CreateDirectory(dir);
        var sections = JavaFixture.Flat(surfaceY, "minecraft:grass_block");
        var top = sections.First(s => s.Y == ((surfaceY + 1) >> 4));
        int k = top.Palette.Count;
        top.Palette.Add(JavaFixture.State("minecraft:oak_stairs", "facing", "north", "half", "bottom", "waterlogged", "true"));
        top.Palette.Add(JavaFixture.State("minecraft:oak_log", "axis", "x"));
        top.Palette.Add("minecraft:grass");
        int y = (surfaceY + 1) & 15;
        top.Set(1, y, 1, k).Set(3, y, 3, k + 1).Set(5, y, 5, k + 2);
        var chunks = new Dictionary<int, byte[]>
        {
            { JavaFixture.Index(0, 0), JavaFixture.Store(JavaFixture.Chunk(0, 0, sections, modernPalette: true), 2) },
            { JavaFixture.Index(1, 0), JavaFixture.Store(JavaFixture.Chunk(1, 0, JavaFixture.Flat(40, "minecraft:stone"), "minecraft:features"), 2) },
            { JavaFixture.Index(2, 0), JavaFixture.Store(JavaFixture.Chunk(2, 0, JavaFixture.Flat(40, "minecraft:stone")), 4) }
        };
        File.WriteAllBytes(JavaFixture.RegionPath(dir, 0, 0), JavaFixture.Region(chunks, time));
    }

    static void JavaAreaTests()
    {
        var dir = Path.Combine(Work, "java-area");
        var s = new AreaService { SnapshotMutex = @"Local\MinecraftServerPanel.Test.World3DJava." + System.Diagnostics.Process.GetCurrentProcess().Id, SnapshotWait = TimeSpan.FromMilliseconds(200) };
        var now = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
        Directory.CreateDirectory(dir);
        Check(!AreaService.IsJava(dir) && AreaService.Generation(dir) == 0 && s.Get(dir, null, null, 0, 0, 320, 64, now).Code == 404, "java area: an empty snapshot folder -> generation 0, 404");
        WriteJavaWorld(dir, 64, 1700000000);
        var g = AreaService.Generation(dir);
        Check(AreaService.IsJava(dir) && g != 0, "java area: region files -> a Java snapshot with a generation");
        var r = s.Get(dir, null, null, 0, 0, 320, 64, now);
        Check(r.Code == 200 && r.Generation == g && r.Stats != null && r.Stats.Skipped == 1, "java area: built (" + r.Code + ", " + r.Error + "); the LZ4 chunk counted as skipped");
        var m = Msw3.Read(AreaFormat.Gunzip(r.Gzip));
        Check(m.At(8, 64, 8) == "grass_block" && m.At(8, 63, 8) == "stone" && m.At(0, -64, 0) == null, "java area: blocks at their height (grass 64, stone below; the window is 64 deep)");
        Check(m.At(1, 65, 1) == "oak_stairs" && m.At(1, 65, 1, true) == "water" && m.At(3, 65, 3) == "oak_log" && m.At(5, 65, 5) == "short_grass", "java area: mapped names, the waterlogged stairs have water in the second layer");
        Check(m.At(20, 40, 4) == null, "java area: an unfinished chunk is left out");
        WriteJavaWorld(dir, 70, 1700000100);
        File.SetLastWriteTimeUtc(JavaFixture.RegionPath(dir, 0, 0), DateTime.UtcNow.AddMinutes(1));
        var r2 = s.Get(dir, null, null, 0, 0, 320, 64, now);
        Check(r2.Code == 200 && r2.Generation != g && !r2.Cached && Msw3.Read(AreaFormat.Gunzip(r2.Gzip)).At(8, 70, 8) == "grass_block", "java area: a changed region file -> new generation, built again");
        var r3 = s.Get(dir, null, null, 5, 5, 320, 64, now);
        Check(r3.Code == 200 && Msw3.Read(AreaFormat.Gunzip(r3.Gzip)).Chunks.All(c => c.Count == 0), "java area: a section without a region file is empty");
    }
}
