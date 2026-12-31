## A store of entities of one type `e`: a dense list of items, the pose of each item at the start
## of the fixed step (for drawing between two steps), and the tables of stable ids.
##
## User code never gets a list of a store: the engine runs per-entity functions over it in place
## (`each`), removes the items whose `alive` is False (`sweep`) and appends new ones (`spawn`).
## Every list keeps its capacity, and a removed slot is used again, so a store in steady state
## allocates nothing. A store is made at run time (`with_capacity` in a load task or `init!`),
## never as a top-level constant: a constant is static, and its first write copies it.
##
## An entity type is a nominal type with the methods `pose : e -> Store.Pose` and
## `alive : e -> Bool`. An entity in 3D has `pose3 : e -> Store.Pose3` in place of `pose`. Its
## store is made by `with_capacity3` and uses the functions that end in 3 (`spawn3`,
## `fold_drawn3`, `of_saved3`).
Store(e) :: {
	items : List(e),
	prev : List(Store.Pose),
	prev3 : List(Store.Pose3),
	slot_of : List(U32),
	dense_of : List(U32),
	gens : List(U32),
	free : List(U32),
	far : F32,
}.{

	## The place and the turn of an entity in the plane, for drawing.
	Pose : { x : F32, y : F32, angle : F32 }

	## The place and the turn of an entity in 3D, for drawing: the position and a unit
	## quaternion (`qw` is the real part).
	Pose3 : { x : F32, y : F32, z : F32, qx : F32, qy : F32, qz : F32, qw : F32 }

	## A stable handle of an entity. It stays valid while other entities move in the dense list.
	## After the sweep removes the entity, `get` answers `Gone`.
	Id :: { slot : U32, gen : U32 }.{
		is_eq : _
		encoder_for : _
		parser_for : _

		## The id of nothing. No store has it, so `get` answers `Gone`.
		none : Store.Id
		none = { slot: 0xFFFF_FFFF, gen: 0xFFFF_FFFF }

		## The slot and the generation, for logs and tests.
		parts : Store.Id -> { slot : U32, gen : U32 }
		parts = |id| { slot: id.slot, gen: id.gen }

		## One number for the entity, such as the source of a cue. Only `none` gives 0.
		key : Store.Id -> U64
		key = |id| (id.slot.to_u64() * 0x1_0000_0000 + id.gen.to_u64()).plus_wrap(1)
	}

	## Engine: a value that is read (`r`) and a value that goes on (`q`), for `each_with`.
	## `pad` is an empty list. Without it nightly-2026-12-28 copies a list that `q` holds in each
	## turn (tests/copies, case `game-bodies`).
	Both(r, a) : { r : r, q : a, pad : List(U8) }

	## Engine: what a look into a store through a lens gives (`Game.store`).
	Found(e) : [Done, Count(U64), Dead(U64, Store.Id, e)]

	## What a save keeps of a store: the entities and the tables of the ids. An id that an entity
	## or the game keeps stays valid after a load.
	Saved(e) : { items : List(e), slots : List(U32), gens : List(U32), free : List(U32) }

	## An empty store with room for `n` entities in the plane. Its list of 3D start poses is
	## empty and allocates nothing.
	with_capacity : U64 -> Store(e)
	with_capacity = |n| {
		items: List.with_capacity(n),
		prev: List.with_capacity(n),
		prev3: [],
		slot_of: List.with_capacity(n),
		dense_of: List.with_capacity(n),
		gens: List.with_capacity(n),
		free: List.with_capacity(n),
		far: no_limit,
	}

	## An empty store with room for `n` entities in 3D. Its list of 2D start poses is empty
	## and allocates nothing.
	with_capacity3 : U64 -> Store(e)
	with_capacity3 = |n| {
		items: List.with_capacity(n),
		prev: [],
		prev3: List.with_capacity(n),
		slot_of: List.with_capacity(n),
		dense_of: List.with_capacity(n),
		gens: List.with_capacity(n),
		free: List.with_capacity(n),
		far: no_limit,
	}

	## An entity that moves more than `far` along an axis in one step has jumped: it is drawn at
	## its new place, and not on the way there. For a game whose entities come in again at the
	## other side of the field, or teleport. Give a length above the fastest step and below the
	## shortest jump. Without this no move is a jump.
	##
	## ```roc
	## rocks: Store.with_capacity(256).jumps(200)
	## ```
	jumps : Store(e), F32 -> Store(e)
	jumps = |{ items, prev, prev3, slot_of, dense_of, gens, free, far: _ }, far| { items, prev, prev3, slot_of, dense_of, gens, free, far }

	## The number of entities, alive or not yet swept.
	len : Store(e) -> U64
	len = |s| s.items.len()

	## Apply `f` with `c` to each entity, in dense order, in place.
	each : Store(e), c, (e, c -> e) -> Store(e)
	each = |s, c, f| {
		{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
		g = |x| f(x, c)
		n = items.len()
		var $items = items
		var $i = 0.U64
		while $i < n {
			$items = $items.update($i, g) ?? []
			$i = $i + 1
		}
		{ items: $items, prev, prev3, slot_of, dense_of, gens, free, far }
	}

	## Apply `f` to each entity in dense order, in place, with its id and a value that goes on
	## from one entity to the next. Give a large `f` its grids and stores as arguments of their own.
	## In one record, each entity can count the references of all their lists (examples/banners/Fight.roc).
	each_out : Store(e), a, (Store.Id, e, a -> (e, a)) -> (Store(e), a)
	each_out = |s, init, f| s.each_with({}, { r: {}, q: init, pad: [] }, |id, item, _, _, acc| f(id, item, acc))

	## Engine: `each_out` with the context `c` and a value `r` that is only read.
	each_with : Store(e), c, Store.Both(r, a), (Store.Id, e, c, r, a -> (e, a)) -> (Store(e), a)
	each_with = |s, c, { r, q, pad: _ }, f| {
		{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
		n = items.len()
		var $items = items
		var $acc = q
		var $i = 0.U64
		while $i < n {
			match $items.get($i) {
				Ok(item) => {
					(item2, acc2) = f(id_of(slot_of, gens, $i), item, c, r, $acc)
					$items = $items.set($i, item2) ?? []
					$acc = acc2
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		({ items: $items, prev, prev3, slot_of, dense_of, gens, free, far }, $acc)
	}

	## Fold over the entities in dense order, each with its id. A `for` loop as the body copies
	## a store that is the start value, `List.fold_with_index` does not.
	fold : Store(e), a, (a, Store.Id, e -> a) -> a
	fold = |s, init, f| {
		{ items, slot_of, gens, .. } = s
		items.fold_with_index(init, |acc, item, i| f(acc, id_of(slot_of, gens, i), item))
	}

	## The first entity in dense order for which `f` is true.
	find : Store(e), (e -> Bool) -> Try(Store.Id, [None])
	find = |s, f| {
		n = s.items.len()
		var $i = 0.U64
		var $found = Err(None)
		while $i < n {
			if s.items.get($i).map_ok(f) == Ok(True) {
				$found = Ok(id_of(s.slot_of, s.gens, $i))
				break
			}
			$i = $i + 1
		}
		$found
	}

	## The first `n` entities for which `f` is true, as the rows of a template. The key of a row
	## stays with its entity. This makes a new list, so call it when a view needs it and not in
	## each step.
	rows : Store(e), U64, (e -> Bool) -> List({ key : Str, item : e })
	rows = |s, n, f| {
		have = s.items.len()
		var $rows = List.with_capacity(n.min(have))
		var $i = 0.U64
		while $i < have and $rows.len() < n {
			match s.items.get($i) {
				Ok(item) => if f(item) {
					{ slot, gen } = id_of(s.slot_of, s.gens, $i)
					$rows = $rows.append({ key: "${slot.to_str()}.${gen.to_str()}", item })
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		$rows
	}

	## Change one entity in place. A stale id does nothing.
	update : Store(e), Store.Id, (e -> e) -> Store(e)
	update = |s, id, f| {
		{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
		slot = id.slot.to_u64()
		ok = slot < gens.len() and (gens.get(slot) ?? 0) == id.gen
		i = (dense_of.get(slot) ?? 0).to_u64()
		if ok and i < items.len() {
			{ items: items.update(i, f) ?? [], prev, prev3, slot_of, dense_of, gens, free, far }
		} else {
			{ items, prev, prev3, slot_of, dense_of, gens, free, far }
		}
	}

	## Engine: remove the last dead entity at a dense index below `n`, and give it.
	take_dead : Store(e), U64 -> (Store(e), Store.Found(e)) where [e.alive : e -> Bool]
	take_dead = |s, n| {
		{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
		var $i = n.min(items.len())
		var $found = Done
		while $i > 0 {
			$i = $i - 1
			match items.get($i) {
				Ok(item) => if !item.alive() {
					$found = Dead($i, id_of(slot_of, gens, $i), item)
					break
				}
				Err(_) => {}
			}
		}
		all : Store(e)
		all = { items, prev, prev3, slot_of, dense_of, gens, free, far }
		match $found {
			Dead(i, _, _) => (remove(all, i), $found)
			_ => (all, Done)
		}
	}

	## The content of `src` in the lists of `s`, for the `copy` function of `Rewind`.
	copy_from : Store(e), Store(e) -> Store(e)
	copy_from = |s, src| {
		{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
		{
			items: refill(items, src.items),
			prev: refill(prev, src.prev),
			prev3: refill(prev3, src.prev3),
			slot_of: refill(slot_of, src.slot_of),
			dense_of: refill(dense_of, src.dense_of),
			gens: refill(gens, src.gens),
			free: refill(free, src.free),
			far,
		}
	}

	## The part of a store that a save keeps.
	saved : Store(e) -> Store.Saved(e)
	saved = |s| { items: s.items, slots: s.slot_of, gens: s.gens, free: s.free }

	## The store of a save, in lists with room for `n` entities. The start poses are the poses
	## now, and the limit of `jumps` is not kept. `BadStore`: the tables do not fit each other, as
	## in a damaged file.
	of_saved : Store.Saved(e), U64 -> Try(Store(e), [BadStore]) where [e.pose : e -> Store.Pose]
	of_saved = |kept, n| {
		s = load_tables(Store.with_capacity(n), kept)?
		Ok({ ..s, prev: s.items.fold(s.prev, |l, item| l.append(item.pose())) })
	}

	## `of_saved` for entities in 3D.
	of_saved3 : Store.Saved(e), U64 -> Try(Store(e), [BadStore]) where [e.pose3 : e -> Store.Pose3]
	of_saved3 = |kept, n| {
		s = load_tables(Store.with_capacity3(n), kept)?
		Ok({ ..s, prev3: s.items.fold(s.prev3, |l, item| l.append(item.pose3())) })
	}

	## Engine: keep the pose of each entity as the pose at the start of the step.
	snapshot : Store(e) -> Store(e) where [e.pose : e -> Store.Pose]
	snapshot = |s| {
		{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
		n = items.len()
		var $prev = prev
		var $i = 0.U64
		while $i < n {
			pose = match items.get($i) {
				Ok(item) => item.pose()
				Err(_) => origin
			}
			$prev = $prev.set($i, pose) ?? []
			$i = $i + 1
		}
		{ items, prev: $prev, prev3, slot_of, dense_of, gens, free, far }
	}

	## Engine: keep the 3D pose of each entity as the pose at the start of the step.
	snapshot3 : Store(e) -> Store(e) where [e.pose3 : e -> Store.Pose3]
	snapshot3 = |s| {
		{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
		n = items.len()
		var $prev3 = prev3
		var $i = 0.U64
		while $i < n {
			pose = match items.get($i) {
				Ok(item) => item.pose3()
				Err(_) => origin3
			}
			$prev3 = $prev3.set($i, pose) ?? []
			$i = $i + 1
		}
		{ items, prev, prev3: $prev3, slot_of, dense_of, gens, free, far }
	}

	## Engine: remove each entity whose `alive` is False. The last entity takes its place in the
	## dense list, and its slot gets a new generation, so an old id answers `Gone`.
	sweep : Store(e) -> Store(e) where [e.alive : e -> Bool]
	sweep = |s| {
		var $s = s
		var $i = s.items.len()
		while $i > 0 {
			$i = $i - 1
			dead = match $s.items.get($i) {
				Ok(item) => !item.alive()
				Err(_) => False
			}
			if dead {
				$s = remove($s, $i)
			}
		}
		$s
	}

	## Remove each entity for which `f` is True, at once and with no word to the game. An old id
	## answers `Gone`. In a step, let `alive` answer False, so that the entity also gives its body
	## back.
	drop_if : Store(e), (e -> Bool) -> Store(e)
	drop_if = |s, f| drop_below(s, s.items.len(), f)

	## Append an entity, and give its id. A slot that the sweep freed is used again.
	spawn : Store(e), e -> (Store(e), Store.Id) where [e.pose : e -> Store.Pose]
	spawn = |s, item| {
		{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
		dense = items.len().to_u32_wrap()
		pose = item.pose()
		match free.last() {
			Ok(slot) => {
				gen = gens.get(slot.to_u64()) ?? 0
				(
					{
						items: items.append(item),
						prev: prev.append(pose),
						prev3,
						slot_of: slot_of.append(slot),
						dense_of: dense_of.set(slot.to_u64(), dense) ?? [],
						gens,
						free: pop(free),
						far,
					},
					{ slot, gen },
				)
			}
			Err(_) => {
				slot = dense_of.len().to_u32_wrap()
				(
					{
						items: items.append(item),
						prev: prev.append(pose),
						prev3,
						slot_of: slot_of.append(slot),
						dense_of: dense_of.append(dense),
						gens: gens.append(0),
						free,
						far,
					},
					{ slot, gen: 0 },
				)
			}
		}
	}

	## `spawn` for an entity in 3D. A slot that the sweep freed is used again.
	spawn3 : Store(e), e -> (Store(e), Store.Id) where [e.pose3 : e -> Store.Pose3]
	spawn3 = |s, item| {
		{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
		dense = items.len().to_u32_wrap()
		pose = item.pose3()
		match free.last() {
			Ok(slot) => {
				id = { slot, gen: gens.get(slot.to_u64()) ?? 0 }
				(
					{
						items: items.append(item),
						prev,
						prev3: prev3.append(pose),
						slot_of: slot_of.append(slot),
						dense_of: dense_of.set(slot.to_u64(), dense) ?? [],
						gens,
						free: pop(free),
						far,
					},
					id,
				)
			}
			Err(_) => {
				slot = dense_of.len().to_u32_wrap()
				(
					{
						items: items.append(item),
						prev,
						prev3: prev3.append(pose),
						slot_of: slot_of.append(slot),
						dense_of: dense_of.append(dense),
						gens: gens.append(0),
						free,
						far,
					},
					{ slot, gen: 0 },
				)
			}
		}
	}

	## The entity of `id`, or `Gone` when the sweep removed it.
	get : Store(e), Store.Id -> Try(e, [Gone])
	get = |s, id| {
		slot = id.slot.to_u64()
		if (s.gens.get(slot) ?? 0) == id.gen and slot < s.gens.len() {
			match s.items.get((s.dense_of.get(slot) ?? 0).to_u64()) {
				Ok(item) => Ok(item)
				Err(_) => Err(Gone)
			}
		} else {
			Err(Gone)
		}
	}

	## Fold over the entities in dense order, each with its id and its pose between the pose at the
	## start of the step and the pose now: `alpha` 0 is the start, 1 is now. An entity that jumped
	## (`jumps`) has the pose now.
	fold_drawn : Store(e), F32, a, (a, Store.Id, e, Store.Pose -> a) -> a where [e.pose : e -> Store.Pose]
	fold_drawn = |s, alpha, init, f| {
		n = s.items.len()
		var $acc = init
		var $i = 0.U64
		while $i < n {
			match s.items.get($i) {
				Ok(item) => {
					now = item.pose()
					before = s.prev.get($i) ?? now
					at = if (above(before.x, now.x, s.far) or above(before.y, now.y, s.far)) now else { x: mix(before.x, now.x, alpha), y: mix(before.y, now.y, alpha), angle: mix(before.angle, now.angle, alpha) }
					$acc = f($acc, id_of(s.slot_of, s.gens, $i), item, at)
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		$acc
	}

	## Fold over the entities in dense order, each with its id and its 3D pose between the pose at the
	## start of the step and the pose now: a straight line between the positions, and the
	## normalized mix of the quaternions on the short way (nlerp). An entity that jumped (`jumps`)
	## has the pose now.
	fold_drawn3 : Store(e), F32, a, (a, Store.Id, e, Store.Pose3 -> a) -> a where [e.pose3 : e -> Store.Pose3]
	fold_drawn3 = |s, alpha, init, f| {
		n = s.items.len()
		var $acc = init
		var $i = 0.U64
		while $i < n {
			match s.items.get($i) {
				Ok(item) => {
					now = item.pose3()
					before = s.prev3.get($i) ?? now
					jumped = above(before.x, now.x, s.far) or above(before.y, now.y, s.far) or above(before.z, now.z, s.far)
					$acc = f($acc, id_of(s.slot_of, s.gens, $i), item, if (jumped) now else between3(before, now, alpha))
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		$acc
	}

	## Escape hatch: `f` gets the dense list itself, for a pass that has no method (a sort for
	## the draw order). If `f` changes the length, every id of the store answers `Gone` after it,
	## and the start poses are the poses now. Inside `f`, a copy of the list costs a copy.
	dangerous_with_items : Store(e), (List(e) -> List(e)) -> Store(e) where [e.pose : e -> Store.Pose]
	dangerous_with_items = |s, f| {
		{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
		n = items.len()
		after = f(items)
		if after.len() == n {
			{ items: after, prev, prev3, slot_of, dense_of, gens, free, far }
		} else {
			rebuild(after, gens, far)
		}
	}
}

# The id of the entity at dense index `i`.
id_of : List(U32), List(U32), U64 -> Store.Id
id_of = |slot_of, gens, i| {
	slot = slot_of.get(i) ?? 0
	{ slot, gen: gens.get(slot.to_u64()) ?? 0 }
}

# The items of `from` in the memory of `to`.
refill : List(a), List(a) -> List(a)
refill = |to, from| from.fold(to.clear(), |l, x| l.append(x))

no_dense : U32
no_dense = 0xFFFF_FFFF

# The items and id tables of a save in the empty store `s`, without start poses. Each slot must
# belong to exactly one entity or be free once.
load_tables : Store(e), Store.Saved(e) -> Try(Store(e), [BadStore])
load_tables = |s, { items, slots, gens, free }| {
	if slots.len() != items.len() or slots.len() + free.len() != gens.len() {
		return Err(BadStore)
	}
	var $dense_of = gens.fold(s.dense_of, |l, _| l.append(no_dense))
	var $i = 0.U32
	for slot in slots.concat(free) {
		if $dense_of.get(slot.to_u64()) != Ok(no_dense) {
			return Err(BadStore)
		}
		$dense_of = $dense_of.set(slot.to_u64(), $i) ?? []
		$i = $i + 1
	}
	Ok({ ..s, items: refill(s.items, items), slot_of: refill(s.slot_of, slots), dense_of: $dense_of, gens: refill(s.gens, gens), free: refill(s.free, free) })
}

# More than any move.
no_limit : F32
no_limit = 3.4e38

# Whether the move from `a` to `b` is longer than `far`.
above : F32, F32, F32 -> Bool
above = |a, b, far| (b - a).abs() > far

origin : Store.Pose
origin = { x: 0, y: 0, angle: 0 }

origin3 : Store.Pose3
origin3 = { x: 0, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }

mix : F32, F32, F32 -> F32
mix = |a, b, t| a + (b - a) * t

# The 3D pose at `t` from `a` to `b`: positions on a line, rotations by nlerp on the short way
# (the sign of `b` turns when the dot product is negative). A zero mix gives `b`.
between3 : Store.Pose3, Store.Pose3, F32 -> Store.Pose3
between3 = |a, b, t| {
	d = a.qx * b.qx + a.qy * b.qy + a.qz * b.qz + a.qw * b.qw
	k = if (d < 0) -1.F32 else 1.F32
	qx = mix(a.qx, k * b.qx, t)
	qy = mix(a.qy, k * b.qy, t)
	qz = mix(a.qz, k * b.qz, t)
	qw = mix(a.qw, k * b.qw, t)
	len = (qx * qx + qy * qy + qz * qz + qw * qw).sqrt()
	if len > 0.000001 {
		{ x: mix(a.x, b.x, t), y: mix(a.y, b.y, t), z: mix(a.z, b.z, t), qx: qx / len, qy: qy / len, qz: qz / len, qw: qw / len }
	} else {
		{ ..b, x: mix(a.x, b.x, t), y: mix(a.y, b.y, t), z: mix(a.z, b.z, t) }
	}
}

# Drop the last item. The last item of all goes by `clear`, which keeps the capacity: `drop_last`
# of a list of one frees its memory, and the next append allocates again.
pop : List(a) -> List(a)
pop = |l| if (l.len() <= 1) l.clear() else l.drop_last(1)

drop_below : Store(e), U64, (e -> Bool) -> Store(e)
drop_below = |s, n, f| if n == 0 {
	s
} else {
	i = n - 1
	match s.items.get(i).map_ok(f) {
		Ok(True) => drop_below(remove(s, i), i, f)
		_ => drop_below(s, i, f)
	}
}

# Remove the entity at dense index `i`: the last one moves into its place.
remove : Store(e), U64 -> Store(e)
remove = |s, i| {
	{ items, prev, prev3, slot_of, dense_of, gens, free, far } = s
	last = items.len() - 1
	slot = slot_of.get(i) ?? 0
	moved = slot_of.get(last) ?? 0
	{
		items: pop(items.swap(i, last) ?? []),
		prev: pop(prev.swap(i, last) ?? []),
		prev3: pop(prev3.swap(i, last) ?? []),
		slot_of: pop(slot_of.swap(i, last) ?? []),
		dense_of: dense_of.set(moved.to_u64(), i.to_u32_wrap()) ?? [],
		gens: gens.update(slot.to_u64(), |g| g + 1) ?? [],
		free: free.append(slot),
		far,
	}
}

# A store of `items` whose old ids are all gone.
rebuild : List(e), List(U32), F32 -> Store(e) where [e.pose : e -> Store.Pose]
rebuild = |items, old_gens, far| {
	n = items.len()
	var $prev = List.with_capacity(n)
	var $slot_of = List.with_capacity(n)
	var $dense_of = List.with_capacity(n)
	var $gens = List.with_capacity(n.max(old_gens.len()))
	var $i = 0.U64
	while $i < n {
		pose = match items.get($i) {
			Ok(item) => item.pose()
			Err(_) => origin
		}
		$prev = $prev.append(pose)
		$slot_of = $slot_of.append($i.to_u32_wrap())
		$dense_of = $dense_of.append($i.to_u32_wrap())
		$i = $i + 1
	}
	# Each old slot gets a new generation; the slots past `n` are free.
	var $free = []
	var $k = 0.U64
	while $k < old_gens.len().max(n) {
		$gens = $gens.append((old_gens.get($k) ?? 0) + 1)
		if $k >= n {
			$free = $free.append($k.to_u32_wrap())
			$dense_of = $dense_of.append(0)
		}
		$k = $k + 1
	}
	{ items, prev: $prev, prev3: [], slot_of: $slot_of, dense_of: $dense_of, gens: $gens, free: $free, far }
}

# ------------------------------------------------------------ tests

Dot := { x : F32, hp : U8 }.{
	pose : Dot -> Store.Pose
	pose = |d| { x: d.x, y: 2 * d.x, angle: 0 }

	alive : Dot -> Bool
	alive = |d| d.hp > 0
}

dot : F32, U8 -> Dot
dot = |x, hp| { x, hp }

# A store of `n` dots at x 0, 1, 2, ... with `hp` 1, and their ids.
dots : U64 -> (Store(Dot), List(Store.Id))
dots = |n| {
	var $s = Store.with_capacity(4)
	var $ids = []
	var $i = 0.U64
	while $i < n {
		(s2, id) = $s.spawn(dot($i.to_f32(), 1))
		$s = s2
		$ids = $ids.append(id)
		$i = $i + 1
	}
	($s, $ids)
}

xs : Store(Dot) -> List(F32)
xs = |s| s.fold_drawn(1, [], |l, _, _d, p| l.append(p.x))

# Set the hp of the dots at the dense indexes `kill` to 0.
kill : Store(Dot), List(F32) -> Store(Dot)
kill = |s, at| s.each(at, |d, xs_dead| if (xs_dead.contains(d.x)) { ..d, hp: 0 } else d)

expect {
	(s, ids) = dots(3)
	s.len() == 3 and xs(s) == [0, 1, 2] and ids.map(|id| id.parts()) == [{ slot: 0, gen: 0 }, { slot: 1, gen: 0 }, { slot: 2, gen: 0 }]
}

# `each` runs in dense order with the context.
expect {
	(s, _) = dots(3)
	xs(s.each(10, |d, c| { ..d, x: d.x + c })) == [10, 11, 12]
}

# The sweep moves the last entity into the place of a removed one.
expect {
	(s, _) = dots(4)
	xs(kill(s, [1]).sweep()) == [0, 3, 2]
}

expect {
	(s, _) = dots(4)
	xs(kill(s, [0, 3]).sweep()) == [2, 1]
}

expect {
	(s, _) = dots(3)
	kill(s, [0, 1, 2]).sweep().len() == 0
}

# `drop_if` removes as the sweep does, also entities that are alive.
expect {
	(s, ids) = dots(4)
	left = s.drop_if(|d| d.x == 1 or d.x == 3)
	xs(left) == [0, 2] and ids.map(|id| left.get(id).is_ok()) == [True, False, True, False] and xs(s.drop_if(|_| False)) == [0, 1, 2, 3] and s.drop_if(|_| True).len() == 0
}

# An id stays valid while its entity moves; a removed one answers Gone.
expect {
	(s, ids) = dots(4)
	after = kill(s, [1]).sweep()
	got = ids.map(|id| after.get(id).map_ok(|d| d.x))
	got == [Ok(0), Err(Gone), Ok(2), Ok(3)]
}

# A freed slot is used again with a new generation; the old id stays Gone.
expect {
	(s, ids) = dots(3)
	(again, id) = kill(s, [1]).sweep().spawn(dot(7, 1))
	old = ids.get(1) ?? id
	id.parts() == { slot: 1, gen: 1 } and again.get(id).map_ok(|d| d.x) == Ok(7) and again.get(old).map_ok(|d| d.x) == Err(Gone)
}

# The slots go back in the order of the sweep, which runs from the end: slot 0 comes last.
expect {
	(s, _) = dots(2)
	(s2, a) = kill(s, [0, 1]).sweep().spawn(dot(5, 1))
	(_, b) = s2.spawn(dot(6, 1))
	a.parts() == { slot: 0, gen: 1 } and b.parts() == { slot: 1, gen: 1 }
}

# An id of a slot that this store never had.
expect {
	(small, _) = dots(1)
	(_, ids) = dots(5)
	far = ids.get(4) ?? crash "id"
	small.get(far).map_ok(|d| d.x) == Err(Gone)
}

# The poses between the start of the step and now.
expect {
	(s, _) = dots(2)
	moved = s.snapshot().each({}, |d, _| { ..d, x: d.x + 4 })
	half = moved.fold_drawn(0.5, [], |l, _, _d, p| l.append((p.x, p.y)))
	half == [(2, 4), (3, 6)]
}

# An entity whose axes move apart from each other.
Mote := { x : F32, y : F32, z : F32 }.{
	pose : Mote -> Store.Pose
	pose = |m| { x: m.x, y: m.y, angle: m.z }

	pose3 : Mote -> Store.Pose3
	pose3 = |m| { ..origin3, x: m.x, y: m.y, z: m.z }

	alive : Mote -> Bool
	alive = |m| m.x >= 0

	go : Mote, (F32, F32, F32) -> Mote
	go = |m, (x, y, z)| { x: m.x + x, y: m.y + y, z: m.z + z }
}

# The first entity as it is drawn at the start of a step in which it moves by `by`.
drawn_first : Store(Mote), (F32, F32, F32) -> List(F32)
drawn_first = |s, by| s.snapshot().each(by, Mote.go).fold_drawn(0, [], |l, _, _, p| l.append(p.x).append(p.y).append(p.angle)).take_first(3)

# A move above the limit of `jumps` is drawn at its end, along x or y. The limit itself is no
# jump, and a turn is none. A removal, a spawn, a hatch of another length and a copy keep the limit.
expect {
	motes = |n| List.repeat(0.U8, n).fold(Store.with_capacity(4), |s, _| s.spawn(Mote.({ x: 0, y: 0, z: 0 })).0)
	last_dead = |s| s.dangerous_with_items(|l| l.set(1, Mote.({ x: -1, y: 0, z: 0 })) ?? []).sweep()
	s = motes(2).jumps(100)
	new = Mote.({ x: 0, y: 0, z: 0 })
	others = [last_dead(s), s.spawn(new).0, last_dead(s).spawn(new).0, s.dangerous_with_items(|l| l.drop_last(1)), motes(1).jumps(100).copy_from(s)]
	drawn_first(s, (101, 0, 7)) == [101, 0, 7]
		and drawn_first(s, (0, -101, 7)) == [0, -101, 7]
		and drawn_first(s, (100, -100, 101)) == [0, 0, 0]
		and others.all(|o| drawn_first(o, (101, 0, 0)) == [101, 0, 0])
		and drawn_first(motes(2), (101, 0, 0)) == [0, 0, 0]
}

# Before any snapshot the start pose is the pose at the spawn.
expect {
	(s, _) = dots(2)
	s.each({}, |d, _| { ..d, x: d.x + 2 }).fold_drawn(0, [], |l, _, _d, p| l.append(p.x)) == [0, 1]
}

# The start poses follow the sweep.
expect {
	(s, _) = dots(3)
	after = kill(s.snapshot().each({}, |d, _| { ..d, x: d.x + 10 }), [10]).sweep()
	after.fold_drawn(0, [], |l, _, _d, p| l.append(p.x)) == [2, 1]
}

# The hatch: the same length keeps the ids; another length drops them all.
expect {
	(s, ids) = dots(3)
	same = s.dangerous_with_items(|l| l.swap(0, 2) ?? [])
	xs(same) == [2, 1, 0] and same.get(ids.get(0) ?? crash "id").map_ok(|d| d.x) == Ok(2)
}

expect {
	(s, ids) = dots(3)
	short = s.dangerous_with_items(|l| l.drop_last(1))
	(again, id) = short.spawn(dot(9, 1))
	xs(short) == [0, 1] and ids.all(|old| short.get(old).map_ok(|d| d.x) == Err(Gone)) and id.parts() == { slot: 2, gen: 1 } and xs(again) == [0, 1, 9]
}

# The start pose is the pose at the last snapshot, not at the spawn.
expect {
	(s, _) = dots(1)
	later = s.each({}, |d, _| { ..d, x: d.x + 2 }).snapshot().each({}, |d, _| { ..d, x: d.x + 2 })
	later.fold_drawn(0.5, [], |l, _, _d, p| l.append(p.x)) == [3]
}

# ------------------------------------------------------------ 3D

Crate := { x : F32, turn : F32, hp : U8 }.{
	pose3 : Crate -> Store.Pose3
	pose3 = |b| { x: b.x, y: 1, z: -b.x, qx: 0, qy: b.turn, qz: 0, qw: (1 - b.turn * b.turn).sqrt() }

	alive : Crate -> Bool
	alive = |b| b.hp > 0
}

boxes : List(F32) -> Store(Crate)
boxes = |xs_in| xs_in.fold(Store.with_capacity3(4), |s, x| s.spawn3({ x, turn: 0, hp: 1 }).0)

xs3 : Store(Crate), F32 -> List(F32)
xs3 = |s, alpha| s.fold_drawn3(alpha, [], |l, _, _b, p| l.append(p.x))

# A 2D store has no 3D start poses, and a 3D store no 2D ones.
expect {
	(s, _) = dots(2)
	s.prev3.len() == 0 and s.prev3 == [] and boxes([1, 2]).prev.len() == 0 and boxes([1, 2]).prev3.len() == 2
}

# The 3D poses between the start of the step and now: a line between the positions.
expect {
	moved = boxes([0, 2]).snapshot3().each({}, |b, _| { ..b, x: b.x + 4 })
	half = moved.fold_drawn3(0.5, [], |l, _, _b, p| l.append((p.x, p.y, p.z)))
	half == [(2, 1, -2), (4, 1, -4)]
}

# In 3D a move above the limit of `jumps` is drawn at its end, along each axis.
expect {
	one = Store.with_capacity3(1).spawn3(Mote.({ x: 0, y: 0, z: 0 })).0.jumps(3)
	drawn = |by| one.snapshot3().each(by, Mote.go).fold_drawn3(0, [], |l, _, _, p| l.append((p.x, p.y, p.z)))
	drawn((4, 0, 0)) == [(4, 0, 0)] and drawn((0, -4, 0)) == [(0, -4, 0)] and drawn((0, 0, 4)) == [(0, 0, 4)] and drawn((3, 3, -3)) == [(0, 0, 0)]
}

# Before any snapshot the start pose is the pose at the spawn; after it, the pose then.
expect {
	s = boxes([1])
	xs3(s.each({}, |b, _| { ..b, x: b.x + 2 }), 0) == [1]
		and xs3(s.each({}, |b, _| { ..b, x: b.x + 2 }).snapshot3().each({}, |b, _| { ..b, x: b.x + 2 }), 0.5) == [4]
}

# The rotation: nlerp of a quarter turn about y at the half is the eighth turn, a unit quaternion.
expect {
	s = boxes([0]).snapshot3().each({}, |b, _| { ..b, turn: 0.70710678 })
	q = s.fold_drawn3(0.5, [], |l, _, _b, p| l.append(p))
	match q {
		[p] => (p.qy - 0.38268343).abs() < 0.00001 and (p.qw - 0.92387953).abs() < 0.00001 and (p.qx * p.qx + p.qy * p.qy + p.qz * p.qz + p.qw * p.qw - 1).abs() < 0.00001
		_ => False
	}
}

# The short way: a quaternion and its negative are the same rotation, so the mix stays at it.
expect {
	a = { x: 0, y: 0, z: 0, qx: 0, qy: 0.6, qz: 0, qw: 0.8 }
	b = { x: 2, y: 0, z: 0, qx: 0, qy: -0.6, qz: 0, qw: -0.8 }
	p = between3(a, b, 0.5)
	p.x == 1 and (p.qy - 0.6).abs() < 0.00001 and (p.qw - 0.8).abs() < 0.00001
}

# The sweep moves the start pose with the entity.
expect {
	s = boxes([0, 1, 2]).snapshot3().each({}, |b, _| { ..b, x: b.x + 10, hp: if (b.x == 0) 0 else 1 }).sweep()
	xs3(s, 0) == [2, 1] and xs3(s, 1) == [12, 11]
}

# A freed slot is used again by spawn3, with its 3D start pose.
expect {
	(s, ids) = boxes([0, 1]).snapshot3().each({}, |b, _| { ..b, hp: if (b.x == 0) 0 else 1 }).sweep().spawn3({ x: 7, turn: 0, hp: 1 })
	ids.parts() == { slot: 0, gen: 1 } and xs3(s.each({}, |b, _| { ..b, x: b.x + 2 }), 0) == [1, 7]
}

# ------------------------------------------------------------ ids, saves, copies

expect Store.Id.none.key() == 0

expect {
	(s, ids) = dots(3)
	keys = ids.map(|id| id.key())
	keys == [1, 0x1_0000_0001, 0x2_0000_0001] and s.get(Store.Id.none).map_ok(|d| d.x) == Err(Gone)
}

# `fold`, `each_out` and `find` give the ids that belong to the entities, also after a sweep.
expect {
	(s, ids) = dots(4)
	after = kill(s, [1]).sweep()
	folded = after.fold([], |l, id, d| l.append((id, d.x)))
	(changed, seen) = after.each_out([], |id, d, l| ({ ..d, x: d.x + 1 }, l.append((id, d.x))))
	want = [(nth(ids, 0), 0), (nth(ids, 3), 3), (nth(ids, 2), 2)]
	folded == want and seen == want and xs(changed) == [1, 4, 3] and after.find(|d| d.x > 1) == Ok(nth(ids, 3)) and after.find(|d| d.x > 9) == Err(None)
}

nth : List(Store.Id), U64 -> Store.Id
nth = |ids, i| ids.get(i) ?? crash "id"

# `update` changes one entity. A stale id and `none` change nothing.
expect {
	(s, ids) = dots(3)
	up = |d| { ..d, x: d.x + 10 }
	after = kill(s, [0]).sweep()
	xs(s.update(nth(ids, 1), up)) == [0, 11, 2] and xs(after.update(nth(ids, 2), up)) == [12, 1]
		and xs(after.update(nth(ids, 0), up)) == [2, 1] and xs(after.update(Store.Id.none, up)) == [2, 1]
}

# `take_dead` gives the dead from the end, each with its id, and leaves the rest as `sweep` does.
expect {
	(s, ids) = dots(4)
	marked = kill(s, [0, 2])
	(s1, first) = marked.take_dead(99)
	(s2, second) = s1.take_dead(2)
	(s3, third) = s2.take_dead(0)
	name = |found| match found {
		Dead(i, id, d) => (i, id, d.x)
		_ => (99, Store.Id.none, 0)
	}
	(_, below) = marked.take_dead(2)
	name(below) == (0, nth(ids, 0), 0) and name(first) == (2, nth(ids, 2), 2) and name(second) == (0, nth(ids, 0), 0) and name(third) == (99, Store.Id.none, 0) and xs(s3) == xs(marked.sweep())
}

# The rows of a view: at most `n`, only those that `f` takes, with a key that stays.
expect {
	(s, _) = dots(4)
	rows = |st, n| st.rows(n, |d| d.x > 0).map(|r| (r.key, r.item.x))
	after = kill(s, [1]).sweep().spawn(dot(9, 1)).0
	rows(s, 2) == [("1.0", 1), ("2.0", 2)] and rows(s, 0) == [] and rows(after, 9) == [("3.0", 3), ("2.0", 2), ("1.1", 9)]
}

# A store with a removed entity, a start pose that differs from the pose, and the ids of dots(4).
worn : {} -> (Store(Dot), List(Store.Id))
worn = |_| {
	(s, ids) = dots(4)
	(kill(s, [1]).sweep().snapshot().each({}, |d, _| { ..d, x: d.x + 4 }), ids)
}

# A copy is the store: entities, start poses, ids and free slots. Nothing of the old content stays.
expect {
	(s, ids) = worn({})
	(into, _) = dots(7)
	c = into.copy_from(s)
	(_, next) = c.spawn(dot(1, 1))
	(_, want) = s.spawn(dot(1, 1))
	xs(c) == xs(s) and c.fold_drawn(0, [], |l, id, _, p| l.append((id, p))) == s.fold_drawn(0, [], |l, id, _, p| l.append((id, p)))
		and next == want and c.get(nth(ids, 3)).map_ok(|d| d.x) == Ok(7) and c.get(nth(ids, 1)).map_ok(|d| d.x) == Err(Gone)
}

expect {
	s = boxes([1, 2]).snapshot3().each({}, |b, _| { ..b, x: b.x + 2 })
	xs3(boxes([]).copy_from(s), 0.5) == [2, 3]
}

# A save keeps the ids valid. The start poses are the poses now.
expect {
	(s, ids) = worn({})
	back = Store.of_saved(s.saved(), 8) ?? crash "refused"
	(_, next) = back.spawn(dot(1, 1))
	(_, want) = s.spawn(dot(1, 1))
	moved = back.each({}, |d, _| { ..d, x: d.x + 1 })
	xs(back) == [4, 7, 6] and moved.fold_drawn(0, [], |l, _, _, p| l.append(p.x)) == [4, 7, 6] and next == want
		and ids.map(|id| back.get(id).map_ok(|d| d.x)) == [Ok(4), Err(Gone), Ok(6), Ok(7)]
}

expect {
	back = Store.of_saved3(boxes([1, 2]).saved(), 1) ?? crash "refused"
	xs3(back.each({}, |b, _| { ..b, x: b.x + 1 }), 0) == [1, 2] and back.prev.len() == 0
}

# Tables that do not fit each other: too few slots, a slot twice, a slot that is also free, a
# slot out of range, a generation too many.
expect {
	(s, _) = worn({})
	good = s.saved()
	bad = [
		{ ..good, slots: [0, 3] },
		{ ..good, slots: [0, 0, 2] },
		{ ..good, slots: [0, 1, 2] },
		{ ..good, slots: [0, 9, 2] },
		{ ..good, free: [9] },
		{ ..good, gens: [0, 0, 0, 0, 0] },
	]
	Store.of_saved(good, 4).is_ok() and bad.all(|kept| Store.of_saved(kept, 4).is_err())
}

# A fold with a store as the start value.
expect {
	(a, _) = dots(3)
	(b, _) = dots(3)
	xs(b.fold(a, |s, id, d| s.update(id, |x| { ..x, x: x.x + d.x }))) == [0, 2, 4]
}
