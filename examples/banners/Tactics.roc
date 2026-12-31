import navgrid.Grid
import rb.Store
import Order
import Orders
import Things
import World

## The computer of a battle with no towns. It looks at its squads in turn and gives the same orders as a person. Its muskets
## keep their line and walk to where they can fire, and its pikes follow behind them and charge when
## the enemy is worn, comes too close, or their patience ends.
Tactics :: [].{

	step : World.State -> World.State
	step = |w| if (w.base.players.contains(Computer)) thought(w, 0) else w
}

# Each squad of a computer whose turn it is, from number `i` on.
thought : World.State, U64 -> World.State
thought = |w, i| match w.talk.briefs.get(i) {
	Err(_) => w
	Ok(Known(k)) if !k.broken and (w.base.tick + i.to_u32_wrap() // 2 * 7) % think_every == 0 and w.base.players.get(k.side.to_u64()) == Ok(Computer) =>
		match plan(w, k.id) {
			Does(order) => thought(Orders.obey(w, k.side, order), i + 1)
			Waits => thought(w, i + 1)
		}
	Ok(_) => thought(w, i + 1)
}

# The steps between two thoughts about a squad. The squads 2n and 2n + 1, one of each side, think in
# the same step: a side that thinks a moment earlier fires first and wins nearly each match.
think_every : U32
think_every = 40

plan : World.State, Store.Id -> [Does(Order), Waits]
plan = |w, id|
	match w.army.squads.get(id) {
		Err(_) => Waits
		Ok(s) => if (s.role == Musket) line_plan(w, id, s) else pike_plan(w, id, s)
	}

# Muskets go to a point short of the enemy in front of them, and stand there. When others of the side
# are on that way, they stay a row behind them, and go on when those run.
line_plan : World.State, Store.Id, Things.Squad -> [Does(Order), Waits]
line_plan = |w, id, s| {
	range = World.arms(w.base.arms, s.side, Musket).far
	match ahead(w, s) {
		None => Waits
		Some(enemy) => {
			(x, z) = (enemy.x - s.x, enemy.z - s.z)
			far = (x * x + z * z).sqrt().max(0.01)
			look = { x: x / far, z: z / far }
			second = has_front(w, id, s, look)
			walk = far - range * 0.8 - (if (second) 11 else 0)
			at = { x: s.x + look.x * walk, z: s.z + look.z * walk }
			if !second and s.reach < range * 0.92 {
				if (s.task == March) Does(Stop(One(id))) else Waits
			} else if (if (second) walk.abs() < 4 else walk < 2) or same(s, at) {
				Waits
			} else {
				Does(March({ who: One(id), at, front: look }))
			}
		}
	}
}

# Whether muskets of the side stand on the way of a squad. Only those with a lower number count, so
# that two squads never wait for each other.
has_front : World.State, Store.Id, Things.Squad, Grid.Point -> Bool
has_front = |w, id, s, look|
	w.talk.briefs.fold(
		{ found: False, before: True },
		|sum, brief| match brief {
			Known(k) if k.id == id => { ..sum, before: False }
			Known(k) if k.side == s.side and k.role == Musket and !k.broken => {
				(x, z) = (k.x - s.x, k.z - s.z)
				forth = x * look.x + z * look.z
				aside = (z * look.x - x * look.z).abs()
				{ ..sum, found: sum.found or (sum.before and forth > -6 and forth < 18 and aside < k.half) }
			}
			_ => sum
		},
	).found

pike_plan : World.State, Store.Id, Things.Squad -> [Does(Order), Waits]
pike_plan = |w, id, s| {
	fighting = match s.task {
		Attack(_) => True
		_ => False
	}
	patience = 500 + s.number // 2 * 37 % 400
	target = victim(w, s)
	match target {
		None => Waits
		Some(t) => {
			(x, z) = (t.x - s.x, t.z - s.z)
			far = (x * x + z * z).sqrt().max(0.01)
			worn = t.morale < 0.62 and far < 60
			tired = s.met > 0 and w.base.tick > s.met + patience
			if fighting {
				Waits
			} else if far < 26 or worn or tired or no_muskets(w, s.side) {
				Does(Attack({ who: One(id), foe: t.id }))
			} else {
				# Behind the muskets, out of the range of the others.
				walk = far - 44
				look = { x: x / far, z: z / far }
				at = { x: s.x + look.x * walk, z: s.z + look.z * walk }
				if (walk < 3 or same(s, at)) Waits else Does(March({ who: One(id), at, front: look }))
			}
		}
	}
}

Enemy : { id : Store.Id, x : F32, z : F32, morale : F32 }

# The nearest enemy squad, where a step to the side counts three times. So each squad keeps its own
# lane, and the army its line.
ahead : World.State, Things.Squad -> [Some(Enemy), None]
ahead = |w, s| nearest(w, s, |_, x, z| x * x * 3 + z * z)

# The target of pikes. Muskets and squads with a low morale count as nearer than they are.
victim : World.State, Things.Squad -> [Some(Enemy), None]
victim = |w, s| nearest(w, s, |k, x, z| (x * x * 1.6 + z * z) * (if (k.role == Musket) 0.8 else 1) * (0.6 + 0.4 * k.morale))

nearest : World.State, Things.Squad, ({ role : Things.Role, morale : F32 }, F32, F32 -> F32) -> [Some(Enemy), None]
nearest = |w, s, cost|
	w.talk.briefs.fold(
		{ best: 1000000000.F32, enemy: None },
		|b, brief| match brief {
			Known(k) if k.side != s.side and !k.broken => {
				c = cost({ role: k.role, morale: k.morale }, k.x - s.x, k.z - s.z)
				if (c < b.best) { best: c, enemy: Some({ id: k.id, x: k.x, z: k.z, morale: k.morale }) } else b
			}
			_ => b
		},
	).enemy

no_muskets : World.State, U32 -> Bool
no_muskets = |w, side|
	!w.talk.briefs.any(
		|b| match b {
			Known(k) => k.side == side and k.role == Musket and !k.broken
			Nobody => False
		},
	)

# Whether the squad already marches to about this point. A second order would only make it dress again.
same : Things.Squad, Grid.Point -> Bool
same = |s, at| s.task == March and (s.goal.x - at.x) * (s.goal.x - at.x) + (s.goal.z - at.z) * (s.goal.z - at.z) < 36
