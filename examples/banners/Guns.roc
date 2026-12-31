import math.Random
import navgrid.Flows
import navgrid.Grid
import navgrid.Sight
import phys.Hash
import rb.Near
import rb.Store
import scene.Ref
import troops.Troop
import Foot
import Going
import Land
import Order
import Stats
import Things
import Town
import World

## Cannons and howitzers. A gun is a thing of its own, and its crew are three men of the store
## of men, so that musket fire and pikes reach them and the crowd draws them. A cannon fires a
## ball that goes through the men on its line, and a howitzer a shell that lands after a time and
## harms all of the other side in its radius. A ball and a shell harm guns and buildings too.
##
## A gun marches limbered, sets up where it stops, and fires while it is set up. It aims by
## itself at the nearest enemy squad that its side sees, else at the nearest building, unless an
## order says otherwise. A gun with no man of its side near changes its owner.
Guns :: [].{

	Kind : [Cannon, Howitzer]

	## `March`: limbered. `Setting`: it is set up in `left` steps. `Wreck`: it is gone at `left`.
	State : [March, Setting, Set, Wreck]

	## Why it does not fire, or `Ready` when it can.
	Why : [Ready, Loading, OnMarch, NoCrew, NoTarget, TooNear, Short, Held]

	## What it was told: nothing, to fire at a point or at a building, or to keep its fire.
	Aim : [Free, At(Grid.Point), House(Store.Id), Hold]

	## `row`: its row of the rules. `dx`, `dz`: the way of the barrel. `left`: what is left to
	## set up, to load, or to lie as a wreck. A loaded gun has `left` 0. `gunner1` to `gunner3`
	## are its crew, `crew` of them alive.
	Gun := {
		x : F32,
		y : F32,
		z : F32,
		dx : F32,
		dz : F32,
		side : U32,
		kind : Guns.Kind,
		row : U64,
		hp : I32,
		state : Guns.State,
		left : U32,
		# The whole of a loading, for the part that is done.
		whole : U32,
		goal : Grid.Point,
		moves : Bool,
		aim : Guns.Aim,
		why : Guns.Why,
		# The point at which it aims now.
		mark : Grid.Point,
		marked : Bool,
		gunner1 : Store.Id,
		gunner2 : Store.Id,
		gunner3 : Store.Id,
		crew : U32,
		# Steps for which only the other side has been near.
		held : U32,
		# How long its wreck has to lie, or 0.
		rots : U32,
	}.{
		encoder_for : _
		parser_for : _

		pose3 : Gun -> Store.Pose3
		pose3 = |g| Things.stand_at(g.x, g.y, g.z, g.dx, g.dz)

		alive : Gun -> Bool
		alive = |g| g.state != Wreck or g.rots > 0

		## The part of the loading that is done, 0 to 1.
		loaded : Gun -> F32
		loaded = |g| if (g.whole == 0) 1 else 1 - g.left.to_f32() / g.whole.to_f32()
	}

	## A ball or a shell, from its firing at the step `fired` to its end at the step `lands`. A
	## ball goes along the line from (`x`, `z`) to (`tx`, `tz`) and ends early when it has no
	## force left; a shell lands at (`tx`, `tz`) with the radius `area`.
	Shot : {
		kind : Guns.Kind,
		side : U32,
		x : F32,
		z : F32,
		tx : F32,
		tz : F32,
		fired : U32,
		lands : U32,
		harm : U32,
		# The men that a ball can still go through.
		through : U32,
		area : F32,
	}

	## `shots` is a ring: the shot with the number n is at n modulo its length, and `fired` is
	## the number of the next. A reader that looks each few steps loses none. `called` is kept
	## for the step, so that it makes no list.
	Park : { guns : Store(Guns.Gun), shots : List(Guns.Shot), fired : U32, called : List(Store.Id) }

	## What the guns change.
	Field : {
		men : Store(Things.Man),
		town : Town.State,
		grid : Grid,
		flows : Flows,
		hits : List(World.Hit),
		puffs : List(World.Shot),
		noises : List(World.Noise),
	}

	## What they read.
	Eyes : { tick : U32, seed : U32, near : Near.Within, briefs : List(World.Brief), sight : Sight, arms : List(World.Arms) }

	## Metres a second of a ball and of a shell.
	ball_speed : F32
	ball_speed = 120

	shell_speed : F32
	shell_speed = 35

	## A building takes this many times the harm of a ball or a shell.
	against_walls : U32
	against_walls = 3

	new : {} -> Guns.Park
	new = |{}| {
		guns: Store.with_capacity3(64),
		shots: List.repeat({ kind: Cannon, side: 0, x: 0, z: 0, tx: 0, tz: 0, fired: 0, lands: 0, harm: 0, through: 0, area: 0 }, 256),
		fired: 0,
		called: List.with_capacity(64),
	}

	## A new gun of `side` at `at` with its crew, who have `crew_hp` each.
	raise : Guns.Park, Store(Things.Man), { side : U32, kind : Guns.Kind, row : U64, hp : I32, crew_hp : I32, colour : U32, at : Grid.Point, front : Grid.Point } -> (Guns.Park, Store(Things.Man))
	raise = |park, men, of| {
		gun : Guns.Gun
		gun = {
			x: of.at.x,
			y: Land.height(of.at.x, of.at.z),
			z: of.at.z,
			dx: of.front.x,
			dz: of.front.z,
			side: of.side,
			kind: of.kind,
			row: of.row,
			hp: of.hp,
			state: Setting,
			left: setting,
			whole: 0,
			goal: of.at,
			moves: False,
			aim: Free,
			why: OnMarch,
			mark: of.at,
			marked: False,
			gunner1: Store.Id.none,
			gunner2: Store.Id.none,
			gunner3: Store.Id.none,
			crew: 0,
			held: 0,
			rots: 0,
		}
		(full, more) = manned(gun, men, { hp: of.crew_hp, colour: of.colour }, 0)
		{ guns, shots, fired, called } = park
		(added, _) = guns.spawn3(full)
		({ guns: added, shots, fired, called }, more)
	}

	## Do what a side told its guns. An id that is not a gun of the side, or a wreck, is left out.
	obey : Guns.Park, U32, List(Store.Id), Order.GunDeed -> Guns.Park
	obey = |park, side, who, deed| {
		{ guns, shots, fired, called } = park
		{ guns: told(guns, side, who, deed, 0), shots, fired, called }
	}

	## One step of all guns, their balls and their shells.
	step : Guns.Park, Guns.Field, Guns.Eyes -> (Guns.Park, Guns.Field)
	step = |park, field, eyes| {
		{ guns, shots, fired, called } = park
		# The ids first: a gun changes the store while the guns are stepped.
		ids = guns.fold(called.clear(), |all, id, _| all.append(id))
		served_all = each_gun({ park: { guns, shots, fired, called: [] }, field }, eyes, ids, 0)
		(flown, after) = flights(served_all.park, served_all.field, eyes, 0)
		{ guns: left, shots: flying, fired: count, called: _ } = flown
		({ guns: left, shots: flying, fired: count, called: ids }, after)
	}

	## A hash of all that later steps read.
	hash : Guns.Park -> U64
	hash = |park| {
		all = park.guns.fold(
			Hash.start,
			|h, id, g| {
				a = Hash.word(Hash.word(h, id.key().to_u32_wrap()), g.x.to_bits())
				b = Hash.word(Hash.word(a, g.z.to_bits()), g.hp.to_u32_wrap() + g.side * 0x10_0000)
				Hash.word(b, g.left + g.crew * 0x10_0000)
			},
		)
		last = park.shots.fold(Hash.word(all, park.fired), |h, s| Hash.word(h, s.lands + s.through * 0x10_0000))
		last.to_u64()
	}
}

