import core.Near
import core.Store
import math.Math
import math.Random
import navgrid.Flows
import navgrid.Grid
import Land

## Flocks that walk over the land: 10,000 animals that keep together, keep apart, and flee. Nothing
## here knows a picture or a platform.
Drove :: [].{

	Point : { x : F32, z : F32 }

	## An animal. `vx`, `vz`: its speed in m/s. `hx`, `hz`: the way of its flock from here. `tx`, `tz`, `wish`: the
	## direction that it chose, and the speed on a meadow. `fear`: the seconds that it still flees, along the unit
	## vector `fx`, `fz`. `waits`: the seconds since it left the place `ax`, `az`, and above 2 the time that it still
	## squeezes through. `rests`: it is at its place in the pasture.
	Beast := { x : F32, y : F32, z : F32, vx : F32, vz : F32, hx : F32, hz : F32, tx : F32, tz : F32, wish : F32, fx : F32, fz : F32, fear : F32, waits : F32, ax : F32, az : F32, flock : U32, number : U32, rests : Bool }.{
		pose3 : Drove.Beast -> Store.Pose3
		pose3 = |b| { x: b.x, y: b.y, z: b.z, qx: 0, qy: 0, qz: 0, qw: 1 }

		alive : Drove.Beast -> Bool
		alive = |_| True
	}

	## A flock walks to `goal`, by `route`. `next` is the route of a new goal until its field reaches the flock.
	## `left`: the mean way that is left, in the units of `Flows.distance`. `radius`: that of the
	## pasture that the flock fills at rest.
	Flock : { goal : Drove.Point, old : Drove.Point, moves : Bool, route : Flows.Route, next : Flows.Route, left : F32, resting : F32, count : U32, radius : F32, x : F32, z : F32 }

	## Something that animals flee from: within `r`, for `fear` seconds.
	Threat : { x : F32, z : F32, vx : F32, vz : F32, r : F32, fear : F32, life : F32 }

	## What the crowd in a cell of 4 m does: how many animals, and the sum of their speeds.
	## `hx`, `hz`: the sum of the ways that they want to go, also while they cannot.
	Drift : { n : F32, vx : F32, vz : F32, hx : F32, hz : F32, rest : F32 }

	Sum : { left : F32, far : F32, rest : F32, x : F32, z : F32 }

	World : {
		beasts : Store(Drove.Beast),
		flocks : List(Drove.Flock),
		grid : Grid,
		flows : Flows,
		near : Near.Within,
		streams : List(Drove.Drift),
		sums : List(Drove.Sum),
		threats : List(Drove.Threat),
		heights : List(F32),
		snow : Bool,
		slide : Bool,
		broken : Bool,
		tick : U64,
	}

	Deed : [
		Go(U64, Drove.Point),
		Run(Drove.Threat),
		Slide,
		Clear,
		Break,
		Mend,
		Snow,
		Thaw,
	]

	dt : F32
	dt = 0.05

	start : { each : U32, homes : List(Drove.Point), seed : U32 } -> Drove.World
	start = |{ each, homes, seed }| {
		heights = height_table({})
		n = homes.len() * each.to_u64()
		radius = (each.to_f32() * room_each / 3.1416).sqrt()
		grid = layered(Grid.square({ width: Land.cells, height: Land.cells, cell: Land.cell, x: 0, z: 0 }), heights)
		var $beasts = Store.with_capacity3(n)
		var $f = 0.U64
		while $f < homes.len() {
			home = homes.get($f) ?? crash "no home"
			var $i = 0.U32
			while $i < each {
				key = $f.to_u32_wrap() * each + $i
				# The seeds of a sunflower: equal room for each, and no two at one point.
				far = radius * (($i.to_f32() + 0.5) / each.to_f32()).sqrt()
				angle = 2.3999632 * $i.to_f32() + 0.2 * Random.at({ seed, key, salt: 1 }).unit()
				at = { x: home.x + far * Math.cos(angle), z: home.z + far * Math.sin(angle) }
				$beasts = $beasts.spawn3({ x: at.x, y: height_at(heights, at), z: at.z, vx: 0, vz: 0, hx: 0, hz: 0, tx: 0, tz: 0, wish: 0, fx: 1, fz: 0, fear: 0, waits: 0, ax: at.x, az: at.z, flock: $f.to_u32_wrap(), number: $i, rests: True }).0
				$i = $i + 1
			}
			$f = $f + 1
		}
		{
			beasts: $beasts,
			flocks: homes.map(|h| { goal: h, old: h, moves: False, route: Flows.no_route, next: Flows.no_route, left: 0, resting: 0, count: each, radius, x: h.x, z: h.z }),
			grid,
			flows: Flows.new(grid, { slots: 16 }),
			near: Near.within({ cell: 2, x: 0, z: 0, width: 256, height: 256, room: n }),
			streams: List.repeat(still, 128 * 128),
			sums: List.repeat(no_sum, homes.len()),
			threats: List.with_capacity(16),
			heights,
			snow: False,
			slide: False,
			broken: False,
			tick: 0,
		}
	}

	act : Drove.World, Drove.Deed -> Drove.World
	act = |w, deed|
		match deed {
			Go(i, goal) => { ..w, flocks: w.flocks.update(i, |f| { ..f, goal, moves: True, next: Flows.no_route }) ?? [] }
			Run(threat) => { ..w, threats: w.threats.append(threat) }
			Slide => { ..w, slide: True, grid: laid(w.grid, "blocks", Land.slide, 1) }
			Clear => { ..w, slide: False, grid: laid(w.grid, "blocks", Land.slide, 0) }
			Break => { ..w, broken: True, grid: laid(w.grid, "blocks", Land.gap_of_bridge, 1) }
			Mend => { ..w, broken: False, grid: laid(w.grid, "blocks", Land.gap_of_bridge, 0) }
			Snow => { ..w, snow: True, grid: laid(w.grid, "snow", Land.snowfall, 1) }
			Thaw => { ..w, snow: False, grid: laid(w.grid, "snow", Land.snowfall, 0) }
		}

	## The height of the way at a point.
	height : Drove.World, Drove.Point -> F32
	height = |w, at| height_at(w.heights, at)

	## 1/20 s.
	step : Drove.World -> Drove.World
	step = |w0| {
		w1 = routed(w0)
		{ beasts, flocks, grid, flows, near, streams, sums, threats, heights, snow, slide, broken, tick } = w1
		filled = near.fill3(beasts)
		streams1 = beasts.fold(
			streams.map(|_| still),
			|l, _, b| l.update(stream_index(b.x, b.z), |s| { n: s.n + 1, vx: s.vx + b.vx, vz: s.vz + b.vz, hx: s.hx + b.hx, hz: s.hz + b.hz, rest: if (b.rests) s.rest + 1 else s.rest }) ?? [],
		)
		threats1 = threats.map(|t| { ..t, x: t.x + t.vx * Drove.dt, z: t.z + t.vz * Drove.dt, life: t.life - Drove.dt }).keep_if(|t| t.life > 0)
		(beasts1, sums1) = beasts.each_out(
			sums.map(|_| no_sum),
			|id, b, acc| {
				flock = flocks.get(b.flock.to_u64()) ?? no_flock
				walk(id, b, acc, flock, grid, flows, filled, streams1, threats1, heights, tick)
			},
		)
		var $flocks = flocks
		var $i = 0.U64
		while $i < $flocks.len() {
			s = sums1.get($i) ?? no_sum
			$flocks = $flocks.update($i, |f| { ..f, left: if (s.far > 0) s.left / s.far else 0, resting: s.rest, x: s.x / f.count.to_f32(), z: s.z / f.count.to_f32() }) ?? []
			$i = $i + 1
		}
		{ beasts: beasts1, flocks: $flocks, grid, flows, near: filled, streams: streams1, sums: sums1, threats: threats1, heights, snow, slide, broken, tick: tick + 1 }
	}
}

