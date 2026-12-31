import math.Random
import navgrid.Flows
import navgrid.Grid
import ranks.Ranks
import rb.Near
import rb.Store
import troops.Troop
import Foot
import Going
import Squads
import Things
import World

## What the men do in a step: walk to their places, aim, fire, load, and fight by hand. What they
## do to others waits in lists, which `hurt` applies after all of them, so that the order of the
## men gives no advantage.
Fight :: [].{

	step : World.State -> World.State
	step = |w| {
		{ base, army: { men, squads, fallen, seats }, field, talk: { briefs, tallies, orders, hits, shots, noises, dress, dresser } } = w
		eyes = { tick: base.tick, now: World.now(base.tick), seed: base.seed, arms: base.arms }
		{ grid, flows, near } = field
		(men1, out) = men.each_out({ tallies: zeroed(tallies, 0), hits, shots }, |id, m, sum| live(id, m, sum, eyes, squads, near, grid, flows))
		{ base, army: { men: men1, squads, fallen, seats }, field, talk: { briefs, tallies: out.tallies, orders, hits: out.hits, shots: out.shots, noises, dress, dresser } }
	}

	## Take the harm of the step from the men. The game then removes the dead, and `bury` gets them.
	hurt : World.State -> World.State
	hurt = |w| {
		{ base, army: { men, squads, fallen, seats }, field, talk: { briefs, tallies, orders, hits, shots, noises, dress, dresser } } = w
		men1 = struck(men, hits, 0)
		{ base, army: { men: men1, squads, fallen, seats }, field, talk: { briefs, tallies, orders, hits: hits.clear(), shots, noises, dress, dresser } }
	}

	## A man is gone: he stays on the field as a body, the men behind him step forward, and his
	## squad loses courage. A man who ran from the map leaves no body.
	bury : World.State, Things.Man -> World.State
	bury = |w, m| {
		{ base: { tick, seed, players, arms, forms, lost }, army: { men, squads, fallen, seats }, field, talk } = w
		# A body makes its cell heavier, and the one that the list drops for it leaves its own.
		{ grid, flows, near } = field
		trodden =
			if m.fled {
				grid
			} else {
				dropped = match fallen.oldest() {
					Ok(there) => Going.body(grid, there, -1)
					Err(Room) => grid
				}
				Going.body(dropped, { x: m.x, z: m.z }, 1)
			}
		fallen1 = if (m.fled) fallen else fallen.add(m.troop.play(Foot.fall, { now: World.now(tick), fade: 0.12 }), m.pose3())
		squad = squads.get(m.squad)
		(men1, seats1) = match squad {
			Ok(s) if m.number < Things.officer => step_up(men, seats, s, m.number)
			_ => (men, seats)
		}
		squads1 = squads.update(m.squad, |s| bereaved(s, m, tick))
		lost1 = lost.set(m.side.to_u64(), (lost.get(m.side.to_u64()) ?? 0) + 1) ?? []
		{ base: { tick, seed, players, arms, forms, lost: lost1 }, army: { men: men1, squads: squads1, fallen: fallen1, seats: seats1 }, field: { grid: trodden, flows, near }, talk }
	}

	## How much harm a shot does, and how often it hits, at a distance from 0 to 1 of the range.
	harm_at : F32, F32 -> F32
	harm_at = |harm, part| harm * (1 - 0.55 * part.min(1))

	hits_at : F32 -> F32
	hits_at = |part| 0.85 - 0.6 * part.min(1)
}

# The squads, the grid, the paths and the neighbours are arguments beside it: in this record, each man would count
# the references of all their lists, a third of the time of a battle.
Eyes : { tick : U32, now : F32, seed : U32, arms : List(World.Arms) }

Out : { tallies : List(World.Tally), hits : List(World.Hit), shots : List(World.Shot) }

zeroed : List(World.Tally), U64 -> List(World.Tally)
zeroed = |l, i| if (i == l.len()) l else zeroed(l.set(i, World.no_tally) ?? [], i + 1)

struck : Store(Things.Man), List(World.Hit), U64 -> Store(Things.Man)
struck = |men, hits, i|
	match hits.get(i) {
		Err(_) => men
		Ok(hit) => struck(men.update(hit.who, |m| { ..m, hp: m.hp - hit.harm }), hits, i + 1)
	}