# The work to set a gun up: a crew of three does 3 in a step, so 3 s.
setting : U32
setting = 180

# Metres in which a man defends a gun or takes it, and the steps of a capture.
guard : F32
guard = 8

capture : U32
capture = 60

# Steps for which a wreck lies.
rot : U32
rot = 600

# A missing man of a crew returns after this many steps when soldiers of his side are near.
relief : U32
relief = 200

told : Store(Guns.Gun), U32, List(Store.Id), Order.GunDeed, U64 -> Store(Guns.Gun)
told = |guns, side, who, deed, i|
	match who.get(i) {
		Err(_) => guns
		Ok(id) => told(
			guns.update(
				id,
				|g|
					if g.side != side or g.state == Wreck {
						g
					} else {
						match deed {
							March(at) => { ..g, goal: inside(at), moves: True, aim: Free }
							SetUp(at) => {
								(dx, dz) = toward(g, at)
								{ ..g, moves: False, goal: { x: g.x, z: g.z }, dx, dz, state: if (g.state == Set) Set else Setting, left: if (g.state == Set) g.left else setting }
							}
							Limber => { ..g, state: March, moves: False, goal: { x: g.x, z: g.z }, left: 0, whole: 0 }
							Fire(at) => { ..g, aim: At(inside(at)), moves: False }
							Raze(house) => { ..g, aim: House(house), moves: False }
							Hold => { ..g, aim: Hold, marked: False, why: Held }
							Free => { ..g, aim: Free }
						}
					},
			),
			side,
			who,
			deed,
			i + 1,
		)
	}