W : Drove.World

still : Drove.Drift
still = { n: 0, vx: 0, vz: 0, hx: 0, hz: 0, rest: 0 }

no_sum : Drove.Sum
no_sum = { left: 0, far: 0, rest: 0, x: 0, z: 0 }

no_flock : Drove.Flock
no_flock = { goal: { x: 0, z: 0 }, old: { x: 0, z: 0 }, moves: False, route: Flows.no_route, next: Flows.no_route, left: 0, resting: 0, count: 1, radius: 1, x: 0, z: 0 }

# The ground that an animal at rest has, in square metres.
room_each : F32
room_each = 1.5

# ------------------------------------------------------------ the ways

# Each flock follows its old way until the field of its new goal has reached it.
routed : W -> W
routed = |w| {
	{ beasts, flocks, grid, flows, near, streams, sums, threats, heights, snow, slide, broken, tick } = w
	var $flows = flows
	var $flocks = flocks
	var $i = 0.U64
	while $i < $flocks.len() {
		f = $flocks.get($i) ?? no_flock
		reach = f.radius * 0.6
		(flows1, next) = $flows.want(grid, { goal: f.goal, reach })
		here = { x: f.x, z: f.z }
		is_there = flows1.distance(grid, next, here).is_ok() or f.route == Flows.no_route
		(flows2, route) = if (is_there or f.old == f.goal) (flows1, next) else flows1.want(grid, { goal: f.old, reach })
		$flows = flows2
		$flocks = $flocks.set($i, { ..f, route, next, old: if (is_there) f.goal else f.old }) ?? []
		$i = $i + 1
	}
	{ beasts, flocks: $flocks, grid, flows: $flows.work(grid, Flows.step_limit), near, streams, sums, threats, heights, snow, slide, broken, tick }
}