# The men behind the free place `gap` step up to the end of the file.
step_up : Store(Things.Man), List(Store.Id), Things.Squad, U32 -> (Store(Things.Man), List(Store.Id))
step_up = |men, seats, s, gap| {
	place = { first: s.number.to_u64() * World.room, room: World.room.to_u32_wrap(), gap, empty: Store.Id.none }
	(seats1, men1) = Ranks.step_up(s.shape, seats, place, men, |all, id, number| all.update(id, |m| { ..m, number }))
	(men1, seats1)
}

bereaved : Things.Squad, Things.Man, U32 -> Things.Squad
bereaved = |s, m, tick| {
	leader = if (m.role == Officer) 0.12 else if (m.role == Drummer) 0.05 else 0.F32
	fear = if (m.fled) 0 else 1.15 / s.whole.to_f32() + leader
	{ ..s, men: s.men - 1, morale: (s.morale - fear).max(0), lost: tick, ragged: True, officer: s.officer and m.role != Officer, drummer: s.drummer and m.role != Drummer }
}

live : Store.Id, Things.Man, Out, Eyes, Store(Things.Squad), Near.Within, Grid, Flows -> (Things.Man, Out)
live = |id, m, out, eyes, squads, near, grid, flows|
	match squads.get(m.squad) {
		Err(_) => (m, out)
		Ok(s) => {
			arms = World.arms(eyes.arms, m.side, m.role)
			# The closure holds two numbers and not `eyes`, which is large to copy for each man.
			seed = eyes.seed + eyes.tick
			key = id.key().to_u32_wrap() + (id.key().shr_zf_wrap(32)).to_u32_wrap() * 65537
			dice = |salt| Random.at({ seed, key, salt })
			spot = Things.place(s.shape, m.number, s.pose())
			in_contact = s.reach < Things.half_width(s.shape) + 9
			m1 = if (in_contact and (eyes.tick + m.number) % 4 == 0) sought(m, s, arms.foes, near) else if (in_contact) m else { ..m, foe: Store.Id.none }
			rests = m1.duty == Ready and m1.foe == Store.Id.none and s.volley != eyes.tick
			(m2, out1) = if (rests) (m1, out) else acted(m1, s, arms, dice, out, eyes, near)
			m3 = if (m2.duty == Aiming or m2.duty == Firing or m2.duty == Striking) m2 else walked(id, m2, s, spot, arms, eyes, near, grid, flows)
			(m3, counted(out1, m3, s, spot))
		}
	}

# The nearest enemy, if he is close enough to go for him.
sought : Things.Man, Things.Squad, U32, Near.Within -> Things.Man
sought = |m, s, others, near| {
	r = if (s.broken) 0.F32 else if (s.charges) 9 else if (m.role == Pike and s.task != March and !s.hold) 5.5 else 2.6
	match near.nearest3({ x: m.x, y: m.y, z: m.z, r, marks: others }, |_| True) {
		Ok(found) => { ..m, foe: found.id, foe_x: found.x, foe_z: found.z }
		Err(None) => { ..m, foe: Store.Id.none }
	}
}

# How far a man reaches with his pike, or with the butt of his musket.
arm_of : Things.Role -> F32
arm_of = |role| if (role == Pike) 2.3 else 1.4

acted : Things.Man, Things.Squad, World.Arms, (U32 -> Random), Out, Eyes, Near.Within -> (Things.Man, Out)
acted = |m, s, arms, dice, out, eyes, near| {
	{ tick, now, .. } = eyes
	match m.duty {
		Striking => {
			lands = m.troop.passed(0.43, { now, dt: World.dt }) and dice(1).unit() < 0.6
			hits = if (lands) out.hits.append({ who: m.foe, harm: (arms.melee * dice(2).between(0.7, 1.3)).to_i32_wrap() }) else out.hits
			m1 = if (tick >= m.until) { ..m, duty: Ready, troop: m.troop.play(Foot.stand, { now, fade: 0.2 }) } else m
			(m1, { tallies: out.tallies, hits, shots: out.shots })
		}
		Aiming if tick >= m.until => {
			fires = { ..m, duty: Firing, until: tick + 14, troop: m.troop.play(Foot.fire, { now, fade: 0.05 }) }
			(fires, shot(m, arms, dice, out, near))
		}
		Firing if tick >= m.until => {
			wait = (arms.reload.to_f32() * dice(3).between(0.94, 1.06)).floor_to_u32_try() ?? 0
			({ ..m, duty: Loading, until: tick + wait, troop: m.troop.play(Foot.reload, { now, fade: 0.25 }) }, out)
		}
		Aiming | Firing => (m, out)
		_ => {
			loaded = if (m.duty == Loading and tick >= m.until) { ..m, duty: Ready } else m
			if m.foe != Store.Id.none and tick >= m.until.min(if (m.duty == Loading) 0 else m.until) and near_foe(m) {
				(fx, fz) = toward(m, m.foe_x, m.foe_z)
				pause = 20 + dice(4).below(10)
				({ ..loaded, duty: Striking, until: tick + pause, fx, fz, troop: m.troop.restart(Foot.strike, { now, fade: 0.1 }) }, out)
			} else if loaded.duty == Ready and m.role == Musket and s.volley == tick and Things.rank_of(s.shape, m.number) == s.rank {
				(aimed(loaded, s, arms, dice, eyes, near), out)
			} else {
				(loaded, out)
			}
		}
	}
}