inside : Grid.Point -> Grid.Point
inside = |p| { x: p.x.max(4).min(Land.side - 4), z: p.z.max(4).min(Land.side - 4) }

toward : Guns.Gun, Grid.Point -> (F32, F32)
toward = |g, at| {
	(x, z) = (at.x - g.x, at.z - g.z)
	far = (x * x + z * z).sqrt()
	if (far > 0.001) (x / far, z / far) else (g.dx, g.dz)
}

gunner_of : Guns.Gun, U32 -> Store.Id
gunner_of = |g, i| if (i == 0) g.gunner1 else if (i == 1) g.gunner2 else g.gunner3

with_gunner : Guns.Gun, U32, Store.Id -> Guns.Gun
with_gunner = |g, i, id| if (i == 0) { ..g, gunner1: id } else if (i == 1) { ..g, gunner2: id } else { ..g, gunner3: id }

# Where the man `i` of a crew stands: at both wheels and at the trail.
post : Guns.Gun, U32 -> Grid.Point
post = |g, i| {
	right = if (i == 0) -1.2.F32 else if (i == 1) 1.2 else 0
	back = if (i == 2) 1.8.F32 else 0.4
	{ x: g.x - back * g.dx - right * g.dz, z: g.z - back * g.dz + right * g.dx }
}

gunner : Guns.Gun, U32, Recruit -> Things.Man
gunner = |g, i, { hp, colour }| {
	at = post(g, i)
	{
		x: at.x,
		y: Things.ground(at),
		z: at.z,
		fx: g.dx,
		fz: g.dz,
		side: g.side,
		role: Gunner,
		squad: Store.Id.none,
		number: 2000 + i,
		hp,
		fled: False,
		duty: Ready,
		until: 0,
		foe: Store.Id.none,
		foe_x: 0,
		foe_z: 0,
		troop: Troop.start(Foot.musketeer, Foot.stand, 0 - i.to_f32() * 0.7).team(colour),
	}
}

Recruit : { hp : I32, colour : U32 }

# A man for each empty place from `i` on.
manned : Guns.Gun, Store(Things.Man), Recruit, U32 -> (Guns.Gun, Store(Things.Man))
manned = |g, men, hp, i|
	if i == 3 {
		(g, men)
	} else if men.get(gunner_of(g, i)).is_ok() {
		manned(g, men, hp, i + 1)
	} else {
		(more, id) = men.spawn3(gunner(g, i, hp))
		filled = with_gunner(g, i, id)
		manned({ ..filled, crew: filled.crew + 1 }, more, hp, i + 1)
	}

# Put the living men of the crew at their places and count them.
crewed : Guns.Gun, Store(Things.Man), F32, U32, U32 -> (Store(Things.Man), U32)
crewed = |g, men, now, i, alive|
	if i == 3 {
		(men, alive)
	} else {
		id = gunner_of(g, i)
		match men.get(id) {
			Err(_) => crewed(g, men, now, i + 1, alive)
			Ok(man) => {
				at = post(g, i)
				troop =
					if g.state == March and g.moves {
						man.troop.play(Foot.walk, { now, fade: 0.25 })
					} else {
						man.troop.play(Foot.stand, { now, fade: 0.25 })
					}
				stays = man.x == at.x and man.z == at.z
				moved = if (stays) { ..man, troop } else { ..man, x: at.x, y: Things.ground(at), z: at.z, fx: g.dx, fz: g.dz, troop }
				crewed(g, men.update(id, |_| moved), now, i + 1, alive + 1)
			}
		}
	}

