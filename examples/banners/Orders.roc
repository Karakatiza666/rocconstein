import navgrid.Grid
import rb.Store
import Order
import Things
import World

## The way of an order into the world. Every order is checked here, because the network can bring
## any: a squad must be of the side that orders, and calm enough to hear.
Orders :: [].{

	obey : World.State, U32, Order -> World.State
	obey = |w, side, order|
		match order {
			March({ who, at, front }) => march(w, side, who, inside(at), front)
			Attack({ who, foe }) =>
				match w.army.squads.get(foe) {
					Ok(target) if World.arms(w.base.arms, side, Pike).foes.bitwise_and(1.U32.shl_wrap(target.side.to_u8_wrap())) != 0 => each(w, side, who, |s, _| { ..s, task: Attack(foe), hold: False })
					_ => w
				}
			Take({ who, form }) => {
				forms = w.base.forms
				dressed(each(w, side, who, |s, _| { ..s, form, shape: World.shape(forms, form, ranked(s)), ragged: False }), side, who)
			}
			Stop(who) => each(w, side, who, |s, _| { ..s, task: Stand, goal: { x: s.x, z: s.z }, front: { x: s.dx, z: s.dz }, hold: False })
			Hold(who) => each(w, side, who, |s, _| { ..s, task: Stand, goal: { x: s.x, z: s.z }, front: { x: s.dx, z: s.dz }, hold: True })
			Town(_) => w
			Guns(_) => w
		}

	## Where the squads of `who` stand after `March`: the muskets in front of the pikes, in the rows
	## that they have now, or in rows of 8, and each on the side where it is. The view shows these
	## places too.
	places : Store(Things.Squad), U32, Order.Who, Grid.Point, Grid.Point -> List({ id : Store.Id, at : Grid.Point, front : Grid.Point })
	places = |squads, side, who, at, front| {
		mine = ids_of(who).fold(
			[],
			|all, id| match squads.get(id) {
				Ok(s) if s.side == side and !s.broken => all.append({ id, x: s.x, z: s.z, musket: s.role == Musket, half: Things.half_width(s.shape) })
				_ => all
			},
		)
		count = mine.len().to_f32()
		if mine.is_empty() {
			return []
		}
		middle = mine.fold({ x: 0.F32, z: 0.F32 }, |sum, s| { x: sum.x + s.x / count, z: sum.z + s.z / count })
		look = unit_or(front, unit_or({ x: at.x - middle.x, z: at.z - middle.z }, { x: 0, z: 1 }))
		# Right of the look is (-z, x).
		along = |s| (s.z - middle.z) * look.x - (s.x - middle.x) * look.z
		forth = |s| s.x * look.x + s.z * look.z
		by = |f| |a, b| if (f(a) < f(b)) Before else if (f(a) > f(b)) After else Same
		(muskets, pikes) = (mine.keep_if(|s| s.musket), mine.keep_if(|s| !s.musket))
		rows = rows_of(muskets.sort_with(by(|s| 0 - forth(s))), forth).concat(rows_of(pikes.sort_with(by(|s| 0 - forth(s))), forth))
		var $out = List.with_capacity(mine.len())
		var $row = 0.F32
		for unsorted in rows {
			row = unsorted.sort_with(by(along))
			wide = row.fold(0.F32, |sum, s| sum + 2 * s.half + gap)
			var $right = 0 - wide / 2
			for s in row {
				right = $right + s.half + gap / 2
				place = { x: at.x - $row * depth * look.x - right * look.z, z: at.z - $row * depth * look.z + right * look.x }
				$out = $out.append({ id: s.id, at: inside(place), front: look })
				$right = $right + 2 * s.half + gap
			}
			$row = $row + 1
		}
		$out
	}

	## Give each man of a squad a place of its shape, so that few paths cross.
	dress : World.State, Store.Id -> World.State
	dress = |w, id|
		if w.talk.dress.contains(id) {
			w
		} else {
			{ base, army, field, talk: { briefs, tallies, orders, hits, shots, noises, dress: asked, dresser } } = w
			{ base, army, field, talk: { briefs, tallies, orders, hits, shots, noises, dress: asked.append(id), dresser } }
		}
}

Mine : { id : Store.Id, x : F32, z : F32, musket : Bool, half : F32 }

# Squads that are sorted from the front to the back, in rows as long as the row that is in front now.
# Fewer than 3 are no row yet.
rows_of : List(Mine), (Mine -> F32) -> List(List(Mine))
rows_of = |squads, forth| match squads.first() {
	Err(_) => []
	Ok(first) => {
		beside = squads.count_if(|s| forth(first) - forth(s) < depth * 0.6)
		len = if (beside < 3) 8 else beside.min(8)
		squads.chunks_of(len)
	}
}

# Metres between two squads, and from one row to the next.
gap : F32
gap = 3

depth : F32
depth = 11

ids_of : Order.Who -> List(Store.Id)
ids_of = |who| match who {
	One(id) => [id]
	Many(ids) => ids
}

# The men of a squad without its leaders.
ranked : Things.Squad -> U32
ranked = |s| s.men - (if (s.officer) 1 else 0) - (if (s.drummer) 1 else 0)

# A point of an order from outside: a number, and in the map.
inside : Grid.Point -> Grid.Point
inside = |p| { x: within(p.x), z: within(p.z) }

within : F32 -> F32
within = |v| if (v >= 12 and v <= 500) v else if (v > 500) 500 else 12

unit_or : Grid.Point, Grid.Point -> Grid.Point
unit_or = |p, other| {
	length = (p.x * p.x + p.z * p.z).sqrt()
	if (length > 0.01 and length < 100000) { x: p.x / length, z: p.z / length } else other
}

# `f` for each squad of the side that can hear.
each : World.State, U32, Order.Who, (Things.Squad, Store.Id -> Things.Squad) -> World.State
each = |w, side, who, f| {
	{ base, army: { men, squads, fallen, seats }, field, talk } = w
	change = |all, id| all.update(id, |s| if (s.side == side and !s.broken) f(s, id) else s)
	changed = match who {
		One(id) => change(squads, id)
		Many(ids) => ids.fold(squads, change)
	}
	{ base, army: { men, squads: changed, fallen, seats }, field, talk }
}

dressed : World.State, U32, Order.Who -> World.State
dressed = |w, side, who|
	ids_of(who).fold(
		w,
		|w1, id| match w1.army.squads.get(id) {
			Ok(s) if s.side == side and !s.broken => Orders.dress(w1, id)
			_ => w1
		},
	)

march : World.State, U32, Order.Who, Grid.Point, Grid.Point -> World.State
march = |w, side, who, at, front| {
	{ base, army: { men, squads, fallen, seats }, field, talk } = w
	sent = match who {
		# One squad goes to the point itself. This case makes no list, so the orders of the computer
		# allocate nothing.
		One(id) => squads.update(
			id,
			|s| if s.side == side and !s.broken {
				look = unit_or(front, unit_or({ x: at.x - s.x, z: at.z - s.z }, { x: 0, z: 1 }))
				{ ..s, task: March, goal: at, front: look, hold: False }
			} else {
				s
			},
		)
		Many(_) => Orders.places(squads, side, who, at, front).fold(
			squads,
			|all, p| all.update(p.id, |s| { ..s, task: March, goal: p.at, front: p.front, hold: False }),
		)
	}
	{ base, army: { men, squads: sent, fallen, seats }, field, talk }
}
