import assets.Look
import math.Pose
import math.Quat
import phys.Phys
import Ref

## One thing of a level: a wall, a prop, a spawn of the game, or a prefab with things inside.
##
##     Thing.wall(1.2, 0.5, 0.9).at(-6, 0.5, 6).named(names.table).things([
##         Thing.prop(Capsule({ r: 0.1, half: 0.1 })).at(0.4, 0.7, 0).paint(0xFF30_70A0),
##     ])
##
## `k` is a tag of the game that says what a thing is. Write the tag with its type,
## `Thing.spawn(Kind.Lamp)`, because then the compiler marks a wrong tag at its own line. For
## `Thing.spawn(Lamp)` it can mark a line further out.
##
## The place of a thing is relative to its owner. The owner gives only the place at the start: a
## dynamic prop does not carry what it owns.
##
## A prefab is a function that gives a thing:
##
##     hut = |h| Thing.wall(2, h / 2, 2).at(0, h / 2, 0).things([
##         Thing.spawn(Kind.Lamp).at(0, h / 2, 0).named(names.lamp),
##     ])
##
##     hut(4).at(12, 0, 0).edit(names.lamp, |t| t.at(0, 1, 0))
##
## `at` moves the thing as it is, with the places and turns from before. So this hut stands at
## (12, 2, 0), and `.at(1, 0, 0).at(2, 0, 0)` is a place of 3. Only the first `at` inside `edit`
## replaces the place, because `edit` corrects a thing.
Thing(k) :: {
	# The last place and turn, around those from before in `inner`.
	at : Phys.Pose,
	inner : Phys.Pose,
	# `at` replaces the last place (in `edit`).
	corrects : Bool,
	name : [NoName, Name(Str)],
	line : U32,
	kind : [Plain, Kind(k)],
	body : [NoBody, Body(Phys.Spec)],
	look : [Auto, Painted(U32), Show(Look), Hidden],
	things : List(Thing(k)),
}.{

	## Nothing itself: a marker when it has a name, a group when it owns things.
	new : {} -> Thing(k)
	new = |_| { at: Phys.identity, inner: Phys.identity, corrects: False, name: NoName, line: 0, kind: Plain, body: NoBody, look: Auto, things: [] }

	## An entity of the game with no body in the level.
	spawn : k -> Thing(k)
	spawn = |k| Thing.new({}).is(k)

	## A box that never moves, by its half sizes.
	wall : F32, F32, F32 -> Thing(k)
	wall = |hx, hy, hz| shaped(Box({ hx, hy, hz }), Static)

	## A body that falls and that others push.
	prop : Phys.Shape -> Thing(k)
	prop = |shape| shaped(shape, Dynamic)

	## A body that only the game moves, such as a door or a lift.
	mover : Phys.Shape -> Thing(k)
	mover = |shape| shaped(shape, Kinematic)

	## A thing with this body. The pose of the spec is not used.
	body : Phys.Spec -> Thing(k)
	body = |spec| { ..Thing.new({}), body: Body(spec) }

	## A place relative to the owner. What the thing had before, a place or a turn, moves along.
	at : Thing(k), F32, F32, F32 -> Thing(k)
	at = |t, x, y, z| if t.corrects {
		{ ..t, at: { ..t.at, x, y, z }, corrects: False }
	} else {
		{ ..t, inner: total(t), at: { ..Phys.identity, x, y, z } }
	}

	## A turn in radians about an axis of the thing, at its last place and after the turns there.
	## So `hut(3).at(12, 0, 0).turn(Y, 1)` turns the whole hut about (12, 0, 0).
	turn : Thing(k), [X, Y, Z], F32 -> Thing(k)
	turn = |t, axis, angle| {
		unit = match axis {
			X => { x: 1, y: 0, z: 0 }
			Y => { x: 0, y: 1, z: 0 }
			Z => { x: 0, y: 0, z: 1 }
		}
		{ pos, rot } = Pose.of_flat(t.at)
		{ ..t, at: Pose.flat({ pos, rot: Quat.mul(rot, Quat.from_axis_angle(unit, angle)) }) }
	}

	## What the thing is for the game. With a body, this makes the body an entity.
	is : Thing(k), k -> Thing(k)
	is = |t, k| { ..t, kind: Kind(k) }

	named : Thing(k), Ref -> Thing(k)
	named = |t, r| match r.path() {
		[name] => { ..t, name: Name(name) }
		_ => crash "named(${r.text()}): a thing has one name, not a path"
	}

	## Change the physics spec, such as its layer or material:
	## `.tune(|s| { ..s, layer: 2, report: True })`.
	tune : Thing(k), (Phys.Spec -> Phys.Spec) -> Thing(k)
	tune = |t, f| match t.body {
		Body(spec) => { ..t, body: Body(f(spec)) }
		NoBody => crash "tune: ${t.text()} has no body"
	}

	## How it looks, in place of the shape of its body.
	look : Thing(k), Look -> Thing(k)
	look = |t, l| { ..t, look: Show(l) }

	## The colour (0xAABBGGRR) of its look, or of the shape of its body. A body with no colour and
	## no look is grey.
	paint : Thing(k), U32 -> Thing(k)
	paint = |t, colour| match t.look {
		Show(l) => { ..t, look: Show(l.tint(colour)) }
		_ => { ..t, look: Painted(colour) }
	}

	## Not drawn, such as a wall that keeps the player inside.
	hidden : Thing(k) -> Thing(k)
	hidden = |t| { ..t, look: Hidden }

	## Add things that this one owns.
	things : Thing(k), List(Thing(k)) -> Thing(k)
	things = |t, more| { ..t, things: t.things.concat(more) }

	## A group of `count` of this thing, each `(x, y, z)` further than the one before. A name gets a
	## number: `post#0`, `post#1` (`Ref.nth`).
	##
	##     crate.at(-7, 0.5, 0).copies(8, (2, 0, 0))
	copies : Thing(k), U64, (F32, F32, F32) -> Thing(k)
	copies = |t, count, (x, y, z)| {
		each = List.repeat(t, count).map_with_index(
			|c, i| {
				n = i.to_f32()
				name = match c.name {
					Name(whole) => Name("${whole}#${i.to_str()}")
					NoName => NoName
				}
				{ ..c, name, at: { ..c.at, x: c.at.x + n * x, y: c.at.y + n * y, z: c.at.z + n * z } }
			},
		)
		Thing.new({}).things(each)
	}

	## Change the one thing inside that has this name. Give the path when there are more:
	## `street.edit(hut_b.inner(lamp), ..)`.
	edit : Thing(k), Ref, (Thing(k) -> Thing(k)) -> Thing(k)
	edit = |t, r, f| {
		(changed, count) = edit_in(t, r.path(), f)
		if count == 1 {
			changed
		} else if count == 0 {
			crash "edit(${r.text()}): nothing in ${t.text()} has that name. ${Ref.listed(names_in([], t))}"
		} else {
			crash "edit(${r.text()}): ${t.text()} has ${count.to_str()} things of that name. Say which one with `inner`"
		}
	}

	## For a `.rocl` file: add an item of the source line `line`.
	own : Thing(k), U32, c -> Thing(k) where [c.to_thing_part : c -> [LookPart(Look), ThingPart(Thing(k))]]
	own = |t, line, c| match c.to_thing_part() {
		ThingPart(inner) => { ..t, things: t.things.append(inner.on_line(line)) }
		LookPart(l) => match t.look {
			Auto => { ..t, look: Show(l) }
			_ => crash "line ${line.to_str()}: ${t.text()} has a look already"
		}
	}

	to_thing_part : Thing(k) -> [ThingPart(Thing(k))]
	to_thing_part = |t| ThingPart(t)

	to_level_part : Thing(k) -> [ThingPart(Thing(k))]
	to_level_part = |t| ThingPart(t)

	## Engine: the line of the thing in its `.rocl` file.
	on_line : Thing(k), U32 -> Thing(k)
	on_line = |t, line| { ..t, line }

	## Engine: the thing for a message: its line and its name or place.
	text : Thing(k) -> Str
	text = |t| {
		what = match t.name {
			Name(name) => "`${name}`"
			NoName => "the thing at (${t.at.x.to_str()}, ${t.at.y.to_str()}, ${t.at.z.to_str()})"
		}
		if (t.line == 0) what else "${what} (line ${t.line.to_str()})"
	}

	## Engine: false for a body with a size of 0 or less.
	is_solid : Phys.Shape -> Bool
	is_solid = |shape| match shape {
		Box({ hx, hy, hz }) => hx > 0 and hy > 0 and hz > 0
		Sphere({ r }) => r > 0
		Capsule({ r, half }) => r > 0 and half >= 0
		_ => True
	}

	## Engine: the fields, for `Level.build`.
	parts : Thing(k) -> { at : Phys.Pose, name : Str, line : U32, kind : [Plain, Kind(k)], body : [NoBody, Body(Phys.Spec)], look : [NoLook, Show(Look)], things : List(Thing(k)) }
	parts = |t| {
		name = name_of(t)
		look_of = match t.look {
			Hidden => NoLook
			Show(l) => Show(l)
			Auto => shape_look(t.body, grey)
			Painted(colour) => match shape_look(t.body, colour) {
				Show(l) => Show(l)
				NoLook => crash "${t.text()}: `paint` needs a look, or a body that is a box, a ball or a capsule"
			}
		}
		body_of = match t.body {
			NoBody => NoBody
			Body(spec) => if (is_solid(spec.shape)) Body(spec) else crash "${t.text()}: the sizes of a body are above 0, not ${Str.inspect(spec.shape)}"
		}
		{ at: total(t), name, line: t.line, kind: t.kind, body: body_of, look: look_of, things: t.things }
	}
}