foes_of : Guns.Eyes, U32 -> U32
foes_of = |eyes, side| World.arms(eyes.arms, side, Gunner).foes

# Bit n of the mask `foes`.
is_foe : U32, U32 -> Bool
is_foe = |foes, side| foes.bitwise_and(1.U32.shl_wrap(side.to_u8_wrap())) != 0

# Whether a man of its side or of a friend, or of a foe, is near a gun. Its own crew counts.
defended : Guns.Gun, Guns.Eyes -> Bool
defended = |g, eyes| eyes.near.any3({ x: g.x, y: g.y, z: g.z, r: guard, marks: Near.all_marks - foes_of(eyes, g.side) })

beset : Guns.Gun, Guns.Eyes -> Bool
beset = |g, eyes| eyes.near.any3({ x: g.x, y: g.y, z: g.z, r: guard, marks: foes_of(eyes, g.side) })

# The side of the foe who stands nearest to a gun.
winner_of : Guns.Gun, Guns.Eyes, Store(Things.Man) -> U32
winner_of = |g, eyes, men|
	match eyes.near.nearest3({ x: g.x, y: g.y, z: g.z, r: guard, marks: foes_of(eyes, g.side) }, |_| True) {
		Ok(found) => men.get(found.id).map_ok(|m| m.side) ?? g.side
		Err(None) => g.side
	}

# Whether a soldier of the side, not a gunner, is near a gun.
soldiers_near : Guns.Gun, Near.Within, Store(Things.Man) -> Bool
soldiers_near = |g, near, men|
	near.fold3(
		{ x: g.x, y: g.y, z: g.z, r: guard },
		False,
		|found, id, _|
			found
				or match men.get(id) {
					Ok(man) => man.side == g.side and man.role != Gunner
					Err(_) => False
				},
	)

crew_down : Guns.Field, Guns.Gun, U32 -> Guns.Field
crew_down = |field, g, i|
	if i == 3 {
		field
	} else {
		{ men, town, grid, flows, hits, puffs, noises } = field
		crew_down({ men, town, grid, flows, hits: hits.append({ who: gunner_of(g, i), harm: 100000 }), puffs, noises }, g, i + 1)
	}

numbers : Town.State, U32, U64 -> Try(Stats.Row, [NoRow])
numbers = |town, side, row|
	match town.sides.get(side.to_u64()) {
		Ok(of) => of.stats.row(row)
		Err(_) => Err(NoRow)
	}

each_gun : { park : Guns.Park, field : Guns.Field }, Guns.Eyes, List(Store.Id), U64 -> { park : Guns.Park, field : Guns.Field }
each_gun = |all, eyes, ids, i|
	match ids.get(i) {
		Err(_) => all
		Ok(id) => each_gun(served(all.park, all.field, eyes, id), eyes, ids, i + 1)
	}

