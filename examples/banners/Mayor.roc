import draw.Marks
import game.Overhead
import input.Gesture
import navgrid.Grid
import ranks.Desk as Places
import ranks.Ranks
import rb.Store
import Battery
import Deed
import Desk
import Guns
import Land
import Order
import Powder
import Town
import Village

## What a player sees and does in his town: the peasants, the guns or the building that he selected, the building
## that he places, and what the panel shows. `View` has the same for his army, and only one of them has
## a selection. Nothing of it is in the state of the town: it only gives `Order` values.
Mayor := {
	pick : Mayor.Pick,
	# The next click is the place at which the selected guns fire.
	aims : Bool,
	placing : [NotPlacing, Placing(Mayor.Place)],
	village : Village,
	board : Desk.Board,
	beat : U32,
	# Where the last orders sent peasants. They fade.
	pings : List({ x : F32, z : F32, r : F32, age : F32 }),
	# What the shots of the guns do in this frame, and the last step that it has seen.
	bursts : List(Powder.Burst),
	seen : U32,
}.{
	Pick : [Nothing, House(Store.Id), People(List(Store.Id)), Battery(List(Store.Id))]

	Place : { kind : U32, x : F32, z : F32, half : F32, fits : Try({}, [NoRoom, NoDeposit, Locked, Short, Full]) }

	## What a frame brings. `army`: the selected squads in words, empty with none.
	Input : {
		town : Town.State,
		guns : Guns.Park,
		grid : Grid,
		side : U32,
		tick : U32,
		over : Overhead,
		screen : Overhead.Size,
		alpha : F32,
		dt : F32,
		event : Gesture.Event,
		pointer : [At(Gesture.Point), Out],
		# The second button came down, and the enemy squad under it.
		orders : Bool,
		foe : [Foe(Grid.Point), NoFoe],
		adds : Bool,
		quits : Bool,
		army : Str,
	}

	new : Village -> Mayor
	new = |village| { pick: Nothing, aims: False, placing: NotPlacing, village, board: Desk.empty, beat: 0, pings: List.with_capacity(16), bursts: [], seen: 0 }

	is_placing : Mayor -> Bool
	is_placing = |m| m.placing != NotPlacing

	## One frame. A tap or a box that selected squads comes with their words in `army`.
	step : Mayor, Mayor.Input -> (Mayor, List(Order))
	step = |m0, i| {
		aged = if (m0.pings.is_empty()) m0.pings else m0.pings.map(|p| { ..p, age: p.age + i.dt }).keep_if(|p| p.age < ping_time)
		m1 = { ..m0, pings: aged, pick: living(m0.pick, i), village: m0.village.step(i.town, i.dt), bursts: if (i.tick == m0.seen) [] else Battery.bursts(i.guns, m0.seen, i.tick), seen: i.tick }
		(m2, said) = if (Mayor.is_placing(m1)) placed(m1, i) else picked(m1, i)
		m3 = match m2.pick {
			Battery(_) if !i.quits => m2
			_ => { ..m2, aims: False }
		}
		(shown(m3, m0.pick != m3.pick or m0.aims != m3.aims, i), said)
	}

	## What the panel asked for.
	press : Mayor, Town.State, U32, Desk.Press -> (Mayor, List(Order))
	press = |m, town, side, asked|
		match (asked, m.pick) {
			(Build(kind), People(_)) => {
				half = town.sides.get(side.to_u64()).map_ok(|s| s.stats.row(kind.to_u64()).map_ok(|r| r.side) ?? 2) ?? 2
				({ ..m, placing: Placing({ kind, x: -99, z: -99, half: half.to_f32() / 2, fits: Err(NoRoom) }) }, [])
			}
			(Train(unit, more), House(house)) => {
				left = town.houses.get(house).map_ok(|h| if (h.making == unit.to_u64()) h.left else 0) ?? 0
				count = if (more == Deed.endless or left > 1000000) Deed.endless else left + more
				(m, [Town(Train({ house, unit, count }))])
			}
			(Learn(lesson), House(house)) => (m, [Town(Learn({ house, lesson }))])
			(Halt, House(house)) => (m, [Town(Train({ house, unit: 0, count: 0 }))])
			(Halt, People(ids)) => (m, [Town(Halt(Many(ids)))])
			(Raze, House(house)) => ({ ..m, pick: Nothing }, [Town(Raze(house))])
			(Trade(deal), _) => (m, [Town(Trade(deal))])
			(Idle, _) => {
				ids = town.peasants.fold([], |all, id, p| if (p.side == side and p.task == Idle) all.append(id) else all)
				({ ..m, pick: if (ids.is_empty()) m.pick else People(ids) }, [])
			}
			(Battery(what), Battery(who)) =>
				match what {
					Aim => ({ ..m, aims: !m.aims }, [])
					Free => ({ ..m, aims: False }, [Guns({ who, deed: Free })])
					Hold => ({ ..m, aims: False }, [Guns({ who, deed: Hold })])
				}
			(Leave, _) => ({ ..m, pick: Nothing, placing: NotPlacing }, [])
			_ => (m, [])
		}

	## The rings of the selected, the places of orders and the ground of the building to place.
	marked : Mayor, Marks, Town.State, Guns.Park, F32 -> Marks
	marked = |m, marks, town, guns, alpha| {
		pinged = m.pings.fold(marks, |all, p| all.draped(Land.height, { x: p.x, z: p.z }, 0, { x: p.r, z: p.r }, Frame, faded(green, 1 - p.age / ping_time)))
		selected = match m.pick {
			Nothing => pinged
			People(ids) => town.peasants.fold_drawn3(alpha, pinged, |all, id, _, at| if (ids.contains(id)) all.ring({ x: at.x, y: at.y, z: at.z }, { x: 0, y: 1, z: 0 }, 0.5, green) else all)
			Battery(ids) => Battery.marked(pinged, guns.guns, ids, town.sides.map(|side| side.stats), alpha, green)
			House(id) =>
				match town.houses.get(id) {
					Ok(h) => pinged.draped(Land.height, { x: h.x, z: h.z }, 0, { x: h.half + 0.5, z: h.half + 0.5 }, Frame, green)
					Err(_) => pinged
				}
		}
		match m.placing {
			Placing({ x, z, half, fits, .. }) if x > 0 => selected.draped(Land.height, { x, z }, 0, { x: half + 0.3, z: half + 0.3 }, Frame, if (fits == Ok({})) green else red)
			_ => selected
		}
	}
}