# The whole pose, relative to the owner.
total : Thing(k) -> Phys.Pose
total = |t| Pose.flat(Pose.compose(Pose.of_flat(t.at), Pose.of_flat(t.inner)))

corrected : Thing(k), (Thing(k) -> Thing(k)) -> Thing(k)
corrected = |t, f| { ..f({ ..t, corrects: True }), corrects: False }

grey : U32
grey = 0xFFB0_B0B0

shaped : Phys.Shape, Phys.Kind -> Thing(k)
shaped = |shape, kind| {
	spec : Phys.Spec
	spec = { ..Phys.solid(shape, Phys.identity), kind }
	Thing.body(spec)
}

shape_look : [NoBody, Body(Phys.Spec)], U32 -> [NoLook, Show(Look)]
shape_look = |body, colour| match body {
	Body({ shape: Box({ hx, hy, hz }), .. }) => Show(Look.box(hx, hy, hz, colour))
	Body({ shape: Sphere({ r }), .. }) => Show(Look.ball(r, colour))
	Body({ shape: Capsule({ r, half }), .. }) => Show(Look.capsule(r, half, colour))
	_ => NoLook
}

name_of : Thing(k) -> Str
name_of = |t| match t.name {
	Name(name) => name
	NoName => ""
}

names_in : List(Str), Thing(k) -> List(Str)
names_in = |out, t| t.things.fold(out, |l, c| names_in(if (name_of(c) == "") l else l.append(name_of(c)), c))

