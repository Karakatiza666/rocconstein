import assets.Look
import scene.Level
import scene.Ref
import scene.Thing
import Kind

## A level of 42 things, written by hand: a walled yard with two huts, a gate, a ramp, crates,
## coins and two guards with their posts.
Depot :: [].{
	names : { start : Ref, gate : Ref, west : Ref, east : Ref, post : Ref, lamp : Ref }
	names = { start: Ref.of("start"), gate: Ref.of("gate"), west: Ref.of("west"), east: Ref.of("east"), post: Ref.of("post"), lamp: Ref.of("lamp") }

	depot : Level.Built(Kind)
	depot = Level.new({}).things([
		Thing.wall(20, 0.5, 20).at(0, -0.5, 0).paint(0xFF50_6050),
		# The walls around the yard. The one in the north has a gap for the gate.
		Thing.wall(0.3, 1.5, 20).at(-20, 1.5, 0),
		Thing.wall(0.3, 1.5, 20).at(20, 1.5, 0),
		Thing.wall(20, 1.5, 0.3).at(0, 1.5, -20),
		Thing.wall(9, 1.5, 0.3).at(-11, 1.5, 20),
		Thing.wall(9, 1.5, 0.3).at(11, 1.5, 20),
		Thing.mover(Box({ hx: 2, hy: 1.5, hz: 0.2 })).at(0, 1.5, 20).is(Kind.Gate).named(Depot.names.gate).paint(0xFF20_60C0),
		Thing.spawn(Kind.Start).at(0, 1, -16).named(Depot.names.start),
		Depot.hut(4).at(-12, 0, -8).named(Depot.names.west),
		Depot.hut(3).at(12, 0, -8).turn(Y, 1.5708).named(Depot.names.east).edit(Depot.names.lamp, |t| t.at(0, 2, 0)),
		# A ramp onto the platform.
		Thing.wall(3, 0.5, 3).at(-12, 0.5, 10).things([
			Thing.wall(1.5, 0.1, 3).at(4.3, -0.1, 0).turn(Z, -0.33),
			Thing.spawn(Kind.Coin).at(0, 1, 0),
		]),
		Thing.spawn(Kind.Guard({ from: Depot.post(0), to: Depot.post(1) })).at(-6, 1, 4),
		Thing.spawn(Kind.Guard({ from: Depot.post(2), to: Depot.post(3) })).at(6, 1, 14),
		Thing.spawn(Kind.Post).at(-6, 0, 4).named(Depot.post(0)),
		Thing.spawn(Kind.Post).at(6, 0, 4).named(Depot.post(1)),
		Thing.spawn(Kind.Post).at(6, 0, 14).named(Depot.post(2)),
		Thing.spawn(Kind.Post).at(-6, 0, 14).named(Depot.post(3)),
		Depot.crate.at(-7, 0.5, 0).copies(8, (2, 0, 0)),
		Thing.spawn(Kind.Coin).at(-4, 1, 8).copies(5, (2, 0, 0)),
	]).build().resolve(
		|kind, ref| match kind {
			Guard({ from, to }) => Guard({ from: ref(from), to: ref(to) })
			_ => kind
		},
	)

	post : U64 -> Ref
	post = |i| Depot.names.post.nth(i)

	crate : Thing(Kind)
	crate = Thing.prop(Box({ hx: 0.5, hy: 0.5, hz: 0.5 })).is(Kind.Crate({ hp: 3 })).tune(|s| { ..s, report: True }).paint(0xFF30_70A0)

	# Three walls, a roof and a lamp. The door is open to +z.
	hut : F32 -> Thing(Kind)
	hut = |h| Thing.new({}).things([
		Thing.wall(0.2, h / 2, 2).at(-2, h / 2, 0),
		Thing.wall(0.2, h / 2, 2).at(2, h / 2, 0),
		Thing.wall(2, h / 2, 0.2).at(0, h / 2, -2),
		Thing.wall(2.2, 0.1, 2.2).at(0, h + 0.1, 0).paint(0xFF20_2080),
		Thing.spawn(Kind.Lamp).at(0, h - 0.3, 0).named(Depot.names.lamp).look(Look.ball(0.1, 0xFFA0_E0FF)),
	])
}

# 42 things and the two groups of the copies.
expect Depot.depot.len() == 44

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.001

# The lamp of the east hut was moved, and the turn of the hut turns its walls about the hut.
expect {
	west = Depot.depot.pose(Depot.names.west.inner(Depot.names.lamp))
	east = Depot.depot.pose(Depot.names.east.inner(Depot.names.lamp))
	near(west.x, -12) and near(west.y, 3.7) and near(east.x, 12) and near(east.y, 2)
}

expect {
	first_wall = Depot.depot.slot(Depot.names.east) + 1
	match Depot.depot.rows().get(first_wall) {
		Ok({ at, owner: Row(i), body: Body(_), look: Show(_), .. }) => near(at.x, 12) and near(at.z, -6) and i + 1 == first_wall
		_ => False
	}
}

# Two lamps have one name, so the name alone is not enough.
expect Depot.depot.find(Depot.names.lamp) == Err(Several(2))

expect {
	crates = Depot.depot.rows().keep_if(
		|r| match r.kind {
			Kind(Crate({ hp: 3 })) => True
			_ => False
		},
	)
	crates.map(|r| r.at.x) == [-7, -5, -3, -1, 1, 3, 5, 7]
}
