import Key
import rb.Store
import stage.Stage
import text.Book

## What a drawing function writes with: sprites, numbers and texts. Each one is a record of
## 32 bytes in the frame buffer, and `sprite.wgsl` draws them all, so one batch can mix them.
## User code gets a `Pen` from `Draw` and never the bytes.
##
## A size has the unit of the phase: a unit of the world, or a CSS pixel in `Screen`. Colours
## are sRGB with straight alpha, r in the low byte.
Pen :: { out : Stage.Bytes, left : U32, book : Book, shade : U32 }.{

	## `w` and `h` are the size of the image, and `tint` multiplies its colour.
	Sprite : { image : Book.Image, w : F32, h : F32, tint : U32 }

	## `size` is the em. `Px` is in CSS pixels, also for a text in the world.
	Style : { ink : Book.InkId, size : F32, unit : [Px, World], colour : U32, align : [Start, Middle, End] }

	## `value` 1234 with 1 of `decimals` is 123.4. `plus` puts a sign before a number above 0.
	Figure : { value : I64, decimals : U32, plus : Bool }

	## A point on the baseline of a text.
	At : { x : F32, y : F32, z : F32 }

	## A sprite with its middle at the pose. A positive angle turns it clockwise on the screen.
	sprite : Pen, Pen.Sprite, Store.Pose -> Pen
	sprite = |pen, s, at| quad(pen, s, { x: at.x, y: at.y, z: 0 }, at.angle, flag_world)

	## The sprite cut to the ellipse that fills its box, with a smooth edge. With `Book.white` it
	## is a filled circle in the colour of the tint.
	disc : Pen, Pen.Sprite, Store.Pose -> Pen
	disc = |pen, s, at| quad(pen, s, { x: at.x, y: at.y, z: 0 }, at.angle, flag_world + flag_round)

	## A sprite that adds its light to the picture behind it.
	glow : Pen, Pen.Sprite, Store.Pose -> Pen
	glow = |pen, s, at| quad(pen, s, { x: at.x, y: at.y, z: 0 }, at.angle, flag_world + flag_add)

	## A sprite in 3D. It faces the camera, so the rotation of the pose has no effect.
	sprite3 : Pen, Pen.Sprite, Store.Pose3 -> Pen
	sprite3 = |pen, s, at| quad(pen, s, { x: at.x, y: at.y, z: at.z }, 0, flag_world)

	## A text of the book. A `{n}` in it takes no room. A text that does not fit into the frame
	## buffer is left out whole.
	text : Pen, Book.Word, Pen.Style, Pen.At -> Pen
	text = |pen, word, style, at| {
		{ out, left, book, shade } = pen
		run = book.run(word)
		if run.count > left {
			{ out, left, book, shade }
		} else {
			line = { at, look: look_of(style), size: style.size, colour: shaded(style.colour, shade) }
			x = aligned(style.align, run.width)
			{ out: entries(out, book, line, x, run.first, run.first + run.count), left: left - run.count, book, shade }
		}
	}

	## A number in the font of the ink. All digits are as wide as the widest one.
	number : Pen, Pen.Figure, Pen.Style, Pen.At -> Pen
	number = |pen, figure, style, at| {
		{ out, left, book, shade } = pen
		digits = shape_of(book, style.ink.font(), figure)
		if digits.count > left {
			{ out, left, book, shade }
		} else {
			line = { at, look: look_of(style), size: style.size, colour: shaded(style.colour, shade) }
			end = aligned(style.align, digits.width) + digits.width
			{ out: put_figure(out, book, line, end, digits, 0, digits.value), left: left - digits.count, book, shade }
		}
	}

	## A text of the book with a number in the place of its `{n}`, in the font of the text.
	count : Pen, Book.Word, Pen.Figure, Pen.Style, Pen.At -> Pen
	count = |pen, word, figure, style, at| {
		{ out, left, book, shade } = pen
		run = book.run(word)
		digits = shape_of(book, run.font, figure)
		if run.count + digits.count > left {
			{ out, left, book, shade }
		} else {
			line = { at, look: look_of(style), size: style.size, colour: shaded(style.colour, shade) }
			x = aligned(style.align, run.width + digits.width)
			split = run.first + run.before
			before = entries(out, book, line, x, run.first, split)
			middle = put_figure(before, book, line, x + run.at + digits.width, digits, 0, digits.value)
			{ out: entries(middle, book, line, x + digits.width, split, run.first + run.count), left: left - run.count - digits.count, book, shade }
		}
	}

	## The text in a label slot of the book.
	label : Pen, Book.Image, Pen.Style, Pen.At -> Pen
	label = |pen, slot, style, at| {
		{ out, left, book, shade } = pen
		if left == 0 {
			{ out, left, book, shade }
		} else {
			# The shader knows the width of a label, so it moves the box.
			shift = match style.align {
				Start => 0
				Middle => flag_middle
				End => flag_end
			}
			{ out: put(out, at, look_of(style) + shift + slot.cell(), 0, style.size, shaded(style.colour, shade), 0), left: left - 1, book, shade }
		}
	}

	## Debug text that is not in the book: ASCII, in the font of the ink. It reads a string for
	## each call and allocates. A character without a glyph is left out.
	dangerous_str : Pen, Str, Pen.Style, Pen.At -> Pen
	dangerous_str = |pen, string, style, at| {
		{ out, left, book, shade } = pen
		font = style.ink.font()
		glyphs = string.to_utf8().map(|b| book.ascii(font, b.to_u32()))
		inked = glyphs.count_if(|g| cell_of(g) != 0).to_u32_wrap()
		if inked > left {
			{ out, left, book, shade }
		} else {
			line = { at, look: look_of(style), size: style.size, colour: shaded(style.colour, shade) }
			start = aligned(style.align, glyphs.fold(0, |w, g| w + way(g)))
			(written, _) = glyphs.fold((out, start), |(b, x), g| (glyph(b, line, g, x), x + way(g)))
			{ out: written, left: left - inked, book, shade }
		}
	}

	## The pen for what is drawn with a part of its strength: 1 is all of it and 0 none. The
	## part multiplies the alpha of each colour, also of a pen that is faded already.
	faded : Pen, F32 -> Pen
	faded = |{ out, left, book, shade }, part| { out, left, book, shade: (shade.to_f32() * part.max(0).min(1)).to_i64_wrap().to_u32_wrap() }

	## How many more records fit.
	room : Pen -> U32
	room = |pen| pen.left

	# For `Draw`. Only this package can make a `Key`.

	over : Key, Stage.Bytes, U32, Book -> Pen
	over = |_, out, left, book| { out, left, book, shade: solid }

	done : Pen, Key -> Stage.Bytes
	done = |pen, _| pen.out
}