near_foe : Things.Man -> Bool
near_foe = |m| {
	(x, z) = (m.foe_x - m.x, m.foe_z - m.z)
	reach = arm_of(m.role)
	x * x + z * z < reach * reach
}

toward : Things.Man, F32, F32 -> (F32, F32)
toward = |m, to_x, to_z| {
	(x, z) = (to_x - m.x, to_z - m.z)
	far = (x * x + z * z).sqrt()
	if (far > 0.001) (x / far, z / far) else (m.fx, m.fz)
}

# A man aims at the nearest enemy in front of him. With none there he keeps his shot.
aimed : Things.Man, Things.Squad, World.Arms, (U32 -> Random), Eyes, Near.Within -> Things.Man
aimed = |m, s, arms, dice, eyes, near| {
	others = arms.foes
	look = Ranks.facing(s.shape, m.number, s.pose())
	match near.nearest3({ x: m.x, y: m.y, z: m.z, r: arms.far + 6, marks: others }, |_| True) {
		Ok(found) => {
			(fx, fz) = toward(m, found.x, found.z)
			if fx * look.x + fz * look.z < 0.6 {
				m
			} else {
				{ ..m, duty: Aiming, until: eyes.tick + 14 + dice(5).below(9), fx, fz, foe_x: found.x, foe_z: found.z, troop: m.troop.play(Foot.aim, { now: eyes.now, fade: 0.25 }) }
			}
		}
		Err(None) => m
	}
}

# A ball flies along the look, a little off, and hits the first enemy near its line.
shot : Things.Man, World.Arms, (U32 -> Random), Out, Near.Within -> Out
shot = |m, arms, dice, out, near| {
	off = dice(6).between(-0.07, 0.07)
	(dx, dz) = (m.fx - off * m.fz, m.fz + off * m.fx)
	others = arms.foes
	shots = out.shots.append({ x: m.x + 0.9 * m.fx, y: m.y + 1.4, z: m.z + 0.9 * m.fz, dx: m.fx, dz: m.fz })
	hits = match near.first3({ x: m.x, z: m.z, dx, dz, far: arms.far * 1.3, r: 0.4, marks: others }) {
		Ok(found) => {
			part = (found.distance - arms.near).max(0) / (arms.far - arms.near).max(0.1)
			if dice(7).unit() < Fight.hits_at(part) {
				out.hits.append({ who: found.id, harm: (Fight.harm_at(arms.harm, part) * dice(8).between(0.6, 1.4)).to_i32_wrap() })
			} else {
				out.hits
			}
		}
		Err(None) => out.hits
	}
	{ tallies: out.tallies, hits, shots }
}

