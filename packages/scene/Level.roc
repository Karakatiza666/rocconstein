import assets.Look
import math.Pose
import phys.Phys
import phys.Sim
import Ref
import Thing

## The things of one level. Make it and its rows as constants, so that a mistake is a compile error:
##
##     arena : Level.Built(Kind)
##     arena = Level.new({}).things([
##         Thing.wall(12, 0.5, 12).at(0, -0.5, 0),
##         Thing.spawn(Kind.Start).at(0, 1, -8).named(names.start),
##     ]).build()
##
## A game reads the rows once, when the level begins, and matches on `kind`:
##
##     arena.enter_all(g, |g2, row, _| match row.kind {
##         Kind(Start) => g2.spawn3(players, Player.new(row.at))
##         Kind(Crate({ hp })) => g2.spawn3(crates, Crate.new(row, hp))
##         Plain => add_scenery(g2, row)
##     })
Level(k) :: { things : List(Thing(k)) }.{

	## One thing, with its pose in the level. `number`: its place in the rows, which an entity can
	## keep in place of its spec (`Built.spec`). `owner`: the number of the thing that owns it,
	## always a lower one. `line`: its line in a `.rocl` file, 0 for a thing that Roc code made.
	Row(k) : {
		number : U64,
		at : Phys.Pose,
		name : Str,
		line : U32,
		owner : [Level, Row(U64)],
		kind : [Plain, Kind(k)],
		body : [NoBody, Body(Phys.Spec)],
		look : [NoLook, Show(Look)],
	}

	new : {} -> Level(k)
	new = |_| { things: [] }

	things : Level(k), List(Thing(k)) -> Level(k)
	things = |level, more| { things: level.things.concat(more) }

	## For a `.rocl` file: add an item of the source line `line`.
	own : Level(k), U32, c -> Level(k) where [c.to_level_part : c -> [ThingPart(Thing(k))]]
	own = |level, line, c| match c.to_level_part() {
		ThingPart(t) => { things: level.things.append(t.on_line(line)) }
	}

	## All things as rows, each owner before the things that it owns.
	build : Level(k) -> Level.Built(k)
	build = |level| { rows: level.things.fold([], |rows, t| add(rows, t, Pose.identity, Level)), origin: Phys.identity }

	## A level from rows that a file or another program gave, such as those of `Built.rows`. It
	## checks what the functions of `Built` rely on: the numbers, the owners and the sizes.
	of_rows : List(Level.Row(k)) -> Try(Level.Built(k), [Bad(Str)])
	of_rows = |list| list.fold_with_index(
		Ok({}),
		|so_far, row, i| match so_far {
			Ok({}) => checked(row, i)
			Err(Bad(why)) => Err(Bad(why))
		},
	).map_ok(|_| { rows: list, origin: Phys.identity })

	Built(k) :: { rows : List(Level.Row(k)), origin : Phys.Pose }.{

		rows : Level.Built(k) -> List(Level.Row(k))
		rows = |built| built.rows

		len : Level.Built(k) -> U64
		len = |built| built.rows.len()

		## The same level with its origin at `at`, such as a room that is used twice.
		placed : Level.Built(k), Phys.Pose -> Level.Built(k)
		placed = |built, at| { ..built, origin: at }

		## The row number of a thing. An unknown name stops the game. In a constant it is a compile
		## error.
		slot : Level.Built(k), Ref -> U64
		slot = |built, r| match built.find(r) {
			Ok(i) => i
			Err(Unknown) => crash "no thing of the level has the name ${r.text()}. ${Ref.listed(built.names())}"
			Err(Several(n)) => crash "${n.to_str()} things of the level have the name ${r.text()}. Say which one with `inner`"
		}

		find : Level.Built(k), Ref -> Try(U64, [Unknown, Several(U64)])
		find = |built, r| match r.row() {
			Row(i) if fits(built.rows, i, r.path()) => Ok(i)
			_ => search(built.rows, r.path(), 0, Err(Unknown))
		}

		## The physics spec of a row, for the method `spec` of an entity that keeps the number of its
		## row. The numbers change when the level gets or loses a thing.
		spec : Level.Built(k), U64 -> Phys.Spec
		spec = |built, number| match built.rows.get(number) {
			Ok({ body: Body(s), .. }) => placed_spec(s, compose(built.origin, s.at))
			Ok({ name, .. }) => crash "Level: row ${number.to_str()} (${name}) has no body"
			Err(_) => crash "Level: there is no row ${number.to_str()}"
		}

		## Add the bodies of the `Plain` things, such as floors and walls. Call it before the game
		## starts, or in a phase before `Loop.seal` with `g.ask`. On an error, the bodies before
		## the one that failed are in the world. `Full`: the capacity of the world must hold these
		## bodies and those of the entities.
		add_plain : Level.Built(k), Sim(b) -> (Sim(b), Try({}, [Full, Unsupported(Str)]))
		add_plain = |built, sim| add_plain_from(built, sim, 0)

		## Where a thing is, with the origin of the level.
		pose : Level.Built(k), Ref -> Phys.Pose
		pose = |built, r| match built.rows.get(built.slot(r)) {
			Ok(row) => compose(built.origin, row.at)
			Err(_) => crash "Level: no such row"
		}

		## Each name once.
		names : Level.Built(k) -> List(Str)
		names = |built| built.rows.fold([], |l, row| if (row.name == "" or l.contains(row.name)) l else l.append(row.name))

		## Look up the names inside the kinds in the constant, so that a wrong one is a compile
		## error and the game does not search for them:
		##
		##     cove.build().resolve(|kind, ref| match kind {
		##         Guard({ from, to }) => Guard({ from: ref(from), to: ref(to) })
		##         _ => kind
		##     })
		resolve : Level.Built(k), (k, (Ref -> Ref) -> k) -> Level.Built(k)
		resolve = |built, f| {
			known = names_of(built.rows)
			resolved = built.rows.map(
				|row| match row.kind {
					Kind(k) => { ..row, kind: Kind(f(k, |r| found_from(built, known, row, r))) }
					Plain => row
				},
			)
			{ ..built, rows: resolved }
		}

		## `f` for `count` rows from `first`, with the pose of each at the origin of the level. The
		## answer has the next row, so a game can spread a large level over several steps. It is
		## `len` after the last one.
		enter : Level.Built(k), w, { first : U64, count : U64 }, (w, Level.Row(k), Level.Built(k) -> w) -> (w, U64)
		enter = |built, w, { first, count }, f| {
			end = first.min(built.rows.len()) + count.min(built.rows.len() - first.min(built.rows.len()))
			(enter_rows(built, w, first, end, f), end)
		}

		## `f` for the look and the place of each `Plain` thing, such as walls and floors. The game
		## draws all others by their entities:
		##
		##     show.models_with(arena, |models, a, _| a.scenery(models, Models.one))
		scenery : Level.Built(k), a, (a, Look, Phys.Pose -> a) -> a
		scenery = |built, start, f| scenery_from(built, start, 0, f)

		enter_all : Level.Built(k), w, (w, Level.Row(k), Level.Built(k) -> w) -> w
		enter_all = |built, w, f| enter_rows(built, w, 0, built.rows.len(), f)
	}
}