# One step of one gun.
served : Guns.Park, Guns.Field, Guns.Eyes, Store.Id -> { park : Guns.Park, field : Guns.Field }
served = |park, field, eyes, id| {
	g = match park.guns.get(id) {
		Ok(found) => found
		Err(_) => return { park, field }
	}
	{ guns, shots, fired, called } = park
	if g.state == Wreck {
		rotted = guns.update(id, |w| { ..w, rots: w.rots - 1 })
		# The crew goes down with its gun.
		after = if (g.rots == rot) crew_down(field, g, 0) else field
		return { park: { guns: if (g.rots <= 1) rotted.sweep() else rotted, shots, fired, called }, field: after }
	}
	row = match numbers(field.town, g.side, g.row) {
		Ok(r) => r
		Err(_) => return { park: { guns, shots, fired, called }, field }
	}
	{ men, town, grid, flows, hits, puffs, noises } = field
	(posted, alive) = crewed(g, men, World.now(eyes.tick), 0, 0)
	(walked, flows1) = marched({ ..g, crew: alive }, row, grid, flows)
	# Who holds it.
	held = if (eyes.tick % 4 != id.parts().slot % 4) walked.held else if (!defended(walked, eyes) and beset(walked, eyes)) walked.held + 4 else 0
	taken = held >= capture
	owned = if (taken) { ..walked, held: 0, side: winner_of(walked, eyes, men), aim: Free, moves: False, marked: False } else { ..walked, held }
	wants = owned.crew < 3 and eyes.tick % relief == id.parts().slot % relief and soldiers_near(owned, eyes.near, posted)
	(manned1, men1) =
		if (taken or wants) {
			hp = row_hp(town, owned.side)
			colour = World.arms(eyes.arms, owned.side, Gunner).colour
			if (taken) manned({ ..owned, crew: 0 }, posted, { hp, colour }, 0) else one_more(owned, posted, { hp, colour }, 0)
		} else {
			(owned, posted)
		}
	aimed = if (eyes.tick % 20 == id.parts().slot % 20 or taken) marked(manned1, row, town, eyes) else manned1
	(ready, turned) = loading(aimed)
	if ready {
		(town1, paid) = Town.spend(town, turned.side, row.shot_iron, row.shot_coal)
		if paid {
			dice = |salt| Random.at({ seed: eyes.seed + eyes.tick, key: id.parts().slot.to_u32_wrap(), salt })
			shot = shot_of(turned, row, eyes.tick, dice)
			at = (fired % shots.len().to_u32_wrap()).to_u64()
			done = { ..turned, left: row.reload * 3, whole: row.reload * 3, why: Loading }
			{
				park: { guns: guns.update(id, |_| done), shots: shots.set(at, shot) ?? [], fired: fired + 1, called },
				field: {
					men: men1,
					town: town1,
					grid,
					flows: flows1,
					hits,
					puffs: puffs.append({ x: done.x + done.dx, y: done.y + 1.2, z: done.z + done.dz, dx: done.dx, dz: done.dz }),
					noises: noises.append({ what: Volley, x: done.x, y: done.y, z: done.z }),
				},
			}
		} else {
			short = { ..turned, why: Short }
			{ park: { guns: guns.update(id, |_| short), shots, fired, called }, field: { men: men1, town: town1, grid, flows: flows1, hits, puffs, noises } }
		}
	} else {
		{ park: { guns: guns.update(id, |_| turned), shots, fired, called }, field: { men: men1, town, grid, flows: flows1, hits, puffs, noises } }
	}
}

row_hp : Town.State, U32 -> I32
row_hp = |town, side|
	match town.sides.get(side.to_u64()) {
		Ok(of) => {
			match of.stats.number(Ref.of("musketeer")) {
				Ok(n) => of.stats.row(n).map_ok(|r| r.hp.to_i32_wrap()) ?? 75
				Err(_) => 75
			}
		}
		Err(_) => 75
	}

one_more : Guns.Gun, Store(Things.Man), Recruit, U32 -> (Guns.Gun, Store(Things.Man))
one_more = |g, men, hp, i|
	if i == 3 {
		(g, men)
	} else if men.get(gunner_of(g, i)).is_ok() {
		one_more(g, men, hp, i + 1)
	} else {
		(more, id) = men.spawn3(gunner(g, i, hp))
		filled = with_gunner(g, i, id)
		({ ..filled, crew: filled.crew + 1 }, more)
	}

# The way of a gun to its goal. Mud and snow cost a wheel twice what they cost a man, and a gun
# with a smaller crew is slower.
marched : Guns.Gun, Stats.Row, Grid, Flows -> (Guns.Gun, Flows)
marched = |g, row, grid, flows|
	if !g.moves or g.crew == 0 {
		(g, flows)
	} else if g.state != March {
		({ ..g, state: March, left: 0, whole: 0 }, flows)
	} else {
		at = { x: g.x, z: g.z }
		(x, z) = (g.goal.x - g.x, g.goal.z - g.z)
		far = x * x + z * z
		if far < 1 {
			({ ..g, moves: False, state: Setting, left: setting }, flows)
		} else {
			(more, way) = flows.lead(grid, at, { goal: g.goal, reach: 2 })
			(dx, dz) = match way {
				Go(dir) => (dir.x, dir.z)
				Near => {
					whole = far.sqrt()
					(x / whole, z / whole)
				}
				_ => (0, 0)
			}
			under = Going.pace(grid, { x: g.x, y: g.y, z: g.z, dx, dz })
			speed = row.speed * under * under * (g.crew.to_f32() + 1) / 4
			next = { x: g.x + dx * speed * World.dt, z: g.z + dz * speed * World.dt }
			if (dx == 0 and dz == 0) or grid.cost(next) == Grid.wall {
				(g, more)
			} else {
				({ ..g, x: next.x, z: next.z, y: Land.height(next.x, next.z), dx, dz }, more)
			}
		}
	}