ping_time : F32
ping_time = 1.2

green : U32
green = 0xFF70_FF80

red : U32
red = 0xFF40_40FF

faded : U32, F32 -> U32
faded = |colour, a| colour.bitwise_and(0x00FF_FFFF) + ((a.max(0).min(1) * 255).floor_to_u32_try() ?? 0).shl_wrap(24)

# ---- The selection

living : Mayor.Pick, Mayor.Input -> Mayor.Pick
living = |pick, i| {
	mine = |id| i.town.peasants.get(id).map_ok(|p| p.side == i.side) ?? False
	match pick {
		Nothing => Nothing
		House(id) => if (i.town.houses.get(id).is_ok()) House(id) else Nothing
		People(ids) =>
			if ids.all(mine) {
				People(ids)
			} else {
				left = ids.keep_if(mine)
				if (left.is_empty()) Nothing else People(left)
			}
		Battery(ids) =>
			if ids.all(|id| is_own_gun(i, id)) {
				Battery(ids)
			} else {
				left = ids.keep_if(|id| is_own_gun(i, id))
				if (left.is_empty()) Nothing else Battery(left)
			}
	}
}

is_own_gun : Mayor.Input, Store.Id -> Bool
is_own_gun = |i, id| i.guns.guns.get(id).map_ok(|g| g.side == i.side and g.state != Wreck) ?? False

with_guns : Mayor, List(Store.Id), Bool -> Mayor
with_guns = |m, ids, adds| {
	base = match m.pick {
		Battery(old) if adds => old
		_ => []
	}
	all = ids.fold(base, |so_far, id| if (so_far.contains(id)) so_far else so_far.append(id))
	{ ..m, pick: if (all.is_empty()) Nothing else Battery(all) }
}

people_of : Mayor -> List(Store.Id)
people_of = |m| match m.pick {
	People(ids) => ids
	_ => []
}