compose : Phys.Pose, Phys.Pose -> Phys.Pose
compose = |outer, inner| Pose.flat(Pose.compose(Pose.of_flat(outer), Pose.of_flat(inner)))

add : List(Level.Row(k)), Thing(k), Pose.Pose, [Level, Row(U64)] -> List(Level.Row(k))
add = |rows, t, outer, owner| {
	p = t.parts()
	pose = Pose.compose(outer, Pose.of_flat(p.at))
	at = Pose.flat(pose)
	body = match p.body {
		Body(spec) => Body(placed_spec(spec, at))
		NoBody => NoBody
	}
	me = rows.len()
	p.things.fold(
		rows.append({ number: me, at, name: p.name, line: p.line, owner, kind: p.kind, body, look: p.look }),
		|out, inner| add(out, inner, pose, Row(me)),
	)
}

checked : Level.Row(k), U64 -> Try({}, [Bad(Str)])
checked = |row, i| {
	owner_is_lower = match row.owner {
		Level => True
		Row(o) => o < i
	}
	sizes_fit = match row.body {
		Body(spec) => Thing.is_solid(spec.shape)
		NoBody => True
	}
	if row.number != i {
		Err(Bad("row ${i.to_str()} has the number ${row.number.to_str()}"))
	} else if !owner_is_lower {
		Err(Bad("row ${i.to_str()} has an owner that is not before it"))
	} else if !sizes_fit {
		Err(Bad("row ${i.to_str()} has a body with a size of 0 or less"))
	} else {
		Ok({})
	}
}

placed_spec : Phys.Spec, Phys.Pose -> Phys.Spec
placed_spec = |spec, at| { ..spec, at }

