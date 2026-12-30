import assets.Look
import math.Math
import math.Pose
import math.Quat
import math.Vec3
import phys.Phys
import rocl.Doc
import rocl.Lex
import rocl.Words
import scene.Level

## A row of the level as the panel shows it. The IDE does not have the code of the game, so a kind
## is a text here, and a model of a pack is a box.
##
## | Field | Meaning |
## |---|---|
## | `number`, `owner` | as in `Level.Row` |
## | `line` | the line of its item in the `.rocl` file, in the text that the rows belong to. A thing that Roc code made has the line of its owner |
## | `at` | its pose in the level |
## | `drawn` | `Model`: with this look. `Marker`: a dot of this colour with an arrow, for a thing that is only a place. `Hidden`: the edges of a body that the game does not draw. `Nothing`: a group |
## | `shape` | what a ray hits, around `at` |
## | `label` | its name, else its kind, else the name of its model |
Shown := {
	number : U64,
	owner : [Level, Row(U64)],
	line : U64,
	at : Pose.Flat,
	drawn : [Model(Look), Marker(U32), Hidden, Nothing],
	shape : Shape,
	label : Str,
}.{

	Shape : [Box(Vec3.Vec3), Ball(F32), Capsule({ r : F32, half : F32 })]

	Row : Level.Row(Str)

	## What is known of the model of a pack, by its id. `radius`: of the model with the scale 1.
	Known : U32 -> [Loaded(F32), NotLoaded]

	of_rows : List(Row), Doc, Known -> List(Shown)
	of_rows = |rows, doc, known|
		rows.fold(
			List.with_capacity(rows.len()),
			|out, row| {
				line = match row.owner {
					Row(i) if row.line == 0 => out.get(i).map_ok(|o| o.line) ?? 0
					_ => row.line.to_u64()
				}
				{ drawn, shape, label } = choose(row, known, |{}| model_name(doc, line))
				out.append({ number: row.number, owner: row.owner, line, at: row.at, drawn, shape, label })
			},
		)

	## How a thing looks. This is the one place that decides it, also for the looks that a game may
	## export later, and for the models of a loaded pack. `model_of` gives the name of the model of a
	## pack, as the text has it.
	choose : Row, Known, ({} -> Str) -> { drawn : [Model(Look), Marker(U32), Hidden, Nothing], shape : Shape, label : Str }
	choose = |row, known, model_of| {
		kind = match row.kind {
			Kind(text) => tag(text)
			Plain => ""
		}
		label = if (row.name == "") kind else row.name
		body = match row.body {
			Body(spec) => shape_of(spec.shape)
			NoBody => Err(NoShape)
		}
		match (row.look, body) {
			(Show(look), _) if look.model < Shown.built_in => {
				# A body with no colour of its own is grey: its kind says more.
				seen = if (look.colour == grey and kind != "") tag_colour(kind) else look.colour
				{ drawn: Model({ ..look, colour: seen }), shape: look_shape(look), label }
			}
			(Show(look), _) => {
				name = model_of({})
				title = if (name == "") label else name
				match known(look.model) {
					Loaded(radius) => return { drawn: Model(look), shape: body ?? Ball(radius * look.sx.abs().max(look.sy.abs()).max(look.sz.abs())), label: title }
					NotLoaded => {}
				}
				h = match body {
					Ok(shape) => half_size(shape)
					Err(NoShape) => { x: 0.5 * look.sx.abs(), y: 0.5 * look.sy.abs(), z: 0.5 * look.sz.abs() }
				}
				{ drawn: Model(Look.box(h.x, h.y, h.z, if (kind == "") pack_colour else tag_colour(kind))), shape: Box(h), label: title }
			}
			(NoLook, Ok(shape)) => { drawn: Hidden, shape, label }
			(NoLook, Err(NoShape)) if label == "" => { drawn: Nothing, shape: Ball(0), label }
			(NoLook, Err(NoShape)) => { drawn: Marker(if (kind == "") place_colour else tag_colour(kind)), shape: Ball(Shown.marker_size), label }
		}
	}

	is_drawn : Shown -> Bool
	is_drawn = |s|
		match s.drawn {
			Nothing => False
			_ => True
		}

	## The models that need no pack: `Models.built_in` of the package `draw`.
	built_in : U32
	built_in = 5

	## The radius of the dot of a marker.
	marker_size : F32
	marker_size = 0.2

	half_size : Shape -> Vec3.Vec3
	half_size = |shape|
		match shape {
			Box(h) => h
			Ball(r) => { x: r, y: r, z: r }
			Capsule({ r, half }) => { x: r, y: r + half, z: r }
		}

	## The distance along a ray to the thing. `dir` has length 1.
	hit : Shown, { origin : Vec3.Vec3, dir : Vec3.Vec3 } -> Try(F32, [Miss])
	hit = |s, ray| {
		{ pos, rot } = Pose.of_flat(s.at)
		undo = Quat.conjugate(rot)
		from = Quat.rotate(Vec3.sub(ray.origin, pos), undo)
		dir = Quat.rotate(ray.dir, undo)
		match s.shape {
			Box(h) => hit_box(from, dir, h)
			Ball(r) => hit_ball(from, dir, r)
			Capsule({ r, half }) => [hit_side(from, dir, r, half), hit_ball({ ..from, y: from.y - half }, dir, r), hit_ball({ ..from, y: from.y + half }, dir, r)].fold(Err(Miss), nearer)
		}
	}

	nearer : Try(F32, [Miss]), Try(F32, [Miss]) -> Try(F32, [Miss])
	nearer = |a, b|
		match (a, b) {
			(Ok(x), Ok(y)) => Ok(x.min(y))
			(Ok(x), Err(_)) => Ok(x)
			_ => b
		}
}