# Change what the path leads to below `t`. A thing that has the first name of the path is the
# start of the rest of it. The count says how many things were changed.
edit_in : Thing(k), List(Str), (Thing(k) -> Thing(k)) -> (Thing(k), U64)
edit_in = |t, path, f| {
	(things, count) = t.things.fold(
		([], 0),
		|(out, n), c| {
			(c2, more) = match path {
				[name, .. as rest] if name_of(c) == name => if (rest.is_empty()) (corrected(c, f), 1) else edit_in(c, rest, f)
				_ => edit_in(c, path, f)
			}
			(out.append(c2), n + more)
		},
	)
	({ ..t, things }, count)
}

# ------------------------------------------------------------ tests

Kind := [Lamp, Crate({ hp : U32 })]

lamp : Ref
lamp = Ref.of("lamp")

hut : F32 -> Thing(Kind)
hut = |h| Thing.new({}).things([Thing.wall(2, h / 2, 2).at(0, h / 2, 0), Thing.spawn(Kind.Lamp).at(0, h, 0).named(lamp)])

inside : Thing(Kind) -> List((Str, F32, F32, F32))
inside = |t| t.things.map(
	|c| {
		at = total(c)
		(name_of(c), at.x, at.y, at.z)
	},
)

shape_of : Thing(Kind) -> [Bodiless, Shape(Phys.Shape, Phys.Kind)]
shape_of = |t| match t.body {
	Body(spec) => Shape(spec.shape, spec.kind)
	NoBody => Bodiless
}