# `Pen.shade` of a pen that is not faded.
solid : U32
solid = 256

# The colour with its alpha times `shade` / 256.
shaded : U32, U32 -> U32
shaded = |colour, shade|
	colour.bitwise_and(0x00FF_FFFF) + (colour.shr_zf_wrap(24) * shade // 256).shl_wrap(24)

# Word 3 of a record: the cell in 16 bits, the ink in 8 bits, then these flags. `flag_world`:
# the size is in units of the phase and not in CSS pixels. `flag_glyph`: the box is the one of
# the cell on a line of text, and word 4 has the place on the line. `flag_add`: the record adds
# its colour. `flag_middle` and `flag_end`: where the anchor of a label is. `flag_round`: only
# the ellipse in the box shows.
flag_world : U32
flag_world = 0x0100_0000

flag_glyph : U32
flag_glyph = 0x0200_0000

flag_add : U32
flag_add = 0x0400_0000

flag_middle : U32
flag_middle = 0x0800_0000

flag_end : U32
flag_end = 0x1000_0000

flag_round : U32
flag_round = 0x2000_0000

# One record. `place` is the place on the line of a glyph, or the bits of the width of a sprite.
put : Stage.Bytes, Pen.At, U32, U32, F32, U32, U32 -> Stage.Bytes
put = |out, at, look, place, height, colour, turn|
	out.two(at.x.to_bits(), at.y.to_bits()).two(at.z.to_bits(), look).two(place, height.to_bits()).two(colour, turn)

quad : Pen, Pen.Sprite, Pen.At, F32, U32 -> Pen
quad = |pen, s, at, angle, flags| {
	{ out, left, book, shade } = pen
	if left == 0 {
		{ out, left, book, shade }
	} else {
		# 65536 is a full turn.
		turn = (angle * 10430.378).to_i64_wrap().to_u32_wrap().bitwise_and(0xFFFF)
		{ out: put(out, at, flags + s.image.cell(), s.w.to_bits(), s.h, shaded(s.tint, shade), turn), left: left - 1, book, shade }
	}
}

# What the glyphs of one text have in common.
Line : { at : Pen.At, look : U32, size : F32, colour : U32 }

look_of : Pen.Style -> U32
look_of = |style| {
	unit = match style.unit {
		Px => 0
		World => flag_world
	}
	flag_glyph + unit + style.ink.index() * 65536
}

aligned : [Start, Middle, End], I32 -> I32
aligned = |align, width|
	match align {
		Start => 0
		Middle => 0 - width // 2
		End => 0 - width
	}

# An entry of the book has a cell in its low half. Cell 0 has no ink.
cell_of : U32 -> U32
cell_of = |entry| entry.bitwise_and(0xFFFF)

# The advance in the high half of an entry of `Book.ascii`.
way : U32 -> I32
way = |entry| entry.shr_zf_wrap(16).to_i32_wrap()

# A glyph at `x` on its line, in 1/256 em.
glyph : Stage.Bytes, Line, U32, I32 -> Stage.Bytes
glyph = |out, line, entry, x| {
	cell = cell_of(entry)
	if (cell == 0) out else put(out, line.at, line.look + cell, x.max(-32768).min(32767).to_u32_wrap().bitwise_and(0xFFFF), line.size, line.colour, 0)
}

# The entries from `i` to `end` of the runs of the book.
entries : Stage.Bytes, Book, Line, I32, U32, U32 -> Stage.Bytes
entries = |out0, book, line, x, i0, end| {
	# A loop for the reason of `put_figure`.
	var $out = out0
	var $i = i0
	while $i < end {
		entry = book.entry($i)
		$out = glyph($out, line, entry, x + way(entry))
		$i = $i + 1
	}
	$out
}

# A number before it is written. `digits` counts the zeros before a point as well.
Digits : { value : U64, digits : U32, decimals : U32, sign : U32, point : U32, step : I32, count : U32, width : I32, font : U32 }

shape_of : Book, U32, Pen.Figure -> Digits
shape_of = |book, font, f| {
	value = if (f.value < 0) (0.U64).minus_wrap(f.value.to_u64_wrap()) else f.value.to_u64_wrap()
	decimals = f.decimals.min(19)
	digits = digits_of(value, 1).max(decimals + 1)
	sign = if (f.value < 0) book.ascii(font, 45) else if (f.plus and f.value > 0) book.ascii(font, 43) else 0
	point = if (decimals > 0) book.ascii(font, 46) else 0
	step = book.digit_width(font).to_i32_wrap()
	inked = |entry| if (cell_of(entry) == 0) 0 else 1
	# A book with no font draws no digits.
	count = if (step == 0) 0 else digits + inked(sign) + inked(point)
	{ value, digits, decimals, sign, point, step, count, width: step * digits.to_i32_wrap() + way(sign) + way(point), font }
}

digits_of : U64, U32 -> U32
digits_of = |value, n| if (value < 10) n else digits_of(value // 10, n + 1)

# Write a number from its last digit to its first. `end` is where digit `i`, counted from the
# last, ends on the line.
put_figure : Stage.Bytes, Book, Line, I32, Digits, U32, U64 -> Stage.Bytes
put_figure = |out0, book, line, end0, d, i0, rest0| {
	if d.step == 0 {
		return out0
	}
	# A loop and not a recursion. When the app has one call of a recursion that reads the book,
	# nightly-2026-12-16 copies the frame there.
	var $out = out0
	var $end = end0
	var $i = i0
	var $rest = rest0
	while $i < d.digits {
		entry = book.ascii(d.font, 48 + ($rest % 10).to_u32_wrap())
		start = $end - d.step
		# In the middle of its room.
		$out = glyph($out, line, entry, start + (d.step - way(entry)) // 2)
		$end = start
		if d.decimals > 0 and $i + 1 == d.decimals {
			$end = start - way(d.point)
			$out = glyph($out, line, d.point, $end)
		}
		$i = $i + 1
		$rest = $rest // 10
	}
	glyph($out, line, d.sign, $end - way(d.sign))
}