# `Thing` gives this colour to a body with no colour and no look.
grey : U32
grey = 0xFFB0_B0B0

# A named place without a kind.
place_colour : U32
place_colour = 0xFF80_7060

pack_colour : U32
pack_colour = 0xFFC8_B8A0

# `Crate` of `Crate({ hp: 3 })`, and of `Kind.Crate({ hp: 3 })`.
tag : Str -> Str
tag = |text| {
	head = text.split_on("(").first() ?? text
	head.split_on(".").last() ?? head
}

# Colours that differ from each other and from the grey of a wall, r in the low byte.
palette : List(U32)
palette = [0xFF4B_7BE8, 0xFF3F_B8F2, 0xFF5A_B45A, 0xFFC8_8A3C, 0xFFB4_5AA0, 0xFF5A_50D8, 0xFFA8_A830, 0xFF9A_70E8, 0xFF38_90B0, 0xFFD0_7070]

# The same tag has the same colour in each game and on each day.
tag_colour : Str -> U32
tag_colour = |name| {
	hash = name.to_utf8().fold(2166136261.U32, |h, b| h.bitwise_xor(b.to_u32()).times_wrap(16777619))
	palette.get((hash.shr_zf_wrap(8) % palette.len().to_u32_wrap()).to_u64()) ?? grey
}

shape_of : Phys.Shape -> Try(Shown.Shape, [NoShape])
shape_of = |shape|
	match shape {
		Box({ hx, hy, hz }) => Ok(Box({ x: hx, y: hy, z: hz }))
		Sphere({ r }) => Ok(Ball(r))
		Capsule({ r, half }) => Ok(Capsule({ r, half }))
		# The points of a mesh are in the game only.
		_ => Err(NoShape)
	}

look_shape : Look -> Shown.Shape
look_shape = |l|
	match l.model {
		1 if l.sx == l.sy and l.sy == l.sz => Ball(l.sx)
		2 => Capsule({ r: l.sx, half: l.sy })
		# The plane has no height, and a ray along it would miss it.
		3 => Box({ x: l.sx, y: 0.01, z: l.sz })
		_ => Box({ x: l.sx, y: l.sy, z: l.sz })
	}

# `Props.crate` of `Look.model(Props.crate)`, in the item of the line or in a look that it owns.
model_name : Doc, U64 -> Str
model_name = |doc, line| {
	items = Doc.items(doc)
	index = items.find_first_index(|i| i.line == line) ?? items.len()
	item_end = items.get(index).map_ok(|i| i.next) ?? index
	src = Doc.bytes(doc)
	var $i = index
	var $name = ""
	while $i < item_end and $name == "" {
		match items.get($i) {
			Ok(item) if $i == index or item.owner == Owner(index) => {
				tokens = Words.tokens(src, item.at + item.piece.expr, item.at + item.piece.end)
				# A thing that it owns has a model of its own.
				is_look = tokens.first().map_ok(|t| Lex.bytes(src, t)) == Ok("Look".to_utf8())
				$name = if ($i == index or is_look) name_in(src, tokens) else ""
			}
			_ => {}
		}
		$i = $i + 1
	}
	$name
}