add_plain_from : Level.Built(k), Sim(b), U64 -> (Sim(b), Try({}, [Full, Unsupported(Str)]))
add_plain_from = |built, sim, i| match built.rows.get(i) {
	Ok({ kind: Plain, body: Body(_), .. }) => {
		(sim2, added) = sim.add(built.spec(i))
		match added {
			Ok(_) => add_plain_from(built, sim2, i + 1)
			Err(Full) => (sim2, Err(Full))
			Err(Unsupported(why)) => (sim2, Err(Unsupported(why)))
		}
	}
	Ok(_) => add_plain_from(built, sim, i + 1)
	Err(_) => (sim, Ok({}))
}

enter_rows : Level.Built(k), w, U64, U64, (w, Level.Row(k), Level.Built(k) -> w) -> w
enter_rows = |built, w, i, end, f| if i >= end {
	w
} else {
	match built.rows.get(i) {
		Ok(row) => enter_rows(built, f(w, moved(row, built.origin), built), i + 1, end, f)
		Err(_) => w
	}
}

# A recursion, because a loop can copy the lists in `out`.
scenery_from : Level.Built(k), a, U64, (a, Look, Phys.Pose -> a) -> a
scenery_from = |built, out, i, f| match built.rows.get(i) {
	Ok({ kind: Plain, look: Show(look), at, .. }) => scenery_from(built, f(out, look, if (built.origin == Phys.identity) at else compose(built.origin, at)), i + 1, f)
	Ok(_) => scenery_from(built, out, i + 1, f)
	Err(_) => out
}

moved : Level.Row(k), Phys.Pose -> Level.Row(k)
moved = |row, origin| if origin == Phys.identity {
	row
} else {
	at = compose(origin, row.at)
	body = match row.body {
		Body(spec) => Body(placed_spec(spec, at))
		NoBody => NoBody
	}
	{ ..row, at, body }
}

# The row has the last name of the path, and its owners have the other names, from the inside out.
fits : List(Level.Row(k)), U64, List(Str) -> Bool
fits = |rows, i, path| match (rows.get(i), path) {
	(Ok(row), [.. as outer, name]) => row.name == name and owners_fit(rows, row.owner, outer)
	_ => False
}

owners_fit : List(Level.Row(k)), [Level, Row(U64)], List(Str) -> Bool
owners_fit = |rows, owner, path| match (path, owner) {
	([], _) => True
	(_, Level) => False
	([.. as outer, name], Row(i)) => match rows.get(i) {
		Ok(row) => owners_fit(rows, row.owner, if (row.name == name) outer else path)
		Err(_) => False
	}
}

search : List(Level.Row(k)), List(Str), U64, Try(U64, [Unknown, Several(U64)]) -> Try(U64, [Unknown, Several(U64)])
search = |rows, path, i, seen| if i == rows.len() {
	seen
} else if fits(rows, i, path) {
	search(
		rows,
		path,
		i + 1,
		match seen {
			Err(Unknown) => Ok(i)
			Ok(_) => Err(Several(2))
			Err(Several(n)) => Err(Several(n + 1))
		},
	)
} else {
	search(rows, path, i + 1, seen)
}

# The first row and the count of each name.
names_of : List(Level.Row(k)) -> Dict(Str, { row : U64, count : U64 })
names_of = |rows| rows.fold_with_index(
	Dict.empty(),
	|known, row, i| if row.name == "" {
		known
	} else {
		match known.get(row.name) {
			Ok(seen) => known.insert(row.name, { ..seen, count: seen.count + 1 })
			Err(_) => known.insert(row.name, { row: i, count: 1 })
		}
	},
)

found_from : Level.Built(k), Dict(Str, { row : U64, count : U64 }), Level.Row(k), Ref -> Ref
found_from = |built, known, row, r| {
	single = match r.path() {
		[name] => match known.get(name) {
			Ok({ row: i, count: 1 }) => Ok(i)
			_ => Err(Search)
		}
		_ => Err(Search)
	}
	from = "the thing at (${row.at.x.to_str()}, ${row.at.y.to_str()}, ${row.at.z.to_str()})${if (row.line == 0) "" else ", line ${row.line.to_str()},"}"
	match single {
		Ok(i) => r.found(i)
		Err(_) => match built.find(r) {
			Ok(i) => r.found(i)
			Err(Unknown) => crash "${from} points to ${r.text()}, but no thing of the level has that name. ${Ref.listed(built.names())}"
			Err(Several(n)) => crash "${from} points to ${r.text()}, but ${n.to_str()} things of the level have that name. Say which one with `inner`"
		}
	}
}

# ------------------------------------------------------------ tests

Kind := [Lamp, Guard({ to : Ref })].{
	encoder_for : _
	parser_for : _
}