with_people : Mayor, List(Store.Id), Bool -> Mayor
with_people = |m, ids, adds| {
	base = if (adds) people_of(m) else []
	all = ids.fold(base, |so_far, id| if (so_far.contains(id)) so_far else so_far.append(id))
	{ ..m, pick: if (all.is_empty()) Nothing else People(all) }
}

picked : Mayor, Mayor.Input -> (Mayor, List(Order))
picked = |m, i|
	if i.army != "" {
		({ ..m, pick: Nothing }, [])
	} else {
		selecting = match i.event {
			Tap({ at, by }) =>
				match (by, m.pick) {
					(_, Battery(who)) if m.aims => fired(m, i, who, at)
					(Finger, Battery(who)) => rolled(m, i, who, at)
					# A finger has no second button: a tap is the order of the selected peasants.
					(Finger, People(ids)) => sent(m, i, ids, at)
					_ => (tapped(m, i, at, if (by == Finger) 26 else 16), [])
				}
			DoubleTap({ at, .. }) if gun_at(i, at, 20) != Miss => (with_guns(m, own_guns(i, { x: 0, y: 0 }, { x: i.screen.width.to_f32(), y: i.screen.height.to_f32() }), i.adds), [])
			DoubleTap({ at, .. }) =>
				match peasant_at(i, at, 20) {
					Hit(_) => {
						all = { x: i.screen.width.to_f32(), y: i.screen.height.to_f32() }
						(with_people(m, own(i, { x: 0, y: 0 }, all), i.adds), [])
					}
					Miss => (m, [])
				}
			Box({ from, to, done }) if done => {
				ids = own(i, from, to)
				guns = own_guns(i, from, to)
				(if (!guns.is_empty()) with_guns(m, guns, i.adds) else if (ids.is_empty() and i.adds) m else with_people(m, ids, i.adds), [])
			}
			_ => (m, [])
		}
		match (i.pointer, m.pick) {
			(At(at), People(ids)) if i.orders => sent(m, i, ids, at)
			(At(at), Battery(who)) if i.orders => rolled(m, i, who, at)
			_ => selecting
		}
	}

own : Mayor.Input, Gesture.Point, Gesture.Point -> List(Store.Id)
own = |i, from, to|
	i.over.pick({ from, to, size: i.screen, alpha: i.alpha, lift: 1 }, i.town.peasants, []).keep_if(|id| i.town.peasants.get(id).map_ok(|p| p.side == i.side) ?? False)

peasant_at : Mayor.Input, Gesture.Point, F32 -> [Hit(Store.Id), Miss]
peasant_at = |i, at, radius|
	match i.over.pick_at({ at, radius: radius * i.screen.scale, size: i.screen, alpha: i.alpha, lift: 1 }, i.town.peasants) {
		Hit(id) if i.town.peasants.get(id).map_ok(|p| p.side == i.side) ?? False => Hit(id)
		_ => Miss
	}

own_guns : Mayor.Input, Gesture.Point, Gesture.Point -> List(Store.Id)
own_guns = |i, from, to|
	i.over.pick({ from, to, size: i.screen, alpha: i.alpha, lift: 0.8 }, i.guns.guns, []).keep_if(|id| is_own_gun(i, id))

gun_at : Mayor.Input, Gesture.Point, F32 -> [Hit(Store.Id), Miss]
gun_at = |i, at, radius|
	match i.over.pick_at({ at, radius: radius * i.screen.scale, size: i.screen, alpha: i.alpha, lift: 0.8 }, i.guns.guns) {
		Hit(id) if is_own_gun(i, id) => Hit(id)
		_ => Miss
	}

tapped : Mayor, Mayor.Input, Gesture.Point, F32 -> Mayor
tapped = |m, i, at, radius|
	match (gun_at(i, at, radius), peasant_at(i, at, radius), house_at(i, at)) {
		(Hit(id), _, _) => with_guns(m, [id], i.adds)
		(_, Hit(id), _) => with_people(m, [id], i.adds)
		(_, Miss, Hit(id)) => { ..m, pick: House(id) }
		_ => if (i.adds) m else { ..m, pick: Nothing }
	}

