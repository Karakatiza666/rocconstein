# Mutants of the package packages/text: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/text"

MUTANTS = [
    # Book.roc: names
    ("image 0 is white", "Book.roc", "{ cell: 1 + known(\"image\"", "{ cell: known(\"image\""),
    ("ink 0 is empty", "Book.roc", "{ index: index + 1, font }", "{ index, font }"),
    ("labels lie on the images", "Book.roc", "cell: 1 + spec.images.len().to_u32_wrap() + slot", "cell: 1 + slot"),
    ("an outline without a limit", "Book.roc", "if (i.outline + i.soft) *", "if Bool.False and (i.outline + i.soft) *"),
    ("256 inks", "Book.roc", "if spec.inks.len() > 255 {", "if Bool.False {"),
    ("the soft edge does not count", "Book.roc", "(i.outline + i.soft) * font.px", "i.outline * font.px"),
    ("the names are not in the message", "Book.roc", "The spec has: ${Str.join_with(names, \", \")}.", "It is wrong."),
    # Book.roc: texts and jobs
    ("a line break stays", "Book.roc", "text.replace_each(\"\\n\", \" \")", "text"),
    ("two numbers", "Book.roc", "if ($out.contains(Number)) \"two {n}\" else $problem", "$problem"),
    ("an unknown image is left out", "Book.roc", "$problem = \"no image \\\"${name}\\\"\"", "$problem = $problem"),
    ("the outer spaces stay in a whole text", "Book.roc", "core = t.trim()", "core = t"),
    ("no text is whole", "Book.roc", "strings(list).any(Script.is_shaped)", "Bool.False"),
    ("a font lacks the point", "Book.roc", "always = \"0123456789+-.,:%/ \"", "always = \"0123456789+-,:%/ \""),
    ("the characters of the spec are lost", "Book.roc", "weight: _, chars: Chars(t) }) | Pack", "weight: _, chars: Chars(_) }) if Bool.False => \"\"\n\t\tPack"),
    ("emoji have one colour", "Book.roc", "u.kind == Emoji and is_host(font)", "Bool.False"),
    ("a character has many glyphs", "Book.roc", "if (seen.contains(t)) { seen, out } else", "if (Bool.False) { seen, out } else"),
    ("a sheet is larger than a page", "Book.roc", "if $area + more > limit and", "if Bool.False and"),
    ("a file has distances only", "Book.roc", "request: { ..base, ink: Colour }", "request: base"),
    ("the weight is lost", "Book.roc", "family: h.family, weight: h.weight", "family: h.family"),
    # Book.roc: build
    ("too few sheets", "Book.roc", "counted(\"sheets\", sheets.len(), tasks.len())?", ""),
    ("too few pictures", "Book.roc", "counted(\"pictures\", pictures.len(), spec.images.count_if(is_picture))?", ""),
    ("too few glyphs", "Book.roc", "counted(\"glyphs\", sheet.glyphs.len(), task.glyphs.len())?", ""),
    ("the glyphs lie on the labels", "Book.roc", "1 + spec.images.len() + labels.len())?", "1 + spec.images.len())?"),
    ("the place of a glyph is that of its sheet", "Book.roc", "x: sheet.x + g.x, y: sheet.y + g.y", "x: sheet.x, y: sheet.y"),
    ("the box of a glyph is upside down", "Book.roc", "bottom: (g.top - g.h.to_f32()) / em", "bottom: (g.top + g.h.to_f32()) / em"),
    ("a side of a slice goes past 255", "Book.roc", "256 * border.bottom.min(255)", "256 * border.bottom"),
    ("a space has a cell", "Book.roc", "g.w > 0 and !blank.contains(text)", "g.w > 0"),
    ("the widest digit is the last one", "Book.roc", "fold(0, |a, b| a.max(b))\n\t{ ascii", "fold(0, |_, b| b)\n\t{ ascii"),
    ("the first ink is not empty", "Book.roc", "inks.fold(\n\t\tList.repeat(0, 32),", "inks.fold(\n\t\t[],"),
    # Book.roc: images of packs
    ("a pack counts from 0", "Book.roc", "index.packs.get(pack.to_u64().minus_wrap(1))", "index.packs.get(pack.to_u64())"),
    ("a sheet with levels", "Book.roc", "if section.codec != Picture and section.size !=", "if Bool.False and section.size !="),
    ("a picture has the size of its pixels", "Book.roc", "if section.codec != Picture and", "if"),
    ("a layer for each image", "Book.roc", "if layers.any(|l| is_on(l, i)) {", "if Bool.False {"),
    ("the layers of a sheet are one", "Book.roc", "l.sheet == i.sheet and l.layer == i.layer", "l.sheet == i.sheet"),
    ("an image lies at the corner of its layer", "Book.roc", "x: layer.x + i.x, y: layer.y + i.y", "x: layer.x, y: layer.y"),
    ("no box before the pack", "Book.roc", "replaced(c, cell.at + kind_byte, [0, 0], 0)", "c"),
    ("pixel art is smooth", "Book.roc", "if (art.filter == Pixels) kind_pixels else 0", "0"),
    # Book.roc: layout
    ("from right to left is not turned", "Book.roc", "if (leftward) parts.rev() else parts", "parts"),
    ("the spaces of a text from right to left", "Book.roc", "if (leftward) whole_units(t).rev() else if", "if"),
    ("kerning over a number", "Book.roc", "at: $line.x, last: \"\" }", "at: $line.x }"),
    ("no kerning", "Book.roc", "x = line.x + kern\n", "x = line.x\n"),
    ("a missing glyph is left out", "Book.roc", "if g.cell == 0 and g.advance == 0 {", "if Bool.False {"),
    ("a kern of the wrong pair", "Book.roc", "font.pairs.get(pair(left, right)) ?? font.kerns.len()", "font.pairs.get(pair(right, left)) ?? font.kerns.len()"),
    ("the glyphs of the second sheet lie on the first", "Book.roc", "numbered(old.index, task.glyphs, old.glyphs.len())", "numbered(old.index, task.glyphs, 0)"),
    ("a glyph with no ink takes a cell", "Book.roc", "glyphs.append({ cell: 0, advance: g.advance / em }), next }", "glyphs.append({ cell: 0, advance: g.advance / em }), next: next + 1 }"),
    ("a number lies on the text without {n}", "Book.roc", "else (count, $line.x)", "else (count, 0)"),
    ("a text of any length", "Book.roc", "if $line.x > 127 {", "if Bool.False {"),
    ("a text without a number is split at 0", "Book.roc", "($line.before, $line.at) else (count, $line.x)", "($line.before, $line.at) else (0, $line.x)"),
    # Book.roc: labels
    ("a label larger than its slot", "Book.roc", "if sheet.width > place.width or sheet.height > place.height {", "if sheet.width > place.width {"),
    ("a label of one texel", "Book.roc", "if (smaller < 8) 0 else smaller", "smaller"),
    ("a label in the first cell", "Book.roc", "at: 32 * slot.cell.to_u64(), record", "at: 0, record"),
    ("no pair is asked for", "Book.roc", "pairs = if (is_host(font)) pairs_of(plain) else []", "pairs = []"),
    ("an emoji is kerned", "Book.roc", "if (a.kind == Emoji or b.kind == Emoji) Err({}) else", "if (Bool.False) Err({}) else"),
    ("a pair is asked twice", "Book.roc", "if (seen.contains(key)) { seen, out } else", "if (Bool.False) { seen, out } else"),
    # Tiny.roc
    ("a bad size", "Tiny.roc", "r.px.max(10)", "r.px"),
    ("a glyph starts at its box", "Tiny.roc", "left: 0 - spread.to_f32()", "left: 0"),
    ("the sheet lacks a row", "Tiny.roc", "height = boxes.map2(places, |b, at| at.y + b.h)", "height = boxes.map2(places, |b, at| at.y + b.h - 1)"),
    ("the ink is outside", "Tiny.roc", "if (inside) 128 + part else 128 - part", "if (inside) 128 - part else 128 + part"),
    ("the field has the size of a pixel", "Tiny.roc", "part = 127 * F32.sqrt($best) / reach", "part = 127 * F32.sqrt($best)"),
    ("an unknown character is empty", "Tiny.roc", "Unknown => y < 7 and", "Unknown => y < 0 and"),
    ("the letters are mirrored", "Tiny.roc", "row.shr_zf_wrap(4 - x.to_u8_wrap())", "row.shr_zf_wrap(x.to_u8_wrap())"),
    # Script.roc
    ("a flag is two units", "Script.roc", "is_flag_half(first) and is_flag_half(point(at + 1))", "Bool.False"),
    ("a joiner at the end takes a character", "Script.roc", "point($end) == joiner and $end + 1 < points.len()", "point($end) == joiner"),
    ("the first character decides the direction", "Script.roc", "within(right_to_left, p) or is_left_letter(p)", "True"),
]
