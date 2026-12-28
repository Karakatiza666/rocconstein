# Mutants of the package packages/draw: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/draw"

MUTANTS = [
    # Pen.roc: sprites
    ("a sprite ignores its angle", "Pen.roc", "{ x: at.x, y: at.y, z: 0 }, at.angle, flag_world)\n\n\t## A sprite that", "{ x: at.x, y: at.y, z: 0 }, 0, flag_world)\n\n\t## A sprite that"),
    ("glow covers", "Pen.roc", "flag_world + flag_add)", "flag_world)"),
    ("a sprite in 3D is flat", "Pen.roc", "{ x: at.x, y: at.y, z: at.z }, 0, flag_world)", "{ x: at.x, y: at.y, z: 0 }, 0, flag_world)"),
    ("a turn goes past 16 bits", "Pen.roc", ".to_i64_wrap().to_u32_wrap().bitwise_and(0xFFFF)", ".to_i64_wrap().to_u32_wrap()"),
    ("a sprite does not count", "Pen.roc", "s.h, s.tint, turn), left: left - 1", "s.h, s.tint, turn), left"),
    ("the last sprite is lost", "Pen.roc", "{ out, left, book } = pen\n\tif left == 0 {", "{ out, left, book } = pen\n\tif left <= 1 {"),
    # Pen.roc: texts
    ("a text past the end", "Pen.roc", "if run.count > left {", "if Bool.False {"),
    ("a text does not count", "Pen.roc", "run.first + run.count), left: left - run.count, book", "run.first + run.count), left, book"),
    ("a number past the end", "Pen.roc", "if digits.count > left {", "if Bool.False {"),
    ("a text with a number past the end", "Pen.roc", "if run.count + digits.count > left {", "if run.count > left {"),
    ("a text with a number does not count the number", "Pen.roc", "left: left - run.count - digits.count", "left: left - run.count"),
    ("a number has no width in a text", "Pen.roc", "aligned(style.align, run.width + digits.width)", "aligned(style.align, run.width)"),
    ("the text after a number lies under it", "Pen.roc", "entries(middle, book, line, x + digits.width, split", "entries(middle, book, line, x, split"),
    ("the number is at the end", "Pen.roc", "x + run.at + digits.width", "x + run.width + digits.width"),
    ("a label does not count", "Pen.roc", "style.size, style.colour, 0), left: left - 1", "style.size, style.colour, 0), left"),
    ("a label in the middle starts there", "Pen.roc", "Middle => flag_middle", "Middle => 0"),
    ("a label at the end starts there", "Pen.roc", "End => flag_end", "End => 0"),
    ("a string counts what has no ink", "Pen.roc", "inked = glyphs.count_if(|g| cell_of(g) != 0)", "inked = glyphs.count_if(|_| True)"),
    ("a string past the end", "Pen.roc", "if inked > left {", "if Bool.False {"),
    ("Px and World are the same", "Pen.roc", "World => flag_world", "World => 0"),
    ("a glyph is a sprite", "Pen.roc", "flag_glyph + unit + style", "unit + style"),
    ("the ink is lost", "Pen.roc", " + style.ink.index() * 65536", ""),
    ("Middle aligns the start", "Pen.roc", "Middle => 0 - width // 2", "Middle => 0"),
    ("End aligns the middle", "Pen.roc", "End => 0 - width", "End => 0 - width // 2"),
    ("a space has a record", "Pen.roc", "if (cell == 0) out else put(out, line.at", "if (cell == 70000) out else put(out, line.at"),
    # Pen.roc: numbers
    ("the smallest number overflows", "Pen.roc", "if (f.value < 0) (0.U64).minus_wrap(f.value.to_u64_wrap()) else f.value.to_u64_wrap()", "f.value.abs().to_u64_wrap()"),
    ("decimals without a limit", "Pen.roc", "f.decimals.min(19)", "f.decimals"),
    ("no zero before the point", "Pen.roc", ".max(decimals + 1)", ".max(decimals)"),
    ("a plus on zero", "Pen.roc", "f.plus and f.value > 0", "f.plus and f.value >= 0"),
    ("a plus without a wish", "Pen.roc", "f.plus and f.value > 0", "f.value > 0"),
    ("the sign has no width", "Pen.roc", " + way(sign) + way(point), font }", " + way(point), font }"),
    ("nine digits at most", "Pen.roc", "if (value < 10) n", "if (value < 10 or n == 9) n"),
    ("the point is one digit off", "Pen.roc", "i + 1 == d.decimals", "i == d.decimals"),
    ("the point takes no room", "Pen.roc", "book, line, dot, d, i + 1, rest // 10)", "book, line, start, d, i + 1, rest // 10)"),
    # Draw.roc
    ("sprites write their depth", "Draw.roc", "if (is_late(phase)) Over else Blend(0), Premultiplied", "if (is_late(phase)) Over else Opaque, Premultiplied"),
    ("the fields have 4 bytes a texel", "Draw.roc", "page(built.field_layers, R8)", "page(built.field_layers, Rgba8)"),
    ("the inks are not uploaded", "Draw.roc", "buffer(built.book.inks())]", "buffer(built.book.cells())]"),
    ("the pipelines change places", "Draw.roc", "over: at(made.pipelines, 1)", "over: at(made.pipelines, 0)"),
    ("show_as reads the first image", "Draw.roc", "start: 32 * other.cell()", "start: 32 * image.cell()"),
    ("show_as writes the second image", "Draw.roc", "offset: 32 * image.cell()", "offset: 32 * other.cell()"),
    ("batch3 is flat", "Draw.roc", "|p, _, item, at| item.draw3(p, at)", "|p, _, item, at| item.draw3(p, { ..at, z: 0 })"),
    ("Screen is in the world", "Draw.roc", "Over | Screen => True\n\t\t_ => False", "Over => True\n\t\t_ => False"),
    ("the padding of a room does not count", "Draw.roc", "stage.left().minus_saturated(28)", "stage.left()"),
    ("sprites cast shadows", "Draw.roc", " or phase == Casters", ""),
    ("a draw without pipelines", "Draw.roc", "art.world == 0 or ", ""),
    ("an empty draw", "Draw.roc", "if room.bytes == 0 {", "if Bool.False {"),
    ("each draw starts at record 0", "Draw.roc", "first_instance: (room.offset // 32).to_u32_wrap()", "first_instance: 0"),
    ("the wrong group of records", "Draw.roc", ".group(2, art.records)", ".group(2, art.group)"),
]