# The building under a point of the screen. The ray meets the floors of a building from its roof down,
# so the first floor that it meets inside the walls is what the player sees.
house_at : Mayor.Input, Gesture.Point -> [Hit(Store.Id), Miss]
house_at = |i, at|
	[7, 5.5, 4, 2.5, 1, 0].fold(
		Miss,
		|found, floor|
			if found != Miss {
				found
			} else {
				match i.over.ground(at, i.screen, |x, z| Land.height(x, z) + floor) {
					Sky => Miss
					Ground(p) => i.town.houses.fold(Miss, |hit, id, h| if ((h.x - p.x).abs() <= h.half and (h.z - p.z).abs() <= h.half and Village.high(h.kind) >= floor) Hit(id) else hit)
				}
			},
	)

# ---- The orders

sent : Mayor, Mayor.Input, List(Store.Id), Gesture.Point -> (Mayor, List(Order))
sent = |m, i, ids, at| {
	who = Many(ids)
	pinged = |x, z, r| { ..m, pings: m.pings.append({ x, z, r, age: 0 }) }
	match house_at(i, at) {
		Hit(house) =>
			match i.town.houses.get(house) {
				Ok(h) => (pinged(h.x, h.z, h.half + 0.5), [Town(Use({ who, house }))])
				Err(_) => (m, [])
			}
		Miss =>
			match i.over.ground(at, i.screen, Land.height) {
				Sky => (m, [])
				Ground(p) => {
					near = |s| s.left > 0 and (s.x - p.x) * (s.x - p.x) + (s.z - p.z) * (s.z - p.z) < (s.r + 2) * (s.r + 2)
					match i.town.sites.find_first_index(near) {
						Ok(n) => {
							s = i.town.sites.get(n) ?? crash "a site that was found is there"
							(pinged(s.x, s.z, s.r), [Town(Gather({ who, site: n.to_u32_wrap() }))])
						}
						Err(_) => (pinged(p.x, p.z, 0.8), [Town(Go({ who, x: p.x, z: p.z }))])
					}
				}
			}
	}
}

ping : Mayor, F32, F32, F32 -> Mayor
ping = |m, x, z, r| { ..m, aims: False, pings: m.pings.append({ x, z, r, age: 0 }) }

# The guns fire at an enemy under the pointer, and else go there and set up.
rolled : Mayor, Mayor.Input, List(Store.Id), Gesture.Point -> (Mayor, List(Order))
rolled = |m, i, who, at| {
	enemy = match house_at(i, at) {
		Hit(id) if i.town.houses.get(id).map_ok(|h| h.side != i.side) ?? False => Hit(id)
		_ => Miss
	}
	match (i.foe, enemy, i.over.ground(at, i.screen, Land.height)) {
		(Foe(p), _, _) => (ping(m, p.x, p.z, 2), [Guns({ who, deed: Fire(p) })])
		(_, Hit(id), _) =>
			match i.town.houses.get(id) {
				Ok(h) => (ping(m, h.x, h.z, h.half + 0.5), [Guns({ who, deed: Raze(id) })])
				Err(_) => (m, [])
			}
		(_, _, Ground(p)) => (ping(m, p.x, p.z, 1.2), beside(i, who, { x: p.x, z: p.z }))
		_ => (m, [])
	}
}

beside : Mayor.Input, List(Store.Id), Grid.Point -> List(Order)
beside = |i, who, to| {
	here = who.fold(
		[],
		|all, id| match i.guns.guns.get(id) {
			Ok(g) => all.append((id, { x: g.x, z: g.z }))
			Err(_) => all
		},
	)
	List.map2(here, abreast(here.map(|(_, at)| at), to), |(id, _), place| Guns({ who: [id], deed: March(place) }))
}

