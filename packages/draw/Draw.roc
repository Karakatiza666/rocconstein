import Key
import Pen
import gpu.Gfx
import math.Camera
import rb.Store
import stage.Stage
import text.Book
import "sprite.wgsl" as sprite_file : Str

sprite_source : Str
sprite_source = Gfx.wgsl(sprite_file)

## Sprites and text of a frame, from stores and from functions, in any phase of the `Stage` but
## `Casters`.
##
## ```roc
## # In a load task, with the config of the stage and the result of `Book.build`
## made = RoccoGpu.make!(gpu, Draw.kit(config, built))?
## art = Draw.handles(parts, built, made)
##
## # Each frame
## s2 = s1
## 	|> Draw.batch(art, Blend(0), w.rocks, alpha)
## 	|> Draw.paint(art, Screen, w.score, |pen, n| pen.count(gold, { value: n, decimals: 0, plus: Bool.False }, big, { x: 20, y: 40, z: 0 }))
## ```
##
## The draws of one phase keep the order of the calls. With `Blend`, a larger distance comes first.
Draw :: [].{

	## The GPU objects of a book. Upload the pixels of the book to the texture arrays `pictures`
	## and `fields`. `cells` is the buffer for the records of `Book.label_put`.
	Handles : { world : U64, over : U64, group : U64, records : U64, pictures : U64, fields : U64, cells : U64, book : Book }

	## Handles before the load. Nothing is drawn with them.
	no_handles : Draw.Handles
	no_handles = { world: 0, over: 0, group: 0, records: 0, pictures: 0, fields: 0, cells: 0, book: Book.empty }

	## The objects to make for a book: two pipelines, the cells, the inks and the empty pages. A book
	## with no picture has one texel in place of the page of 4 MB.
	kit : Stage.Config, Book.Built -> Gfx.Kit
	kit = |config, built| {
		page = |layers, format| {
			side = if (layers == 0) 1 else built.page
			{ size: Fixed({ width: side, height: side }), layers: layers.max(1), mips: 1, samples: 1, format, usage: [Sampled, CopyDst], data: [] }
		}
		buffer = |data| { size: data.len(), usage: [Storage, CopyDst], data }
		{
			shapes: [Draw.shape(config, Blend(0)), Draw.shape(config, Over)],
			buffers: [buffer(built.first_cells), buffer(built.book.inks())],
			textures: [page(built.picture_layers, Rgba8), page(built.field_layers, R8)],
			samplers: [{ filter: Linear, wrap: Clamp, compare: NoCompare, anisotropy: 1 }],
			groups: [{ shape: 0, group: 1, entries: [Buf(0), Buf(1), Tex(0), Samp(0), Tex(1)] }],
		}
	}

	handles : Stage.Parts, Book.Built, Gfx.Made -> Draw.Handles
	handles = |parts, built, made| {
		at = |list, i| list.get(i) ?? 0
		{
			world: at(made.pipelines, 0),
			over: at(made.pipelines, 1),
			group: at(made.groups, 0),
			records: parts.records,
			pictures: at(made.textures, 0),
			fields: at(made.textures, 1),
			cells: at(made.buffers, 0),
			book: built.book,
		}
	}

	## The pipeline of a phase. `Over` and `Screen` have the same one, and so have all phases in
	## the world but `Casters`.
	shape : Stage.Config, Stage.Phase -> Gfx.Shape
	shape = |config, phase| {
		# In `Opaque` too, a sprite does not write its depth.
		fit = Stage.fit_of(config, if (is_late(phase)) Over else Blend(0), Premultiplied)
		{
			contract: 1,
			source: Str.concat(fit.prelude, sprite_source),
			vertex: "vertex",
			fragment: "fragment",
			buffers: [],
			groups: [fit.group0, Draw.page_slots, fit.records],
			topology: TriangleStrip,
			cull: None,
			depth: fit.depth,
			color_targets: fit.color_targets,
			samples: fit.samples,
			bias: fit.bias,
		}
	}

	## Group 1 of the pipelines: cells, inks, pictures, sampler, fields.
	page_slots : List(Gfx.Slot)
	page_slots = [
		{ binding: 0, stages: BothStages, kind: Storage({ stride: 32 }) },
		{ binding: 1, stages: BothStages, kind: Storage({ stride: 32 }) },
		{ binding: 2, stages: FragmentStage, kind: Texture2dArray },
		{ binding: 3, stages: FragmentStage, kind: Sampler },
		{ binding: 4, stages: FragmentStage, kind: Texture2dArray },
	]

	## Each entity of a store draws itself with its method `draw`, at its pose between the last
	## two steps. When the frame buffer is full, the rest is left out.
	batch : Stage, Draw.Handles, Stage.Phase, Store(e), F32 -> Stage where [e.pose : e -> Store.Pose, e.draw : e, Pen, Store.Pose -> Pen]
	batch = |stage, art, phase, store, alpha|
		write(stage, art, phase, |pen| store.fold_drawn(alpha, pen, |p, _, item, at| item.draw(p, at)))

	## Like `batch` for a store in 3D, with the method `draw3`.
	batch3 : Stage, Draw.Handles, Stage.Phase, Store(e), F32 -> Stage where [e.pose3 : e -> Store.Pose3, e.draw3 : e, Pen, Store.Pose3 -> Pen]
	batch3 = |stage, art, phase, store, alpha|
		write(stage, art, phase, |pen| store.fold_drawn3(alpha, pen, |p, _, item, at| item.draw3(p, at)))

	## Which names of `labels3` show. The distances are in units from the eye. A name is solid up
	## to `solid`, fades from there and is gone at `gone`. At most `most` names show, the nearest.
	Labels : { solid : F32, gone : F32, most : U64 }

	## `batch3` for names over heads, in a `Deep` picture. Far names fade out, only the nearest
	## show, and a nearer name lies over a farther one. A wall that is nearer hides a name. The
	## names behind the camera do not count. A turn makes no allocation.
	labels3 : Stage, Draw.Handles, Store(e), F32, Draw.Labels -> Stage where [e.pose3 : e -> Store.Pose3, e.draw3 : e, Pen, Store.Pose3 -> Pen]
	labels3 = |stage, art, store, alpha, labels| {
		{ eye, forward, .. } = stage.eye_of()
		reach = reach_of(store, alpha, eye, forward, labels)
		store.fold_drawn3(alpha, stage, |s, _, item, at| {
			far = ahead(eye, forward, at)
			if far < 0 or far > reach or far >= labels.gone * labels.gone {
				s
			} else {
				distance = far.sqrt()
				part = if (distance <= labels.solid) 1 else (labels.gone - distance) / (labels.gone - labels.solid)
				# Each name is a draw of its own at its distance, which the stage sorts.
				write(s, art, Blend(distance), |pen| item.draw3(pen.faded(part), at))
			}
		})
	}

	## Drawing that belongs to no store, such as a score. Pass the values as `c`: a function that
	## captures nothing makes no allocation.
	paint : Stage, Draw.Handles, Stage.Phase, c, (Pen, c -> Pen) -> Stage
	paint = |stage, art, phase, c, f| write(stage, art, phase, |pen| f(pen, c))

	## From this frame on, the first image shows the picture of the second one, also inside of
	## texts, which keep the room of the first one. For example, a button of another gamepad.
	## Call it again when the pack of the first image arrives, because that writes its record.
	show_as : Stage, Draw.Handles, Book.Image, Book.Image -> Stage
	show_as = |stage, art, image, other| {
		# Empty for a book that is not loaded, so the stage writes nothing.
		record = art.book.cells().sublist({ start: 32 * other.cell().to_u64(), len: 32 })
		stage.write({ buffer: art.cells, offset: 32 * image.cell().to_u64() }, |b| b.list(record))
	}
}