# One step toward the foe or the own place, with the clip that fits the speed.
walked : Store.Id, Things.Man, Things.Squad, Grid.Point, World.Arms, Eyes, Near.Within, Grid, Flows -> Things.Man
walked = |id, m, s, spot, arms, eyes, near, grid, flows| {
	at = { x: m.x, z: m.z }
	after = m.foe != Store.Id.none
	place = if (after) before_foe(m) else own_place(m, s, spot, eyes.seed)
	(x, z) = (place.x - m.x, place.z - m.z)
	left = (x * x + z * z).sqrt()
	if left < 0.12 and !s.moves {
		look = if (after) { x: m.fx, z: m.fz } else Ranks.facing(s.shape, m.number, s.pose())
		rested(m, look, eyes)
	} else {
		top = arms.speed * (if (s.broken) 2 else if (s.charges or after) 1.9 else 1.6)
		# Toward the place, over the ground and the slope that lie there.
		(ahead_x, ahead_z) = if (left > 0.001) (x / left, z / left) else (m.fx, m.fz)
		underfoot = Going.pace(grid, { x: m.x, y: m.y, z: m.z, dx: ahead_x, dz: ahead_z })
		speed = (left * 2.5 + 0.2).min(top * underfoot)
		push = near.push3({ x: m.x, z: m.z, r: 0.8, marks: Near.all_marks, self: id })
		way = if (s.route == Flows.no_route) Near else flows.way(grid, s.route, at)
		next = Ranks.steer(grid, { at, to: Ranks.fit(grid, s.pose(), place), push, way, speed, dt: World.dt })
		(gone_x, gone_z) = (next.x - m.x, next.z - m.z)
		gone = (gone_x * gone_x + gone_z * gone_z).sqrt()
		pace = gone / World.dt
		look = if (pace > 0.5) { x: gone_x / gone, z: gone_z / gone } else if (after) { x: m.fx, z: m.fz } else Ranks.facing(s.shape, m.number, s.pose())
		(fx, fz) = turned(m, look, 0.25)
		troop = if pace > arms.speed * 1.45 {
			m.troop.play_paced(Foot.run, { speed: pace, now: eyes.now, fade: 0.25 })
		} else if pace > 0.35 {
			m.troop.play_paced(if (s.broken) Foot.run else if (s.moves) Foot.march else Foot.walk, { speed: pace, now: eyes.now, fade: 0.25 })
		} else {
			resting(m, eyes)
		}
		edge = s.broken and (next.z < 8 or next.z > 504 or next.x < 8 or next.x > 504)
		{ ..m, x: next.x, y: Things.ground(next), z: next.z, fx, fz, fled: edge, troop }
	}
}

# A point at which he reaches his foe.
before_foe : Things.Man -> Grid.Point
before_foe = |m| {
	(dx, dz) = toward(m, m.foe_x, m.foe_z)
	reach = arm_of(m.role) * 0.8
	{ x: m.foe_x - dx * reach, z: m.foe_z - dz * reach }
}

# The place in the squad. Fear makes the ranks uneven, and a squad that runs has none.
own_place : Things.Man, Things.Squad, Grid.Point, U32 -> Grid.Point
own_place = |m, s, place, seed| {
	loose = if (s.broken) 3.5 else ((Squads.shaken - s.morale) * 3).max(0)
	if loose == 0 {
		place
	} else {
		dice = |salt| Random.at({ seed, key: m.number + s.number * 2000, salt })
		{ x: place.x + loose * dice(1).between(-1, 1), z: place.z + loose * dice(2).between(-1, 1) }
	}
}

rested : Things.Man, Grid.Point, Eyes -> Things.Man
rested = |m, look, eyes| {
	(fx, fz) = turned(m, look, 0.2)
	{ ..m, fx, fz, troop: resting(m, eyes) }
}

# The clip of a man who stands. A loader goes on with his work until its clip ends.
resting : Things.Man, Eyes -> Troop
resting = |m, eyes|
	if m.duty == Loading and m.until > eyes.tick + 80 {
		m.troop.play(Foot.reload, { now: eyes.now, fade: 0.25 })
	} else if m.duty == Loading and !m.troop.ended(eyes.now) {
		m.troop
	} else {
		m.troop.play(if (m.role == Drummer) Foot.drum else Foot.stand, { now: eyes.now, fade: 0.25 })
	}

# The look turns by the part `share` of the way to `to`.
turned : Things.Man, Grid.Point, F32 -> (F32, F32)
turned = |m, to, share| {
	behind = m.fx * to.x + m.fz * to.z < -0.95
	(tx, tz) = if (behind) (0 - m.fz, m.fx) else (to.x, to.z)
	(x, z) = (m.fx + (tx - m.fx) * share, m.fz + (tz - m.fz) * share)
	length = (x * x + z * z).sqrt()
	if (length > 0.01) (x / length, z / length) else (m.fx, m.fz)
}

counted : Out, Things.Man, Things.Squad, Grid.Point -> Out
counted = |{ tallies, hits, shots }, m, s, place| {
	(x, z) = (place.x - m.x, place.z - m.z)
	is_late = x * x + z * z > 4
	fights = m.foe != Store.Id.none and (m.duty == Striking or near_foe(m))
	one = |yes| if (yes) 1.U32 else 0
	tallies1 = tallies.update(
		s.number.to_u64(),
		|t| { men: t.men + 1, late: t.late + one(is_late), fights: t.fights + one(fights), loaded: t.loaded + one(m.role == Musket and m.duty != Loading and m.duty != Firing) },
	) ?? []
	{ tallies: tallies1, hits, shots }
}