name_in : List(U8), List(Lex.Token) -> Str
name_in = |src, tokens| {
	word = |t| Str.from_utf8_lossy(Lex.bytes(src, t))
	var $name = ""
	var $rest = tokens
	while $name == "" and $rest.len() > 4 {
		match $rest.take_first(4).map(word) {
			["Look", ".", "model", "("] => {
				depth = $rest.get(3).map_ok(|t| t.depth) ?? 0
				$name = Str.join_with($rest.drop_first(4).keep_until(|t| t.kind == Close and t.depth == depth).map(word), "")
			}
			_ => {}
		}
		$rest = $rest.drop_first(1)
	}
	$name
}

hit_box : Vec3.Vec3, Vec3.Vec3, Vec3.Vec3 -> Try(F32, [Miss])
hit_box = |from, dir, h| {
	slab : (F32, F32), (F32, F32, F32) -> (F32, F32)
	slab = |(near, far), (o, d, half)|
		if d.abs() < 0.0000001 {
			if (o.abs() > half) (1, 0) else (near, far)
		} else {
			(a, b) = ((0 - half - o) / d, (half - o) / d)
			(near.max(a.min(b)), far.min(a.max(b)))
		}
	(near, far) = [(from.x, dir.x, h.x), (from.y, dir.y, h.y), (from.z, dir.z, h.z)].fold((-1000000, 1000000), slab)
	if (near > far or far < 0) Err(Miss) else Ok(near.max(0))
}

hit_ball : Vec3.Vec3, Vec3.Vec3, F32 -> Try(F32, [Miss])
hit_ball = |from, dir, r| root(1, Vec3.dot(from, dir), Vec3.dot(from, from) - r * r)

# The side of a capsule, without its round ends.
hit_side : Vec3.Vec3, Vec3.Vec3, F32, F32 -> Try(F32, [Miss])
hit_side = |from, dir, r, half| {
	t = root(dir.x * dir.x + dir.z * dir.z, from.x * dir.x + from.z * dir.z, from.x * from.x + from.z * from.z - r * r)?
	if ((from.y + t * dir.y).abs() <= half) Ok(t) else Err(Miss)
}

# The first `t` of `a t^2 + 2 b t + c = 0` that is not behind the eye.
root : F32, F32, F32 -> Try(F32, [Miss])
root = |a, b, c| {
	d = b * b - a * c
	if a < 0.0000001 or d < 0 {
		Err(Miss)
	} else {
		(near, far) = ((0 - b - Math.sqrt(d)) / a, (0 - b + Math.sqrt(d)) / a)
		if (far < 0) Err(Miss) else Ok(near.max(0))
	}
}

plain : Shown.Row
plain = { number: 0, at: Phys.identity, name: "", line: 2, owner: Level, kind: Plain, body: NoBody, look: NoLook }

box_body : [NoBody, Body(Phys.Spec)]
box_body = Body(Phys.solid(Box({ hx: 1, hy: 2, hz: 3 }), Phys.identity))

chosen : Shown.Row -> (Str, Shown.Shape, Str)
chosen = |row| {
	c = Shown.choose(row, |_| NotLoaded, |{}| "Props.crate")
	(Str.inspect(c.drawn), c.shape, c.label)
}

model_text : Look -> Str
model_text = |l| {
	drawn : [Model(Look), Marker(U32), Hidden, Nothing]
	drawn = Model(l)
	Str.inspect(drawn)
}

