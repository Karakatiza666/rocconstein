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
}.{

	## The place and the turn of an entity in the plane, for drawing.
	Pose : { x : F32, y : F32, angle : F32 }

	## The place and the turn of an entity in 3D, for drawing: the position and a unit
	## quaternion (`qw` is the real part).
	Pose3 : { x : F32, y : F32, z : F32, qx : F32, qy : F32, qz : F32, qw : F32 }

	## A stable handle of an entity. It stays valid while other entities move in the dense list.
	## After the sweep removes the entity, `get` answers `Gone`.
	Id :: { slot : U32, gen : U32 }.{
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
	## `pad` is an empty list. A design probe with nightly-2026-12-16 copied `q` without it when
	## `r` held only numbers. The cases of tests/copies pass without it too.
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
	}

	## The number of entities, alive or not yet swept.
	len : Store(e) -> U64
	len = |s| s.items.len()

	## Apply `f` with `c` to each entity, in dense order, in place.
	each : Store(e), c, (e, c -> e) -> Store(e)
	each = |s, c, f| {
		{ items, prev, prev3, slot_of, dense_of, gens, free } = s
		g = |x| f(x, c)
		n = items.len()
		var $items = items
		var $i = 0.U64
		while $i < n {
			$items = $items.update($i, g) ?? []
			$i = $i + 1
		}
		{ items: $items, prev, prev3, slot_of, dense_of, gens, free }
	}

	## Apply `f` to each entity in dense order, in place, with its id and a value that goes on
	## from one entity to the next.
	each_out : Store(e), a, (Store.Id, e, a -> (e, a)) -> (Store(e), a)
	each_out = |s, init, f| s.each_with({}, { r: {}, q: init, pad: [] }, |id, item, _, _, acc| f(id, item, acc))

	## Engine: `each_out` with the context `c` and a value `r` that is only read.
	each_with : Store(e), c, Store.Both(r, a), (Store.Id, e, c, r, a -> (e, a)) -> (Store(e), a)
	each_with = |s, c, { r, q, pad: _ }, f| {
		{ items, prev, prev3, slot_of, dense_of, gens, free } = s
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
		({ items: $items, prev, prev3, slot_of, dense_of, gens, free }, $acc)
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
		{ items, prev, prev3, slot_of, dense_of, gens, free } = s
		slot = id.slot.to_u64()
		ok = slot < gens.len() and (gens.get(slot) ?? 0) == id.gen
		i = (dense_of.get(slot) ?? 0).to_u64()
		if ok and i < items.len() {
			{ items: items.update(i, f) ?? [], prev, prev3, slot_of, dense_of, gens, free }
		} else {
			{ items, prev, prev3, slot_of, dense_of, gens, free }
		}
	}

	## Engine: remove the last dead entity at a dense index below `n`, and give it.
	take_dead : Store(e), U64 -> (Store(e), Store.Found(e)) where [e.alive : e -> Bool]
	take_dead = |s, n| {
		{ items, prev, prev3, slot_of, dense_of, gens, free } = s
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
		all = { items, prev, prev3, slot_of, dense_of, gens, free }
		match $found {
			Dead(i, _, _) => (remove(all, i), $found)
			_ => (all, Done)
		}
	}

	## The content of `src` in the lists of `s`, for the `copy` function of `Rewind`.
	copy_from : Store(e), Store(e) -> Store(e)
	copy_from = |s, src| {
		{ items, prev, prev3, slot_of, dense_of, gens, free } = s
		{
			items: refill(items, src.items),
			prev: refill(prev, src.prev),
			prev3: refill(prev3, src.prev3),
			slot_of: refill(slot_of, src.slot_of),
			dense_of: refill(dense_of, src.dense_of),
			gens: refill(gens, src.gens),
			free: refill(free, src.free),
		}
	}

	## The part of a store that a save keeps.
	saved : Store(e) -> Store.Saved(e)
	saved = |s| { items: s.items, slots: s.slot_of, gens: s.gens, free: s.free }

	## The store of a save, in lists with room for `n` entities. The start poses are the poses
	## now. `BadStore`: the tables do not fit each other, as in a damaged file.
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
		{ items, prev, prev3, slot_of, dense_of, gens, free } = s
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
		{ items, prev: $prev, prev3, slot_of, dense_of, gens, free }
	}

	## Engine: keep the 3D pose of each entity as the pose at the start of the step.
	snapshot3 : Store(e) -> Store(e) where [e.pose3 : e -> Store.Pose3]
	snapshot3 = |s| {
		{ items, prev, prev3, slot_of, dense_of, gens, free } = s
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
		{ items, prev, prev3: $prev3, slot_of, dense_of, gens, free }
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

	## Engine: append an entity. A slot that the sweep freed is used again.
	spawn : Store(e), e -> (Store(e), Store.Id) where [e.pose : e -> Store.Pose]
	spawn = |s, item| {
		{ items, prev, prev3, slot_of, dense_of, gens, free } = s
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
					},
					{ slot, gen: 0 },
				)
			}
		}
	}

	## Engine: append an entity in 3D. A slot that the sweep freed is used again.
	spawn3 : Store(e), e -> (Store(e), Store.Id) where [e.pose3 : e -> Store.Pose3]
	spawn3 = |s, item| {
		{ items, prev, prev3, slot_of, dense_of, gens, free } = s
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

	## Engine: fold over the entities in dense order, with each pose between the pose at the
	## start of the step and the pose now: `alpha` 0 is the start, 1 is now.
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
					$acc = f($acc, id_of(s.slot_of, s.gens, $i), item, { x: mix(before.x, now.x, alpha), y: mix(before.y, now.y, alpha), angle: mix(before.angle, now.angle, alpha) })
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		$acc
	}

	## Engine: fold over the entities in dense order, with each 3D pose between the pose at the
	## start of the step and the pose now: a straight line between the positions, and the
	## normalized mix of the quaternions on the short way (nlerp).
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
					$acc = f($acc, id_of(s.slot_of, s.gens, $i), item, between3(before, now, alpha))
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
		{ items, prev, prev3, slot_of, dense_of, gens, free } = s
		n = items.len()
		after = f(items)
		if after.len() == n {
			{ items: after, prev, prev3, slot_of, dense_of, gens, free }
		} else {
			rebuild(after, gens)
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

# Remove the entity at dense index `i`: the last one moves into its place.
remove : Store(e), U64 -> Store(e)
remove = |s, i| {
	{ items, prev, prev3, slot_of, dense_of, gens, free } = s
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
	}
}

# A store of `items` whose old ids are all gone.
rebuild : List(e), List(U32) -> Store(e) where [e.pose : e -> Store.Pose]
rebuild = |items, old_gens| {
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
	{ items, prev: $prev, prev3: [], slot_of: $slot_of, dense_of: $dense_of, gens: $gens, free: $free }
}

