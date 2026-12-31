import Msdf
import Script
import Sheet
import Shelf
import Tiny
import assets.Handle
import assets.Pack
import "widths.txt" as widths_text : Str

## The images, fonts and texts of a game picture. The game declares them in one constant, a
## `Book.Spec`, and names them by ids that the compiler finds: a wrong name is a compile error.
##
## ```roc
## words : Book.Spec
## words = { ..Book.tiny, images: [Book.picture("coin"), Book.icon("jump", ButtonA)], words: [{ key: "gold", font: "tiny" }] }
##
## gold : Book.Word
## gold = Book.word(words, "gold")
## ```
##
## A load task makes the book: it runs `jobs`, gives the answers to `build`, and uploads the
## pixels to the places in `Built`. `draw` has the GPU objects and draws the ids.
##
## A text can have `{n}` once, the place of a number, and `{name}`, an image of the book in the
## line. A line break is drawn as a space.
Book :: {
	# 6 words for each text: first entry, entries, entries before the number, place of the number
	# and width in 1/256 em, and font.
	spans : List(U32),
	# The entries of all texts: the cell in the low half, and the place on the line in 1/256 em.
	runs : List(U32),
	# 95 entries for each font, for the characters from 32 to 126: the cell, 0 without ink, in the
	# low half, and the advance in 1/256 em.
	ascii : List(U32),
	# The advance of the widest digit of each font in 1/256 em.
	digits : List(U32),
	# The records of all cells and inks for the shader (`draw/sprite.wgsl` has the layout).
	cells : List(U8),
	inks : List(U8),
	labels : List(Book.Place),
}.{

	## The sides of a nine-slice in texels. They keep their size when the image is stretched.
	## `texel` is the size of one texel in the unit of the sprite.
	Border : { left : U32, top : U32, right : U32, bottom : U32, texel : F32 }

	## The built-in icons for buttons, drawn for this project.
	Icon : [ButtonA, ButtonB, ButtonX, ButtonY, Cross, Circle, Square, Triangle, PadUp, PadDown, PadLeft, PadRight, Stick, Menu, L1, R1, L2, R2, LeftMouse, RightMouse, Key]

	## | Source of an image | Pixels |
	## | --- | --- |
	## | `Picture` | the loader gives its size to `build` and uploads it |
	## | `Packed` | an image of an asset pack. A white box stands for it until its pixels arrive |
	## | `Icon` | built in |
	##
	## `Pixels` is the filter for pixel art: each texel has a sharp edge at any size and place.
	Art : { name : Str, from : [Picture, Packed(Handle.Image), Icon(Book.Icon)], border : Book.Border, filter : [Smooth, Pixels] }

	## Which characters a host draws ahead: those of all texts, the digits and `+-.,:%/`, or these
	## as well.
	Chars : [FromWords, Chars(Str)]

	## | Source | Glyphs |
	## | --- | --- |
	## | `Host` | the text engine of the platform. `family` is a CSS list of fonts |
	## | `Pack` | the same, with a font of an asset pack |
	## | `File` | the JSON and the picture of msdf-atlas-gen, as paths of files |
	## | `Tiny` | built in: ASCII in pixels |
	Source : [
		Host({ family : Str, weight : U32, chars : Book.Chars }),
		Pack({ font : Handle.Font, weight : U32, chars : Book.Chars }),
		File({ metrics : Str, image : Str }),
		Tiny,
	]

	## `px`: texels of an em. `spread`: texels of distance around the ink, the limit of outlines.
	Font : { name : Str, source : Book.Source, px : U32, spread : U32 }

	## How text looks. `outline` and `soft`, the width of its faded edge, are in em. `min_px` and
	## `max_px` limit the size on the screen in CSS pixels. A `max_px` of 0 is no limit.
	Ink : { name : Str, font : Str, outline : F32, outline_colour : U32, soft : F32, min_px : F32, max_px : F32 }

	## `page` is the side of a texture layer. `labels` are texts that are known only at run time,
	## such as names of players: `count` slots of `width` x `height` texels.
	Spec : {
		page : U32,
		images : List(Book.Art),
		fonts : List(Book.Font),
		inks : List(Book.Ink),
		words : List({ key : Str, font : Str }),
		labels : { count : U32, width : U32, height : U32, font : Str },
	}

	## An image or a label slot.
	Image :: { cell : U32 }.{
		cell : Book.Image -> U32
		cell = |i| i.cell
	}

	## A text.
	Word :: { index : U32 }.{
		index : Book.Word -> U32
		index = |w| w.index
	}

	## An ink and its font.
	InkId :: { index : U32, font : U32 }.{
		index : Book.InkId -> U32
		index = |i| i.index
		font : Book.InkId -> U32
		font = |i| i.font
	}

	## The request and the answer of `TextRaster.raster!` of roc-boink. The answer has no pixels
	## here.
	Request : Sheet.Request
	Sheet : Sheet.Data

	## What gives the sheet of a job.
	##
	## | Job | Sheet and pixels |
	## | --- | --- |
	## | `Host` | `TextRaster.raster!`. When the host cannot do it, use `tiny_sheet` with the same request |
	## | `Tiny` | `tiny_sheet` |
	## | `File` | `file_sheet` with the text of the file `metrics`, and the picture `image` |
	Job : [Host(Book.Request), Tiny(Book.Request), File({ metrics : Str, image : Str, request : Book.Request })]

	## The size of a picture. Its pixels are RGBA with straight alpha.
	Size : { width : U32, height : U32 }

	## A rectangle of the texture array `Pictures` (`Rgba8`) or `Fields` (`R8`).
	Place : { on : [Pictures, Fields], layer : U32, x : U32, y : U32, width : U32, height : U32 }

	## `sheets` and `pictures` say where the pixels go, in the order of the lists of `build`.
	## `picture_layers` and `field_layers` are the sizes of the texture arrays. `picture_layers` is 0
	## for a book with no picture, and `field_layers` is at least 1.
	## `first_cells` are the records of the cells before a pack has arrived.
	Built : { book : Book, sheets : List(Book.Place), pictures : List(Book.Place), packed : List(Book.Packed), first_cells : List(U8), page : U32, picture_layers : U32, field_layers : U32 }

	## One layer of a sheet of the asset pack number `pack`. The loader uploads the range `from`
	## of the file `path` to `place`, then writes each of `cells` at its byte `at` of the buffer
	## of the cells. The parts do not depend on each other or on a `Library`.
	Packed : { pack : U32, path : Str, from : Pack.Section, place : Book.Place, cells : List({ at : U64, record : List(U8) }) }

	## The place of a text: `count` entries from `first`, of which `before` lie before the number.
	## `at`, the place of the number, and `width`, which leaves the number out, are in 1/256 em.
	Run : { first : U32, count : U32, before : U32, at : I32, width : I32, font : U32 }

	no_border : Book.Border
	no_border = { left: 0, top: 0, right: 0, bottom: 0, texel: 1 }

	## A spec with the built-in font and an ink for it, both with the name "tiny".
	tiny : Book.Spec
	tiny = {
		page: 1024,
		images: [],
		fonts: [{ name: "tiny", source: Tiny, px: 30, spread: 6 }],
		inks: [{ name: "tiny", font: "tiny", outline: 0, outline_colour: 0, soft: 0, min_px: 0, max_px: 0 }],
		words: [],
		labels: { count: 0, width: 0, height: 0, font: "" },
	}

	picture : Str -> Book.Art
	picture = |name| { name, from: Picture, border: Book.no_border, filter: Smooth }

	## An image whose sides keep their size.
	slice : Str, Book.Border -> Book.Art
	slice = |name, border| { name, from: Picture, border, filter: Smooth }

	icon : Str, Book.Icon -> Book.Art
	icon = |name, i| { name, from: Icon(i), border: Book.no_border, filter: Smooth }

	## An image of an asset pack, such as `Book.packed("rock", Props.rock)`. For a nine-slice,
	## set `border` of the result.
	packed : Str, Handle.Image -> Book.Art
	packed = |name, handle| { name, from: Packed(handle), border: Book.no_border, filter: Smooth }

	## The same image as pixel art, such as `Book.pixels(Book.picture("hero"))`.
	pixels : Book.Art -> Book.Art
	pixels = |art| { ..art, filter: Pixels }

	## A white area, for bars and boxes. It is in every book.
	white : Book.Image
	white = { cell: 0 }

	## The id of an image. Call it in a top-level constant: an unknown name crashes, and in a
	## constant that is a compile error with the names of the spec.
	image : Book.Spec, Str -> Book.Image
	image = |spec, name| { cell: 1 + known("image", spec.images.map(|i| i.name), name) }

	## The id of a text. Like `image`.
	word : Book.Spec, Str -> Book.Word
	word = |spec, key| { index: known("word", spec.words.map(|w| w.key), key) }

	## The id of an ink. Like `image`. It also crashes when the outline is wider than the spread
	## of the font.
	ink : Book.Spec, Str -> Book.InkId
	ink = |spec, name| {
		index = known("ink", spec.inks.map(|i| i.name), name)
		match ink_font(spec, name) {
			Ok(font) => { index: index + 1, font }
			Err(why) => crash why
		}
	}

	## The label slot `slot`. Like `image`.
	label : Book.Spec, U32 -> Book.Image
	label = |spec, slot|
		if slot < spec.labels.count {
			{ cell: 1 + spec.images.len().to_u32_wrap() + slot }
		} else {
			crash "book: no label ${slot.to_str()}. The spec has ${spec.labels.count.to_str()}."
		}

	## The sheets that the book needs. `text_of` gives the text of a key in the language of the
	## player. The jobs of the same spec and texts are always the same.
	jobs : Book.Spec, (Str -> Str) -> List(Book.Job)
	jobs = |spec, text_of| tasks_of(spec, text_of).map(|t| t.job)

	## The sheet of the built-in font for a request. The pixels have one byte each.
	tiny_sheet : Book.Request -> { sheet : Book.Sheet, pixels : List(U8) }
	tiny_sheet = |r| Tiny.raster(r)

	## The sheet of a `File` job from the JSON text of msdf-atlas-gen.
	file_sheet : Str, Book.Request -> Try(Book.Sheet, [BadMetrics(Str)])
	file_sheet = |json, r| Msdf.sheet(json, r)

	## The index for a spec with no image of a pack.
	no_packs : Pack.Index
	no_packs = { packs: [] }

	## The book from the sheets of `jobs`, the sizes of the pictures, in the order of the
	## `Picture` images of the spec, and the index of the asset packs (`Pack.read_index`).
	##
	## | Error | Reason |
	## | --- | --- |
	## | `Full` | a sheet or a picture is larger than a page, or there are over 65,535 cells |
	## | `NoGlyph` | a font of a file lacks a character of a text |
	## | `BadText` | a text has an unknown `{name}`, a second `{n}`, or over 127 em |
	## | `BadSheets` | a list has another length than the jobs or the images |
	## | `BadPack` | the index lacks an image, or its sheet has a format that a book cannot use |
	build : Book.Spec, (Str -> Str), List(Book.Sheet), List(Book.Size), Pack.Index -> Try(Book.Built, [Full, NoGlyph(Str), BadText(Str), BadSheets(Str), BadPack(Str)])
	build = |spec, text_of, sheets, pictures, index| {
		tasks = tasks_of(spec, text_of)
		counted("sheets", sheets.len(), tasks.len())?
		counted("pictures", pictures.len(), spec.images.count_if(is_picture))?
		slots = List.repeat({ width: spec.labels.width, height: spec.labels.height }, spec.labels.count.to_u64())
		(shelf0, labels) = placed(Shelf.new(spec.page), Fields, slots)?
		(shelf1, picture_places) = placed(Shelf.new(spec.page), Pictures, pictures)?
		found = packed_images(spec, index)?
		layers = layers_of(found)
		(shelf2, layer_places) = placed(shelf1, Pictures, layers.map(|l| l.size))?
		(fields, pages, sheet_places) = place_sheets(shelf0, shelf2, tasks, sheets)?

		drawn = glyphs_of(spec, tasks, sheets, sheet_places, 1 + spec.images.len() + labels.len())?
		if drawn.next > 65536 {
			return Err(Full)
		}
		arts = art_cells(spec, picture_places, places_in(found, layers, layer_places), drawn.icons)
		head = solid_cell.concat(arts.cells).concat(List.repeat(0, 32 * labels.len()))
		texts = lay_out(spec, text_of, drawn.fonts, arts.widths)?
		tables = drawn.fonts.map(table_of)
		book = {
			spans: texts.spans,
			runs: texts.runs,
			ascii: tables.join_map(|t| t.ascii),
			digits: tables.map(|t| t.digit),
			cells: head.concat(drawn.cells),
			inks: ink_records(spec.inks),
			labels,
		}
		parts = layers.map2(layer_places, |l, place| { pack: l.pack, path: l.path, from: l.section, place, cells: l.images.map(|i| { at: 32 * (1 + i), record: book.cells.sublist({ start: 32 * (1 + i), len: 32 }) }) })
		first_cells = parts.fold(book.cells, |bytes, part| part.cells.fold(bytes, |c, cell| replaced(c, cell.at + kind_byte, [0, 0], 0)))
		Ok({ book, packed: parts, first_cells, sheets: sheet_places, pictures: picture_places, page: spec.page, picture_layers: pages.layers(), field_layers: fields.layers().max(1) })
	}

	## The job for a text in a label slot, with `px` texels of an em. Start with `label_px`.
	label_job : Book.Spec, Str, U32 -> Book.Job
	label_job = |spec, text, px| {
		font = font_at(spec, spec.labels.font)
		job_of({ ..font, px }, Field, [text], [])
	}

	label_px : Book.Spec -> U32
	label_px = |spec| font_at(spec, spec.labels.font).px

	## Put the sheet of `label_job` into a slot. Upload the pixels to `place`, and write `record`
	## at byte `at` of the buffer of the cells. The book does not change. `TooLarge` has the
	## `px` for the next try, 0 when the text does not fit at 8 texels.
	label_put : Book, Book.Spec, Book.Image, U32, Book.Sheet -> Try({ place : Book.Place, at : U64, record : List(U8) }, [TooLarge(U32)])
	label_put = |book, spec, slot, px, sheet| {
		first = 1 + spec.images.len()
		nothing = { on: Fields, layer: 0, x: 0, y: 0, width: 0, height: 0 }
		place = book.labels.get(slot.cell.to_u64().minus_wrap(first)) ?? nothing
		if sheet.width > place.width or sheet.height > place.height {
			# In thousandths, less a little for the spread, which does not shrink.
			part = (place.width * 950 // sheet.width.max(1)).min(place.height * 950 // sheet.height.max(1))
			smaller = px * part // 1000
			return Err(TooLarge(if (smaller < 8) 0 else smaller))
		}
		glyph = sheet.glyphs.first() ?? no_glyph
		font = font_at(spec, spec.labels.font)
		Ok({ place: { ..place, width: sheet.width, height: sheet.height }, at: 32 * slot.cell.to_u64(), record: glyph_cell(place, glyph, px, font.spread, kind_field) })
	}

	# For `draw`.

	## The records of the cells, 32 bytes each.
	cells : Book -> List(U8)
	cells = |b| b.cells

	## The records of the inks, 32 bytes each. The first one is empty.
	inks : Book -> List(U8)
	inks = |b| b.inks

	run : Book, Book.Word -> Book.Run
	run = |b, w| {
		at = 6 * w.index.to_u64()
		field = |i| b.spans.get(at + i) ?? 0
		{ first: field(0), count: field(1), before: field(2), at: field(3).to_i32_wrap(), width: field(4).to_i32_wrap(), font: field(5) }
	}

	## The entry `i` of the runs: the cell, and the place on the line in the high half.
	entry : Book, U32 -> U32
	entry = |b, i| b.runs.get(i.to_u64()) ?? 0

	## The cell of an ASCII character, 0 without ink, and its advance in the high half.
	ascii : Book, U32, U32 -> U32
	ascii = |b, font, code| if (code < 32 or code > 126) 0 else b.ascii.get((95 * font + code - 32).to_u64()) ?? 0

	digit_width : Book, U32 -> U32
	digit_width = |b, font| b.digits.get(font.to_u64()) ?? 0

	## The book of a game that is not loaded: it draws no text.
	empty : Book
	empty = { spans: [], runs: [], ascii: [], digits: [], cells: [], inks: [], labels: [] }
}

# ------------------------------------------------------------ names

find_name : Str, List(Str), Str -> Try(U32, Str)
find_name = |kind, names, name|
	match names.find_first_index(|n| n == name) {
		Ok(i) => Ok(i.to_u32_wrap())
		Err(_) => Err(if (names.is_empty()) "book: no ${kind} \"${name}\". The spec has none." else "book: no ${kind} \"${name}\". The spec has: ${Str.join_with(names, ", ")}.")
	}

known : Str, List(Str), Str -> U32
known = |kind, names, name|
	match find_name(kind, names, name) {
		Ok(i) => i
		Err(why) => crash why
	}

# The font of an ink.
ink_font : Book.Spec, Str -> Try(U32, Str)
ink_font = |spec, name|
	match spec.inks.find_first(|i| i.name == name) {
		Ok(i) => {
			index = find_name("font", spec.fonts.map(|f| f.name), i.font)?
			# A record of `draw` has 8 bits for the ink, and 0 is no ink.
			if spec.inks.len() > 255 {
				return Err("book: over 255 inks")
			}
			font = font_at(spec, i.font)
			if (i.outline + i.soft) * font.px.to_f32() > font.spread.to_f32() {
				Err("book: the outline of the ink \"${name}\" is wider than the spread of the font \"${i.font}\", ${font.spread.to_str()} of ${font.px.to_str()} px.")
			} else {
				Ok(index)
			}
		}
		Err(_) => Err("book: no ink \"${name}\".")
	}

no_font : Book.Font
no_font = { name: "", source: Tiny, px: 30, spread: 6 }

font_at : Book.Spec, Str -> Book.Font
font_at = |spec, name| spec.fonts.find_first(|f| f.name == name) ?? no_font

font_index : Book.Spec, Str -> U64
font_index = |spec, name| spec.fonts.find_first_index(|f| f.name == name) ?? 0

icon_index : Book.Icon -> U32
icon_index = |i|
	match i {
		ButtonA => 0
		ButtonB => 1
		ButtonX => 2
		ButtonY => 3
		Cross => 4
		Circle => 5
		Square => 6
		Triangle => 7
		PadUp => 8
		PadDown => 9
		PadLeft => 10
		PadRight => 11
		Stick => 12
		Menu => 13
		L1 => 14
		R1 => 15
		L2 => 16
		R2 => 17
		LeftMouse => 18
		RightMouse => 19
		Key => 20
	}

# ------------------------------------------------------------ texts

# `Icon` has the index of an image.
Piece : [Text(Str), Number, Icon(U64)]

# The parts of a text around its `{..}`.
pieces : Book.Spec, Str -> Try(List(Piece), Str)
pieces = |spec, text| {
	var $out = []
	var $rest = text.replace_each("\n", " ")
	var $problem = ""
	while !$rest.is_empty() {
		match $rest.split_first("{") {
			Err(_) => {
				$out = $out.append(Text($rest))
				$rest = ""
			}
			Ok({ before, after }) => {
				$out = if (before.is_empty()) $out else $out.append(Text(before))
				(name, tail) = match after.split_first("}") {
					Ok(cut) => (cut.before, cut.after)
					Err(_) => ("", "")
				}
				$rest = tail
				if name == "n" {
					$problem = if ($out.contains(Number)) "two {n}" else $problem
					$out = $out.append(Number)
				} else {
					match spec.images.find_first_index(|i| i.name == name) {
						Ok(i) => {
							$out = $out.append(Icon(i))
						}
						Err(_) => {
							$problem = "no image \"${name}\""
						}
					}
				}
			}
		}
	}
	if ($problem.is_empty()) Ok($out) else Err($problem)
}

# The units of a string that is drawn whole. The spaces at its ends are units of their own,
# because the text engine puts them at a side that depends on the direction of the text.
whole_units : Str -> List(Str)
whole_units = |t| {
	core = t.trim()
	space = |is_there| if (is_there) [" "] else []
	if (core.is_empty()) space(!t.is_empty()) else space(t.starts_with(" ")).append(core).concat(space(t.ends_with(" ")))
}

strings : List(Piece) -> List(Str)
strings = |list|
	list.keep_oks(
		|p| match p {
			Text(t) => Ok(t)
			_ => Err({})
		},
	)

# Whether the parts of a text are drawn as whole strings.
is_whole : Book.Font, List(Piece) -> Bool
is_whole = |font, list|
	match font.source {
		Host(_) | Pack(_) => strings(list).any(Script.is_shaped)
		File(_) | Tiny => False
	}

# The characters that every font draws: those of numbers, and the space.
always : Str
always = "0123456789+-.,:%/ "

# ------------------------------------------------------------ jobs

# A sheet to draw. `glyphs` has the texts of its request.
Task : { font : [Icons, Font(U64)], glyphs : List(Str), job : Book.Job }

tasks_of : Book.Spec, (Str -> Str) -> List(Task)
tasks_of = |spec, text_of| {
	icons = spec.images.keep_oks(
		|i| match i.from {
			Icon(name) => Ok(Script.str_of([Tiny.first_icon + icon_index(name)]))
			_ => Err({})
		},
	)
	icon_job = { family: "", weight: 400, px: 40, spread: icon_spread, ink: Field, texts: icons, pairs: [] }
	first = if (icons.is_empty()) [] else [{ font: Icons, glyphs: icons, job: Tiny(icon_job) }]
	first.concat(spec.fonts.map_with_index(|font, i| font_tasks(spec, text_of, font, i)).join())
}

icon_spread : U32
icon_spread = 6

font_tasks : Book.Spec, (Str -> Str), Book.Font, U64 -> List(Task)
font_tasks = |spec, text_of, font, index| {
	phrases = spec.words.keep_if(|w| w.font == font.name).map(|w| pieces(spec, text_of(w.key)) ?? [])
	(whole, plain) = (phrases.keep_if(|p| is_whole(font, p)), phrases.drop_if(|p| is_whole(font, p)))
	more = match font.source {
		Host({ family: _, weight: _, chars: Chars(t) }) | Pack({ font: _, weight: _, chars: Chars(t) }) => t
		Tiny => Script.str_of(List.repeat(32.U32, 95).map_with_index(|p, i| p + i.to_u32_wrap()))
		_ => ""
	}
	units = plain.join_map(strings).prepend(more).prepend(always).join_map(Script.units)
	one = |ink, texts| texts.map(|t| { font: Font(index), glyphs: t, job: job_of(font, ink, t, []) })
	in_colour = |u| u.kind == Emoji and is_host(font)
	letters = unique(units.drop_if(in_colour).map(|u| u.text))
	parts = if (is_host(font)) chunks(spec.page, font, letters) else [letters]
	# A file of metrics has its own kerning, and the built-in font has none. All pairs go with
	# the first sheet, because the kerning of a font is one table.
	pairs = if (is_host(font)) pairs_of(plain) else []
	parts
		.map_with_index(|t, i| { font: Font(index), glyphs: t, job: job_of(font, Field, t, if (i == 0) pairs else []) })
		.concat(one(Field, chunks(spec.page, font, unique(whole.join_map(strings).join_map(whole_units)))))
		.concat(one(Colour, chunks(spec.page, font, unique(units.keep_if(in_colour).map(|u| u.text)))))
}

is_host : Book.Font -> Bool
is_host = |font|
	match font.source {
		Host(_) | Pack(_) => True
		File(_) | Tiny => False
	}

# The neighbours in the texts that are not drawn as a whole, each pair once. No pair goes across
# a number or an image, and an emoji has no kerning.
pairs_of : List(List(Piece)) -> List(Sheet.Pair)
pairs_of = |phrases| {
	all = phrases.join_map(strings).join_map(
		|t| {
			units = Script.units(t)
			units.map2(units.drop_first(1), |a, b| (a, b)).keep_oks(|(a, b)| if (a.kind == Emoji or b.kind == Emoji) Err({}) else Ok({ left: a.text, right: b.text }))
		},
	)
	all.fold(
		{ seen: Dict.empty(), out: [] },
		|{ seen, out }, p| {
			key = pair(p.left, p.right)
			if (seen.contains(key)) { seen, out } else { seen: seen.insert(key, 0.U64), out: out.append(p) }
		},
	).out
}

job_of : Book.Font, [Field, Colour], List(Str), List(Sheet.Pair) -> Book.Job
job_of = |font, ink, texts, pairs| {
	base = { family: "", weight: 400, px: font.px, spread: font.spread, ink, texts, pairs }
	match font.source {
		Host(h) => Host({ ..base, family: h.family, weight: h.weight })
		# The loader of a pack gives its fonts this name (`Library.font`).
		Pack(p) => Host({ ..base, family: "asset-font-${p.font.id.to_str()}", weight: p.weight })
		File(f) => File({ metrics: f.metrics, image: f.image, request: { ..base, ink: Colour } })
		Tiny => Tiny(base)
	}
}

unique : List(Str) -> List(Str)
unique = |list|
	list.fold(
		{ seen: Dict.empty(), out: [] },
		|{ seen, out }, t| if (seen.contains(t)) { seen, out } else { seen: seen.insert(t, 0.U64), out: out.append(t) },
	).out

# Split texts so that the pictures of a part take about half of a page.
chunks : U32, Book.Font, List(Str) -> List(List(Str))
chunks = |page, font, texts| {
	line = (font.px * 5 // 4 + 2 * font.spread).to_u64()
	limit = page.to_u64() * page.to_u64() // 2
	var $out = []
	var $part = []
	var $area = 0.U64
	for text in texts {
		more = line * (Script.code_points(text).len().max(1) - 1) * font.px.to_u64() + line * line
		if $area + more > limit and !$part.is_empty() {
			$out = $out.append($part)
			$part = []
			$area = 0
		}
		$part = $part.append(text)
		$area = $area + more
	}
	if ($part.is_empty()) $out else $out.append($part)
}

# ------------------------------------------------------------ places

is_picture : Book.Art -> Bool
is_picture = |art|
	match art.from {
		Picture => True
		_ => False
	}

counted : Str, U64, U64 -> Try({}, [BadSheets(Str)])
counted = |what, have, want| if (have == want) Ok({}) else Err(BadSheets("${have.to_str()} ${what} for ${want.to_str()}"))

place_one : Shelf, [Pictures, Fields], Book.Size -> Try((Shelf, Book.Place), [Full])
place_one = |shelf, on, size|
	match shelf.put(size) {
		Ok((next, at)) => Ok((next, { on, layer: at.layer, x: at.x, y: at.y, width: size.width, height: size.height }))
		Err(Full) => Err(Full)
	}

placed : Shelf, [Pictures, Fields], List(Book.Size) -> Try((Shelf, List(Book.Place)), [Full])
placed = |shelf, on, sizes| {
	var $shelf = shelf
	var $out = List.with_capacity(sizes.len())
	for size in sizes {
		(next, place) = place_one($shelf, on, size)?
		$shelf = next
		$out = $out.append(place)
	}
	Ok(($shelf, $out))
}

place_sheets : Shelf, Shelf, List(Task), List(Book.Sheet) -> Try((Shelf, Shelf, List(Book.Place)), [Full])
place_sheets = |fields, pages, tasks, sheets| {
	var $fields = fields
	var $pages = pages
	var $out = List.with_capacity(sheets.len())
	for (task, sheet) in tasks.map2(sheets, |t, s| (t, s)) {
		size = { width: sheet.width, height: sheet.height }
		if job_kind(task.job) == kind_field {
			(next, place) = place_one($fields, Fields, size)?
			$fields = next
			$out = $out.append(place)
		} else {
			(next, place) = place_one($pages, Pictures, size)?
			$pages = next
			$out = $out.append(place)
		}
	}
	Ok(($fields, $pages, $out))
}

# ------------------------------------------------------------ packs

# An image of a pack: `image` is its number in the spec, and `x`, `y`, `width` and `height` its
# rectangle in the layer.
InPack : { image : U64, pack : U32, sheet : U32, layer : U32, x : U32, y : U32, width : U32, height : U32, path : Str, section : Pack.Section, size : Book.Size }

# A layer that has images of the book.
Layer : { pack : U32, sheet : U32, layer : U32, path : Str, section : Pack.Section, size : Book.Size, images : List(U64) }

packed_images : Book.Spec, Pack.Index -> Try(List(InPack), [BadPack(Str)])
packed_images = |spec, index| {
	var $out = []
	var $image = 0.U64
	for art in spec.images {
		match art.from {
			Packed(handle) => {
				$out = $out.append(in_pack(index, $image, handle.id).map_err(|why| BadPack("${art.name}: ${why}"))?)
			}
			_ => {}
		}
		$image = $image + 1
	}
	Ok($out)
}

in_pack : Pack.Index, U64, U32 -> Try(InPack, Str)
in_pack = |index, number, id| {
	pack = id.shr_zf_wrap(16)
	entry = index.packs.get(pack.to_u64().minus_wrap(1)).map_err(|_| "the index has no pack ${pack.to_str()}")?
	image = entry.images.get(id.bitwise_and(0xFFFF).to_u64()).map_err(|_| "the pack ${entry.name} has no such image")?
	sheet = entry.sheets.get(image.sheet.to_u64()).map_err(|_| "the pack ${entry.name} has no such sheet")?
	texels = sheet.variants.find_first(|v| v.variant == Plain or v.variant == Any).map_err(|_| "its sheet has only the blocks of a GPU")?
	# The sections with all levels are the last ones.
	whole = texels.layers.drop_first(texels.layers.len().minus_saturated(sheet.layers.to_u64()))
	section = whole.get(image.layer.to_u64()).map_err(|_| "its sheet has no such layer")?
	file = entry.files.get(section.file.to_u64()).map_err(|_| "the pack ${entry.name} has no such file")?
	# The host uploads a section as one rectangle, so it cannot have more levels behind it.
	if section.codec != Picture and section.size != 4 * sheet.width.to_u64() * sheet.height.to_u64() {
		Err("its sheet has more than one mip level")
	} else {
		Ok({ image: number, pack, sheet: image.sheet, layer: image.layer, x: image.x, y: image.y, width: image.width, height: image.height, path: file.path, section, size: { width: sheet.width, height: sheet.height } })
	}
}

is_on : Layer, InPack -> Bool
is_on = |l, i| l.pack == i.pack and l.sheet == i.sheet and l.layer == i.layer

layers_of : List(InPack) -> List(Layer)
layers_of = |found|
	found.fold(
		[],
		|layers, i|
			if layers.any(|l| is_on(l, i)) {
				layers.map(|l| if (is_on(l, i)) { ..l, images: l.images.append(i.image) } else l)
			} else {
				layers.append({ pack: i.pack, sheet: i.sheet, layer: i.layer, path: i.path, section: i.section, size: i.size, images: [i.image] })
			},
	)

# The rectangles of the images in the pages, in the order of `found`.
places_in : List(InPack), List(Layer), List(Book.Place) -> List(Book.Place)
places_in = |found, layers, places|
	found.map(
		|i| {
			at = layers.find_first_index(|l| is_on(l, i)) ?? 0
			layer = places.get(at) ?? nowhere
			{ ..layer, x: layer.x + i.x, y: layer.y + i.y, width: i.width, height: i.height }
		},
	)

nowhere : Book.Place
nowhere = { on: Pictures, layer: 0, x: 0, y: 0, width: 0, height: 0 }

# Write `new` over the bytes from `at`.
replaced : List(U8), U64, List(U8), U64 -> List(U8)
replaced = |bytes, at, new, i|
	match new.get(i) {
		Ok(b) => replaced(bytes.set(at + i, b) ?? [], at, new, i + 1)
		Err(_) => bytes
	}

# ------------------------------------------------------------ cells

# The kinds of a cell in the shader.
kind_solid : U32
kind_solid = 0

kind_picture : U32
kind_picture = 1

kind_field : U32
kind_field = 2

# The distance is the median of red, green and blue, and alpha is the true distance.
kind_many : U32
kind_many = 3

# Where the 2 bytes of the kind are in a record.
kind_byte : U64
kind_byte = 22

# Added to the kind of a picture that is pixel art.
kind_pixels : U32
kind_pixels = 0x100

job_kind : Book.Job -> U32
job_kind = |job|
	match job {
		File(_) => kind_many
		Host(r) | Tiny(r) => if (r.ink == Colour) kind_picture else kind_field
	}

job_size : Book.Job -> { px : U32, spread : U32 }
job_size = |job|
	match job {
		File({ metrics: _, image: _, request: r }) => { px: r.px, spread: r.spread }
		Host(r) | Tiny(r) => { px: r.px, spread: r.spread }
	}

no_glyph : Sheet.Glyph
no_glyph = { x: 0, y: 0, w: 0, h: 0, left: 0, top: 0, advance: 0 }

put_words : List(U8), List(U32) -> List(U8)
put_words = |bytes, words| words.fold(bytes, |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [])

half : U32, U32 -> U32
half = |low, high| low.bitwise_and(0xFFFF).bitwise_or(high.shl_wrap(16))

# A signed 16-bit number of `steps` in 1.
fixed : F32, F32 -> U32
fixed = |x, scale| ((x * scale).round_to_i32_try() ?? 0).max(-32768).min(32767).to_u32_wrap().bitwise_and(0xFFFF)

# The box of a cell on a line of text, in em from the pen, y up.
Plane : { left : F32, bottom : F32, right : F32, top : F32 }

record : Book.Place, Plane, U32, Book.Border, F32, F32 -> List(U8)
record = |at, plane, kind, border, spread, scale|
	put_words(
		List.with_capacity(32),
		[
			half(at.x, at.y),
			half(at.width, at.height),
			half(fixed(plane.left, 512), fixed(plane.bottom, 512)),
			half(fixed(plane.right, 512), fixed(plane.top, 512)),
			half(border.left.min(255) + 256 * border.top.min(255), border.right.min(255) + 256 * border.bottom.min(255)),
			half(at.layer, kind),
			spread.to_bits(),
			scale.to_bits(),
		],
	)

solid_cell : List(U8)
solid_cell = record({ on: Pictures, layer: 0, x: 0, y: 0, width: 1, height: 1 }, { left: 0, bottom: 0, right: 0, top: 0 }, kind_solid, Book.no_border, 0, 1)

plane_of : Sheet.Glyph, U32 -> Plane
plane_of = |g, px| {
	em = px.max(1).to_f32()
	{ left: g.left / em, bottom: (g.top - g.h.to_f32()) / em, right: (g.left + g.w.to_f32()) / em, top: g.top / em }
}

glyph_cell : Book.Place, Sheet.Glyph, U32, U32, U32 -> List(U8)
glyph_cell = |sheet, g, px, spread, kind|
	record({ ..sheet, x: sheet.x + g.x, y: sheet.y + g.y, width: g.w, height: g.h }, plane_of(g, px), kind, Book.no_border, spread.to_f32(), px.to_f32())

# The cell of a unit of text and its way in em. A cell of 0 has no ink.
Glyph : { cell : U32, advance : F32 }

# `index` has the place of a unit of text in `glyphs`, and `pairs` that of two neighbours in
# `kerns`. All dictionaries of this file have one type, because the program gets the whole code of
# `Dict` once for each type.
FontGlyphs : { index : Dict(Str, U64), glyphs : List(Glyph), pairs : Dict(Str, U64), kerns : List(F32) }

no_glyphs : FontGlyphs
no_glyphs = { index: Dict.empty(), glyphs: [], pairs: Dict.empty(), kerns: [] }

glyph_of : FontGlyphs, Str -> Glyph
glyph_of = |font, unit| font.glyphs.get(font.index.get(unit) ?? font.glyphs.len()) ?? { cell: 0, advance: 0 }

kern_of : FontGlyphs, Str, Str -> F32
kern_of = |font, left, right| font.kerns.get(font.pairs.get(pair(left, right)) ?? font.kerns.len()) ?? 0

# Number the keys from `first`.
numbered : Dict(Str, U64), List(Str), U64 -> Dict(Str, U64)
numbered = |dict, keys, first| keys.fold_with_index(dict, |d, key, i| d.insert(key, first + i))

Drawn : { cells : List(U8), next : U64, fonts : List(FontGlyphs), icons : List({ cell : List(U8), advance : F32 }) }

# The cells of all sheets, numbered from `first`. The icons are images, so they get no number.
glyphs_of : Book.Spec, List(Task), List(Book.Sheet), List(Book.Place), U64 -> Try(Drawn, [BadSheets(Str)])
glyphs_of = |spec, tasks, sheets, places, first| {
	var $out = { cells: [], next: first, fonts: List.repeat(no_glyphs, spec.fonts.len()), icons: [] }
	for (task, (sheet, place)) in tasks.map2(sheets.map2(places, |s, p| (s, p)), |t, x| (t, x)) {
		counted("glyphs", sheet.glyphs.len(), task.glyphs.len())?
		size = job_size(task.job)
		kind = job_kind(task.job)
		em = size.px.max(1).to_f32()
		one = |g| glyph_cell(place, g, size.px, size.spread, kind)
		match task.font {
			Icons => {
				$out = { ..$out, icons: sheet.glyphs.map(|g| { cell: one(g), advance: g.advance / em }) }
			}
			Font(f) => {
				both = task.glyphs.map2(sheet.glyphs, |text, g| (text, g))
				inked = both.keep_if(|(text, g)| has_ink(text, g))
				old = $out.fonts.get(f) ?? no_glyphs
				start = $out.next
				made = both.fold(
					{ glyphs: old.glyphs, next: start.to_u32_wrap() },
					|{ glyphs, next }, (text, g)|
						if has_ink(text, g) {
							{ glyphs: glyphs.append({ cell: next, advance: g.advance / em }), next: next + 1 }
						} else {
							{ glyphs: glyphs.append({ cell: 0, advance: g.advance / em }), next }
						},
				)
				font = {
					index: numbered(old.index, task.glyphs, old.glyphs.len()),
					glyphs: made.glyphs,
					pairs: numbered(old.pairs, sheet.kerns.map(|k| pair(k.left, k.right)), old.kerns.len()),
					kerns: old.kerns.concat(sheet.kerns.map(|k| k.advance / em)),
				}
				$out = {
					cells: inked.fold($out.cells, |b, (_, g)| b.concat(one(g))),
					next: start + inked.len(),
					fonts: $out.fonts.set(f, font) ?? [],
					icons: $out.icons,
				}
			}
		}
	}
	Ok($out)
}

has_ink : Str, Sheet.Glyph -> Bool
has_ink = |text, g| g.w > 0 and !blank.contains(text)

blank : List(Str)
blank = [" ", "\u(A0)", "\u(3000)"]

pair : Str, Str -> Str
pair = |left, right| "${left}\u(0)${right}"

# The cells of the images, and their ways on a line of text in em.
art_cells : Book.Spec, List(Book.Place), List(Book.Place), List({ cell : List(U8), advance : F32 }) -> { cells : List(U8), widths : List(F32) }
art_cells = |spec, pictures, packed, icons| {
	var $cells = []
	var $widths = []
	var $picture = 0.U64
	var $packed = 0.U64
	var $icon = 0.U64
	for art in spec.images {
		match art.from {
			Picture => {
				(cell, wide) = picture_cell(art, pictures.get($picture) ?? nowhere)
				$cells = $cells.concat(cell)
				$widths = $widths.append(wide)
				$picture = $picture + 1
			}
			Packed(_) => {
				(cell, wide) = picture_cell(art, packed.get($packed) ?? nowhere)
				$cells = $cells.concat(cell)
				$widths = $widths.append(wide)
				$packed = $packed + 1
			}
			Icon(_) => {
				found = icons.get($icon) ?? { cell: List.repeat(0, 32), advance: 0 }
				$cells = $cells.concat(found.cell)
				$widths = $widths.append(found.advance)
				$icon = $icon + 1
			}
		}
	}
	{ cells: $cells, widths: $widths }
}

# The record of a picture, and its way on a line of text in em. There it is as high as an icon.
picture_cell : Book.Art, Book.Place -> (List(U8), F32)
picture_cell = |art, at| {
	wide = 1.1 * at.width.to_f32() / at.height.max(1).to_f32()
	kind = kind_picture + (if (art.filter == Pixels) kind_pixels else 0)
	(record(at, { left: 0, bottom: -0.2, right: wide, top: 0.9 }, kind, art.border, 0, art.border.texel), wide + 0.1)
}

ink_records : List(Book.Ink) -> List(U8)
ink_records = |inks|
	inks.fold(
		List.repeat(0, 32),
		|b, i| put_words(b, [i.outline.to_bits(), i.soft.to_bits(), i.min_px.to_bits(), i.max_px.to_bits(), i.outline_colour, 0, 0, 0]),
	)

# ------------------------------------------------------------ layout

steps : F32 -> U32
steps = |em| ((em * 256).round_to_i32_try() ?? 0).to_u32_wrap()

table_of : FontGlyphs -> { ascii : List(U32), digit : U32 }
table_of = |font| {
	of = |code| glyph_of(font, Script.str_of([code]))
	ascii = List.repeat(32.U32, 95).map_with_index(
		|p, i| {
			g = of(p + i.to_u32_wrap())
			half(g.cell, steps(g.advance))
		},
	)
	digit = List.repeat(48.U32, 10).map_with_index(|p, i| of(p + i.to_u32_wrap()).advance).fold(0, |a, b| a.max(b))
	{ ascii, digit: steps(digit) }
}

Line : { runs : List(U32), x : F32, last : Str, before : U64, at : F32 }

lay_out : Book.Spec, (Str -> Str), List(FontGlyphs), List(F32) -> Try({ spans : List(U32), runs : List(U32) }, [BadText(Str), NoGlyph(Str)])
lay_out = |spec, text_of, fonts, widths| {
	var $spans = List.with_capacity(6 * spec.words.len())
	var $runs = []
	for item in spec.words {
		parts = match pieces(spec, text_of(item.key)) {
			Ok(list) => list
			Err(why) => return Err(BadText("${item.key}: ${why}"))
		}
		font = font_index(spec, item.font)
		glyphs = fonts.get(font) ?? no_glyphs
		whole = is_whole(font_at(spec, item.font), parts)
		leftward = whole and Script.is_right_to_left(Str.join_with(strings(parts), ""))
		ordered = if (leftward) parts.rev() else parts
		first = $runs.len()
		var $line = { runs: $runs, x: 0, last: "", before: 0, at: 0 }
		for part in ordered {
			match part {
				Number => {
					$line = { ..$line, before: $line.runs.len() - first, at: $line.x, last: "" }
				}
				Icon(i) => {
					$line = advance($line, 1 + i.to_u32_wrap(), widths.get(i) ?? 0, 0, "")
				}
				Text(t) => {
					units = if (leftward) whole_units(t).rev() else if (whole) whole_units(t) else Script.units(t).map(|u| u.text)
					for unit in units {
						g = glyph_of(glyphs, unit)
						if g.cell == 0 and g.advance == 0 {
							return Err(NoGlyph("${item.key}: ${unit}"))
						}
						kern = kern_of(glyphs, $line.last, unit)
						$line = advance($line, g.cell, g.advance, kern, unit)
					}
				}
			}
		}
		if $line.x > 127 {
			return Err(BadText("${item.key}: longer than 127 em"))
		}
		count = $line.runs.len() - first
		# The number of a text without `{n}` comes after the text.
		(before, number_at) = if (parts.contains(Number)) ($line.before, $line.at) else (count, $line.x)
		$spans = $spans.concat([first.to_u32_wrap(), count.to_u32_wrap(), before.to_u32_wrap(), steps(number_at), steps($line.x), font.to_u32_wrap()])
		$runs = $line.runs
	}
	Ok({ spans: $spans, runs: $runs })
}

advance : Line, U32, F32, F32, Str -> Line
advance = |line, cell, width, kern, last| {
	x = line.x + kern
	{ ..line, runs: if (cell == 0) line.runs else line.runs.append(half(cell, steps(x))), x: x + width, last }
}

# ------------------------------------------------------------ tests

host_font : Str -> Book.Font
host_font = |name| { name, source: Host({ family: "Sans", weight: 700, chars: FromWords }), px: 32, spread: 4 }

plain_ink : Str, Str -> Book.Ink
plain_ink = |name, font| { name, font, outline: 0, outline_colour: 0, soft: 0, min_px: 0, max_px: 0 }

test_spec : Book.Spec
test_spec = {
	page: 1024,
	images: [Book.picture("coin"), Book.icon("jump", ButtonA), Book.slice("panel", { left: 1, top: 2, right: 3, bottom: 300, texel: 0.5 })],
	fonts: [host_font("body"), { name: "tiny", source: Tiny, px: 30, spread: 6 }],
	inks: [plain_ink("plain", "body"), { name: "hit", font: "tiny", outline: 0.2, outline_colour: 0xFF00_0001, soft: 0, min_px: 9, max_px: 40 }],
	words: [{ key: "gold", font: "body" }, { key: "go", font: "tiny" }],
	labels: { count: 2, width: 200, height: 40, font: "body" },
}

test_text : Str -> Str
test_text = |key| if (key == "gold") "+{n} {coin} Go" else "Go{jump}"

pictures_of_test : List(Book.Size)
pictures_of_test = [{ width: 32, height: 16 }, { width: 8, height: 8 }]

request_of : Book.Job -> Book.Request
request_of = |job|
	match job {
		Host(r) | Tiny(r) => r
		File({ metrics: _, image: _, request: r }) => r
	}

# The answer of a host: glyphs of 10 x 12 texels, with the advance in em from `width_of`.
sheet_with : (Str -> F32), Book.Job -> Book.Sheet
sheet_with = |width_of, job| {
	r = request_of(job)
	{
		width: 10 * r.texts.len().to_u32_wrap(),
		height: 12,
		ascent: 0,
		descent: 0,
		kerns: [],
		glyphs: r.texts.map_with_index(|t, i| { x: 10 * i.to_u32_wrap(), y: 0, w: 10, h: 12, left: -2, top: 11, advance: width_of(t) * r.px.to_f32() }),
	}
}

# Each code point is half an em wide, but "1" is wider.
half_em : Str -> F32
half_em = |t| if (t == "1") 0.75 else 0.5 * Script.code_points(t).len().to_f32()

build_with : Book.Spec, (Str -> Str), List(Book.Size) -> Try(Book.Built, [Full, NoGlyph(Str), BadText(Str), BadSheets(Str), BadPack(Str)])
build_with = |spec, text_of, pictures| Book.build(spec, text_of, Book.jobs(spec, text_of).map(|j| sheet_with(half_em, j)), pictures, Book.no_packs)

one_font : Book.Font, Str -> Book.Spec
one_font = |font, page_of| { ..Book.tiny, fonts: [font], inks: [], words: [{ key: page_of, font: font.name }] }

word_at : Book.Built, List(U8), U64 -> U32
word_at = |_, bytes, at| bytes.sublist({ start: at, len: 4 }).fold_rev(0, |b, n| n * 256 + b.to_u32())

# The word `w` of the record of `cell`.
cell_word : Book.Built, U32, U64 -> U32
cell_word = |b, cell, w| word_at(b, b.book.cells(), 32 * cell.to_u64() + 4 * w)

# The places of the entries of a text in 1/256 em.
places_of : Book, Book.Word -> List(U32)
places_of = |b, w| {
	run = b.run(w)
	List.repeat(run.first, run.count.to_u64()).map_with_index(|p, i| b.entry(p + i.to_u32_wrap()).shr_zf_wrap(16))
}

# Names.

expect Book.image(test_spec, "coin").cell() == 1 and Book.image(test_spec, "panel").cell() == 3 and Book.label(test_spec, 1).cell() == 5 and Book.white.cell() == 0

expect Book.word(test_spec, "go").index() == 1 and Book.ink(test_spec, "plain").index() == 1

expect Book.ink(test_spec, "hit").index() == 2 and Book.ink(test_spec, "hit").font() == 1

expect find_name("word", ["gold", "go"], "glod") == Err("book: no word \"glod\". The spec has: gold, go.")

expect find_name("image", [], "coin") == Err("book: no image \"coin\". The spec has none.")

expect ink_font({ ..test_spec, inks: [plain_ink("a", "bold")] }, "a") == Err("book: no font \"bold\". The spec has: body, tiny.")

expect {
	many = |n| ink_font({ ..test_spec, inks: List.repeat(plain_ink("a", "body"), n) }, "a")
	many(255) == Ok(0) and many(256) == Err("book: over 255 inks")
}

# 0.2 em of 30 px is the whole spread of 6.
expect ink_font(test_spec, "hit") == Ok(1)

expect {
	wide = { ..plain_ink("a", "tiny"), outline: 0.15, soft: 0.06 }
	ink_font({ ..test_spec, inks: [wide] }, "a") == Err("book: the outline of the ink \"a\" is wider than the spread of the font \"tiny\", 6 of 30 px.")
}

# Texts.

expect pieces(test_spec, "a\nb{n}{jump}c") == Ok([Text("a b"), Number, Icon(1), Text("c")]) and pieces(test_spec, "") == Ok([])

expect pieces(test_spec, "{n}{n}") == Err("two {n}") and pieces(test_spec, "{cion}") == Err("no image \"cion\"") and pieces(test_spec, "a{coin") == Err("no image \"\"")

expect [("", []), (" ", [" "]), ("a b", ["a b"]), (" a ", [" ", "a", " "])].all(|(t, want)| whole_units(t) == want)

# Jobs.

# The icons come first, then each font with the characters of numbers and those of its texts once.
expect {
	list = Book.jobs(test_spec, test_text)
	kinds = list.map(
		|j| match j {
			Tiny(r) => (r.family, r.px, r.texts.len())
			Host(r) => (r.family, r.px, r.texts.len())
			File(_) => ("file", 0, 0)
		},
	)
	body = request_of(list.get(1) ?? Tiny({ family: "", weight: 0, px: 0, spread: 0, ink: Colour, texts: [], pairs: [] }))
	kinds == [("", 40, 1), ("Sans", 32, 20), ("", 30, 95)] and Str.join_with(body.texts, "") == "0123456789+-.,:%/ Go" and body.weight == 700 and body.ink == Field
}

# Shaped texts stay whole, and emoji go to a sheet with colours.
expect {
	list = Book.jobs(one_font(host_font("f"), "k"), |_| "ذهب {n}")
	emoji = Book.jobs(one_font(host_font("f"), "k"), |_| "a⭐")
	list.map(|j| request_of(j).texts).drop_first(1) == [["ذهب", " "]] and emoji.map(|j| (request_of(j).ink == Colour, request_of(j).texts)).drop_first(1) == [(True, ["⭐"])]
}

# A built-in font has no whole texts and no colours.
expect Book.jobs({ ..Book.tiny, words: [{ key: "k", font: "tiny" }] }, |_| "ذ⭐").map(|j| request_of(j).texts.len()) == [97]

# The characters that a spec adds are in the sheet.
expect {
	font = { ..host_font("f"), source: Host({ family: "Sans", weight: 400, chars: Chars("xyz") }) }
	Book.jobs(one_font(font, "k"), |_| "x").map(|j| request_of(j).texts.len()) == [21]
}

expect {
	font = { ..host_font("f"), source: File({ metrics: "f.json", image: "f.png" }) }
	match Book.jobs(one_font(font, "k"), |_| "Q") {
		[File({ metrics: "f.json", image: "f.png", request: r })] => r.ink == Colour and r.texts.last() == Ok("Q")
		_ => False
	}
}

# Many characters are split, so that each sheet fits on a page. No character is lost.
expect {
	text = Script.str_of(List.repeat(0x4E00.U32, 500).map_with_index(|p, i| p + i.to_u32_wrap()))
	spec = { ..one_font(host_font("f"), "k"), page: 512 }
	list = Book.jobs(spec, |_| text).map(request_of)
	list.len() > 5 and list.all(|r| r.texts.len() * 48 * 48 <= 512 * 256) and Str.join_with(list.join_map(|r| r.texts), "") == Str.concat(always, text)
}

# Layout.

# "+", the number, " ", the coin, " ", "Go". A coin of 2 to 1 is 2.2 em wide with 0.1 em after it.
expect {
	b = build_with(test_spec, test_text, pictures_of_test)?
	run = b.book.run(Book.word(test_spec, "gold"))
	run == { first: 0, count: 4, before: 1, at: 128, width: 1229, font: 0 } and places_of(b.book, Book.word(test_spec, "gold")) == [0, 256, 973, 1101] and b.book.entry(1).bitwise_and(0xFFFF) == 1
}

# A text with no number has all of its entries before it. An icon has the advance of its sheet.
expect {
	b = build_with(test_spec, test_text, pictures_of_test)?
	run = b.book.run(Book.word(test_spec, "go"))
	run.first == 4 and run.count == 3 and run.before == 3 and run.at == 384 and run.font == 1 and places_of(b.book, Book.word(test_spec, "go")) == [0, 128, 256] and run.width == 384
}

# The ids of a spec are good for each language.
expect {
	b = build_with(test_spec, |key| if (key == "gold") "Gold: {n}" else "Los", pictures_of_test)?
	b.book.run(Book.word(test_spec, "gold")).before == 5 and b.book.run(Book.word(test_spec, "go")).count == 3
}

# From right to left, the last part of the text is the first one on the line.
expect {
	spec = { ..one_font(host_font("f"), "k"), images: [Book.picture("coin")] }
	b = build_with(spec, |_| "ذهب {n} {coin}", [{ width: 11, height: 11 }])?
	run = b.book.run(Book.word(spec, "k"))
	places_of(b.book, Book.word(spec, "k")) == [0, 563] and b.book.entry(0) == 1 and run.before == 1 and run.at == 435
}

# A space has no cell.
expect {
	b = build_with(test_spec, test_text, pictures_of_test)?
	b.book.ascii(0, 32) == 128 * 65536 and b.book.ascii(0, 71).bitwise_and(0xFFFF) != 0 and b.book.ascii(0, 81) == 0
}

expect {
	b = build_with(test_spec, test_text, pictures_of_test)?
	b.book.digit_width(0) == 192 and b.book.digit_width(9) == 0 and [31.U32, 127, 1000].all(|c| b.book.ascii(0, c) == 0)
}

# Kerning moves the second character, and not across a number.
expect {
	spec = one_font({ ..host_font("f"), source: File({ metrics: "", image: "" }) }, "k")
	kerned = |text| {
		sheets = Book.jobs(spec, |_| text).map(|j| { ..sheet_with(half_em, j), kerns: [{ left: "A", right: "V", advance: -8 }] })
		b = Book.build(spec, |_| text, sheets, [], Book.no_packs)?
		Ok(places_of(b.book, Book.word(spec, "k")))
	}
	kerned("AVA") == Ok([0, 64, 192]) and kerned("A{n}V") == Ok([0, 128])
}

# The widths of a real text engine. One step of 1/256 em is the error of the rounding.
expect widths_text.trim().split_on("\n").all(
	|row| {
		cols = row.split_on("\t")
		number = |i| I64.from_str(cols.get(i) ?? "").ok_or(-1).to_f32()
		width_of = |t| match cols.drop_first(2).find_first_index(|c| c == t) {
			Ok(i) => number(i + 3) / 100000
			Err(_) => if (always.contains(t)) 0.5 else -1000
		}
		text = cols.first() ?? ""
		spec = one_font(host_font("f"), "k")
		# A pair that the engine kerns is in the row, with a byte 1 between its parts.
		kerned = |j| {
			r = request_of(j)
			{ ..sheet_with(width_of, j), kerns: r.pairs.keep_oks(|p| cols.find_first_index(|c| c == "${p.left}\u(1)${p.right}").map_ok(|i| { left: p.left, right: p.right, advance: number(i + 1) / 100000 * r.px.to_f32() })) }
		}
		sheets = Book.jobs(spec, |_| text).map(kerned)
		match Book.build(spec, |_| text, sheets, [], Book.no_packs) {
			Ok(b) => (b.book.run(Book.word(spec, "k")).width.to_f32() - number(1) * 256 / 100000).abs() <= 1
			Err(_) => False
		}
	},
)

# Records.

# The panel: at (0, 17) after the coin or beside it, 8 x 8, sides up to 255, and 0.5 a texel.
expect {
	b = build_with(test_spec, test_text, pictures_of_test)?
	at = b.pictures.get(1) ?? { on: Fields, layer: 9, x: 0, y: 0, width: 0, height: 0 }
	at.on == Pictures and cell_word(b, 3, 0) == half(at.x, at.y) and cell_word(b, 3, 1) == half(8, 8) and cell_word(b, 3, 4) == 0xFF03_0201 and cell_word(b, 3, 5) == half(at.layer, kind_picture) and cell_word(b, 3, 7) == (0.5.F32).to_bits()
}

# "0" of the first font: its box in 1/512 em of 32 texels, and the place of its sheet.
expect {
	b = build_with(test_spec, test_text, pictures_of_test)?
	cell = b.book.ascii(0, 48).bitwise_and(0xFFFF)
	at = b.sheets.get(1) ?? { on: Pictures, layer: 9, x: 0, y: 0, width: 0, height: 0 }
	at.on == Fields and cell == 6 and cell_word(b, cell, 0) == half(at.x, at.y) and cell_word(b, cell + 1, 0) == half(at.x + 10, at.y) and cell_word(b, cell, 2) == half(0xFFE0, 0xFFF0) and cell_word(b, cell, 3) == half(128, 176) and cell_word(b, cell, 5) == half(at.layer, kind_field) and cell_word(b, cell, 6) == (4.F32).to_bits() and cell_word(b, cell, 7) == (32.F32).to_bits()
}

# White is cell 0, and an icon is a field.
expect {
	b = build_with(test_spec, test_text, pictures_of_test)?
	cell_word(b, 0, 5) == 0 and cell_word(b, 2, 5).shr_zf_wrap(16) == kind_field and b.picture_layers == 1 and b.field_layers == 1 and b.page == 1024
}

# Sheets of emoji and of files are pictures.
expect {
	spec = one_font(host_font("f"), "k")
	b = build_with(spec, |_| "⭐", [])?
	file = build_with(one_font({ ..host_font("f"), source: File({ metrics: "", image: "" }) }, "k"), |_| "a", [])?
	b.sheets.map(|p| p.on) == [Fields, Pictures] and cell_word(b, b.book.entry(0), 5).shr_zf_wrap(16) == kind_picture and file.sheets.map(|p| p.on) == [Pictures] and cell_word(file, file.book.entry(0), 5).shr_zf_wrap(16) == kind_many
}

expect {
	b = build_with(test_spec, test_text, pictures_of_test)?
	inks = b.book.inks()
	inks.len() == 96 and inks.sublist({ start: 0, len: 32 }) == List.repeat(0, 32) and word_at(b, inks, 64) == (0.2.F32).to_bits() and word_at(b, inks, 72) == (9.F32).to_bits() and word_at(b, inks, 76) == (40.F32).to_bits() and word_at(b, inks, 80) == 0xFF00_0001
}

# Errors.

failure : Try(Book.Built, [Full, NoGlyph(Str), BadText(Str), BadSheets(Str), BadPack(Str)]) -> Str
failure = |result|
	match result {
		Ok(_) => "none"
		Err(Full) => "full"
		Err(NoGlyph(why)) => "glyph ${why}"
		Err(BadText(why)) => "text ${why}"
		Err(BadSheets(why)) => "sheets ${why}"
		Err(BadPack(why)) => "pack ${why}"
	}

expect failure(Book.build(test_spec, test_text, [], pictures_of_test, Book.no_packs)) == "sheets 0 sheets for 3" and failure(build_with(test_spec, test_text, [])) == "sheets 0 pictures for 2"

expect {
	sheets = Book.jobs(test_spec, test_text).map(|j| { ..sheet_with(half_em, j), glyphs: [] })
	failure(Book.build(test_spec, test_text, sheets, pictures_of_test, Book.no_packs)) == "sheets 0 glyphs for 1"
}

expect failure(build_with(test_spec, |_| "{gold}", pictures_of_test)) == "text gold: no image \"gold\""

expect {
	spec = one_font(host_font("f"), "k")
	of = |n| failure(build_with(spec, |_| Str.repeat("a", n), []))
	of(254) == "none" and of(255) == "text k: longer than 127 em"
}

# A font of a file that lacks a character gives a glyph with no box and no advance.
expect {
	spec = one_font({ ..host_font("f"), source: File({ metrics: "", image: "" }) }, "k")
	none = |g| { ..g, w: 0, h: 0, advance: 0 }
	sheets = Book.jobs(spec, |_| "aQ").map(|j| { ..sheet_with(half_em, j), glyphs: sheet_with(half_em, j).glyphs.map_with_index(|g, i| if (i == 19) none(g) else g) })
	failure(Book.build(spec, |_| "aQ", sheets, [], Book.no_packs)) == "glyph k: Q"
}

expect failure(build_with(test_spec, test_text, [{ width: 1025, height: 1 }, { width: 1, height: 1 }])) == "full" and failure(build_with(test_spec, test_text, [{ width: 1024, height: 1024 }, { width: 1, height: 1 }])) == "none"

# Labels.

expect match Book.label_job(test_spec, "Zoë", 20) {
	Host(r) => r.texts == ["Zoë"] and r.px == 20 and r.family == "Sans" and Book.label_px(test_spec) == 32
	_ => False
}

expect {
	b = build_with(test_spec, test_text, pictures_of_test)?
	slot = Book.label(test_spec, 1)
	put = |width, height| Book.label_put(b.book, test_spec, slot, 32, { width, height, ascent: 0, descent: 0, kerns: [], glyphs: [{ x: 0, y: 0, w: width, h: height, left: 0, top: 30, advance: 90 }] })
	fits = match put(200, 40) {
		Ok({ place, at, record: r }) => place.on == Fields and place.width == 200 and at == 160 and r.len() == 32 and word_at(b, r, 0) == half(place.x, place.y) and word_at(b, r, 4) == half(200, 40)
		Err(_) => False
	}
	fits and put(400, 40) == Err(TooLarge(15)) and put(10, 80) == Err(TooLarge(15)) and put(201, 40) == Err(TooLarge(30)) and put(2000, 40) == Err(TooLarge(0))
}

# The slots do not overlap each other or a sheet.
expect {
	b = build_with(test_spec, test_text, pictures_of_test)?
	all = b.book.labels.concat(b.sheets.keep_if(|p| p.on == Fields))
	apart = |p, q| p.layer != q.layer or p.x + p.width <= q.x or q.x + q.width <= p.x or p.y + p.height <= q.y or q.y + q.height <= p.y
	all.len() == 5 and all.map_with_index(|p, i| (p, i)).all(|(p, i)| all.drop_first(i + 1).all(|q| apart(p, q)))
}

expect Book.empty.run(Book.word(test_spec, "go")).count == 0 and Book.empty.ascii(0, 65) == 0

# Images of packs.

stored : U64, Pack.Codec -> Pack.Section
stored = |at, codec| { file: 1, at, len: 100, size: if (codec == Picture) 9 else 4 * 64 * 32, codec }

# Pack 2 has a sheet with 2 layers, and a sheet for models with more levels.
two_packs : Pack.Index
two_packs = {
	empty = { name: "none", ids: 0, needs: [], files: [], blocks: [], sheets: [], models: [], images: [], sounds: [], fonts: [], clips: [], data: [] }
	file = |path| { variant: Any, path, size: 1000 }
	sheet = |format, variant, layers| { width: 64, height: 32, layers: 2, variants: [{ variant, format, levels: 1, layers }] }
	image = |on, layer, x| { sheet: on, layer, x, y: 3, width: 16, height: 8 }
	{
		packs: [
			empty,
			{
				..empty,
				name: "props",
				files: [file("a"), file("b")],
				sheets: [sheet(Rgba8, Plain, [stored(0, Raw), stored(100, Picture)]), sheet(Rgba8Srgb, Plain, [{ ..stored(200, Deflate), size: 9999 }]), sheet(Bc7, Bc, []), sheet(Pixels, Any, [stored(300, Packed), stored(310, Packed), stored(320, Packed), stored(400, Packed)])],
				images: [image(0, 0, 0), image(0, 1, 20), image(0, 0, 40), image(1, 0, 0), image(2, 0, 0), image(0, 2, 0), image(3, 1, 0)],
			},
		],
	}
}

in_props : Str, U32 -> Book.Art
in_props = |name, index| Book.packed(name, { id: 2 * 65536 + index })

pack_spec : Book.Spec
pack_spec = { ..Book.tiny, images: [in_props("a", 0), Book.picture("coin"), Book.pixels(in_props("b", 1)), { ..in_props("c", 2), border: { left: 1, top: 1, right: 1, bottom: 1, texel: 1 } }], words: [{ key: "k", font: "tiny" }] }

build_packed : Book.Spec, List(Book.Size) -> Try(Book.Built, [Full, NoGlyph(Str), BadText(Str), BadSheets(Str), BadPack(Str)])
build_packed = |spec, pictures| Book.build(spec, |_| "", Book.jobs(spec, |_| "").map(|j| sheet_with(half_em, j)), pictures, two_packs)

# Each layer goes to the pages once, also with 2 images of the book in it.
expect {
	b = build_packed(pack_spec, [{ width: 32, height: 32 }])?
	b.packed.map(|p| (p.pack, p.path, p.from.at, p.place.on, p.place.width, p.place.height, p.cells.map(|c| c.at))) == [(2, "b", 0, Pictures, 64, 32, [32, 128]), (2, "b", 100, Pictures, 64, 32, [96])]
}

# The image lies at its rectangle in the place of the layer, and "b" is pixel art.
expect {
	b = build_packed(pack_spec, [{ width: 32, height: 32 }])?
	at = |i| (b.packed.get(i) ?? { pack: 0, path: "", from: stored(0, Raw), place: nowhere, cells: [] }).place
	(cell_word(b, 4, 0), cell_word(b, 4, 1), cell_word(b, 4, 4)) == (half(at(0).x + 40, at(0).y + 3), half(16, 8), 0x0101_0101) and cell_word(b, 3, 0) == half(at(1).x + 20, at(1).y + 3) and [1.U32, 2, 3, 4].map(|c| cell_word(b, c, 5).shr_zf_wrap(16)) == [1, 1, 0x101, 1]
}

# Images of packs are white boxes of the same size first. The records for later are those of the book.
expect {
	b = build_packed(pack_spec, [{ width: 32, height: 32 }])?
	bytes = b.book.cells()
	first = |cell| b.first_cells.sublist({ start: 32 * cell, len: 32 })
	b.first_cells.len() == bytes.len() and [1.U64, 3, 4].all(|c| first(c) == replaced(bytes.sublist({ start: 32 * c, len: 32 }), 22, [0, 0], 0)) and first(2) == bytes.sublist({ start: 64, len: 32 }) and b.packed.all(|p| p.cells.all(|c| bytes.sublist({ start: c.at, len: 32 }) == c.record))
}

expect {
	problem = |index| failure(build_packed({ ..Book.tiny, images: [in_props("a", index)] }, []))
	problem(3) == "pack a: its sheet has more than one mip level" and problem(4) == "pack a: its sheet has only the blocks of a GPU" and problem(5) == "pack a: its sheet has no such layer" and problem(7) == "pack a: the pack props has no such image"
}

# A book with letters only has no page of pictures.
expect {
	b = build_with(one_font(host_font("f"), "k"), |_| "aQ", [])?
	b.picture_layers == 0 and b.field_layers == 1
}

# The page of a pack for every device, whose sheet has the small levels first.
expect build_packed({ ..Book.tiny, images: [in_props("a", 6)] }, []).map_ok(|b| b.packed.map(|p| (p.from.at, p.from.codec))).ok_or([]) == [(400, Packed)]

expect failure(build_with({ ..Book.tiny, images: [in_props("a", 0)] }, |_| "", [])) == "pack a: the index has no pack 2" and failure(build_packed({ ..Book.tiny, images: [Book.packed("a", { id: 0 })] }, [])) == "pack a: the index has no pack 0"

expect failure(build_packed({ ..pack_spec, page: 63 }, [{ width: 32, height: 32 }])) == "full"

# The pairs of the plain texts go with the first sheet of the font, each once. A whole text, a
# number, an image and an emoji have no pairs, and a label is drawn as a whole.
pairs_in : Str -> List((Str, Str))
pairs_in = |text| {
	spec = one_font(host_font("f"), "k")
	Book.jobs(spec, |_| text).map(request_of).join_map(|r| r.pairs.map(|p| (p.left, p.right)))
}

expect pairs_in("AVAVA") == [("A", "V"), ("V", "A")]

expect pairs_in("AV{n}AT⭐To") == [("A", "V"), ("A", "T"), ("T", "o")]

expect pairs_in("ذهب") == []

expect Book.jobs({ ..Book.tiny, words: [{ key: "k", font: "tiny" }] }, |_| "AV").all(|j| request_of(j).pairs.is_empty())

expect match Book.label_job(test_spec, "AV", 20) {
	Host(r) => r.pairs.is_empty()
	_ => False
}
