import assets.Library
import core.Encoder
import draw.Canvas
import draw.Marks
import draw.Pen
import game.Overhead
import input.Actions
import input.Gesture
import math.Camera
import math.Math
import navgrid.Grid
import ranks.Ranks
import rb.Cues
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import sound.Speakers
import text.Book
import Act
import Cue
import Going
import Guns
import Land
import Mayor
import Order
import Orders
import Powder
import Things
import Town
import Village
import Voices
import Work
import World

## What one player sees and does: the camera, the selected squads, the order that he draws with the
## mouse or a finger, the rings and flags, and the small map. Nothing of it is in the state of the
## battle: it only gives `Order` values, which the next step obeys.
View := {
	side : U32,
	over : Overhead,
	gesture : Gesture,
	screen : Overhead.Size,
	# The squads that the next order is for.
	chosen : List(Store.Id),
	groups : List(List(Store.Id)),
	box : [NoBox, Box({ from : Gesture.Point, to : Gesture.Point })],
	# The second button is down: where the squads go, and the point that they look at.
	plan : [NoPlan, Plan({ at : Grid.Point, to : Grid.Point })],
	# The places of the last orders, which fade.
	pings : List(View.Ping),
	marks : Marks,
	flags : List(View.Flag),
	found : List(Store.Id),
	map : List(U8),
	land : List(U8),
	map_age : F32,
	map_new : Bool,
	map_drag : Bool,
	time : F32,
	# The orders so far, for the answer that the player hears: when the last one was, and its kind.
	told : { count : U64, age : F32, attack : Bool },
	# His town, in a war.
	mayor : Mayor,
	gpu : View.Gpu,
}.{

	## The objects of the GPU that `Objects` makes.
	Gpu : {
		marks : Marks.Handles,
		map : Canvas.Handles,
		powder : Powder,
	}

	## What the player sees beside the armies: nothing in a battle, the towns in a war.
	Around : [Field, Towns(Town.State, Guns.Park)]

	Ping : { x : F32, z : F32, fx : F32, fz : F32, half : F32, deep : F32, age : F32, attack : Bool }

	## The flag of a squad on the screen, in CSS pixels. `load` is the part of its muskets that are
	## loaded and `rest` that of its men.
	Flag : { x : F32, y : F32, side : U32, musket : Bool, chosen : Bool, broken : Bool, morale : F32, rest : F32, load : F32, slow : Bool, scale : F32 }

	overhead : Overhead.Config
	overhead = { ..Overhead.config, near: 9, far: 170, x: 40, z: 60, width: 432, depth: 392 }

	## `at`: what the camera looks at first, from `far` metres. `sites`: the woods and deposits of
	## the towns, or none in a battle.
	new : U32, { at : Grid.Point, far : F32, sites : List(Work.Site) } -> View
	new = |side, { at, far, sites }| {
		side,
		over: Overhead.new(View.overhead, at, far),
		gesture: Gesture.new(Gesture.tuning),
		screen: { width: 1, height: 1, scale: 1 },
		chosen: List.with_capacity(256),
		groups: List.repeat([], 4),
		box: NoBox,
		plan: NoPlan,
		pings: List.with_capacity(256),
		marks: Marks.new(16384),
		flags: List.with_capacity(256),
		found: List.with_capacity(16384),
		map: List.repeat(0, 4 * map_side * map_side),
		land: land_pixels(0, List.with_capacity(4 * map_side * map_side)),
		map_age: 1,
		map_new: False,
		map_drag: False,
		time: 0,
		told: { count: 0, age: 9, attack: False },
		mayor: Mayor.new(Village.new(sites)),
		gpu: { marks: Marks.no_handles, map: Canvas.no_handles, powder: Powder.none({}) },
	}

	## Where the small map is on the screen, in CSS pixels.
	map_rect : { x : F32, y : F32, width : F32, height : F32 }
	map_rect = { x: 10, y: 10, width: 150, height: 150 }

	## One frame. It gives the view and the orders of the player.
	step : View, World.State, View.Around, Actions(Act), Kit.Eye -> (View, List(Order))
	step = |v0, w, around, acts, { frame, alpha }| {
		screen = RoccoFrame.size(frame)
		dt = (frame.gap_ns.to_f32() / 1000000000).min(0.1)
		controls = frame.controls
		{ gesture, event } = Gesture.step(v0.gesture, controls, frame.gap_ns)
		# While he places a building, a click is for that.
		for_army = if (Mayor.is_placing(v0.mayor) and !is_move(event)) None else event
		pointer = Gesture.pointer(controls)
		at = controls.pointer()
		on_map = v0.map_drag or (controls.button_pressed(Primary) and map_point(at, screen) != Out)
		map_drag = on_map and controls.button_down(Primary)
		over = looked(v0, acts, event, pointer, screen, dt, if (on_map) map_point(at, screen) else Out)
		v1 = { ..v0, gesture, over, screen, map_drag, time: v0.time + dt }
		v2 = living(v1, w)
		(v3, said) = if (on_map) ({ ..v2, box: NoBox }, []) else touched(v2, w, alpha, for_army, acts.down(Add))
		(v4, said1) = planned(v3, w, alpha, acts, pointer, said)
		(v5, said2) = keyed(v4, acts, said1)
		(v6, said3) = match around {
			Field => (v5, said2)
			Towns(town, guns) => {
				foe = match pointer {
					At(p) if acts.pressed(Order) and !on_map =>
						match squad_at(v5, w, alpha, p, 14) {
							Hit(id) if side_of(w, id) != v5.side => w.army.squads.get(id).map_ok(|s| Foe({ x: s.x, z: s.z })) ?? NoFoe
							_ => NoFoe
						}
					_ => NoFoe
				}
				(mayor, told_) = v5.mayor.step({ town, guns, foe, grid: w.field.grid, side: v5.side, tick: w.base.tick, over, screen, alpha, dt, event: if (on_map) None else event, pointer: if (on_map) Out else pointer, orders: acts.pressed(Order), adds: acts.down(Add), quits: acts.pressed(Menu), army: v5.told_of(w) })
				({ ..v5, mayor }, said2.concat(told_))
			}
		}
		v7 = flagged(marked(aged(v6, dt), w, around, alpha), w, alpha)
		(minimap(answered(v7, said3, dt), w, around, dt), said3)
	}

	## The order of a key or of a button of the panel, for the selected squads.
	command : View, [Line, Column, Hollow, Stop, Hold] -> List(Order)
	command = |v, what|
		if v.chosen.is_empty() {
			[]
		} else {
			match what {
				Line => [Take({ who: who(v), form: Line })]
				Column => [Take({ who: who(v), form: Column })]
				Hollow => [Take({ who: who(v), form: Hollow })]
				Stop => [Stop(who(v))]
				Hold => [Hold(who(v))]
			}
		}

	## The passes that move the smoke of the shots.
	smoke : View, Encoder, Kit.Eye, Cues(Cue) -> (View, Encoder)
	smoke = |v, pen, { frame, .. }, cues| {
		(powder, pen1) = v.gpu.powder.step(pen, cues, v.mayor.village.fires, v.mayor.bursts, (frame.now_ns // 16000000).to_u32_wrap(), (frame.gap_ns.to_f32() / 1000000000).min(0.1))
		({ ..v, gpu: { ..v.gpu, powder } }, pen1)
	}

	## The drum that answers an order, for a moment after it.
	voice : Speakers, Library, View, F32 -> Speakers
	voice = |speakers, library, v, _|
		if v.told.age < 1.2 {
			speakers.hold(library, v.told.count, if (v.told.attack) Voices.charge else Voices.heard, Here)
		} else {
			speakers
		}

	## The selected squads in words: how many, their men, and what they do. Empty without one.
	told_of : View, World.State -> Str
	told_of = |v, w| {
		sum = v.chosen.fold(
			{ squads: 0.U32, men: 0.U32, goes: 0.U32, attacks: 0.U32 },
			|n, id| match w.army.squads.get(id) {
				Ok(s) => {
					squads: n.squads + 1,
					men: n.men + s.men,
					goes: n.goes + (if (s.task == March) 1 else 0),
					attacks: n.attacks + (
						match s.task {
							Attack(_) => 1
							_ => 0
						}
					),
				}
				Err(_) => n
			},
		)
		part = |n, what| if (n == 0) "" else ", ${n.to_str()} ${what}"
		if (sum.squads == 0) "" else "${sum.squads.to_str()} ${if (sum.squads == 1) "squad" else "squads"}, ${sum.men.to_str()} men${part(sum.goes, "on the march")}${part(sum.attacks, "attacking")}${slowed(v, w)}"
	}

	## What is on the screen above the picture: the box of a selection and the flags of the squads.
	paint : Pen, View -> Pen
	paint = |pen, v| {
		flagged_ = v.flags.fold(pen, flag)
		match v.box {
			NoBox => flagged_
			Box({ from, to }) => box(flagged_, from, to, 1 / v.screen.scale)
		}
	}
}

# ---- The camera

looked : View, Actions(Act), Gesture.Event, [At(Gesture.Point), Out], Overhead.Size, F32, [At(Grid.Point), Out] -> Overhead
looked = |v, acts, event, pointer, screen, dt, map| {
	# A pointer over the small map or in a drag does not scroll.
	edge = match pointer {
		At(p) if !v.gesture.boxing() and map_point(p, screen) == Out => At(p)
		_ => Out
	}
	turn = acts.axis2(Turn)
	input = { ..Overhead.still(screen, dt), scroll: acts.axis2(Pan), turn: 0 - turn.x * 1.5 * dt, zoom: 1 + turn.y * 1.2 * dt, pointer: edge }
	moved = v.over.step(if (map == Out) Overhead.follow(input, event) else input, Land.height)
	match map {
		At(p) => moved.look_at(p)
		Out => moved
	}
}

ground_at : View, Gesture.Point -> [Ground(Grid.Point), Sky]
ground_at = |v, pixel|
	match v.over.ground(pixel, v.screen, Land.height) {
		Ground(p) => Ground({ x: p.x, z: p.z })
		Sky => Sky
	}

# ---- The selection

# The squads that are gone or run away leave the selection.
living : View, World.State -> View
living = |v, w| {
	hears = |id| w.army.squads.get(id).map_ok(|s| !s.broken) ?? False
	if (v.chosen.all(hears)) v else { ..v, chosen: v.chosen.keep_if(hears) }
}

squad_at : View, World.State, F32, Gesture.Point, F32 -> [Hit(Store.Id), Miss]
squad_at = |v, w, alpha, at, radius|
	match v.over.pick_at({ at, radius: radius * v.screen.scale, size: v.screen, alpha, lift: 1 }, w.army.men) {
		Hit(man) => w.army.men.get(man).map_ok(|m| Hit(m.squad)) ?? Miss
		Miss => Miss
	}

side_of : World.State, Store.Id -> U32
side_of = |w, id| w.army.squads.get(id).map_ok(|s| s.side) ?? 99

chosen_with : View, List(Store.Id), Bool -> View
chosen_with = |v, ids, adds| {
	base = if (adds) v.chosen else v.chosen.clear()
	{ ..v, chosen: ids.fold(base, |all, id| if (all.contains(id)) all else all.append(id)) }
}

# A gesture that moves the camera.
is_move : Gesture.Event -> Bool
is_move = |event|
	match event {
		Pan(_) => True
		Pinch(_) => True
		_ => False
	}

touched : View, World.State, F32, Gesture.Event, Bool -> (View, List(Order))
touched = |v, w, alpha, event, adds|
	match event {
		Box({ from, to, done }) =>
			if done {
				men = v.over.pick({ from, to, size: v.screen, alpha, lift: 1 }, w.army.men, v.found.clear())
				squads = men.fold(
					[],
					|all, man| match w.army.men.get(man) {
						Ok(m) if m.side == v.side and !all.contains(m.squad) => all.append(m.squad)
						_ => all
					},
				)
				(chosen_with({ ..v, box: NoBox, found: men }, squads, adds), [])
			} else {
				({ ..v, box: Box({ from, to }) }, [])
			}
		Tap({ at, by }) => {
			v1 = { ..v, box: NoBox }
			by_finger = by == Finger and !v1.chosen.is_empty()
			match squad_at(v1, w, alpha, at, if (by == Finger) 26 else 16) {
				Hit(id) =>
					if side_of(w, id) == v.side {
						(chosen_with(v1, [id], adds), [])
					} else if by_finger {
						# A finger has no second button: a tap on the ground or an enemy is the order.
						attack(v1, w, id)
					} else {
						(unchosen(v1, adds), [])
					}
				Miss =>
					match ground_at(v1, at) {
						Ground(p) if by_finger => march(v1, w, p, p)
						_ => (unchosen(v1, adds), [])
					}
			}
		}
		DoubleTap({ at, .. }) =>
			match squad_at(v, w, alpha, at, 20) {
				Hit(id) if side_of(w, id) == v.side => (chosen_with(v, alike(v, w, alpha, id), adds), [])
				_ => (v, [])
			}
		_ => ({ ..v, box: NoBox }, [])
	}

unchosen : View, Bool -> View
unchosen = |v, adds| if (adds) v else { ..v, chosen: v.chosen.clear() }

# All squads in the picture with the same weapons.
alike : View, World.State, F32, Store.Id -> List(Store.Id)
alike = |v, w, alpha, id| {
	role = w.army.squads.get(id).map_ok(|s| s.role) ?? Pike
	all = { x: v.screen.width.to_f32(), y: v.screen.height.to_f32() }
	seen = v.over.pick({ from: { x: 0, y: 0 }, to: all, size: v.screen, alpha, lift: 0 }, w.army.squads, [])
	seen.keep_if(
		|other| match w.army.squads.get(other) {
			Ok(s) => s.side == v.side and s.role == role and !s.broken
			Err(_) => False
		},
	)
}

# ---- The orders

who : View -> Order.Who
who = |v| match v.chosen {
	[one] => One(one)
	many => Many(many)
}

attack : View, World.State, Store.Id -> (View, List(Order))
attack = |v, w, foe|
	match w.army.squads.get(foe) {
		Ok(s) => (pinged(v, [{ x: s.x, z: s.z, fx: s.dx, fz: s.dz, half: Things.half_width(s.shape), deep: Things.half_depth(s.shape), age: 0, attack: True }]), [Attack({ who: who(v), foe })])
		Err(_) => (v, [])
	}

# From the middle of the drag to its end: a short one gives no look.
front_of : Grid.Point, Grid.Point -> Grid.Point
front_of = |at, to| {
	(x, z) = (to.x - at.x, to.z - at.z)
	far = (x * x + z * z).sqrt()
	if (far > 3) { x: x / far, z: z / far } else { x: 0, z: 0 }
}

march : View, World.State, Grid.Point, Grid.Point -> (View, List(Order))
march = |v, w, at, to| {
	front = front_of(at, to)
	(pinged(v, places(v, w, at, front)), [March({ who: who(v), at, front })])
}

# The places that the chosen squads get.
places : View, World.State, Grid.Point, Grid.Point -> List(View.Ping)
places = |v, w, at, front|
	Orders.places(w.army.squads, v.side, who(v), at, front).map(
		|p| { x: p.at.x, z: p.at.z, fx: p.front.x, fz: p.front.z, half: size_of(w, p.id, Things.half_width), deep: size_of(w, p.id, Things.half_depth), age: 0, attack: False },
	)

pinged : View, List(View.Ping) -> View
pinged = |v, pings| { ..v, pings: pings.fold(v.pings, |all, p| all.append(p)), plan: NoPlan }

# The second button: down on an enemy is an attack. Else its drag draws the look of the squads, and
# the order goes out when it is up.
planned : View, World.State, F32, Actions(Act), [At(Gesture.Point), Out], List(Order) -> (View, List(Order))
planned = |v, w, alpha, acts, pointer, said|
	if v.chosen.is_empty() or (v.plan == NoPlan and !acts.pressed(Order)) {
		({ ..v, plan: NoPlan }, said)
	} else {
		here = match pointer {
			At(p) => ground_at(v, p)
			Out => Sky
		}
		foe = match pointer {
			At(p) if acts.pressed(Order) => squad_at(v, w, alpha, p, 14)
			_ => Miss
		}
		plan = match (v.plan, here) {
			(NoPlan, Ground(at)) => Plan({ at, to: at })
			(Plan({ at, .. }), Ground(to)) if !acts.pressed(Order) => Plan({ at, to })
			(_, Ground(at)) => Plan({ at, to: at })
			(old, Sky) => old
		}
		(v1, orders) = match (foe, plan) {
			(Hit(id), _) if side_of(w, id) != v.side => attack(v, w, id)
			(_, Plan({ at, to })) if !acts.down(Order) => march(v, w, at, to)
			_ => ({ ..v, plan }, [])
		}
		(v1, said.concat(orders))
	}

keyed : View, Actions(Act), List(Order) -> (View, List(Order))
keyed = |v, acts, said| {
	number = if (acts.pressed(Group1)) 1.U64 else if (acts.pressed(Group2)) 2 else if (acts.pressed(Group3)) 3 else if (acts.pressed(Group4)) 4 else 0
	if number > 0 {
		if acts.down(Keep) {
			({ ..v, groups: v.groups.set(number - 1, v.chosen) ?? [] }, said)
		} else {
			(chosen_with(v, v.groups.get(number - 1) ?? [], acts.down(Add)), said)
		}
	} else if v.chosen.is_empty() {
		(v, said)
	} else if acts.pressed(Line) {
		(v, said.concat(v.command(Line)))
	} else if acts.pressed(Column) {
		(v, said.concat(v.command(Column)))
	} else if acts.pressed(Square) {
		(v, said.concat(v.command(Hollow)))
	} else if acts.pressed(Stop) {
		(v, said.concat(v.command(Stop)))
	} else if acts.pressed(Hold) {
		(v, said.concat(v.command(Hold)))
	} else {
		(v, said)
	}
}

answered : View, List(Order), F32 -> View
answered = |v, said, dt|
	if said.is_empty() {
		{ ..v, told: { ..v.told, age: v.told.age + dt } }
	} else {
		charges = said.any(
			|order| match order {
				Attack(_) => True
				_ => False
			},
		)
		{ ..v, told: { count: v.told.count + 1, age: 0, attack: charges } }
	}

# ---- The marks on the ground

ping_time : F32
ping_time = 1.4

aged : View, F32 -> View
aged = |v, dt|
	if v.pings.is_empty() {
		v
	} else {
		{ ..v, pings: v.pings.map(|p| { ..p, age: p.age + dt }).keep_if(|p| p.age < ping_time) }
	}

with_alpha : U32, F32 -> U32
with_alpha = |colour, a| colour.bitwise_and(0x00FF_FFFF) + ((a.max(0).min(1) * 255).floor_to_u32_try() ?? 0).shl_wrap(24)

own_green : U32
own_green = 0xFF70_FF80

attack_red : U32
attack_red = 0xFF40_40FF

up : { x : F32, y : F32, z : F32 }
up = { x: 0, y: 1, z: 0 }

marked : View, World.State, View.Around, F32 -> View
marked = |v, w, around, alpha| {
	{ side, over, gesture, screen, chosen, groups, box: area, plan, pings, marks, flags, found, map, land, map_age, map_new, map_drag, time, told, mayor, gpu } = v
	# From far, a ring under each man is only noise, so the squad gets a frame.
	is_near = over.distance() < 75
	rings = if is_near and !chosen.is_empty() {
		w.army.men.fold_drawn3(alpha, marks.clear(), |m, _, man, pose| if (man.side == side and chosen.contains(man.squad)) m.ring({ x: pose.x, y: pose.y, z: pose.z }, up, 0.5, own_green) else m)
	} else {
		marks.clear()
	}
	squads = w.army.squads.fold_drawn3(
		alpha,
		rings,
		|m, id, s, pose| if (chosen.contains(id)) front_mark(m, { x: pose.x, z: pose.z, fx: s.dx, fz: s.dz, half: Things.half_width(s.shape), deep: Things.half_depth(s.shape), age: 0, attack: False }, 0.9, !is_near) else m,
	)
	ended = pings.fold(squads, |m, p| front_mark(m, p, 1 - p.age / ping_time, True))
	all = match plan {
		Plan({ at, to }) =>
			Orders.places(w.army.squads, side, Many(chosen), at, front_of(at, to)).fold(
				ended,
				|m, p| front_mark(m, { x: p.at.x, z: p.at.z, fx: p.front.x, fz: p.front.z, half: size_of(w, p.id, Things.half_width), deep: size_of(w, p.id, Things.half_depth), age: 0, attack: False }, 0.9, True),
			)
		NoPlan => ended
	}
	with_town = match around {
		Field => all
		Towns(town, guns) => mayor.marked(all, town, guns, alpha)
	}
	{ side, over, gesture, screen, chosen, groups, box: area, plan, pings, marks: with_town, flags, found, map, land, map_age, map_new, map_drag, time, told, mayor, gpu }
}

size_of : World.State, Store.Id, (Ranks.Shape -> F32) -> F32
size_of = |w, id, half| w.army.squads.get(id).map_ok(|s| half(s.shape)) ?? 1

# The front of a squad: a bar along its first rank, and an arrow ahead of its middle.
front_mark : Marks, View.Ping, F32, Bool -> Marks
front_mark = |marks, p, strength, is_framed| {
	colour = if (p.attack) attack_red else own_green
	turn = Math.atan2({ x: p.fz, y: p.fx })
	ahead = |far| { x: p.x + far * p.fx, z: p.z + far * p.fz }
	first_rank = marks.draped(Land.height, ahead(p.deep + 0.7), turn, { x: p.half, z: 0.14 }, Bar, with_alpha(colour, strength))
	pointed = first_rank.draped(Land.height, ahead(p.deep + 2.8), turn, { x: 2.2, z: 1.3 }, Arrow, with_alpha(colour, strength))
	if (is_framed) pointed.draped(Land.height, ahead(0), turn, { x: p.half, z: p.deep + 0.4 }, Frame, with_alpha(colour, strength * 0.75)) else pointed
}

# ---- The flags of the squads

flagged : View, World.State, F32 -> View
flagged = |v, w, alpha| {
	{ side, over, gesture, screen, chosen, groups, box: area, plan, pings, marks, flags, found, map, land, map_age, map_new, map_drag, time, told, mayor, gpu } = v
	size = { width: screen.width.to_f32(), height: screen.height.to_f32() }
	camera = over.camera()
	seen = Camera.view_proj(camera, size.width / size.height)
	scale = (46 / over.distance()).max(0.4).min(1.1)
	tallies = w.talk.tallies
	shown = w.army.squads.fold_drawn3(
		alpha,
		flags.clear(),
		|all, id, s, pose| match Camera.project_with(seen, { x: pose.x, y: pose.y + 3.4, z: pose.z }, size) {
			Screen(p) if p.x > -40 and p.y > -40 and p.x < size.width + 40 and p.y < size.height + 40 => {
				t = tallies.get(s.number.to_u64()) ?? World.no_tally
				all.append({ x: p.x / screen.scale, y: p.y / screen.scale, side: s.side, musket: s.role == Musket, chosen: chosen.contains(id), broken: s.broken, morale: s.morale, rest: s.men.to_f32() / s.whole.to_f32(), load: t.loaded.to_f32() / t.men.max(3).to_f32(), slow: slow_ground(w, s) != "", scale })
			}
			_ => all
		},
	)
	{ side, over, gesture, screen, chosen, groups, box: area, plan, pings, marks, flags: shown, found, map, land, map_age, map_new, map_drag, time, told, mayor, gpu }
}

# Why a squad on its way is slow, or an empty text.
slow_ground : World.State, Things.Squad -> Str
slow_ground = |w, s|
	if (s.moves) Going.why(w.field.grid, { x: s.x, z: s.z, dx: s.dx, dz: s.dz, wide: Things.half_width(s.shape), deep: Things.half_depth(s.shape) }) else ""

# The slow grounds under the chosen squads, each one once.
slowed : View, World.State -> Str
slowed = |v, w| {
	grounds = v.chosen.fold(
		[],
		|all, id| match w.army.squads.get(id).map_ok(|s| slow_ground(w, s)) {
			Ok(why) if why != "" and !all.contains(why) => all.append(why)
			_ => all
		},
	)
	if (grounds.is_empty()) "" else ", slow: ${Str.join_with(grounds, "; ")}"
}

bar : Pen, F32, F32, F32, F32, U32 -> Pen
bar = |pen, x, y, w, h, tint| pen.sprite({ image: Book.white, w, h, tint }, { x, y, angle: 0 })

# A cloth in the colour of the side with the weapon of the squad, the men that are left under it, and
# for muskets how many are loaded. A squad that runs has a white cloth.
flag : Pen, View.Flag -> Pen
flag = |pen, f| {
	k = f.scale
	(wide, high) = (26 * k, 18 * k)
	cloth = if (f.broken) 0xFFE8_E8E8 else if (f.side == 0) 0xFFB8_4820 else 0xFF20_28B0
	ink = if (f.broken) 0xFF70_7070 else 0xFFF0_F4FF
	y = f.y - high / 2
	edge = if (f.chosen) 2.5 else 1.F32
	framed = pen
		|> bar(f.x, y, wide + 2 * edge, high + 2 * edge, if (f.chosen) 0xFF70_FF80 else 0xB020_2020)
		|> bar(f.x, y, wide, high, cloth)
	armed = if f.musket {
		# A musket with its butt.
		framed
			.sprite({ image: Book.white, w: wide * 0.72, h: 2 * k, tint: ink }, { x: f.x, y, angle: -0.45 })
			.sprite({ image: Book.white, w: wide * 0.24, h: 4.5 * k, tint: ink }, { x: f.x - wide * 0.25, y: y + wide * 0.13, angle: -0.45 })
	} else {
		# Two pikes.
		framed
			.sprite({ image: Book.white, w: wide * 0.8, h: 1.8 * k, tint: ink }, { x: f.x, y, angle: -0.6 })
			.sprite({ image: Book.white, w: wide * 0.8, h: 1.8 * k, tint: ink }, { x: f.x, y, angle: 0.6 })
	}
	# Heavy ground: an arrow down at the side of the cloth.
	signed = if f.slow {
		x = f.x + wide / 2 + 7 * k
		armed
			|> bar(x, y - 2 * k, 2.5 * k, 9 * k, 0xFF30_C0F0)
			.sprite({ image: Book.white, w: 7 * k, h: 2.5 * k, tint: 0xFF30_C0F0 }, { x: x - 2 * k, y: y + 3 * k, angle: 0.8 })
			.sprite({ image: Book.white, w: 7 * k, h: 2.5 * k, tint: 0xFF30_C0F0 }, { x: x + 2 * k, y: y + 3 * k, angle: -0.8 })
	} else {
		armed
	}
	health = if (f.morale > 0.65) 0xFF50_D060 else if (f.morale > 0.42) 0xFF30_C0F0 else 0xFF30_40F0
	manned = part_bar(signed, f.x, f.y + 3.5 * k, wide, 3.5 * k, f.rest, health)
	if (f.musket and !f.broken) part_bar(manned, f.x, f.y + 7.5 * k, wide, 2.5 * k, f.load, 0xFFFF_E8B0) else manned
}

part_bar : Pen, F32, F32, F32, F32, F32, U32 -> Pen
part_bar = |pen, x, y, wide, high, part, colour| {
	full = wide * part.max(0).min(1)
	pen |> bar(x, y, wide, high, 0xB010_1010) |> bar(x - (wide - full) / 2, y, full, high, colour)
}

box : Pen, Gesture.Point, Gesture.Point, F32 -> Pen
box = |pen, from, to, k| {
	(x, y) = ((from.x + to.x) / 2 * k, (from.y + to.y) / 2 * k)
	(wide, high) = ((from.x - to.x).abs() * k, (from.y - to.y).abs() * k)
	pen
		|> bar(x, y, wide, high, 0x3060_FF60)
		|> bar(x, y - high / 2, wide, 1.5, own_green)
		|> bar(x, y + high / 2, wide, 1.5, own_green)
		|> bar(x - wide / 2, y, 1.5, high, own_green)
		|> bar(x + wide / 2, y, 1.5, high, own_green)
}

# ---- The small map

map_side : U64
map_side = 128

# The part of the map that it shows: the ground where the armies can be.
map_metres : F32
map_metres = 400

map_corner : F32
map_corner = 56

map_cell : F32
map_cell = map_metres / map_side.to_f32()

# The camera looks along +z at the start with +x on its left, so the left of the map is high x.
land_pixels : U64, List(U8) -> List(U8)
land_pixels = |i, out|
	if i == map_side * map_side {
		out
	} else {
		x = map_corner + map_metres - (i % map_side).to_f32() * map_cell
		z = map_corner + map_metres - (i // map_side).to_f32() * map_cell
		cost = Land.cost(x, z)
		shade = ((Land.height(x, z).max(0) * 4).floor_to_u32_try() ?? 0).min(60).to_u8_wrap()
		pixels = if (cost == 255) out.append(80).append(120).append(160) else if (cost == 3) out.append(40).append(76).append(36) else out.append(84 + shade).append(116 + shade).append(62 + shade // 2)
		land_pixels(i + 1, pixels.append(255))
	}

map_point : Gesture.Point, Overhead.Size -> [At(Grid.Point), Out]
map_point = |pixel, screen| {
	r = View.map_rect
	u = (pixel.x / screen.scale - r.x) / r.width
	v = (pixel.y / screen.scale - r.y) / r.height
	if (u >= 0 and v >= 0 and u < 1 and v < 1) At({ x: map_corner + (1 - u) * map_metres, z: map_corner + (1 - v) * map_metres }) else Out
}

# Five times a second: the land, a dot for each man and the corners of the picture.
minimap : View, World.State, View.Around, F32 -> View
minimap = |v, w, around, dt| {
	age = v.map_age + dt
	if age < 0.2 and !v.map_drag {
		{ ..v, map_age: age, map_new: False }
	} else {
		(wide, high) = (v.screen.width.to_f32(), v.screen.height.to_f32())
		middle = { x: v.over.focus().x, z: v.over.focus().z }
		corner = |x, y| match ground_at(v, { x, y }) {
			Ground(p) => p
			Sky => middle
		}
		(a, b) = (corner(0, 0), corner(wide, 0))
		(c, d) = (corner(wide, high), corner(0, high))
		{ side, over, gesture, screen, chosen, groups, box: area, plan, pings, marks, flags, found, map, land, map_age: _, map_new: _, map_drag, time, told, mayor, gpu } = v
		town_dots = match around {
			Field => copied(map, land, 0)
			Towns(town, guns) => guns.guns.fold(
				town.peasants.fold(town.houses.fold(mined(copied(map, land, 0), town.sites, 0), housed), |m, _, p| dot(m, { x: p.x, z: p.z }, side_ink(p.side))),
				|m, _, g| if (g.state == Wreck) m else spot(m, { x: g.x, z: g.z }, side_ink(g.side)),
			)
		}
		dotted = w.army.men.fold(town_dots, |m, _, man| dot(m, { x: man.x, z: man.z }, side_ink(man.side)))
		framed = line(line(line(line(dotted, a, b, 0), b, c, 0), c, d, 0), d, a, 0)
		{ side, over, gesture, screen, chosen, groups, box: area, plan, pings, marks, flags, found, map: framed, land, map_age: 0, map_new: True, map_drag, time, told, mayor, gpu }
	}
}

side_ink : U32 -> (U8, U8, U8)
side_ink = |side| if (side == 0) (70, 130, 255) else (255, 70, 60)

# A building as a square.
# The woods, stones and deposits that have something left.
mined : List(U8), List(Work.Site), U64 -> List(U8)
mined = |map, sites, i|
	match sites.get(i) {
		Err(_) => map
		Ok(s) => {
			ink = if (s.what == 1) (24, 60, 26) else if (s.what == 2) (200, 200, 190) else if (s.what == 3) (250, 205, 70) else if (s.what == 4) (190, 110, 80) else (30, 30, 34)
			mined(if (s.left == 0) map else spot(map, { x: s.x, z: s.z }, ink), sites, i + 1)
		}
	}

# A square of 3 x 3 pixels.
spot : List(U8), Grid.Point, (U8, U8, U8) -> List(U8)
spot = |map, p, ink| [-1, 0, 1].fold(map, |m, i| [-1, 0, 1].fold(m, |m1, k| dot(m1, { x: p.x + i * map_cell, z: p.z + k * map_cell }, ink)))

housed : List(U8), Store.Id, Town.House -> List(U8)
housed = |map, _, h| spot(map, { x: h.x, z: h.z }, side_ink(h.side))

copied : List(U8), List(U8), U64 -> List(U8)
copied = |map, land, i|
	match land.get(i) {
		Err(_) => map
		Ok(byte) => copied(map.set(i, byte) ?? [], land, i + 1)
	}

dot : List(U8), Grid.Point, (U8, U8, U8) -> List(U8)
dot = |map, p, (r, g, b)| {
	u = ((map_corner + map_metres - p.x) / map_cell).floor_to_u64_try() ?? map_side
	v = ((map_corner + map_metres - p.z) / map_cell).floor_to_u64_try() ?? map_side
	if u < map_side and v < map_side {
		at = 4 * (v * map_side + u)
		m1 = map.set(at, r) ?? []
		m2 = m1.set(at + 1, g) ?? []
		m2.set(at + 2, b) ?? []
	} else {
		map
	}
}

line : List(U8), Grid.Point, Grid.Point, U64 -> List(U8)
line = |map, from, to, i|
	if i == 160 {
		map
	} else {
		t = i.to_f32() / 159
		line(dot(map, { x: from.x + (to.x - from.x) * t, z: from.z + (to.z - from.z) * t }, (255, 255, 255)), from, to, i + 1)
	}
