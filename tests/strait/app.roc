# The border of land and sea on `navmesh`, with the scene of `examples/strait`.
#
# The check: `SCENE=tests/strait tests/determinism/run.sh x64 wasm32`. Each seed gives other places for the
# units. Words 1 to 8 count faults and are 0 (golden.txt).
#
# | Word | What it counts, or its value |
# | --- | --- |
# | 1 | steps in which a unit of a crowd was off its ground or nearer to the border than 0.9 of its radius |
# | 2 | ships that went through the narrow part of the strait, and ships that did not come round the island |
# | 3 | orders onto the ground of the other kind that did not end near the nearest place |
# | 4 | orders to an island that said there is a way, and orders with a bridge or ice that found none |
# | 5 | places to land that are wrong for one of the two |
# | 6 | men on a pier, a bridge or ice that is taken away who do not come out |
# | 7 | fields that mended other than new ones after all changes |
# | 8 | words of a loaded save that are not those of the saved game |
# | 9 | a hash of the places of the crowd |
app [main!] {
	coast: "../../examples/strait/coast/main.roc",
	navmesh: "../../packages/navmesh/main.roc",
	pf: platform "../determinism/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.Out
import navmesh.Ground
import navmesh.Ways
import coast.Coast

mix : U64 -> U64
mix = |n| {
	a = n.plus_wrap(0x9E37_79B9_7F4A_7C15)
	b = a.bitwise_xor(a.shr_zf_wrap(30)).times_wrap(0xBF58_476D_1CE4_E5B9)
	c = b.bitwise_xor(b.shr_zf_wrap(27)).times_wrap(0x94D0_49BB_1331_11EB)
	c.bitwise_xor(c.shr_zf_wrap(31))
}

# From 0 to 1.
dice : U64 -> F32
dice = |n| (mix(n) % 4096).to_f32() / 4096

away : Ground.Point, Ground.Point -> F32
away = |p, q| ((p.x - q.x) * (p.x - q.x) + (p.z - q.z) * (p.z - q.z)).sqrt()

around : List({ x : F32, z : F32 })
around = [(1, 0), (0.9239, 0.3827), (0.7071, 0.7071), (0.3827, 0.9239), (0, 1), (-0.3827, 0.9239), (-0.7071, 0.7071), (-0.9239, 0.3827), (-1, 0), (-0.9239, -0.3827), (-0.7071, -0.7071), (-0.3827, -0.9239), (0, -1), (0.3827, -0.9239), (0.7071, -0.7071), (0.9239, -0.3827)].map(|(x, z)| { x, z })

in_map : Ground.Point -> Bool
in_map = |p| p.x > 0 and p.z > 0 and p.x < Coast.side and p.z < Coast.side

# Whether a unit stands on its ground, with all of it that is in the map up to `part` of its radius.
clear : Ground, U32, Ground.Point, F32 -> Bool
clear = |ground, class, at, part| {
	r = ground.radius(class) * part
	own = |p| !in_map(p) or ground.percent(ground.spot(Ground.nowhere, p), class) > 0
	own(at) and around.all(|d| own({ x: at.x + d.x * r, z: at.z + d.z * r }))
}

# The nearest place to a point with room for the class, from which the unit at `from` can be reached.
nearest : Ground, U32, Ground.Point, Ground.Point -> F32
nearest = |ground, class, from, goal| {
	var $best = 1000000.F32
	var $i = 0.U64
	start = ground.spot(Ground.nowhere, from)
	while $i < 80 * 80 {
		p = { x: ($i % 80).to_f32() * 4 + 2, z: ($i // 80).to_f32() * 4 + 2 }
		$i = $i + 1
		$best = if (away(p, goal) < $best and clear(ground, class, p, 1) and ground.reaches(start, ground.spot(Ground.nowhere, p), class)) away(p, goal) else $best
	}
	$best
}

# One unit until it is there, has no way, or `limit` steps are over.
sail : Ground, U32, Ground.Point, Ground.Point, U64 -> { unit : Coast.Unit, east : F32, off : U64 }
sail = |ground, class, from, goal, limit| {
	var $ways = Ways.new({ slots: 2 })
	var $units = [Coast.unit(ground, class, from, goal)]
	var $n = 0.U64
	# How far east it passes the middle of the island.
	var $east = 0.F32
	var $off = 0.U64
	var $still = 0.U64
	while $n < limit and $still < 30 {
		(w, u) = Coast.step($ways, ground, $units)
		old = $units.first() ?? Coast.unit(ground, class, from, goal)
		now = u.first() ?? old
		$ways = w
		$units = u
		$n = $n + 1
		$still = if (now.state != Going and away(old.at, now.at) < 0.06) $still + 1 else 0
		$east = if (now.at.z > 140 and now.at.z < 160) $east.max(now.at.x) else $east
		$off = if (clear(ground, class, now.at, 0.9)) $off else $off + 1
	}
	{ unit: $units.first() ?? Coast.unit(ground, class, from, goal), east: $east, off: $off }
}

# A place with room for the class.
place : Ground, U32, U64 -> Ground.Point
place = |ground, class, seed| {
	p = { x: dice(seed) * Coast.side, z: dice(seed + 9999) * Coast.side }
	if (clear(ground, class, p, 1)) p else place(ground, class, mix(seed))
}

# 8 ships, 40 men and 12 hovercraft with 6 goals for all, on both kinds of ground, so they crowd at the shores.
crowd : Ground, U64 -> { off : U64, hash : U64 }
crowd = |ground, seed| {
	units = List.repeat(0.U64, 60).map_with_index(
		|_, i| {
			class = if (i < 8) Coast.ship else if (i < 48) Coast.man else Coast.hover
			goal = { x: dice(seed * 100 + i % 6) * Coast.side, z: dice(seed * 100 + 50 + i % 6) * Coast.side }
			Coast.unit(ground, class, place(ground, class, seed * 1000 + i), goal)
		},
	)
	var $ways = Ways.new({ slots: 24 })
	var $units = units
	var $off = 0.U64
	var $n = 0.U64
	while $n < 600 {
		(w, u) = Coast.step($ways, ground, $units)
		$ways = w
		$units = u
		$n = $n + 1
		$off = $off + u.count_if(|x| !clear(ground, x.class, x.at, 0.9))
	}
	{ off: $off, hash: $units.fold(1, |h, u| mix(mix(h.bitwise_xor(u.at.x.to_bits().to_u64())).bitwise_xor(u.at.z.to_bits().to_u64()))) }
}

faults : List(Bool) -> U64
faults = |checks| checks.count_if(|good| !good)

main! : U32 => {}
main! = |seed32| {
	seed = seed32.to_u64()
	mesh = Coast.mesh
	ground = Coast.ground_of(mesh)
	mob = crowd(ground, seed)
	Out.emit!(mob.off)

	# From the north to the south of the strait, past the island.
	north = { x: 165 + dice(seed) * 20, z: 40 + dice(seed + 1) * 20 }
	south = { x: 150 + dice(seed + 2) * 20, z: 280 }
	round = sail(ground, Coast.ship, north, south, 4000)
	hover = sail(ground, Coast.hover, { x: 126, z: 110 }, { x: 122, z: 200 }, 4000)
	Out.emit!(faults([round.unit.state == There, away(round.unit.at, south) < 3, round.east > 180, round.off == 0, hover.unit.state == There, away(hover.unit.at, { x: 122, z: 200 }) < 3, hover.east < 140]))

	# Inland, up the river, and a man into the sea.
	inland = { x: 20 + dice(seed + 3) * 60, z: 20 + dice(seed + 4) * 130 }
	river = { x: 30, z: 202 }
	sea = { x: 150 + dice(seed + 5) * 30, z: 20 + dice(seed + 6) * 60 }
	walker = place(ground, Coast.man, seed + 77)
	ends = |class, from, goal| {
		end = sail(ground, class, from, goal, 6000)
		end.unit.state == There and end.off == 0 and away(end.unit.at, goal) < nearest(ground, class, from, goal) + 6 + away(from, goal) / 64
	}
	Out.emit!(faults([ends(Coast.ship, north, inland), ends(Coast.ship, north, river), ends(Coast.ship, south, { x: 158, z: 150 }), ends(Coast.man, walker, sea), ends(Coast.man, { x: 158, z: 150 }, sea)]))

	west = { x: 60, z: 60 }
	isle = { x: 155, z: 150 }
	(bridged, bridge) = ground.build({ corners: [{ x: 116, z: 147 }, { x: 136, z: 147 }, { x: 136, z: 153 }, { x: 116, z: 153 }], kind: Coast.bridge })
	frozen = ground.lay_on("ice", { x0: 90, z0: 60, x1: 190, z1: 200 }, 1)
	state = |g, class, from, goal| sail(g, class, from, goal, 6000).unit.state
	Out.emit!(
		faults([
			state(ground, Coast.man, west, isle) == NoWay,
			state(bridged, Coast.man, west, isle) == There,
			state(bridged, Coast.hover, { x: 126, z: 110 }, { x: 122, z: 200 }) == There,
			state(bridged.clear(bridge), Coast.man, west, isle) == NoWay,
			state(frozen, Coast.man, west, isle) == There,
			state(frozen.lay_on("ice", { x0: 0, z0: 0, x1: Coast.side, z1: Coast.side }, 0), Coast.man, west, isle) == NoWay,
			state(ground, Coast.ship, south, north) == There,
			state(frozen, Coast.ship, south, north) != There or away(sail(frozen, Coast.ship, south, north, 6000).unit.at, north) > 20,
		]),
	)

	(piered, pier) = ground.build({ corners: [{ x: 92, z: 20 }, { x: 150, z: 20 }, { x: 150, z: 26 }, { x: 92, z: 26 }], kind: Coast.pier })
	lands = |g, from, to| match g.landing({ spot: Ground.nowhere, at: from, class: Coast.ship }, { spot: Ground.nowhere, at: to, class: Coast.man }) {
		Ok(l) => {
			good = clear(g, Coast.ship, l.ship, 1) and clear(g, Coast.man, l.land, 1) and away(l.ship, l.land) < 9 and sail(g, Coast.ship, from, l.ship, 6000).unit.state == There and sail(g, Coast.man, l.land, to, 6000).unit.state == There
			(good, l)
		}
		Err(_) => (False, { ship: from, land: to })
	}
	(on_isle, _) = lands(ground, north, isle)
	(on_west, _) = lands(ground, south, west)
	(on_pier, at_pier) = lands(piered, north, { x: 140, z: 23 })
	Out.emit!(faults([on_isle, on_west, on_pier, at_pier.land.x > 110, ground.landing({ spot: Ground.nowhere, at: { x: 5, z: 203 }, class: Coast.ship }, { spot: Ground.nowhere, at: { x: 5, z: 203 }, class: Coast.ship }) == Err(NoRoom)]))

	saved = |g, at, goal| {
		end = sail(g, Coast.man, at, goal, 3000)
		end.unit.state == There and clear(g, Coast.man, end.unit.at, 0.9)
	}
	Out.emit!(
		faults([
			saved(piered.clear(pier), { x: 140, z: 23 }, west),
			saved(bridged.clear(bridge), { x: 127, z: 150 }, { x: 105, z: 150 }) or saved(bridged.clear(bridge), { x: 127, z: 150 }, isle),
			saved(ground, { x: 118, z: 80 }, west),
		]),
	)

	# The same ground by another way: the fields of all classes with an order onto each kind.
	goals = [0.U32, 1, 2].map(|class| { goal: inland, reach: 0, class }).concat([0.U32, 1, 2].map(|class| { goal: sea, reach: 0, class }))
	ask : Ways, Ground -> Ways
	ask = |ways, g| goals.fold(ways, |w, goal| w.want(g, goal).0)
	done = |ways, g| ask(ways, g).work(g, Ways.all)
	sum : Ways, Ground -> U64
	sum = |ways, g| goals.fold(
		0.U64,
		|s, goal| ways.arrows(g, ways.want(g, goal).1).fold(mix(s), |t, a| t.plus_wrap([a.at.x, a.at.z, a.dir.x, a.dir.z, a.time].fold(7, |h, v| mix(h.bitwise_xor(v.to_bits().to_u64()))))),
	)
	first = done(Ways.new({ slots: 6 }), ground)
	iced = ground.lay_on("ice", { x0: 90, z0: 60, x1: 190, z1: 200 }, 1)
	second = done(first, iced)
	(three, deck) = iced.build({ corners: [{ x: 92, z: 20 }, { x: 150, z: 20 }, { x: 150, z: 26 }, { x: 92, z: 26 }], kind: Coast.pier })
	third = done(second, three)
	(four, home) = three.build({ corners: [{ x: 104, z: 40 }, { x: 116, z: 44 }, { x: 112, z: 56 }, { x: 100, z: 52 }], kind: Coast.house })
	fourth = done(third, four)
	five = four.clear(deck)
	fifth = done(fourth, five)
	six = five.clear(home).lay_on("ice", { x0: 0, z0: 0, x1: Coast.side, z1: Coast.side }, 0)
	sixth = done(fifth, six)
	other = |ways, g| sum(ways, g) == sum(done(Ways.new({ slots: 6 }), g), g)
	Out.emit!(faults([other(second, iced), other(third, three), other(fourth, four), other(fifth, five), other(sixth, six), sum(sixth, six) == sum(first, ground)]))

	(_, g) = four.saved()
	(_, w) = third.saved(four)
	same = match ground.restored(g) {
		Ok(loaded) => sum(Ways.restored(loaded, w), loaded) == sum(fourth, four)
		Err(_) => False
	}
	Out.emit!(faults([same]))
	Out.emit!(mob.hash)
}
