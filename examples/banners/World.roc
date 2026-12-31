import navgrid.Flows
import navgrid.Grid
import ranks.Desk
import ranks.Ranks
import rb.Game
import rb.Near
import rb.Store
import scene.Ref
import scene.Table
import troops.Fallen
import troops.Troop
import Foot
import Going
import Land
import Order
import Shape
import Stats
import Things

## The state of a battle: all that the steps read and write, and nothing of the player's view. Two
## machines with the same start and the same orders have the same state.
World :: [].{

	State : { base : World.Base, army : World.Army, field : World.Field, talk : World.Talk }

	## What stays, but for the clock and the losses of each side.
	Base : {
		tick : U32,
		seed : U32,
		# Who gives the orders of each side.
		players : List([Person, Computer]),
		arms : List(World.Arms),
		forms : List(World.FormRow),
		lost : List(U32),
	}

	## `seats`: the id of the man with each number, `World.room` for each squad.
	Army : { men : Store(Things.Man), squads : Store(Things.Squad), fallen : Fallen, seats : List(Store.Id) }

	Field : { grid : Grid, flows : Flows, near : Near.Within }

	## What the parts of a step tell each other.
	Talk : {
		briefs : List(World.Brief),
		tallies : List(World.Tally),
		# The orders that the next step obeys.
		orders : List({ side : U32, order : Order }),
		# The squads that take a new shape.
		dress : List(Store.Id),
		dresser : World.Dresser,
		# What the men of this step did.
		hits : List(World.Hit),
		shots : List(World.Shot),
		noises : List(World.Noise),
	}

	## What gives the men of a squad their places in a new shape: kept, so that it allocates once.
	Dresser : { desk : Desk, called : List(Store.Id) }

	## What a soldier of a side can do, from the rules. Times are in steps.
	## `foes`: bit n for each side n that it fights. `edge`: where its broken squads run, 0 to 3
	## for north (z = 0), south, west and east. `colour`: of the team, 0xAABBGGRR. The last
	## three are the same in all rows of a side.
	Arms : { hp : I32, speed : F32, melee : F32, harm : F32, near : F32, far : F32, reload : U32, foes : U32, edge : U32, colour : U32 }

	FormRow : { form : Things.Form, file : F32, rank : F32, sizes : List({ files : U32, ranks : U32 }) }

	## What the squads know of each other. `Nobody` is behind a number that no squad has.
	Brief : [Nobody, Known({ id : Store.Id, side : U32, role : Things.Role, x : F32, z : F32, half : F32, men : U32, broken : Bool, morale : F32 })]

	## The men of a squad, counted in the step before.
	Tally : { men : U32, late : U32, fights : U32, loaded : U32 }

	Hit : { who : Store.Id, harm : I32 }

	## A musket fired at a point, toward the unit vector (dx, dz).
	Shot : { x : F32, y : F32, z : F32, dx : F32, dz : F32 }

	Noise : { what : [Volley, Clash, Broke, Rallied], x : F32, y : F32, z : F32 }

	## The places of the largest squad.
	room : U64
	room = 144

	dt : F32
	dt = 0.05

	## The seconds since the start, for the clips.
	now : U32 -> F32
	now = |tick| tick.to_f32() * World.dt

	## An army: `pikes` and `muskets` squads of 72 men in rows of `row` squads.
	Muster : { pikes : U32, muskets : U32, row : U32 }

	Setup : { seed : U32, players : List([Person, Computer]), army : World.Muster, apart : F32 }

	## 40 squads of 72 men with officer and drummer, 2,960 in all.
	battle : World.Setup
	battle = { seed: 1, players: [Person, Computer], army: { pikes: 8, muskets: 12, row: 7 }, apart: 110 }

	## 8 squads, 592 men.
	skirmish : World.Setup
	skirmish = { seed: 1, players: [Person, Computer], army: { pikes: 2, muskets: 2, row: 2 }, apart: 110 }

	## 136 squads, 10,064 men.
	stress : World.Setup
	stress = { seed: 1, players: [Computer, Computer], army: { pikes: 28, muskets: 40, row: 12 }, apart: 90 }

	start : World.Setup, List(Stats), Table.Built(Shape.Row) -> World.State
	start = |setup, stats, shapes| {
		count = 2 * (setup.army.pikes + setup.army.muskets)
		grid = Going.grid(setup.seed)
		people = count.to_u64() * (squad_men.to_u64() + 2)
		empty = {
			base: {
				tick: 0,
				seed: setup.seed,
				players: setup.players,
				arms: World.arms_of_all(stats),
				forms: [form_of(shapes, Line), form_of(shapes, Column), form_of(shapes, Hollow)],
				lost: List.repeat(0, stats.len()),
			},
			army: {
				men: Store.with_capacity3(people),
				squads: Store.with_capacity3(count.to_u64()),
				fallen: Fallen.new(World.bodies),
				seats: List.repeat(Store.Id.none, count.to_u64() * World.room),
			},
			field: {
				grid,
				flows: Flows.new(grid, { slots: 32 }),
				near: Near.within({ cell: 2, x: 0, z: 0, width: Land.cells, height: Land.cells, room: people }),
			},
			talk: {
				briefs: List.repeat(Nobody, count.to_u64()),
				tallies: List.repeat(World.no_tally, count.to_u64()),
				orders: List.with_capacity(256),
				dress: List.with_capacity(count.to_u64()),
				dresser: { desk: Desk.new(World.room), called: List.with_capacity(World.room) },
				hits: List.with_capacity(2048),
				shots: List.with_capacity(2048),
				noises: List.with_capacity(256),
			},
		}
		drawn_up(empty, setup, count)
	}

	## An army of no soldiers, with room for `squads` squads of each side. `World.enlist` adds
	## the soldiers one at a time, as a town trains them.
	mustered : { seed : U32, squads : U32 }, List(Stats), Table.Built(Shape.Row) -> World.State
	mustered = |{ seed, squads }, stats, shapes| {
		setup = { seed, players: List.repeat(Person, stats.len()), army: { pikes: 0, muskets: 0, row: 1 }, apart: 0 }
		w = World.start(setup, stats, shapes)
		count = squads.to_u64() * stats.len()
		people = count * (squad_men.to_u64() + 2)
		{
			base: w.base,
			army: {
				men: Store.with_capacity3(people),
				squads: Store.with_capacity3(count),
				fallen: w.army.fallen,
				seats: List.repeat(Store.Id.none, count * World.room),
			},
			field: { ..w.field, near: Near.within({ cell: 2, x: 0, z: 0, width: Land.cells, height: Land.cells, room: people }) },
			talk: { ..w.talk, briefs: List.repeat(Nobody, count), tallies: List.repeat(World.no_tally, count), dress: List.with_capacity(count) },
		}
	}

	## A new soldier of `side` at the point `at`, who looks along the unit vector `front`. He
	## joins the squad of his role that forms near there, or begins one. An officer or a drummer
	## joins the nearest squad that has none. A man for whom no squad has room is lost.
	enlist : World.State, U32, Things.Role, Grid.Point, Grid.Point -> World.State
	enlist = |w, side, role, at, front| {
		joined = w.army.squads.fold(
			Err(NoSquad),
			|best, id, s|
				if s.side == side and !s.broken and takes(s, role) {
					d = (s.x - at.x) * (s.x - at.x) + (s.z - at.z) * (s.z - at.z)
					match best {
						Ok({ far, .. }) if far <= d => best
						_ => if (role != Officer and role != Drummer and (d > 900 or s.task != Stand)) best else Ok({ far: d, id })
					}
				} else {
					best
				},
		)
		match joined {
			Ok({ id, .. }) => joins(w, id, role, at)
			Err(NoSquad) => begins(w, side, role, at, front)
		}
	}

	bodies : U32
	bodies = 16384

	no_tally : World.Tally
	no_tally = { men: 0, late: 0, fights: 0, loaded: 0 }

	## The numbers of both sides, one row for each role of each side.
	arms_of_all : List(Stats) -> List(World.Arms)
	arms_of_all = |stats| {
		each = 1.U32.shl_wrap(stats.len().to_u8_wrap()) - 1
		stats.fold_with_index(
			[],
			|all, s, i| {
				side = i.to_u32_wrap()
				of = { foes: each - 1.U32.shl_wrap(side.to_u8_wrap()), edge: side, colour: Things.team(side) }
				[Pike, Musket, Officer, Drummer].fold(all, |l, role| l.append(arms_of(s, role, of)))
			},
		)
	}

	## The arms with the foes, the edge and the colour of each side.
	arranged : List(World.Arms), List({ foes : U32, edge : U32, colour : U32 }) -> List(World.Arms)
	arranged = |all, of_sides|
		all.map_with_index(
			|a, i| {
				of = of_sides.get(i // 4) ?? { foes: a.foes, edge: a.edge, colour: a.colour }
				{ ..a, foes: of.foes, edge: of.edge, colour: of.colour }
			},
		)

	## The sides of the world.
	sides : World.State -> U32
	sides = |w| (w.base.arms.len() // 4).to_u32_wrap()

	arms : List(World.Arms), U32, Things.Role -> World.Arms
	arms = |all, side, role| all.get((side * 4 + role_number(role)).to_u64()) ?? { hp: 1, speed: 1, melee: 0, harm: 0, near: 0, far: 0, reload: 1, foes: 0, edge: 0, colour: 0 }

	## What a soldier can do, from the row of the rules of his role, for the side of `old`.
	arms_from : Stats.Row, World.Arms -> World.Arms
	arms_from = |r, old| { hp: r.hp.to_i32_wrap(), speed: r.speed, melee: r.melee.to_f32(), harm: r.harm.to_f32(), near: r.near, far: r.far, reload: r.reload, foes: old.foes, edge: old.edge, colour: old.colour }

	## The shape of `men` men in a form: the smallest size of the form that has room for them, with
	## fewer files when a line or a column lost men.
	shape : List(World.FormRow), Things.Form, U32 -> Ranks.Shape
	shape = |forms, form, men| {
		row = forms.find_first(|f| f.form == form) ?? { form, file: 1, rank: 1, sizes: [] }
		match form {
			Hollow => {
				# The sides of the engine's square have their corners free, so the men of a size of the
				# table do not fit it.
				ranks = 2.U32
				Ranks.square_for(men, { ranks, file: row.file, rank: row.rank })
			}
			Line => {
				ranks = (row.sizes.first() ?? { files: 1, ranks: 3 }).ranks.max(1)
				Block({ files: ((men + ranks - 1) // ranks).max(1), ranks, file: row.file, rank: row.rank })
			}
			Column => {
				files = (row.sizes.find_first(|s| s.files * s.ranks >= men) ?? { files: 8, ranks: 1 }).files.max(1)
				Block({ files, ranks: ((men + files - 1) // files).max(1), file: row.file, rank: row.rank })
			}
		}
	}

	## A hash of all that later steps read of the men and the squads.
	hash : World.State -> U64
	hash = |w| {
		mix = |h, n| h.bitwise_xor(n).times_wrap(0x100_0000_01b3)
		men = w.army.men.fold(
			0xcbf2_9ce4_8422_2325,
			|h, id, m| mix(mix(mix(mix(mix(h, id.key()), m.x.to_bits().to_u64()), m.z.to_bits().to_u64()), m.hp.to_u32_wrap().to_u64()), m.until.to_u64()),
		)
		w.army.squads.fold(men, |h, _, s| mix(mix(mix(mix(h, s.x.to_bits().to_u64()), s.z.to_bits().to_u64()), s.morale.to_bits().to_u64()), s.next.to_u64()))
	}

	## The men of a side that live.
	alive : World.State, U32 -> U32
	alive = |w, side| w.army.squads.fold(0, |n, _, s| if (s.side == side) n + s.men else n)

	## The side that stands when the other does not: soldiers who run win nothing.
	winner : World.State -> [Goes, Won(U32), Nobody]
	winner = |w|
		match (stands(w, 0), stands(w, 1)) {
			(True, True) => Goes
			(True, False) => Won(0)
			(False, True) => Won(1)
			(False, False) => Nobody
		}
}

# A side stands while a tenth of the men that it had are in squads in order.
stands : World.State, U32 -> Bool
stands = |w, side| {
	sum = w.army.squads.fold(
		{ all: 0.U32, order: 0.U32 },
		|n, _, s| if (s.side != side) n else { all: n.all + s.men, order: if (s.broken) n.order else n.order + s.men },
	)
	sum.order > 0 and sum.order * 10 >= sum.all + (w.base.lost.get(side.to_u64()) ?? 0)
}

squad_men : U32
squad_men = 72

role_number : Things.Role -> U32
role_number = |role| match role {
	Pike => 0
	Musket => 1
	Officer => 2
	Drummer => 3
	Gunner => 1
}

row_name : Things.Role -> Str
row_name = |role| match role {
	Pike => "pikeman"
	Musket => "musketeer"
	Officer => "officer"
	Drummer => "drummer"
	Gunner => "musketeer"
}

arms_of : Stats, Things.Role, { foes : U32, edge : U32, colour : U32 } -> World.Arms
arms_of = |stats, role, of|
	match stats.number(Ref.of(row_name(role))).map_ok(|n| stats.row(n)) {
		Ok(Ok(r)) => World.arms_from(r, { hp: 1, speed: 1, melee: 0, harm: 0, near: 0, far: 0, reload: 1, foes: of.foes, edge: of.edge, colour: of.colour })
		_ => crash "the rules have no ${row_name(role)}"
	}

form_of : Table.Built(Shape.Row), Things.Form -> World.FormRow
form_of = |shapes, form| {
	name = match form {
		Line => "line"
		Column => "column"
		Hollow => "square"
	}
	at = shapes.slot(Ref.of(name))
	row = match shapes.get(at) {
		Ok({ value: Shape(s), .. }) => s
		_ => crash "the shapes have no ${name}"
	}
	sizes = shapes.rows().fold(
		[],
		|all, r| match r.value {
			Block({ files, ranks }) if r.owner == Row(at) => all.append({ files, ranks })
			_ => all
		},
	)
	{ form, file: row.file, rank: row.rank, sizes }
}

# Both armies, the muskets in front of the pikes, in rows of squads that look at each other.
drawn_up : World.State, World.Setup, U32 -> World.State
drawn_up = |w, setup, count| {
	var $men = w.army.men
	var $squads = w.army.squads
	var $seats = w.army.seats
	shape = World.shape(w.base.forms, Line, squad_men)
	var $n = 0.U32
	while $n < count {
		side = $n % 2
		role = if ($n // 2 < setup.army.muskets) Musket else Pike
		pose = post(setup, side, role, $n // 2)
		(squads, id) = $squads.spawn3(fresh(side, role, $n, shape, pose))
		$squads = squads
		var $i = 0.U32
		while $i < squad_men + 2 {
			(place, who) = if ($i < squad_men) ($i, role) else if ($i == squad_men) (Things.officer, Officer) else (Things.drummer, Drummer)
			(men, man) = $men.spawn3(recruit(World.arms(w.base.arms, side, who), who, side, id, $n, place, shape, pose))
			$men = men
			if place < Things.officer {
				$seats = $seats.set($n.to_u64() * World.room + place.to_u64(), man) ?? []
			}
			$i = $i + 1
		}
		$n = $n + 1
	}
	{ ..w, army: { ..w.army, men: $men, squads: $squads, seats: $seats } }
}

takes : Things.Squad, Things.Role -> Bool
takes = |s, role| match role {
	Officer => !s.officer
	Drummer => !s.drummer
	_ => s.role == role and s.men - (if (s.officer) 1 else 0) - (if (s.drummer) 1 else 0) < squad_men
}

# The squads of side `s` of n sides have the numbers nk + s, so that all sides look and think in
# the same steps.
begins : World.State, U32, Things.Role, Grid.Point, Grid.Point -> World.State
begins = |w, side, role, at, front| {
	count = w.talk.briefs.len()
	used = |number| w.army.squads.fold(False, |found, _, s| found or s.number == number)
	var $number = side
	while $number.to_u64() < count and used($number) {
		$number = $number + World.sides(w)
	}
	if $number.to_u64() >= count {
		return w
	}
	number = $number
	{ base, army: { men, squads, fallen, seats }, field, talk: { briefs, tallies, orders, hits, shots, noises, dress, dresser } } = w
	leader = role == Officer or role == Drummer
	shape = World.shape(base.forms, Line, 1)
	pose = { x: at.x, z: at.z, dx: front.x, dz: front.z }
	squad = { ..fresh(side, if (leader) Pike else role, number, shape, pose), men: 0, whole: 0, officer: False, drummer: False }
	(squads1, id) = squads.spawn3(squad)
	joins({ base, army: { men, squads: squads1, fallen, seats: cleared(seats, number.to_u64() * World.room, 0) }, field, talk: { briefs: briefs.set(number.to_u64(), Known({ id, side, role: squad.role, x: at.x, z: at.z, half: 1, men: 0, broken: False, morale: 1 })) ?? [], tallies, orders, hits, shots, noises, dress, dresser } }, id, role, at)
}

cleared : List(Store.Id), U64, U64 -> List(Store.Id)
cleared = |seats, base, i| if (i == World.room) seats else cleared(seats.set(base + i, Store.Id.none) ?? [], base, i + 1)

# The man takes the first free place of the squad.
joins : World.State, Store.Id, Things.Role, Grid.Point -> World.State
joins = |w, id, role, at| {
	s = match w.army.squads.get(id) {
		Ok(found) => found
		Err(_) => return w
	}
	{ base, army: { men, squads, fallen, seats }, field, talk: { briefs, tallies, orders, hits, shots, noises, dress, dresser } } = w
	leader = role == Officer or role == Drummer
	place = if (role == Officer) Things.officer else if (role == Drummer) Things.drummer else free_place(seats, s.number.to_u64() * World.room, 0)
	man = recruit(World.arms(base.arms, s.side, role), role, s.side, id, s.number, place, s.shape, s.pose())
	(men1, who) = men.spawn3({ ..man, x: at.x, y: Things.ground(at), z: at.z })
	seats1 = if (leader) seats else seats.set(s.number.to_u64() * World.room + place.to_u64(), who) ?? []
	forms = base.forms
	squads1 = squads.update(
		id,
		|old| {
			men2 = old.men + 1
			ranked = men2 - (if (old.officer or role == Officer) 1 else 0) - (if (old.drummer or role == Drummer) 1 else 0)
			{ ..old, men: men2, whole: old.whole.max(men2), officer: old.officer or role == Officer, drummer: old.drummer or role == Drummer, shape: World.shape(forms, old.form, ranked.max(1)) }
		},
	)
	asked = if (dress.contains(id)) dress else dress.append(id)
	{ base, army: { men: men1, squads: squads1, fallen, seats: seats1 }, field, talk: { briefs, tallies, orders, hits, shots, noises, dress: asked, dresser } }
}

# A squad that takes him has a free place.
free_place : List(Store.Id), U64, U64 -> U32
free_place = |seats, base, i|
	if i + 1 >= World.room or (seats.get(base + i) ?? Store.Id.none) == Store.Id.none {
		i.to_u32_wrap()
	} else {
		free_place(seats, base, i + 1)
	}

# Where squad `i` of a role stands.
post : World.Setup, U32, Things.Role, U32 -> Ranks.Pose
post = |setup, side, role, i| {
	{ pikes, muskets, row } = setup.army
	rows_ahead = if (role == Musket) 0 else (muskets + row - 1) // row
	(at, all) = if (role == Musket) (i, muskets) else (i - muskets, pikes)
	in_row = (all - at // row * row).min(row)
	ahead = if (side == 0) 1.F32 else -1
	{
		x: 256 + ((at % row).to_f32() - (in_row.to_f32() - 1) / 2) * 25,
		z: 256 - ahead * (setup.apart / 2 + (rows_ahead + at // row).to_f32() * 11),
		dx: 0,
		dz: ahead,
	}
}

fresh : U32, Things.Role, U32, Ranks.Shape, Ranks.Pose -> Things.Squad
fresh = |side, role, number, shape, pose| {
	number,
	side,
	role,
	x: pose.x,
	y: Land.height(pose.x, pose.z),
	z: pose.z,
	dx: pose.dx,
	dz: pose.dz,
	form: Line,
	shape,
	task: Stand,
	goal: { x: pose.x, z: pose.z },
	front: { x: pose.dx, z: pose.dz },
	route: Flows.no_route,
	hold: False,
	moves: False,
	charges: False,
	men: squad_men + 2,
	whole: squad_men + 2,
	officer: True,
	drummer: True,
	morale: 1,
	broken: False,
	routs: 0,
	foe: Store.Id.none,
	reach: 1000,
	volley: 0,
	rank: 0,
	next: 0,
	lost: 0,
	ragged: False,
	met: 0,
}

recruit : World.Arms, Things.Role, U32, Store.Id, U32, U32, Ranks.Shape, Ranks.Pose -> Things.Man
recruit = |arms, role, side, squad, number, place, shape, pose| {
	at = Things.place(shape, place, pose)
	figure = match role {
		Pike => Foot.pikeman
		Musket => Foot.musketeer
		Officer => Foot.officer
		Drummer => Foot.drummer
		Gunner => Foot.musketeer
	}
	# Another start of the clip for each man, so that a rank does not breathe as one.
	since = 0 - ((number * 31 + place * 17) % 40).to_f32() * 0.1
	{
		x: at.x,
		y: Things.ground(at),
		z: at.z,
		fx: pose.dx,
		fz: pose.dz,
		side,
		role,
		squad,
		number: place,
		hp: arms.hp,
		fled: False,
		duty: Ready,
		until: 0,
		foe: Store.Id.none,
		foe_x: 0,
		foe_z: 0,
		troop: Troop.start(figure, Foot.stand, since).team(arms.colour),
	}
}