# The looks of the text win. A grey body takes the colour of its kind.
expect chosen({ ..plain, look: Show(Look.ball(2, 7)), kind: Kind("Lamp") }) == (model_text(Look.ball(2, 7)), Ball(2), "Lamp")
expect chosen({ ..plain, body: box_body, look: Show(Look.box(1, 2, 3, grey)), kind: Kind("Crate({ hp: 3 })"), name: "c" }) == (model_text(Look.box(1, 2, 3, tag_colour("Crate"))), Box({ x: 1, y: 2, z: 3 }), "c")
expect chosen({ ..plain, body: box_body, look: Show(Look.box(1, 2, 3, grey)) }) == (model_text(Look.box(1, 2, 3, grey)), Box({ x: 1, y: 2, z: 3 }), "")
# A model of a pack is a box with the size of the body and the name of the model.
expect chosen({ ..plain, body: box_body, look: Show(Look.model({ id: 65539 })), name: "c" }) == (model_text(Look.box(1, 2, 3, pack_colour)), Box({ x: 1, y: 2, z: 3 }), "Props.crate")
expect chosen({ ..plain, look: Show(Look.model({ id: 65539 }).scale(2)) }) == (model_text(Look.box(1, 1, 1, pack_colour)), Box({ x: 1, y: 1, z: 1 }), "Props.crate")
# A loaded model has its own look, and a ray hits its body, else the ball around it.
expect {
	look = Look.model({ id: 65539 }).scale(2)
	of = |body| {
		c = Shown.choose({ ..plain, look: Show(look), body }, |id| if (id == 65539) Loaded(1.5) else NotLoaded, |{}| "Props.crate")
		(Str.inspect(c.drawn), c.shape, c.label)
	}
	of(NoBody) == (model_text(look), Ball(3), "Props.crate") and of(box_body) == (model_text(look), Box({ x: 1, y: 2, z: 3 }), "Props.crate")
}
expect chosen({ ..plain, body: box_body }) == ("Hidden", Box({ x: 1, y: 2, z: 3 }), "")
expect chosen({ ..plain, kind: Kind("Kind.Start") }) == ("Marker(${tag_colour("Start").to_str()})", Ball(Shown.marker_size), "Start")
expect chosen({ ..plain, name: "spot" }) == ("Marker(${place_colour.to_str()})", Ball(Shown.marker_size), "spot")
expect chosen(plain) == ("Nothing", Ball(0), "")

expect ["Start", "Lamp", "Crate", "Guard"].map(tag_colour).fold([], |l, c| if (l.contains(c)) l else l.append(c)).len() == 4

# A row of Roc code has the line of its owner. The name of a model comes from the item or from a look
# that it owns, not from another item.
expect {
	doc = Doc.read("y : Level({})\ny = Level.new({})\n\ta = Thing.new({}).look(Look.model(Props.crate).scale(2))\n\tb = Thing.new({})\n\t\tLook.model(names.barrel)\n\tc = Thing.new({})\n\t\td = Thing.new({}).look(Look.model(Props.x))\n")
	model = Show(Look.model({ id: 65539 }))
	rows = [{ ..plain, line: 3, look: model }, { ..plain, line: 0, owner: Row(0) }, { ..plain, line: 4, look: model }, { ..plain, line: 6, look: model }]
	Shown.of_rows(rows, doc, |_| NotLoaded).map(|s| (s.line, s.label)) == [(3, "Props.crate"), (3, ""), (4, "names.barrel"), (6, "")]
}

shown_at : Shown.Shape, Pose.Flat -> Shown
shown_at = |shape, at| { number: 0, owner: Level, line: 1, at, drawn: Nothing, shape, label: "" }

down : F32, F32 -> { origin : Vec3.Vec3, dir : Vec3.Vec3 }
down = |x, z| { origin: { x, y: 10, z }, dir: { x: 0, y: -1, z: 0 } }

is_near : Try(F32, [Miss]), F32 -> Bool
is_near = |hit, want|
	match hit {
		Ok(t) => (t - want).abs() < 0.001
		Err(Miss) => False
	}

expect {
	at = { ..Phys.identity, x: 5, y: 1 }
	box = shown_at(Box({ x: 2, y: 1, z: 0.5 }), at)
	turned = shown_at(Box({ x: 2, y: 1, z: 0.5 }), Pose.flat({ pos: { x: 5, y: 1, z: 0 }, rot: Quat.from_axis_angle({ x: 0, y: 1, z: 0 }, 1.5707964) }))
	is_near(box.hit(down(6.9, 0)), 8) and box.hit(down(5, 1.9)) == Err(Miss) and is_near(turned.hit(down(5, 1.9)), 8) and turned.hit(down(6.9, 0)) == Err(Miss)
}
expect {
	rod = shown_at(Capsule({ r: 0.5, half: 1 }), Phys.identity)
	side = |y| { origin: { x: -10, y, z: 0 }, dir: { x: 1, y: 0, z: 0 } }
	is_near(rod.hit(down(0, 0)), 8.5) and is_near(rod.hit(side(0.9)), 9.5) and is_near(rod.hit(side(1.3)), 9.6) and rod.hit(side(1.6)) == Err(Miss)
}
# What is behind the eye is no hit, and an eye inside of a thing hits it at once.
expect {
	ball = shown_at(Ball(1), { ..Phys.identity, y: 12 })
	ball.hit(down(0, 0)) == Err(Miss) and shown_at(Ball(1), { ..Phys.identity, y: 10 }).hit(down(0, 0)) == Ok(0) and shown_at(Box({ x: 1, y: 1, z: 1 }), { ..Phys.identity, y: 12 }).hit(down(0, 0)) == Err(Miss)
}