# The model, the colour and the x scale of what is drawn.
drawn : Thing(Kind) -> [NoLook, Drawn(U32, U32, F32)]
drawn = |t| match t.parts().look {
	Show(l) => Drawn(l.model, l.colour, l.sx)
	NoLook => NoLook
}

box : Phys.Shape
box = Box({ hx: 1, hy: 2, hz: 3 })

expect {
	round : Phys.Spec
	round = { ..Phys.solid(Sphere({ r: 2 }), { ..Phys.identity, x: 9 }), kind: Static }
	whole = Thing.body(round)
	shape_of(Thing.wall(1, 2, 3)) == Shape(box, Static)
		and shape_of(Thing.prop(box)) == Shape(box, Dynamic)
		and shape_of(Thing.mover(box)) == Shape(box, Kinematic)
		and shape_of(whole) == Shape(Sphere({ r: 2 }), Static)
		and whole.at.x == 0
		and shape_of(Thing.spawn(Kind.Lamp)) == Bodiless
}

near : Phys.Pose, (F32, F32, F32) -> Bool
near = |at, (x, y, z)| (at.x - x).abs() < 0.001 and (at.y - y).abs() < 0.001 and (at.z - z).abs() < 0.001

quarter : F32
quarter = 1.5707964

# A tower whose outer thing has a place and a turn, as a prefab can have.
tower : Thing(Kind)
tower = Thing.wall(1, 3, 1).at(0, 3, 2).turn(X, quarter)

# A second `at` moves the thing as it is, so a prefab keeps its place and its turn.
expect {
	moved = total(tower.at(10, 0, 0))
	near(moved, (10, 3, 2)) and (moved.qx - total(tower).qx).abs() < 0.001 and near(total(tower.at(1, 0, 0).at(2, 0, 0)), (3, 3, 2))
}

# A turn after `at` turns the whole prefab about its new place: +z goes to +x.
expect near(total(tower.at(10, 0, 0).turn(Y, quarter)), (12, 3, 0))

# A turn before `at` turns the outer thing where it is.
expect near(total(tower.turn(Y, quarter).at(10, 0, 0)), (10, 3, 2)) and near(total(Thing.wall(1, 1, 1).turn(Y, 1).at(4, 5, 6)), (4, 5, 6))

# Each owner of nested prefabs adds its place.
expect {
	yard : Thing(Kind)
	yard = Thing.new({}).at(0, 1, 0).things([tower.at(5, 0, 0)]).at(100, 0, 0)
	street = Thing.new({}).things([yard.at(0, 0, 50)])
	near(total(street.things.first() ?? tower), (100, 1, 50)) and near(total((street.things.first() ?? tower).things.first() ?? street), (5, 3, 2))
}

# Copies of a prefab step from its own place, along the axes of the owner.
expect {
	row = tower.turn(Y, quarter).copies(3, (4, 0, 0))
	row.things.map_with_index(|c, i| near(total(c), (4 * i.to_f32(), 3, 2))) == [True, True, True]
		and near(total((tower.at(10, 0, 0).copies(2, (0, 0, 7)).at(0, 0, 1).things.last() ?? tower)), (10, 3, 9))
}

# In `edit`, the first `at` replaces the last place. What the prefab had inside stays.
expect {
	west = Ref.of("west")
	street = Thing.new({}).things([tower.at(10, 0, 0).turn(Y, quarter).named(west)])
	place_after = |f| total(street.edit(west, f).things.first() ?? tower)
	near(place_after(|t| t.at(20, 0, 0)), (22, 3, 0))
		and near(place_after(|t| t.at(20, 0, 0).at(1, 0, 0)), (23, 3, 0))
		and near(place_after(|t| t), (12, 3, 0))
		and near(total((street.edit(west, |t| t).things.first() ?? tower).at(1, 0, 0)), (13, 3, 0))
}