# ------------------------------------------------------------ one animal

stream_index : F32, F32 -> U64
stream_index = |x, z| cell_of(z / 4, 128) * 128 + cell_of(x / 4, 128)

cell_of : F32, U64 -> U64
cell_of = |v, n| if (v >= 1) v.min((n - 1).to_f32()).floor_to_i32_try().map_ok(|i| i.to_u32_wrap().to_u64()) ?? 0 else 0

walk_speed : F32
walk_speed = 2

run_speed : F32
run_speed = 5.5

# The way left of one metre of meadow, in the units of `Flows.distance`: 10 times 5 for a cell of 2 m.
metre : F32
metre = 25

walk = |id, b, acc, flock, grid, flows, near, streams, threats, heights, tick| {
	dt = Drove.dt
	at = { x: b.x, z: b.z }
	in_wall = grid.cost(at) == Grid.wall
	pace = if (in_wall) 0.5 else grid.pace(at, 0)

	# Fear: away from all that is near enough.
	scare = threats.fold(
		{ x: 0.F32, z: 0.F32, fear: 0.F32 },
		|s, t| {
			(dx, dz) = (at.x - t.x, at.z - t.z)
			square = dx * dx + dz * dz
			if square < t.r * t.r and square > 0 {
				far = square.sqrt()
				share = (1.05 - far / t.r) / far
				{ x: s.x + dx * share, z: s.z + dz * share, fear: s.fear.max(t.fear) }
			} else {
				s
			}
		},
	)
	is_scared = scare.fear > 0
	scared_by = unit(scare.x, scare.z, { x: b.fx, z: b.fz })
	fear = if (is_scared) scare.fear else (b.fear - dt).max(0)
	flees = if (is_scared) scared_by else { x: b.fx, z: b.fz }

	# It looks around each third step, and at once when it is new to the flock or the fear is over.
	looks = fear <= 0 and ((tick + b.number.to_u64()) % 3 == 0 or b.fear > 0)
	plan = if (looks) planned(b, at, flock, grid, flows, streams, heights, in_wall) else { hx: b.hx, hz: b.hz, tx: b.tx, tz: b.tz, wish: b.wish, left: -1, rests: b.rests and fear <= 0 and !in_wall }
	rests = plan.rests
	# Who waited long squeezes through.
	squeezes = b.waits > 2
	want = if (fear > 0) flees else { x: plan.tx, z: plan.tz }
	speed = if (fear > 0) run_speed * pace else if (squeezes) (plan.wish * pace).max(1) else plan.wish * pace
	(vx, vz) = (b.vx + (want.x * speed - b.vx) * 0.25, b.vz + (want.z * speed - b.vz) * 0.25)

	# Keep apart. Those at rest look each fourth step, and those who walk in each: with an old answer they tremble.
	push = if (rests and (tick + b.number.to_u64()) % 4 != 0) { x: 0, z: 0 } else near.push3({ x: at.x, z: at.z, r: if (!squeezes) reach_apart else if (b.waits > 4) 0.6 else 0.5, marks: Near.all_marks, self: id })
	hard = (push.x * push.x + push.z * push.z).sqrt() * 0.2
	yields = if (rests) (hard - 0.02).max(0) else hard
	scale = if (hard > 0.0001) yields.min(0.16) / hard * 0.2 else 0
	(mx, mz) = (vx * dt + push.x * scale, vz * dt + push.z * scale)
	next = if in_wall {
		# Rocks came down on it. It climbs out, and where no way leads it goes on as it went.
		out = if (plan.hx == 0 and plan.hz == 0) flees else { x: plan.hx, z: plan.hz }
		{ x: at.x + out.x * dt * 2, z: at.z + out.z * dt * 2 }
	} else {
		slid(grid, at, mx, mz)
	}
	# The speed that it really had, so that one who is blocked does not push on.
	(rx, rz) = ((next.x - at.x) / dt, (next.z - at.z) / dt)
	moved = { x: vx + (rx - vx) * 0.4, z: vz + (rz - vz) * 0.4 }
	# A speed does not tell who is stuck: between two others it trembles. So it counts the time near one place. At 0.9 s it
	# takes 4 s to squeeze through.
	(gone_x, gone_z) = (next.x - b.ax, next.z - b.az)
	left_place = rests or gone_x * gone_x + gone_z * gone_z > 0.16
	waits = if b.waits > 2 {
		if (b.waits - dt > 2) b.waits - dt else 0
	} else if left_place {
		0
	} else if b.waits + dt >= 0.9 {
		6
	} else {
		b.waits + dt
	}
	(ax, az) = if (left_place or waits == 0) (next.x, next.z) else (b.ax, b.az)
	y = height_at(heights, next)
	sums = acc.update(
		b.flock.to_u64(),
		|s| {
			far: if (plan.left >= 0) s.far + 1 else s.far,
			left: if (plan.left >= 0) s.left + plan.left else s.left,
			rest: if (rests) s.rest + 1 else s.rest,
			x: s.x + next.x,
			z: s.z + next.z,
		},
	) ?? []
	(Drove.Beast.({ x: next.x, y, z: next.z, vx: moved.x, vz: moved.z, hx: if (rests) 0 else plan.hx, hz: if (rests) 0 else plan.hz, tx: plan.tx, tz: plan.tz, wish: plan.wish, fx: flees.x, fz: flees.z, fear, waits, ax, az, flock: b.flock, number: b.number, rests }), sums)
}

