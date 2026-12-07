// Block model resolver tests (World3D.cs BlockResolver): a hand-made atlas description, table-driven palette entries.
using System;
using System.Collections.Generic;
using System.Linq;
using MinecraftServerPanel.Minimap;
using MinecraftServerPanel.World3D;

static partial class ProbeWorld3D
{
    static partial void AddMoreTests() { Tests.Add(ResolverTests); AddMoreTests2(); }
    static partial void AddMoreTests2();

    internal static BlockState S(string name, params string[] states)
    {
        var b = new BlockState { FullName = "minecraft:" + name, Name = name, States = new SortedDictionary<string, string>(StringComparer.Ordinal) };
        for (int i = 0; i + 1 < states.Length; i += 2) b.States[states[i]] = states[i + 1];
        return b;
    }

    internal static AtlasInfo TestAtlas()
    {
        var a = new AtlasInfo { Key = "0123456789ab", Count = 30 };
        a.Alpha = Enumerable.Repeat('o', 30).ToArray();
        a.Alpha[14] = 'c'; a.Alpha[19] = 't'; a.Alpha[20] = 'c';
        a.Keys["stone"] = new[] { 0, 1, 2, 3, 4, 5, 6 };
        a.Keys["log_side"] = new[] { 7, 8 }; a.Keys["log_top"] = new[] { 9, 10 };
        a.Keys["furnace_front"] = new[] { 11 }; a.Keys["furnace_side"] = new[] { 12 }; a.Keys["furnace_top"] = new[] { 13 };
        a.Keys["glass"] = new[] { 14 }; a.Keys["leaves"] = new[] { 15, 16 }; a.Keys["dp_top"] = new[] { 17, 21 }; a.Keys["dp_bottom"] = new[] { 18, 22 };
        a.Keys["ice"] = new[] { 19 }; a.Keys["odd"] = new[] { 20 }; a.Keys["wool"] = Enumerable.Range(0, 16).Select(i => i + 10).ToArray();
        a.Keys["wheat"] = new[] { 23, 24, 25, 26 }; a.Keys["grass_top"] = new[] { 27 }; a.Keys["grass_side"] = new[] { 28 }; a.Keys["missing"] = new[] { -1 };
        Func<string, string[]> six = k => new[] { k, k, k, k, k, k };
        a.Blocks["stone"] = six("stone");
        a.Blocks["log"] = new[] { "log_top", "log_top", "log_side", "log_side", "log_side", "log_side" };
        a.Blocks["furnace"] = new[] { "furnace_top", "furnace_top", "furnace_side", "furnace_front", "furnace_side", "furnace_side" };
        a.Blocks["glass"] = six("glass"); a.Blocks["leaves"] = six("leaves"); a.Blocks["ice"] = six("ice"); a.Blocks["odd_stone"] = six("odd");
        a.Blocks["double_plant"] = new[] { "dp_top", "dp_bottom", "dp_top", "dp_top", "dp_top", "dp_top" };
        a.Blocks["wool"] = six("wool"); a.Blocks["wheat"] = six("wheat"); a.Blocks["oak_stairs"] = six("stone"); a.Blocks["holey"] = six("missing");
        a.Blocks["grass"] = new[] { "grass_top", "stone", "grass_side", "grass_side", "grass_side", "grass_side" };
        return a;
    }

    static string BlockResolverAlias(string n) { string l; int v; return BlockResolver.Alias(n, out l, out v) ? l : null; }

    static string Tex(BlockModel m) { return string.Join(",", m.Tex.Select(t => t == BlockModel.NoTexture ? "-" : t.ToString())); }