lamp : Ref
lamp = Ref.of("lamp")

east : Ref
east = Ref.of("east")

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.0001

hut : Thing(Kind)
hut = Thing.new({}).things([Thing.wall(1, 1, 1).at(0, 1, 2), Thing.spawn(Kind.Lamp).at(0, 3, 0).named(lamp)])

# Rows: 0 a wall, 1 the west hut with 2 and 3, 4 the east hut with 5 and 6, 7 a guard, 8 a prop.
street : Level.Built(Kind)
street = Level.new({}).things([
	Thing.wall(9, 1, 9).at(0, -1, 0),
	hut.at(-5, 0, 0).named(Ref.of("west")),
	hut.at(5, 0, 0).turn(Y, 1.5707964).named(east),
	Thing.spawn(Kind.Guard({ to: east.inner(lamp) })).at(1, 0, 0),
	Thing.prop(Sphere({ r: 1 })).at(0, 5, 0).is(Kind.Lamp),
]).build().resolve(
	|kind, ref| match kind {
		Guard({ to }) => Guard({ to: ref(to) })
		_ => kind
	},
)

# An owner comes before its things, and each row knows its number.
expect {
	owners = street.rows().map(
		|r| match r.owner {
			Level => 99
			Row(i) => i
		},
	)
	owners == [99, 99, 1, 1, 99, 4, 4, 99, 99] and street.rows().map(|r| r.number) == [0, 1, 2, 3, 4, 5, 6, 7, 8]
}

# The place and the turn of an owner move what it owns, also the pose of a body.
expect match street.rows().get(5) {
	Ok({ at, body: Body(spec), .. }) => near(at.x, 7) and near(at.y, 1) and near(at.z, 0) and spec.at == at
	_ => False
}

expect street.slot(east.inner(lamp)) == 6 and street.slot(east) == 4 and near(street.pose(east.inner(lamp)).x, 5)

expect street.find(lamp) == Err(Several(2))
	and street.find(Ref.of("lam")) == Err(Unknown)
	and street.find(lamp.inner(east)) == Err(Unknown)
	and street.find(east.inner(lamp).inner(lamp)) == Err(Unknown)

# A path can leave out an owner that is between.
expect {
	level : Level(Kind)
	level = Level.new({}).things([Thing.new({}).named(east).things([Thing.new({}).things([Thing.spawn(Kind.Lamp).named(lamp)])])])
	level.build().slot(east.inner(lamp)) == 2
}

expect street.names() == ["west", "lamp", "east"]

# `resolve` writes the row into the reference of the guard.
expect match street.rows().get(7) {
	Ok({ kind: Kind(Guard({ to })), .. }) => to.row() == Row(6) and to == east.inner(lamp)
	_ => False
}

# A reference with a row of another level is searched again by its name.
expect street.slot(east.found(0)) == 4 and street.slot(east.found(77)) == 4 and street.slot(east.inner(lamp).found(3)) == 6

# A second origin moves the rows, their bodies and the answers of `pose` and `spec`.
expect {
	far = street.placed({ ..Phys.identity, x: 100 })
	seen = far.enter_all(
		[],
		|l, row, level| {
			same = match row.body {
				Body(spec) => spec.at == row.at
				NoBody => True
			}
			l.append((row.at.x, same, level.len()))
		},
	)
	first = seen.get(0) == Ok((100, True, 9))
	first and seen.all(|(_, same, _)| same) and near(far.pose(east).x, 105) and near(far.spec(5).at.x, 107) and near(street.spec(5).at.x, 7)
}

# A level in parts: each row once, and the end for a part that is past it.
expect {
	numbers = |span| street.enter([], span, |l, row, _| l.append(row.number))
	numbers({ first: 0, count: 4 }) == ([0, 1, 2, 3], 4)
		and numbers({ first: 4, count: 9 }) == ([4, 5, 6, 7, 8], 9)
		and numbers({ first: 9, count: 1 }) == ([], 9)
		and numbers({ first: 50, count: 1 }) == ([], 9)
		and numbers({ first: 2, count: 0 }) == ([], 2)
		and numbers({ first: 1, count: 0xFFFF_FFFF_FFFF_FFFF }).1 == 9
}

# The items of a `.rocl` file, with their lines.
expect {
	level : Level(Kind)
	level = Level.new({}).own(3, Thing.wall(1, 1, 1).own(4, Thing.spawn(Kind.Lamp))).own(6, hut)
	Level.build(level).rows().map(|r| r.line) == [3, 4, 6, 0, 0]
}