is_late : Stage.Phase -> Bool
is_late = |phase|
	match phase {
		Over | Screen => True
		_ => False
	}

write : Stage, Draw.Handles, Stage.Phase, (Pen -> Pen) -> Stage
write = |stage, art, phase, f| {
	# A room starts at a multiple of 32, up to 28 bytes after the last one.
	most = (stage.left().minus_saturated(28) // 32).to_u32_wrap()
	if art.world == 0 or most == 0 or phase == Casters {
		stage
	} else {
		key = Key.make({})
		(s1, room) = stage.room(32, |b| f(Pen.over(key, b, most, art.book)).done(key))
		if room.bytes == 0 {
			s1
		} else {
			pipeline = if (is_late(phase)) art.over else art.world
			quads = { vertices: 4, instances: (room.bytes // 32).to_u32_wrap(), first_vertex: 0, first_instance: (room.offset // 32).to_u32_wrap() }
			s1.draw(phase, |d| d.pipeline(pipeline).group(1, art.group).group(2, art.records).draw(quads))
		}
	}
}

# The square of the distance from the eye, or -1 behind the camera.
ahead : { x : F32, y : F32, z : F32 }, { x : F32, y : F32, z : F32 }, Store.Pose3 -> F32
ahead = |eye, forward, at| {
	(x, y, z) = (at.x - eye.x, at.y - eye.y, at.z - eye.z)
	if (x * forward.x + y * forward.y + z * forward.z <= 0) -1 else x * x + y * y + z * z
}

# How many entities are in front of the camera and not farther than the root of `limit`.
within_of = |store, alpha, eye, forward, limit|
	store.fold_drawn3(alpha, 0.U64, |n, _, _, at| {
		far = ahead(eye, forward, at)
		if (far < 0 or far > limit) n else n + 1
	})

# The square of the distance up to which `labels3` shows: not above `gone`, and with at most
# `most` entities in it. A bisection counts the entities again and again, so it needs no list.
reach_of = |store, alpha, eye, forward, labels| {
	all = labels.gone * labels.gone
	if within_of(store, alpha, eye, forward, all) <= labels.most {
		all
	} else {
		var $low = 0.F32
		var $high = all
		var $i = 0.U8
		while $i < 20 {
			middle = ($low + $high) / 2
			if within_of(store, alpha, eye, forward, middle) <= labels.most {
				$low = middle
			} else {
				$high = middle
			}
			$i = $i + 1
		}
		$low
	}
}

# ------------------------------------------------------------ tests

spec : Book.Spec
spec = {
	..Book.tiny,
	images: [Book.icon("jump", ButtonA), Book.icon("cross", Cross)],
	words: [{ key: "gold", font: "tiny" }, { key: "go", font: "tiny" }],
	labels: { count: 1, width: 40, height: 40, font: "tiny" },
}

# The characters of the built-in font are 0.6 em or 153.6 steps wide, and an icon is 1.2 em.
built_of : (Str -> Str) -> Book.Built
built_of = |text_of| {
	sheets = Book.jobs(spec, text_of).map(
		|j| match j {
			Tiny(r) | Host(r) => Book.tiny_sheet(r).sheet
			File({ metrics: _, image: _, request: r }) => Book.tiny_sheet(r).sheet
		},
	)
	match Book.build(spec, text_of, sheets, [], Book.no_packs) {
		Ok(b) => b
		Err(e) => crash Str.inspect(e)
	}
}

sample : Book.Built
sample = built_of(|key| if (key == "gold") "A{n}{jump}" else "a b")

shown : Draw.Handles
shown = Draw.handles({ ..Stage.no_parts, records: 90 }, sample, { pipelines: [71, 72], buffers: [73, 74], textures: [75, 76], samplers: [77], groups: [78] })

ink : Book.InkId
ink = Book.ink(spec, "tiny")

style : Pen.Style
style = { ink, size: 10, unit: Px, colour: 0x8040_2010, align: Start }

origin : Pen.At
origin = { x: 0, y: 0, z: 0 }

here : Store.Pose
here = { x: 1, y: 2, angle: 0 }

white : F32, F32 -> Pen.Sprite
white = |w, h| { image: Book.white, w, h, tint: 0xFFFF_FFFF }

begun : U64 -> Stage
begun = |frame_bytes|
	Stage.new({ ..Stage.flat, frame_bytes }).install(Stage.no_parts).turn().begin(Field({ width: 100, height: 100 }), { width: 100, height: 100, scale: 1 })

u32_at : List(U8), U64 -> U32
u32_at = |bytes, i| bytes.sublist({ start: 4 * i, len: 4 }).fold_rev(0, |b, n| n * 256 + b.to_u32())

# The commands of a list, each with its words after the head.
Op : { op : U32, words : List(U32) }

ops_of : Stage -> List(Op)
ops_of = |stage| {
	bytes = stage.finish().commands()
	var $ops = []
	var $i = 1.U64
	while 4 * $i < bytes.len() {
		head = u32_at(bytes, $i)
		(size, skip) = if (head < 65536) (u32_at(bytes, $i + 1).to_u64(), 2) else (head.shr_zf_wrap(16).to_u64(), 1)
		at = $i
		$ops = $ops.append({ op: head.bitwise_and(0xFFFF), words: List.repeat(0.U32, size - skip).map_with_index(|_, k| u32_at(bytes, at + skip + k)) })
		$i = $i + size
	}
	$ops
}

# The records of each draw with 4 vertices, 8 words each.
draws_of : Stage -> List(List(List(U32)))
draws_of = |stage| {
	ops = ops_of(stage)
	# Buffer, offset in two words, bytes, then the frame buffer.
	data = ops.find_first(|o| o.op == 0x201).map_ok(|o| o.words.drop_first(4)) ?? []
	ops.keep_oks(
		|o| match o.words {
			[4, count, 0, first] if o.op == 0x107 => Ok(List.repeat(first.to_u64(), count.to_u64()).map_with_index(|f, i| data.sublist({ start: 8 * (f + i), len: 8 })))
			_ => Err({})
		},
	)
}

painted : (Pen -> Pen) -> List(List(U32))
painted = |f| draws_of(Draw.paint(begun(8192), shown, Screen, {}, |pen, _| f(pen))).first() ?? []

word_of : List(U32), U64 -> U32
word_of = |record, i| record.get(i) ?? 0

# The places on the line, in 1/256 em.
places : List(List(U32)) -> List(U32)
places = |records| records.map(|r| word_of(r, 4))

# The cells as characters of the font.
read : List(List(U32)) -> Str
read = |records| {
	code_of = |cell| List.repeat(33.U32, 94).map_with_index(|p, i| p + i.to_u32_wrap()).find_first(|c| sample.book.ascii(0, c).bitwise_and(0xFFFF) == cell) ?? 42
	Str.from_utf8(records.map(|r| code_of(word_of(r, 3).bitwise_and(0xFFFF)).to_u8_wrap())) ?? "?"
}

figure : I64, U32 -> Str
figure = |value, decimals| read(painted(|pen| pen.number({ value, decimals, plus: Bool.False }, style, origin)))

# Sprites.

# A quarter turn is 16384 of 65536. The flag of a world unit is on.
expect {
	image = Book.image(spec, "cross")
	painted(|pen| pen.sprite({ image, w: 3, h: 4, tint: 0x0403_0201 }, { x: 1, y: 2, angle: 1.5707964 })) == [[(1.F32).to_bits(), (2.F32).to_bits(), 0, 0x0100_0002, (3.F32).to_bits(), (4.F32).to_bits(), 0x0403_0201, 16384]]
}

expect painted(|pen| pen.glow(white(1, 1), here)).map(|r| word_of(r, 3)) == [0x0500_0000]
expect painted(|pen| pen.disc(white(1, 1), here)).map(|r| word_of(r, 3)) == [0x2100_0000]

# Negative angles and angles over a turn.
expect [(-1.571, 49150), (7.855, 16394)].all(|(angle, want)| painted(|pen| pen.sprite(white(1, 1), { ..here, angle })).map(|r| word_of(r, 7)) == [want])

expect painted(|pen| pen.sprite3(white(1, 1), { x: 1, y: 2, z: 3, qx: 1, qy: 0, qz: 0, qw: 0 })).map(|r| (word_of(r, 2), word_of(r, 7))) == [((3.F32).to_bits(), 0)]

# Texts.

# "a b": the space has no record. Word 3 has ink 1 and the flag of a glyph.
expect {
	records = painted(|pen| pen.text(Book.word(spec, "go"), style, { x: 5, y: 6, z: 7 }))
	read(records) == "ab" and places(records) == [0, 307] and records.all(|r| word_of(r, 0) == (5.F32).to_bits() and word_of(r, 1) == (6.F32).to_bits() and word_of(r, 2) == (7.F32).to_bits() and word_of(r, 3).shr_zf_wrap(16) == 0x0201 and word_of(r, 5) == (10.F32).to_bits() and word_of(r, 6) == 0x8040_2010 and word_of(r, 7) == 0)
}

expect painted(|pen| pen.text(Book.word(spec, "go"), { ..style, unit: World }, origin)).all(|r| word_of(r, 3).shr_zf_wrap(16) == 0x0301)

# "a b" is 461 steps wide. A place is an i16.
expect {
	first = |align| places(painted(|pen| pen.text(Book.word(spec, "go"), { ..style, align }, origin))).first()
	first(Middle) == Ok(65536 - 230) and first(End) == Ok(65536 - 461)
}

# "A", the digits from the last to the first, then the icon after them.
expect {
	records = painted(|pen| pen.count(Book.word(spec, "gold"), { value: 47, decimals: 0, plus: Bool.False }, style, origin))
	places(records) == [0, 308, 154, 462] and read(records.take_first(3)) == "A74" and word_of(records.last() ?? [], 3).bitwise_and(0xFFFF) == 1
}

# A number in a text counts for its width.
expect {
	records = painted(|pen| pen.count(Book.word(spec, "gold"), { value: 47, decimals: 0, plus: Bool.False }, { ..style, align: End }, origin))
	places(records).first() == Ok(65536 - 461 - 308)
}

# Numbers, from the last digit to the first.
expect [(0, 0, "0"), (1234, 0, "4321"), (-5, 0, "5-"), (1234, 1, "4.321"), (-4, 1, "4.0-"), (5, 3, "500.0"), (0, 2, "00.0"), (100, 0, "001")].all(|(value, decimals, want)| figure(value, decimals) == want)

expect figure(-9223372036854775808, 0) == "8085774586302733229-" and figure(9223372036854775807, 0) == "7085774586302733229"

# Over 19 decimals count as 19.
expect figure(1, 99) == "1000000000000000000.0"

# The sign, digits of 154 steps, and the point.
expect {
	at = |align| places(painted(|pen| pen.number({ value: 15, decimals: 1, plus: Bool.True }, { ..style, align }, origin)))
	at(Start) == [462, 308, 154, 0] and at(End) == [65536 - 154, 65536 - 308, 65536 - 462, 65536 - 616]
}

expect read(painted(|pen| pen.number({ value: 0, decimals: 0, plus: Bool.True }, style, origin))) == "0"

expect {
	label = |align| painted(|pen| pen.label(Book.label(spec, 0), { ..style, align }, origin)).map(|r| (word_of(r, 3), word_of(r, 4)))
	label(Start) == [(0x0201_0003, 0)] and label(Middle) == [(0x0A01_0003, 0)] and label(End) == [(0x1201_0003, 0)]
}

expect {
	records = painted(|pen| pen.dangerous_str("a é!", style, origin))
	read(records) == "a!" and places(records) == [0, 308]
}

# A full buffer.

# What does not fit is left out whole, and what fits after it is drawn.
expect {
	filled = |f| draws_of(Draw.paint(begun(8192), shown, Screen, {}, |pen, _| f(fill(pen, pen.room() - 1)))).first() ?? []
	spare = fill_count({})
	word = |pen| pen.text(Book.word(spec, "go"), style, origin)
	number = |pen| pen.number({ value: 12, decimals: 0, plus: Bool.False }, style, origin)
	count = |pen| pen.count(Book.word(spec, "gold"), { value: 1, decimals: 0, plus: Bool.False }, style, origin)
	string = |pen| pen.dangerous_str("ab", style, origin)
	last = |pen| pen.sprite(white(9, 9), here).sprite(white(8, 8), here).label(Book.label(spec, 0), style, origin)
	[word, number, count, string].all(|f| filled(|pen| last(f(pen))).map(|r| word_of(r, 4)).drop_first(spare - 1) == [(9.F32).to_bits()])
}

fill : Pen, U32 -> Pen
fill = |pen, n| if (n == 0) pen else fill(pen.sprite(white(1, 1), here), n - 1)

fill_count : {} -> U64
fill_count = |_| (draws_of(Draw.paint(begun(8192), shown, Screen, {}, |pen, _| fill(pen, 1000))).first() ?? []).len()

# Room for the text and not for its number.
expect painted(|pen| fill(pen, pen.room() - 3).count(Book.word(spec, "gold"), { value: 1250, decimals: 0, plus: Bool.False }, style, origin)).len() == fill_count({}) - 3

# After a room of 4 bytes, in a buffer with a size that is no multiple of 32.
expect {
	s = Draw.paint(begun(8220).room(4, |b| b.u32(1)).0, shown, Screen, {}, |pen, _| fill(pen, 1000))
	draws_of(s).len() == 1 and s.stats().dropped == 0
}

# Every record counts once.
expect {
	used = |f| {
		before = Pen.room
		records = painted(
			|pen| {
				next = f(pen)
				fill(next, before(pen) - before(next))
			},
		)
		records.len()
	}
	used(|pen| pen.dangerous_str("a é!", style, origin)) == 4 and used(|pen| pen.text(Book.word(spec, "go"), style, origin)) == 4 and used(|pen| pen.count(Book.word(spec, "gold"), { value: -47, decimals: 1, plus: Bool.False }, style, origin)) == 12 and used(|pen| pen.label(Book.label(spec, 0), style, origin)) == 2
}

# Batches.

Rock := { x : F32, z : F32 }.{
	pose : Rock -> Store.Pose
	pose = |r| { x: r.x, y: 0, angle: 0 }

	draw : Rock, Pen, Store.Pose -> Pen
	draw = |r, pen, at| pen.sprite({ image: Book.white, w: r.z, h: 1, tint: 0 }, at)

	pose3 : Rock -> Store.Pose3
	pose3 = |r| { x: r.x, y: 0, z: r.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	draw3 : Rock, Pen, Store.Pose3 -> Pen
	draw3 = |r, pen, at| pen.sprite3({ image: Book.white, w: r.z, h: 1, tint: 0 }, at)
}

rock : F32, F32 -> Rock
rock = |x, z| { x, z }

# Two batches of one phase stay in order, and each draws its own records.
expect {
	flat = Store.with_capacity(4).spawn(rock(1, 5)).0.spawn(rock(2, 6)).0
	deep = Store.with_capacity3(4).spawn3(rock(3, 7)).0
	s = Draw.batch3(Draw.batch(begun(8192), shown, Over, flat, 1), shown, Over, deep, 1)
	draws_of(s).map(|d| d.map(|r| (word_of(r, 0), word_of(r, 2), word_of(r, 4)))) == [[((1.F32).to_bits(), 0, (5.F32).to_bits()), ((2.F32).to_bits(), 0, (6.F32).to_bits())], [((3.F32).to_bits(), (7.F32).to_bits(), (7.F32).to_bits())]]
}

# The world phases have pipeline 71, `Over` and `Screen` have 72.
expect {
	one = |phase| Draw.paint(begun(8192), shown, phase, {}, |pen, _| pen.sprite(white(1, 1), here))
	pipelines = |phase| ops_of(one(phase)).keep_if(|o| o.op == 0x103).map(|o| o.words)
	groups = ops_of(one(Screen)).keep_if(|o| o.op == 0x104).map(|o| o.words.take_first(2))
	[Opaque, Sky, Blend(2), Debug].all(|p| pipelines(p) == [[71]]) and pipelines(Over) == [[72]] and pipelines(Screen) == [[72]] and ops_of(one(Casters)) == ops_of(begun(8192)) and groups.contains([1, 78]) and groups.contains([2, 90])
}

# No draw without pipelines, without records and with a full buffer.
expect {
	one = |s, handles| Draw.paint(s, handles, Screen, {}, |pen, _| pen.sprite(white(1, 1), here))
	nothing = Draw.paint(begun(8192), shown, Screen, {}, |pen, _| pen)
	full = Draw.paint(begun(8192), shown, Screen, {}, |pen, _| fill(pen, 1000))
	draws_of(one(begun(8192), Draw.no_handles)).is_empty() and draws_of(nothing).is_empty() and draws_of(one(full, shown)).len() == 1 and one(full, shown).stats().dropped == 0
}

# `show_as` writes the cell of "cross" over the one of "jump".
expect {
	(jump, cross) = (Book.image(spec, "jump"), Book.image(spec, "cross"))
	writes = ops_of(Draw.show_as(begun(8192), shown, jump, cross)).keep_if(|o| o.op == 0x201 and o.words.first() == Ok(73))
	record = sample.book.cells().sublist({ start: 64, len: 32 })
	writes.map(|o| o.words) == [[73, 32, 0, 32].concat(List.repeat(0.U32, 8).map_with_index(|_, i| u32_at(record, i)))] and ops_of(Draw.show_as(begun(8192), Draw.no_handles, jump, cross)).len() == ops_of(begun(8192)).len()
}

# The kit.

expect {
	kit = Draw.kit(Stage.solid, { ..sample, picture_layers: 1, first_cells: [1, 2, 3, 4] })
	sizes = kit.textures.map(|t| (t.size, t.layers, t.format))
	sizes == [(Fixed({ width: 1024, height: 1024 }), 1, Rgba8), (Fixed({ width: 1024, height: 1024 }), 1, R8)] and kit.buffers.map(|b| b.data) == [[1, 2, 3, 4], sample.book.inks()] and kit.buffers.all(|b| b.size == b.data.len()) and kit.groups.map(|g| (g.group, g.entries.len())) == [(1, Draw.page_slots.len())]
}

# A book with no picture has one texel in place of their page. The page of its letters is whole.
expect Draw.kit(Stage.solid, { ..sample, picture_layers: 0 }).textures.map(|t| (t.size, t.layers)) == [(Fixed({ width: 1, height: 1 }), 1), (Fixed({ width: 1024, height: 1024 }), 1)]

# A sprite tests the depth of the world and does not write it. `Over` has no depth.
expect {
	(world, over) = (Draw.shape(Stage.solid, Opaque), Draw.shape(Stage.solid, Screen))
	writes = match world.depth {
		Depth(d) => d.write
		NoDepth => True
	}
	!writes and over.depth == NoDepth and world.groups.len() == 3 and world.source != over.source
}

# Names over heads (`labels3`). The camera is at the origin and looks along +z.

Head := { z : F32 }.{
	alive : Head -> Bool
	alive = |_| True

	pose3 : Head -> Store.Pose3
	pose3 = |h| { x: 0, y: 0, z: h.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	draw3 : Head, Pen, Store.Pose3 -> Pen
	draw3 = |_, pen, at| pen.sprite3(white(1, 1), at)
}

heads : List(F32) -> Store(Head)
heads = |list| list.fold(Store.with_capacity3(list.len()), |all, z| all.spawn3(Head.({ z: z })).0)

ahead_of : Stage
ahead_of = Stage.new({ ..Stage.solid, frame_bytes: 8192 }).install(Stage.no_parts).turn().begin(Deep(Camera.look_at({ x: 0, y: 0, z: 0 }, { x: 0, y: 0, z: 1 })), { width: 100, height: 100, scale: 1 })

# The distance and the alpha of each name, draw after draw.
names_of : Stage -> List((F32, U32))
names_of = |stage| draws_of(stage).map(|d| d.map(|r| (F32.from_bits(word_of(r, 2)), word_of(r, 6).shr_zf_wrap(24)))).fold([], |all, d| all.concat(d))

labelled : List(F32), Draw.Labels -> List((F32, U32))
labelled = |list, labels| names_of(Draw.labels3(ahead_of, shown, heads(list), 1, labels))

# The nearest two of four, the farther one first. A name behind the camera does not count.
expect labelled([2, 9, -3, 5, 7], { solid: 50, gone: 100, most: 2 }) == [(5, 255), (2, 255)]

# Solid up to `solid`, half at the middle of the fade, nothing from `gone` on.
expect labelled([2, 6, 8, 9], { solid: 4, gone: 8, most: 10 }) == [(6, 127), (2, 255)]

# No name with a limit of 0, and no draw for an empty store.
expect labelled([2, 6], { solid: 4, gone: 8, most: 0 }).is_empty() and labelled([], { solid: 4, gone: 8, most: 4 }).is_empty()

# Names of two stores are in the order of their distances.
expect {
	all = { solid: 50, gone: 100, most: 10 }
	two = Draw.labels3(Draw.labels3(ahead_of, shown, heads([3, 9]), 1, all), shown, heads([6, 1]), 1, all)
	names_of(two).map(|(z, _)| z) == [9, 6, 3, 1]
}

# A faded pen fades what it draws, and fading it again multiplies.
expect {
	alphas = |f| painted(f).map(|r| word_of(r, 6).shr_zf_wrap(24))
	alphas(|pen| pen.faded(0.5).sprite(white(1, 1), here)) == [127] and alphas(|pen| pen.faded(0.5).faded(0.5).sprite(white(1, 1), here)) == [63] and alphas(|pen| pen.faded(2).text(Book.word(spec, "go"), style, origin)) == [128, 128]
}