    static void ResolverTests()
    {
        var r = new BlockResolver(TestAtlas());
        Func<BlockState, BlockModel> R = r.Resolve;
        var m = R(S("air"));
        Check(m.Shape == Shape.Invisible && m.Layer == Layer.Invisible, "air: invisible");
        Check(R(S("light_block_7")).Shape == Shape.Invisible && R(S("structure_void")).Shape == Shape.Invisible, "light_block_*, structure_void: invisible");
        m = R(S("stone", "stone_type", "granite"));
        Check(m.Shape == Shape.Cube && m.Layer == Layer.Opaque && (m.Flags & BlockModel.FlagOccludes) != 0 && Tex(m) == "1,1,1,1,1,1", "stone_type=granite: variant 1, opaque occluding cube");
        Check(Tex(R(S("polished_andesite"))) == "6,6,6,6,6,6", "alias polished_andesite -> stone variant 6");
        Check(Tex(R(S("grass_block"))) == "27,0,28,28,28,28", "alias grass_block -> grass (top, bottom, sides)");
        Check(R(S("trip_wire")).Shape == Shape.Thin && R(S("trip_wire")).Height == 1 && R(S("iron_chain")).Shape == Shape.Post, "trip_wire thin, iron_chain post");
        Check(BlockResolverAlias("trip_wire") == "tripWire" && BlockResolverAlias("iron_chain") == "chain" && BlockResolverAlias("sticky_piston_arm_collision") == "stickyPistonArmCollision", "aliases: trip_wire, iron_chain, piston arm collision");
        m = R(S("oak_log", "pillar_axis", "y"));
        Check(Tex(m) == "9,9,7,7,7,7" && ((m.Rot >> 2) & 3) == 0, "alias oak_log -> log, axis y: end on top and bottom");
        m = R(S("log", "old_log_type", "spruce", "pillar_axis", "x"));
        Check(Tex(m) == "8,8,8,8,10,10" && ((m.Rot >> 2) & 3) == 1, "log spruce axis x: end on east/west, axis bits 1");
        m = R(S("log", "old_log_type", "birch", "pillar_axis", "z"));
        Check(Tex(m) == "7,7,9,9,7,7" && ((m.Rot >> 2) & 3) == 2, "log axis z: end on north/south (variant beyond the array -> first)");
        Check(Tex(R(S("furnace"))) == "13,13,12,11,12,12", "furnace without facing: front stays south");
        Check(Tex(R(S("furnace", "minecraft:cardinal_direction", "east"))) == "13,13,12,12,11,12", "furnace cardinal_direction east: front on east");
        Check(Tex(R(S("furnace", "facing_direction", "2"))) == "13,13,11,12,12,12", "furnace facing_direction 2: front on north");
        m = R(S("furnace", "direction", "1"));
        Check(Tex(m) == "13,13,12,12,12,11" && (m.Rot & 3) == 1, "furnace direction 1: front on west, rot 1");
        Check(R(S("glass")).Layer == Layer.Cutout && R(S("leaves", "old_leaf_type", "birch")).Layer == Layer.Cutout, "glass and leaves: cutout");
        Check(R(S("ice")).Layer == Layer.Translucent && R(S("white_stained_glass")).Layer == Layer.Translucent, "ice and stained glass: translucent");
        m = R(S("odd_stone"));
        Check(m.Layer == Layer.Cutout && (m.Flags & BlockModel.FlagOccludes) == 0, "a cube whose texture has cutout alpha: cutout, not occluding");
        m = R(S("oak_stairs", "weirdo_direction", "2", "upside_down_bit", "1"));
        Check(m.Shape == Shape.Stairs && (m.Rot & 3) == 0 && (m.Flags & BlockModel.FlagUpsideDown) != 0 && m.Layer == Layer.Cutout, "stairs weirdo_direction 2 (south), upside down");
        Check((R(S("stone_stairs", "weirdo_direction", "0")).Rot & 3) == 3 && (R(S("stone_stairs", "weirdo_direction", "3")).Rot & 3) == 2, "stairs: weirdo 0 -> east (3), 3 -> north (2)");
        Check(R(S("stone_block_slab", "top_slot_bit", "1")).Shape == Shape.SlabTop && R(S("oak_slab", "minecraft:vertical_half", "bottom")).Shape == Shape.SlabBottom
            && R(S("oak_slab", "minecraft:vertical_half", "top")).Shape == Shape.SlabTop && R(S("oak_double_slab")).Shape == Shape.Cube, "slabs: top, bottom, double = cube");
        m = R(S("snow_layer", "height", "3"));
        Check(m.Shape == Shape.Thin && m.Height == 8, "snow_layer height 3: thin, 8/16");
        Check(R(S("white_carpet")).Shape == Shape.Thin && R(S("white_carpet")).Height == 1 && R(S("rail")).Shape == Shape.Thin && R(S("oak_trapdoor")).Height == 3, "carpet, rail, trapdoor: thin");
        Check(Tex(R(S("double_plant", "double_plant_type", "syringa", "upper_block_bit", "1"))) == "21,21,21,21,21,21"
            && Tex(R(S("double_plant", "double_plant_type", "sunflower", "upper_block_bit", "0"))) == "18,18,18,18,18,18", "double plant: upper/lower texture, variant by type");
        Check(R(S("poppy")).Shape == Shape.Cross && R(S("oak_sapling")).Shape == Shape.Cross && R(S("short_grass")).Shape == Shape.Cross && R(S("brown_mushroom")).Shape == Shape.Cross
            && R(S("brown_mushroom_block")).Shape == Shape.Cube, "plants: cross; mushroom block: cube");
        Check(Tex(R(S("wheat", "growth", "2"))) == "25,25,25,25,25,25" && Tex(R(S("wheat", "growth", "9"))) == "23,23,23,23,23,23", "crops: growth picks the stage (out of range -> first)");
        m = R(S("water", "liquid_depth", "0"));
        Check(m.Shape == Shape.Liquid && m.Layer == Layer.Translucent && m.Colour == MinimapColors.WaterColour, "water: liquid, translucent, water colour");
        m = R(S("lava"));
        Check(m.Shape == Shape.Liquid && m.Layer == Layer.Opaque && (m.Flags & BlockModel.FlagEmissive) != 0, "lava: liquid, opaque, emissive");
        Check(R(S("torch")).Shape == Shape.Torch && R(S("lantern")).Shape == Shape.Torch && R(S("oak_fence")).Shape == Shape.Post && R(S("cobblestone_wall")).Shape == Shape.Post
            && R(S("glass_pane")).Shape == Shape.Post && R(S("iron_bars")).Shape == Shape.Post, "torch/lantern: torch; fence/wall/pane/bars: post");
        Check(R(S("chest")).Shape == Shape.Box && R(S("chest")).Height == 14 && R(S("oak_door")).Shape == Shape.Box && R(S("red_bed")).Height == 9 && R(S("oak_wall_sign")).Shape == Shape.Box,
            "chest/door/bed/sign: box");
        Check(Tex(R(S("wool", "color", "silver"))) == string.Join(",", Enumerable.Repeat("18", 6)) && Tex(R(S("light_gray_wool"))) == string.Join(",", Enumerable.Repeat("18", 6)),
            "wool color=silver and alias light_gray_wool -> variant 8");
        m = R(S("mystery_block"));
        Check(!m.Known && Tex(m) == "-,-,-,-,-,-" && m.Colour == MinimapColors.HashColour("mystery_block") && r.Unknown["mystery_block"] == 1, "unknown block: colour only, counted");
        Check(Tex(R(S("holey"))) == "-,-,-,-,-,-" && R(S("holey")).Known, "known block with a missing texture: no texture");
        Check(object.ReferenceEquals(R(S("stone", "stone_type", "granite")), R(S("stone", "stone_type", "granite"))), "models are cached per name + states");
        var plain = new BlockResolver(null);
        m = plain.Resolve(S("stone"));
        Check(m.Known && Tex(m) == "-,-,-,-,-,-" && m.Colour == 0xFF7D7D7D && m.Layer == Layer.Opaque, "no atlas: flat colour from the map colours");
        Check(plain.Resolve(S("poppy")).Colour == 0xFF5E9D34 && plain.Resolve(S("glass")).Layer == Layer.Cutout, "no atlas: plants green, glass still cutout");
    }
}