# Guns stand in a line across their way, 5 m from each other, and no two ways cross.
abreast : List(Grid.Point), Grid.Point -> List(Grid.Point)
abreast = |here, to| {
	count = here.len()
	sum = here.fold({ x: 0.F32, z: 0.F32 }, |all, p| { x: all.x + p.x, z: all.z + p.z })
	many = count.to_f32().max(1)
	(x, z) = (to.x - sum.x / many, to.z - sum.z / many)
	far = (x * x + z * z).sqrt()
	pose = if (far < 0.01) { x: to.x, z: to.z, dx: 0, dz: 1 } else { x: to.x, z: to.z, dx: x / far, dz: z / far }
	line = Block({ files: count.to_u32_wrap(), ranks: 1, file: 5, rank: 5 })
	places = here.fold(Places.new(count), |all, p| all.stand(p)).assign(line, pose)
	here.map_with_index(|_, i| Ranks.slot(line, places.number(i), pose))
}

# To the north and to the east: the order of the list does not matter, and one gun goes to the place itself.
expect abreast([{ x: 10, z: 0 }, { x: 0, z: 0 }], { x: 5, z: 20 }) == [{ x: 7.5, z: 20 }, { x: 2.5, z: 20 }]
expect abreast([{ x: 0, z: 0 }, { x: 0, z: 10 }], { x: 20, z: 5 }) == [{ x: 20, z: 2.5 }, { x: 20, z: 7.5 }]
expect abreast([{ x: 3, z: 4 }], { x: 9, z: 9 }) == [{ x: 9, z: 9 }]

fired : Mayor, Mayor.Input, List(Store.Id), Gesture.Point -> (Mayor, List(Order))
fired = |m, i, who, at|
	match i.over.ground(at, i.screen, Land.height) {
		Ground(p) => (ping(m, p.x, p.z, 2), [Guns({ who, deed: Fire({ x: p.x, z: p.z }) })])
		Sky => (m, [])
	}

# The building to place follows the pointer on the cells of the paths.
placed : Mayor, Mayor.Input -> (Mayor, List(Order))
placed = |m, i|
	match (m.placing, m.pick) {
		(Placing(old), People(ids)) if !i.quits and !i.orders => {
			at = match i.event {
				Tap({ at: here, .. }) => At(here)
				DoubleTap({ at: here, .. }) => At(here)
				_ => i.pointer
			}
			place = match at {
				Out => old
				At(pixel) =>
					match i.over.ground(pixel, i.screen, Land.height) {
						Sky => old
						Ground(p) => {
							snap = |v| (((v - old.half) / Land.cell + 0.5).floor_to_u32_try() ?? 0).to_f32() * Land.cell + old.half
							(x, z) = (snap(p.x), snap(p.z))
							{ ..old, x, z, fits: Town.can_build(i.town, i.grid, i.side, old.kind.to_u64(), x, z) }
						}
					}
			}
			clicked = match i.event {
				Tap(_) => True
				DoubleTap(_) => True
				_ => False
			}
			if clicked and place.fits == Ok({}) {
				({ ..m, placing: if (i.adds) Placing(place) else NotPlacing }, [Town(Build({ who: Many(ids), kind: place.kind, x: place.x, z: place.z }))])
			} else {
				({ ..m, placing: Placing(place) }, [])
			}
		}
		_ => ({ ..m, placing: NotPlacing }, [])
	}

# ---- The panel

# Five times a second, and at once for a new selection.
shown : Mayor, Bool, Mayor.Input -> Mayor
shown = |m, is_new, i| {
	beat = i.tick // 4
	if beat == m.beat and !is_new {
		m
	} else {
		pick = match m.pick {
			Nothing => if (i.army == "") Nothing else Squads(i.army)
			House(id) => House(id)
			People(ids) => People(ids)
			Battery(ids) => Battery(Battery.told(i.guns.guns, ids, i.town.sides.map(|side| side.stats), m.aims))
		}
		board = Desk.board(i.town, i.side, pick, if (m.aims) "Click where the guns shall fire" else hint_of(m.placing))
		{ ..m, beat, board }
	}
}

hint_of : [NotPlacing, Placing(Mayor.Place)] -> Str
hint_of = |placing|
	match placing {
		NotPlacing => ""
		Placing({ fits, .. }) =>
			match fits {
				Ok(_) => "Click to build here"
				Err(NoRoom) => "No room here"
				Err(NoDeposit) => "A mine stands on gold, iron or coal"
				Err(Locked) => "Your town cannot build this yet"
				Err(Short) => "Your stores have too little for it"
				Err(Full) => "Your town is full"
			}
	}