Mark : { at : Grid.Point, far : F32, found : Bool, close : Bool }

# The point at which it shall fire: what it was told, else the nearest squad of the other side
# that its side sees, else its nearest building.
marked : Guns.Gun, Stats.Row, Town.State, Guns.Eyes -> Guns.Gun
marked = |g, row, town, eyes| {
	from = |p| (p.x - g.x) * (p.x - g.x) + (p.z - g.z) * (p.z - g.z)
	reachable = |d| d >= row.near * row.near and d <= row.far * row.far
	match g.aim {
		Hold => { ..g, marked: False, why: Held }
		At(at) => {
			d = from(at)
			if (reachable(d)) { ..g, mark: at, marked: True } else { ..g, marked: False, why: if (d < row.near * row.near) TooNear else NoTarget }
		}
		House(house) =>
			match town.houses.get(house) {
				Ok(h) => {
					at = { x: h.x, z: h.z }
					d = from(at)
					if (reachable(d)) { ..g, mark: at, marked: True } else { ..g, marked: False, why: if (d < row.near * row.near) TooNear else NoTarget }
				}
				Err(_) => { ..g, aim: Free, marked: False }
			}
		Free => {
			start : Mark
			start = { at: { x: 0, z: 0 }, far: row.far * row.far, found: False, close: False }
			squads = eyes.briefs.fold(
				start,
				|best, brief|
					match brief {
						Known(k) if is_foe(foes_of(eyes, g.side), k.side) and k.men > 0 => {
							at = { x: k.x, z: k.z }
							d = from(at)
							if d < row.near * row.near {
								{ ..best, close: True }
							} else if d <= best.far and eyes.sight.sees(g.side, at) {
								{ at, far: d, found: True, close: best.close }
							} else {
								best
							}
						}
						_ => best
					},
			)
			best =
				if squads.found {
					squads
				} else {
					town.houses.fold(
						squads,
						|sum, _, h| {
							at = { x: h.x, z: h.z }
							d = from(at)
							if is_foe(foes_of(eyes, g.side), h.side) and reachable(d) and d <= sum.far and eyes.sight.sees(g.side, at) {
								{ at, far: d, found: True, close: sum.close }
							} else {
								sum
							}
						},
					)
				}
			if (best.found) { ..g, mark: best.at, marked: True } else { ..g, marked: False, why: if (best.close) TooNear else NoTarget }
		}
	}
}

# Set up, load and turn. True when the shot goes now.
loading : Guns.Gun -> (Bool, Guns.Gun)
loading = |g|
	if g.state == Setting {
		left = g.left - g.crew.min(g.left)
		(False, { ..g, left, state: if (left == 0) Set else Setting, why: if (g.crew == 0) NoCrew else OnMarch })
	} else if g.state != Set {
		(False, { ..g, why: if (g.crew == 0) NoCrew else OnMarch })
	} else if g.crew == 0 {
		(False, { ..g, why: NoCrew })
	} else if !g.marked {
		(False, { ..g, left: g.left - g.crew.min(g.left) })
	} else {
		left = g.left - g.crew.min(g.left)
		# The barrel turns a part of the way to the mark in each step.
		(tx, tz) = toward(g, g.mark)
		(x, z) = if (g.dx * tx + g.dz * tz < -0.9) (0 - g.dz, g.dx) else (g.dx + (tx - g.dx) * 0.08, g.dz + (tz - g.dz) * 0.08)
		length = (x * x + z * z).sqrt()
		(dx, dz) = (x / length, z / length)
		fires = left == 0 and dx * tx + dz * tz > 0.998
		(fires, { ..g, left, dx: if (fires) tx else dx, dz: if (fires) tz else dz, why: if (left > 0) Loading else Ready })
	}