# A prefab whose outer thing has a place keeps it in the rows, and what it owns moves along.
expect {
	post : Thing(Kind)
	post = Thing.wall(1, 2, 1).at(0, 2, 0).things([Thing.spawn(Kind.Lamp).at(0, 3, 0)])
	Level.new({}).things([post.at(7, 0, 0)]).build().rows().map(|r| (r.at.x, r.at.y)) == [(7, 2), (7, 5)]
}

# Rows from outside. A cycle of owners would not end.
expect {
	list = street.rows()
	fault = |changed| match Level.of_rows(changed) {
		Ok(_) => "none"
		Err(Bad(why)) => why
	}
	edited = |i, f| list.map_with_index(|row, at| if (at == i) f(row) else row)
	fault(list) == "none"
		and fault([]) == "none"
		and fault(list.drop_first(1)) == "row 0 has the number 1"
		and fault(edited(3, |r| { ..r, owner: Row(3) })) == "row 3 has an owner that is not before it"
		and fault(edited(3, |r| { ..r, owner: Row(0xFFFF_FFFF_FFFF_FFFF) })) == "row 3 has an owner that is not before it"
		and fault(edited(8, |r| { ..r, body: Body(Phys.solid(Sphere({ r: 0 }), r.at)) })) == "row 8 has a body with a size of 0 or less"
}

# A world that holds what it is given, without a solver.
Shelf := { most : U32 }.{
	caps : Shelf -> Phys.Caps
	caps = |s| { name: "shelf", version: 1, determinism: Exact, dims3: True, shapes: [Box, Sphere], joints: [], geometry: [], character: False, bullet: False, history: 0, min_latency: 1, capacity: s.most, restore: False, readback_bytes: 0 }
}

world_of : U32 -> Sim(Shelf)
world_of = |capacity| Sim.start(Phys.config(capacity), Shelf.({ most: 64 })) ?? crash "the shelf does not start"

bodies_in : Sim(Shelf) -> U64
bodies_in = |sim| [0, 1, 2, 3, 4, 5].count_if(|slot| sim.shape(Phys.Body.make(slot, 0)).is_ok())

# The floor and the walls of the huts. The prop is an entity, so the game adds it.
expect {
	(sim, added) = street.add_plain(world_of(8))
	(full, failed) = street.add_plain(world_of(2))
	added == Ok({}) and bodies_in(sim) == 3 and failed == Err(Full) and bodies_in(full) == 2
}

expect {
	level = Level.new({}).things([Thing.spawn(Kind.Lamp), Thing.wall(1, 1, 1), Thing.body({ ..Phys.solid(Capsule({ r: 1, half: 1 }), Phys.identity), kind: Static })]).build()
	match level.add_plain(world_of(8)) {
		(sim, Err(Unsupported(_))) => bodies_in(sim) == 1
		_ => False
	}
}

# 1,000 things in a constant.
thousand : Level.Built(Kind)
thousand = Level.new({}).things([Thing.wall(0.5, 0.5, 0.5).named(Ref.of("post")).copies(500, (1, 0, 0)), Thing.spawn(Kind.Guard({ to: Ref.of("post").nth(499) })).copies(498, (0, 0, 1))]).build().resolve(
	|kind, ref| match kind {
		Guard({ to }) => Guard({ to: ref(to) })
		_ => kind
	},
)

expect thousand.len() == 1000 and thousand.slot(Ref.of("post").nth(499)) == 500 and thousand.rows().all(
	|r| match r.kind {
		Kind(Guard({ to })) => to.row() == Row(500)
		_ => True
	},
)

# `scenery` has the looks of the plain things only: the ground, and a wall in each hut. The guard
# and the prop have a kind.
expect {
	places = |built| built.scenery([], |l, look, at| l.append((look.sx, at.x)))
	fits_to = |found, wanted| found.len() == wanted.len() and List.map2(found, wanted, |(a, x), (b, y)| near(a, b) and near(x, y)).all(|ok| ok)
	fits_to(places(street), [(9, 0), (1, -5), (1, 7)]) and fits_to(places(street.placed({ ..Phys.identity, x: 100 })), [(9, 100), (1, 95), (1, 107)])
}

# The rows of a kind with a codec go to text and come back.
expect {
	back : Try(List(Level.Row(Kind)), [InvalidJson(Str)])
	back = Json.parse(Json.to_str_try(street.rows()) ?? crash "the rows have no text")
	read = Level.of_rows(back ?? [])
	match read {
		Ok(built) => built.len() == street.len() and built.pose(east).x == street.pose(east).x
		Err(_) => False
	}
}