# A second turn is about the axis that the first one turned: y, then z, sends +x to -z and then to +y.
expect {
	t : Thing(Kind)
	t = Thing.new({}).turn(Y, quarter).turn(Z, quarter)
	x_axis = Quat.rotate({ x: 1, y: 0, z: 0 }, Pose.of_flat(t.at).rot)
	about_x : Thing(Kind)
	about_x = Thing.new({}).turn(X, 3.1415927)
	x_axis.y > 0.999 and about_x.at.qx > 0.999
}

expect {
	moved = hut(4).edit(lamp, |t| t.at(0, 3, 0))
	inside(hut(4)) == [("", 0, 2, 0), ("lamp", 0, 4, 0)] and inside(moved) == [("", 0, 2, 0), ("lamp", 0, 3, 0)]
}

# A path picks one of two lamps, and it can leave out an owner that is between.
expect {
	west = Ref.of("west")
	east = Ref.of("east")
	street = Thing.new({}).things([Thing.new({}).things([hut(4).named(west), hut(3).named(east)])])
	changed = street.edit(east.inner(lamp), |t| t.named(Ref.of("lantern")))
	names_in([], changed) == ["west", "lamp", "east", "lantern"]
}

expect {
	row = Thing.spawn(Kind.Lamp).at(1, 0, 5).named(lamp).copies(3, (2, 0, -1))
	inside(row) == [("lamp#0", 1, 0, 5), ("lamp#1", 3, 0, 4), ("lamp#2", 5, 0, 3)]
		and inside(Thing.new({}).copies(2, (0, 1, 0))) == [("", 0, 0, 0), ("", 0, 1, 0)]
		and inside(hut(1).copies(0, (0, 0, 0))) == []
}

# A body has the look of its shape. A look of its own replaces it. `paint` changes both.
expect {
	model = Look.model({ id: 70000 })
	drawn(Thing.wall(1, 2, 3)) == Drawn(0, grey, 1)
		and drawn(Thing.prop(Sphere({ r: 2 })).paint(7)) == Drawn(1, 7, 2)
		and drawn(Thing.prop(Capsule({ r: 3, half: 0 }))) == Drawn(2, grey, 3)
		and drawn(Thing.wall(1, 2, 3).look(model)) == Drawn(70000, 0xFFFF_FFFF, 1)
		and drawn(Thing.wall(1, 2, 3).look(model).paint(7)) == Drawn(70000, 7, 1)
		and drawn(Thing.wall(1, 2, 3).hidden()) == NoLook
		and drawn(Thing.spawn(Kind.Lamp)) == NoLook
		and drawn(Thing.prop(Hull(1))) == NoLook
}

expect {
	tuned = Thing.wall(1, 1, 1).tune(|s| { ..s, layer: 4 })
	match tuned.body {
		Body(spec) => spec.layer == 4 and spec.kind == Static
		NoBody => False
	}
}

# The items of a `.rocl` file, with their lines.
expect {
	owned = Thing.wall(1, 1, 1).own(4, Look.ball(2, 9)).own(5, Thing.spawn(Kind.Crate({ hp: 3 })))
	drawn(owned) == Drawn(1, 9, 2) and owned.things.map(|t| t.line) == [5]
}

expect Thing.new({}).at(1, 0.5, 0).is(Kind.Lamp).text() == "the thing at (1, 0.5, 0)" and hut(1).named(lamp).on_line(7).text() == "`lamp` (line 7)"

expect Thing.is_solid(Capsule({ r: 1, half: 0 })) and Thing.is_solid(Hull(0))

expect [Box({ hx: 0, hy: 1, hz: 1 }), Box({ hx: 1, hy: 0, hz: 1 }), Box({ hx: 1, hy: 1, hz: -1 }), Sphere({ r: 0 }), Capsule({ r: 0, half: 1 }), Capsule({ r: 1, half: -1 })].all(|s| !Thing.is_solid(s))