shot_of : Guns.Gun, Stats.Row, U32, (U32 -> Random) -> Guns.Shot
shot_of = |g, row, tick, dice| {
	steps = |metres, speed| (metres / speed / World.dt).floor_to_u32_try() ?? 0
	match g.kind {
		Cannon => {
			off = dice(1).between(-0.02, 0.02)
			(dx, dz) = (g.dx - off * g.dz, g.dz + off * g.dx)
			{
				kind: Cannon,
				side: g.side,
				x: g.x + g.dx,
				z: g.z + g.dz,
				tx: g.x + dx * row.far * 1.2,
				tz: g.z + dz * row.far * 1.2,
				fired: tick,
				lands: tick + steps(row.far * 1.2, Guns.ball_speed).max(1),
				harm: row.harm,
				through: row.through,
				area: 0,
			}
		}
		Howitzer => {
			tx = g.mark.x + dice(2).between(-2, 2)
			tz = g.mark.z + dice(3).between(-2, 2)
			far = ((tx - g.x) * (tx - g.x) + (tz - g.z) * (tz - g.z)).sqrt()
			{ kind: Howitzer, side: g.side, x: g.x, z: g.z, tx, tz, fired: tick, lands: tick + steps(far, Guns.shell_speed).max(1), harm: row.harm, through: 0, area: row.area }
		}
	}
}

# The balls that fly and the shells that land in this step.
flights : Guns.Park, Guns.Field, Guns.Eyes, U64 -> (Guns.Park, Guns.Field)
flights = |park, field, eyes, i|
	match park.shots.get(i) {
		Err(_) => (park, field)
		Ok(s) =>
			if s.lands == 0 or eyes.tick > s.lands or eyes.tick <= s.fired {
				flights(park, field, eyes, i + 1)
			} else {
				match s.kind {
					Cannon => {
						{ guns, shots, fired, called } = park
						(after, through, stop) = ball(guns, field, eyes, s)
						ended = if (stop) { ..s, through, lands: eyes.tick, tx: here(s, eyes.tick).x, tz: here(s, eyes.tick).z } else { ..s, through }
						flights({ guns: after.guns, shots: shots.set(i, ended) ?? [], fired, called }, after.field, eyes, i + 1)
					}
					Howitzer =>
						if eyes.tick < s.lands {
							flights(park, field, eyes, i + 1)
						} else {
							{ guns, shots, fired, called } = park
							after = shell(guns, field, eyes, s)
							flights({ guns: after.guns, shots, fired, called }, after.field, eyes, i + 1)
						}
				}
			}
	}

# Where a ball is at a step.
here : Guns.Shot, U32 -> Grid.Point
here = |s, tick| {
	part = (tick - s.fired).to_f32() / (s.lands - s.fired).to_f32()
	{ x: s.x + (s.tx - s.x) * part, z: s.z + (s.tz - s.z) * part }
}

# The square of the distance of (px, pz) from the line from `a` to `b`.
beside_line : Grid.Point, Grid.Point, F32, F32 -> F32
beside_line = |a, b, px, pz| {
	(x, z) = (b.x - a.x, b.z - a.z)
	long = x * x + z * z
	part = if (long > 0) (((px - a.x) * x + (pz - a.z) * z) / long).max(0).min(1) else 0
	(ex, ez) = (a.x + x * part - px, a.z + z * part - pz)
	ex * ex + ez * ez
}