# What an animal wants, from the way of its flock and the crowd around.
planned = |b, at, flock, grid, flows, streams, heights, in_wall| {
	(gx, gz) = (flock.goal.x - at.x, flock.goal.z - at.z)
	from_goal = (gx * gx + gz * gz).sqrt()
	is_new = flock.old == flock.goal
	# Most of those at rest stay so, which needs no look around.
	if b.rests and is_new and !in_wall and from_goal < flock.radius * 2 + 4 {
		return { hx: 0, hz: 0, tx: 0, tz: 0, wish: 0, left: from_goal * metre, rests: True }
	}
	left = match flows.distance(grid, flock.route, at) {
		Ok(d) => d.to_f32()
		Err(_) => -1
	}
	head = match flows.way(grid, flock.route, at) {
		Go(dir) => dir
		Near => if (from_goal > 0.1) { x: gx / from_goal, z: gz / from_goal } else { x: 0, z: 0 }
		_ => { x: 0, z: 0 }
	}

	# With the stream around: along its speed, and to the right of one that comes against.
	here = streams.get(stream_index(at.x, at.z)) ?? still
	oncoming = |far| {
		s = streams.get(stream_index(at.x + head.x * far, at.z + head.z * far)) ?? still
		# One or two are no stream: the place where it is counts the animal itself.
		if (s.n > 2) (0 - s.hx * head.x - s.hz * head.z) / s.n else 0
	}
	against = oncoming(0).max(oncoming(5)).max(oncoming(12)).max(oncoming(24) * 0.8).max(oncoming(40) * 0.6)
	aside = ((against - 0.4) / 0.4).max(0).min(1) * 1.5
	along = if (here.n > 1) { x: here.vx / here.n, z: here.vz / here.n } else { x: b.vx, z: b.vz }
	agrees = (along.x * head.x + along.z * head.z).max(0).min(1) * 0.4
	# The front of a flock waits for its end.
	keep = if (left >= 0 and flock.left > 0) (1 + (left - flock.left) / (metre * 45)).max(0.55).min(1.5) else 1
	# The pasture fills from its middle: who comes to others at rest stays there, if that is not
	# far outside of `fill`, the size of the ground for all who rest. Else it goes around them to a side with room.
	fill = 2 + (flock.resting * room_each / 3.1416).sqrt()
	front = streams.get(stream_index(at.x + head.x * 2.5, at.z + head.z * 2.5)) ?? still
	front_speed = if (front.n > 0) (front.vx * head.x + front.vz * head.z) / front.n else 0
	is_home = from_goal < 2 or (from_goal < fill * 1.15 + flock.radius * 0.7 and front.rest >= rest_count)
	if is_new and !in_wall and is_home {
		return { hx: 0, hz: 0, tx: 0, tz: 0, wish: 0, left, rests: True }
	}
	# No faster than a dense crowd ahead that goes the same way. Past one that comes against, it goes on.
	same = (front.n + front.hx * head.x + front.hz * head.z) / 2
	room = ((full_count - same) / (full_count - free_count)).max(0).min(1)
	# Where it is dense ahead, to the side with more room. The field leads all along the shortest line, and a wide ford
	# stays empty beside it.
	spread = if room < 1 {
		count = |way_out| {
			(px, pz) = (at.x + head.x * 3 - head.z * way_out, at.z + head.z * 3 + head.x * way_out)
			if (grid.cost({ x: px, z: pz }) == Grid.wall) full_count else (streams.get(stream_index(px, pz)) ?? still).n
		}
		((count(-4) - count(4)) / 8).max(-1).min(1) * (1 - room) * 1.2
	} else {
		0
	}
	# The left side belongs to those who come against.
	turn = aside + (if (against > 0.25) spread.max(0) else spread)
	aimed = unit(head.x + along.x * agrees - head.z * turn, head.z + along.z * agrees + head.x * turn, head)
	# Not into the corners of a rock: there only the field knows the way out.
	bent = if (turn == 0 or grid.open(at, { x: at.x + aimed.x * 1.5, z: at.z + aimed.z * 1.5 })) aimed else head
	goes_around = is_new and front.rest >= rest_count and from_goal < flock.radius * 2.5
	# To the side of the flock where it is, so that those who go around do not meet.
	outer = if ((flock.goal.x - flock.x) * (at.z - flock.z) - (flock.goal.z - flock.z) * (at.x - flock.x) > 0) 1.F32 else -1
	around = |side| { x: head.x * 0.3 - head.z * side, z: head.z * 0.3 + head.x * side }
	to = if !goes_around {
		bent
	} else if grid.open(at, { x: at.x - head.z * outer * 2.5, z: at.z + head.x * outer * 2.5 }) {
		around(outer)
	} else {
		around(0 - outer)
	}
	full = walk_speed * keep * Grid.slope_pace(height_at(heights, { x: at.x + bent.x, z: at.z + bent.z }) - b.y)
	wish = (front_speed.max(0) + 0.25).min(full) * (1 - room) + full * room
	{ hx: head.x, hz: head.z, tx: to.x, tz: to.z, wish, left, rests: False }
}

