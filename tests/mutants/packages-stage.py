# Mutants of the package packages/stage: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/stage"

MUTANTS = [
    # Stage.roc: configs and pipelines
    ("Hdr takes rg11b10 without the cap", "Stage.roc", "if (c.caps.rg11b10) Rg11b10Float else Rgba16Float", "Rg11b10Float"),
    ("an image has the format of the surface", "Stage.roc", "Image(_) => Rgba8", "Image(_) => Screen"),
    ("the scale of an image is lost", "Stage.roc", "width: scaled(i.width, scale)", "width: i.width"),
    ("five cascades", "Stage.roc", "count = s.count.min(4)", "count = s.count"),
    ("the atlas is wider than a texture", "Stage.roc", "size: s.size.min(caps.texture_2d // count)", "size: s.size.min(caps.texture_2d)"),
    ("Flat has many samples", "Stage.roc", "if (is_flat or c.samples < 2) 1 else 4", "if (c.samples < 2) 1 else 4"),
    ("a frame buffer that is not whole words", "Stage.roc", "(c.frame_bytes // 4 * 4)", "c.frame_bytes"),
    ("casters use the lit group", "Stage.roc", "bias: { constant: 2, slope: 2 }, group0: view_slots }", "bias: { constant: 2, slope: 2 } }"),
    ("Screen maps tones", "Stage.roc", "late = { ..main, prelude: prelude_of(show_flat) }", "late = main"),
    ("the depth and the resolved texture change places", "Stage.roc", "resolved: if (is_hdr) at(made.textures, 2)", "resolved: if (is_hdr) at(made.textures, 1)"),
    # Stage.roc: a turn
    ("the sun stays for the next turn", "Stage.roc", "live: Bool.False, sun: no_sun, sky: no_sky, dropped: 0 }", "live: Bool.False, dropped: 0 }"),
    ("the dropped rooms add up over turns", "Stage.roc", "sky: no_sky, dropped: 0 },\n\t\t\t# The", "sky: no_sky },\n\t\t\t# The"),
    ("a picture before install", "Stage.roc", "live: now.ready }", "live: Bool.True }"),
    ("a second begin writes again", "Stage.roc", "\t\tif now.live {\n\t\t\t{ now, out, side, draws, keys, spans }\n\t\t} else {\n\t\t\tview =", "\t\tif Bool.False {\n\t\t\t{ now, out, side, draws, keys, spans }\n\t\t} else {\n\t\t\tview ="),
    ("a room is not aligned", "Stage.roc", "start = pad(out, align)", "start = pad(out, 4)"),
    ("a room takes the place of the lit block", "Stage.roc", "if offset + bytes <= room_end(now.cfg) {", "if offset + bytes <= now.cfg.frame_bytes {"),
    ("a dropped room leaves its bytes", "Stage.roc", "kept = done.drop_last(done.len() - before)", "kept = done"),
    ("the contract word of an encoder stays", "Stage.roc", "side.concat(list.drop_first(4))", "side.concat(list)"),
    ("one item too many", "Stage.roc", "i >= max_items", "i > max_items"),
    ("a write of no bytes stays", "Stage.roc", "\tif bytes == 0 {\n\t\tb.drop_last(24)", "\tif Bool.False {\n\t\tb.drop_last(24)"),
    ("a write is not whole words", "Stage.roc", "count = (bytes + 3) // 4 * 4", "count = bytes"),
    # Stage.roc: the camera
    ("a sphere behind the eye is seen", "Stage.roc", "z + radius > v.near and ", ""),
    ("a sphere past far is seen", "Stage.roc", "z - radius < v.far and ", ""),
    ("the radius does not count at the slanted sides", "Stage.roc", "x <= z * v.tan_x + radius * v.sec_x", "x <= z * v.tan_x + radius"),
    ("the radius does not count in a flat view", "Stage.roc", "x <= v.tan_x + radius and", "x <= v.tan_x and"),
    ("Field fills the target", "Stage.roc", "(wide / f.width).min(high / f.height)", "(wide / f.width).max(high / f.height)"),
    ("Plane counts device pixels", "Stage.roc", "p.zoom * size.scale", "p.zoom"),
    ("2D is upside down", "Stage.roc", "Put.vec4(0, -sy, 0, 0)", "Put.vec4(0, sy, 0, 0)"),
    ("z moves a flat picture", "Stage.roc", "Put.vec4(0, 0, 0, 0)", "Put.vec4(0, 0, 1, 0)"),
    ("the depth is not reversed", "Stage.roc", "Put.vec4(0, 0, v.near, 0)", "Put.vec4(0, 0, 0 - v.near, 0)"),
    # Stage.roc: the order
    ("near draws come first", "Stage.roc", "0x7F80_0000 - (if", "0 + (if"),
    ("the keys are not sorted", "Stage.roc", "if (is_rising(keys, 1)) keys else", "if (Bool.True) keys else"),
    ("the heap looks at one child", "Stage.roc", "child = if (left + 1 < n and key_at(keys, left + 1) > key_at(keys, left)) left + 1 else left", "child = left"),
    ("Hdr draws Over in the main pass", "Stage.roc", "phases(rank_opaque, rank_debug)", "phases(rank_opaque, rank_over)"),
    ("Screen has the view of the world", "Stage.roc", "screen_view = 256", "screen_view = 0"),
    ("shadows without a sun that casts", "Stage.roc", "if (sun.casts and view.deep) c.count else 0", "if (view.deep) c.count else 0"),
    ("shadows in a flat view", "Stage.roc", "if (sun.casts and view.deep) c.count else 0", "if (sun.casts) c.count else 0"),
    ("the cascades lie on each other", "Stage.roc", "Put.vec4(i.to_f32() * side, 0, side, side)", "Put.vec4(0, 0, side, side)"),
    ("each cascade has the first view", "Stage.roc", "views_at + view_size.to_u32_wrap() * i", "views_at"),
    ("the depth is stored", "Stage.roc", "flags: drop_colour + drop_depth", "flags: drop_colour"),
    ("one bloom pass only", "Stage.roc", "put_steps(steps, i + 1, view_group)", "put_steps([], i + 1, view_group)"),
    ("the clear colour of Hdr is encoded", "Stage.roc", "one = |x| x * (x * (x * 0.305306 + 0.6821711) + 0.0125229)", "one = |x| x * 1.0"),
    # Lit.roc
    ("the count of cascades is not in the block", "Lit.roc", "Vec3.normalize(sun.toward), c.count.to_f32()", "Vec3.normalize(sun.toward), 0"),
    ("the corners are outside a cascade", "Lit.roc", "Math.sqrt(0.25 + cone.tan_x", "Math.sqrt(0 - 0.75 + cone.tan_x"),
    ("the shadow depth is turned around", "Lit.roc", "q = -0.25 * s", "q = 0.25 * s"),
    ("a sun straight above has no axes", "Lit.roc", "if (z.y.abs() < 0.99)", "if (Bool.True)"),
    ("four cascades have equal splits", "Lit.roc", "c.count == 4 and i == 1", "Bool.False"),
    # PhaseDraws.roc and RoomBytes.roc
    ("a package sets group 0", "PhaseDraws.roc", "index == 0 or index > 3", "index > 3"),
    ("Index32 is 16 bits", "PhaseDraws.roc", "Index32 => 32", "Index32 => 16"),
    ("two gives the words in the other order", "RoomBytes.roc", "x.to_u64().bitwise_or(y.to_u64().shl_wrap(32))", "y.to_u64().bitwise_or(x.to_u64().shl_wrap(32))"),
]