# The way of a ball in this step: the men, guns and buildings of the other side on it. Returns
# what is left of its force, and whether it ends here.
ball : Store(Guns.Gun), Guns.Field, Guns.Eyes, Guns.Shot -> ({ guns : Store(Guns.Gun), field : Guns.Field }, U32, Bool)
ball = |guns, field, eyes, s| {
	a = here(s, eyes.tick - 1)
	b = here(s, eyes.tick)
	mid = { x: (a.x + b.x) / 2, z: (a.z + b.z) / 2 }
	reach = ((b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z)).sqrt() / 2 + 1.5
	{ men, town, grid, flows, hits, puffs, noises } = field
	struck = eyes.near.fold3(
		{ x: mid.x, y: Land.height(mid.x, mid.z), z: mid.z, r: reach },
		{ hits, left: s.through },
		|sum, id, _|
			if sum.left == 0 {
				sum
			} else {
				match men.get(id) {
					# The ends of the steps overlap, so a man counts in the step that passes him.
					Ok(man) if is_foe(foes_of(eyes, s.side), man.side) and beside_line(a, b, man.x, man.z) < 0.49 and passes(a, b, man.x, man.z) =>
						{ hits: sum.hits.append({ who: id, harm: s.harm.to_i32_wrap() }), left: sum.left - 1 }
					_ => sum
				}
			},
	)
	guns1 = smashed(guns, foes_of(eyes, s.side), a, b, 0.9, s.harm.to_i32_wrap(), True)
	house = town.houses.fold(
		Err(NoHouse),
		|found, id, h|
			if is_foe(foes_of(eyes, s.side), h.side) and beside_line(a, b, h.x, h.z) < h.half * h.half {
				Ok(id)
			} else {
				found
			},
	)
	(walled, town1, grid1) = match house {
		Ok(id) => {
			(t, g) = Town.harm(town, grid, id, (s.harm * Guns.against_walls).to_i32_wrap())
			(True, t, g)
		}
		Err(_) => (False, town, grid)
	}
	({ guns: guns1, field: { men, town: town1, grid: grid1, flows, hits: struck.hits, puffs, noises } }, struck.left, struck.left == 0 or walled)
}

# Whether the point lies beside this piece of the way, and not before or behind it.
passes : Grid.Point, Grid.Point, F32, F32 -> Bool
passes = |a, b, px, pz| {
	along = (px - a.x) * (b.x - a.x) + (pz - a.z) * (b.z - a.z)
	along >= 0 and along < (b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z)
}

# Harm the guns of the foes within `r` of the line, and make wrecks of those that are done.
smashed : Store(Guns.Gun), U32, Grid.Point, Grid.Point, F32, I32, Bool -> Store(Guns.Gun)
smashed = |guns, foes, a, b, r, harm, once| {
	found = guns.fold(
		[],
		|all, id, g|
			if is_foe(foes, g.side) and g.state != Wreck and beside_line(a, b, g.x, g.z) < r * r and (!once or passes(a, b, g.x, g.z)) {
				all.append(id)
			} else {
				all
			},
	)
	found.fold(
		guns,
		|all, id|
			all.update(
				id,
				|g| if (g.hp > harm) { ..g, hp: g.hp - harm } else { ..g, hp: 0, state: Wreck, rots: rot, moves: False, marked: False, why: NoCrew },
			),
	)
}

# A shell lands: all of the other side in its radius.
shell : Store(Guns.Gun), Guns.Field, Guns.Eyes, Guns.Shot -> { guns : Store(Guns.Gun), field : Guns.Field }
shell = |guns, field, eyes, s| {
	at = { x: s.tx, z: s.tz }
	y = Land.height(at.x, at.z)
	{ men, town, grid, flows, hits, puffs, noises } = field
	struck = eyes.near.fold3(
		{ x: at.x, y, z: at.z, r: s.area },
		hits,
		# Half of its harm at the edge.
		|all, id, d|
			match men.get(id) {
				Ok(man) if is_foe(foes_of(eyes, s.side), man.side) => all.append({ who: id, harm: (s.harm.to_f32() * (1 - 0.5 * d / s.area)).to_i32_wrap() })
				_ => all
			},
	)
	guns1 = smashed(guns, foes_of(eyes, s.side), at, at, s.area, s.harm.to_i32_wrap(), False)
	houses = town.houses.fold(
		[],
		|all, id, h| {
			(x, z) = (h.x - at.x, h.z - at.z)
			r = s.area + h.half
			if (is_foe(foes_of(eyes, s.side), h.side) and x * x + z * z < r * r) all.append(id) else all
		},
	)
	(town1, grid1) = houses.fold((town, grid), |(t, g), id| Town.harm(t, g, id, (s.harm * Guns.against_walls).to_i32_wrap()))
	{
		guns: guns1,
		field: {
			men,
			town: town1,
			grid: grid1,
			flows,
			hits: struck,
			puffs,
			noises: noises.append({ what: Clash, x: at.x, y, z: at.z }),
		},
	}
}