# Animals in a cell of 4 m: those at rest that make others rest, from where on the crowd slows one down, and the most.
rest_count : F32
rest_count = 6

free_count : F32
free_count = 9

full_count : F32
full_count = 17

reach_apart : F32
reach_apart = 1.3

unit : F32, F32, Drove.Point -> Drove.Point
unit = |x, z, other| {
	long = (x * x + z * z).sqrt()
	if (long > 0.0001) { x: x / long, z: z / long } else other
}

# A step that slides along a wall.
slid : Grid, Drove.Point, F32, F32 -> Drove.Point
slid = |grid, at, mx, mz| {
	next = { x: at.x + mx, z: at.z + mz }
	if grid.open(at, next) {
		next
	} else if grid.open(at, { x: next.x, z: at.z }) {
		{ x: next.x, z: at.z }
	} else if grid.open(at, { x: at.x, z: next.z }) {
		{ x: at.x, z: next.z }
	} else {
		at
	}
}

# ------------------------------------------------------------ the ground

points : U64
points = 257

height_table : {} -> List(F32)
height_table = |{}| {
	var $l = List.with_capacity(points * points)
	var $i = 0.U64
	while $i < points * points {
		$l = $l.append(Land.way(($i % points).to_f32() * 2, ($i // points).to_f32() * 2))
		$i = $i + 1
	}
	$l
}

height_at : List(F32), Drove.Point -> F32
height_at = |table, at| {
	(x, z) = ((at.x / 2).max(0).min(255.99), (at.z / 2).max(0).min(255.99))
	(i, k) = (cell_of(x, 256), cell_of(z, 256))
	(u, v) = (x - i.to_f32(), z - k.to_f32())
	h = |n| table.get(k * points + i + n) ?? 0
	(h(0) * (1 - u) + h(1) * u) * (1 - v) + (h(points) * (1 - u) + h(points + 1) * u) * v
}

# The layers of the ground, from the shape of the land.
layered : Grid, List(F32) -> Grid
layered = |grid, heights| {
	steep = |at| {
		h = |dx, dz| height_at(heights, { x: at.x - 1 + dx, z: at.z - 1 + dz })
		(sx, sz) = ((h(2, 0) - h(0, 0)) / 2, (h(0, 2) - h(0, 0)) / 2)
		(sx * sx + sz * sz).sqrt()
	}
	edge = |v| v < Land.cell or v > Land.side - Land.cell
	grid
		.layer("ground", Land.grounds, |at| if (edge(at.x) or edge(at.z)) 0 else Land.ground(at, height_at(heights, { x: at.x - 1, z: at.z - 1 }), steep(at)))
		.layer("slope", Land.slopes, |at| Land.slope(steep(at)))
		.layer("snow", Land.falls, |_| 0)
		.layer("blocks", Land.blocks, |_| 0)
}

# A change of the ground that all see at once.
laid : Grid, Str, Grid.Area, U32 -> Grid
laid = |grid, layer, area, kind| grid.lay_on(layer, area, kind).renew()
