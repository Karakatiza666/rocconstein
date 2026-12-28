## The slots of a world on the main thread, for bodies, joints and loaded geometry. The same
## calls in the same order give the same handles on every peer. A removed slot is used again
## in the order of removal, `delay` steps after it.
Slots(a) :: {
	slots : List(Slots.Entry(a)),
	ring : List(U32),
	head : U64,
	count : U64,
	used : U64,
	delay : U64,
}.{

	## `born`: the step of the `add`. `died`: the step of the `remove`, 0 while it lives.
	Entry(a) : { gen : U32, born : U64, died : U64, item : a }

	Key : { slot : U32, gen : U32 }

	## `none`: fills the slots that were never used.
	new : U32, U64, a -> Slots(a)
	new = |capacity, delay, none| {
		cap = capacity.to_u64()
		{ slots: List.repeat({ gen: 0, born: 0, died: 0, item: none }, cap), ring: List.repeat(0, cap), head: 0, count: 0, used: 0, delay }
	}

	## The entry of a slot that was used.
	entry : Slots(a), U32 -> Try(Slots.Entry(a), [Gone])
	entry = |b, slot|
		if slot.to_u64() < b.used {
			match b.slots.get(slot.to_u64()) {
				Ok(e) => Ok(e)
				Err(_) => Err(Gone)
			}
		} else {
			Err(Gone)
		}

	## The item of a handle that was not removed.
	find : Slots(a), Slots.Key -> Try(a, [Gone])
	find = |b, key|
		match b.entry(key.slot) {
			Ok(e) => if (e.gen == key.gen and e.died == 0) Ok(e.item) else Err(Gone)
			Err(_) => Err(Gone)
		}

	live : Slots(a), Slots.Key -> Bool
	live = |b, key|
		match b.entry(key.slot) {
			Ok(e) => e.gen == key.gen and e.died == 0
			Err(_) => False
		}

	## The used slots and the free ones, oldest first. With `from_parts` they give a table that
	## works as this one does.
	parts : Slots(a) -> { entries : List(Slots.Entry(a)), free : List(U32) }
	parts = |b| {
		var $free = List.with_capacity(b.count)
		var $i = 0.U64
		while $i < b.count {
			$free = $free.append(b.ring.get((b.head + $i) % b.ring.len()) ?? 0)
			$i = $i + 1
		}
		{ entries: b.slots.sublist({ start: 0, len: b.used }), free: $free }
	}

	## These parts in a table of this capacity and delay. `Bad`: they do not fit it.
	from_parts : Slots(a), { entries : List(Slots.Entry(a)), free : List(U32) } -> Try(Slots(a), [Bad])
	from_parts = |b, { entries, free }| {
		{ slots, ring, head: _, count: _, used: _, delay } = b
		if entries.len() > slots.len() or free.len() > entries.len() or !free.all(|slot| slot.to_u64() < entries.len()) {
			return Err(Bad)
		}
		var $slots = slots
		var $i = 0.U64
		for e in entries {
			$slots = $slots.set($i, e) ?? []
			$i = $i + 1
		}
		var $ring = ring
		$i = 0
		for slot in free {
			$ring = $ring.set($i, slot) ?? []
			$i = $i + 1
		}
		Ok({ slots: $slots, ring: $ring, head: 0, count: free.len(), used: entries.len(), delay })
	}

	## The slots that were used at least once: 0 up to this number.
	touched : Slots(a) -> U64
	touched = |b| b.used

	## True when no handle is live.
	is_empty : Slots(a) -> Bool
	is_empty = |b| b.count == b.used

	add : Slots(a), a, U64 -> (Slots(a), Try(Slots.Key, [Full]))
	add = |all, item, step| {
		{ slots, ring, head, count, used, delay } = all
		cap = slots.len()
		oldest = (ring.get(head) ?? 0).to_u64()
		reuse =
			count > 0 and match slots.get(oldest) {
				Ok(e) => e.died + delay <= step
				Err(_) => False
			}
		if !reuse and used >= cap {
			({ slots, ring, head, count, used, delay }, Err(Full))
		} else {
			slot = if (reuse) oldest else used
			gen =
				match slots.get(slot) {
					Ok(e) => if (reuse) e.gen.plus_wrap(1) else e.gen
					Err(_) => 0
				}
			slots2 = slots.set(slot, { gen, born: step, died: 0, item }) ?? []
			head2 = if (reuse) (head + 1) % cap else head
			count2 = if (reuse) count - 1 else count
			used2 = if (reuse) used else used + 1
			({ slots: slots2, ring, head: head2, count: count2, used: used2, delay }, Ok({ slot: slot.to_u32_wrap(), gen }))
		}
	}

	## Remove a live handle; a stale one does nothing and gives False. It reads the fields
	## before the test: `if !all.live(key) { (all, ..) }` keeps a second reference, so each
	## removal copied the lists.
	remove : Slots(a), Slots.Key, U64 -> (Slots(a), Bool)
	remove = |all, key, step| {
		{ slots, ring, head, count, used, delay } = all
		slot = key.slot.to_u64()
		match slots.get(slot) {
			Ok(e) =>
				if slot < used and e.gen == key.gen and e.died == 0 {
					slots2 = slots.set(slot, { ..e, died: step }) ?? []
					ring2 = ring.set((head + count) % slots2.len(), key.slot) ?? []
					({ slots: slots2, ring: ring2, head, count: count + 1, used, delay }, True)
				} else {
					({ slots, ring, head, count, used, delay }, False)
				}
			Err(_) => ({ slots, ring, head, count, used, delay }, False)
		}
	}
}

put : Slots({}), U64 -> (Slots({}), Try(Slots.Key, [Full]))
put = |b, step| b.add({}, step)

drop : Slots({}), Slots.Key, U64 -> Slots({})
drop = |b, key, step| {
	(b2, _) = b.remove(key, step)
	b2
}

h : U32, U32 -> Try(Slots.Key, [Full])
h = |slot, gen| Ok({ slot, gen })

# Slots count up to the capacity, then Full.
expect {
	(a, x) = put(Slots.new(2, 0, {}), 1)
	(b, y) = put(a, 1)
	(_, z) = put(b, 1)
	x == h(0, 0) and y == h(1, 0) and z == Err(Full)
}

# With no delay a removed slot is used at once, with a new generation, oldest first.
expect {
	(a, _) = put(Slots.new(3, 0, {}), 1)
	(b, _) = put(a, 1)
	(c, _) = put(b, 1)
	d = drop(drop(c, { slot: 2, gen: 0 }, 2), { slot: 0, gen: 0 }, 2)
	(e, x) = put(d, 2)
	(f, y) = put(e, 2)
	(_, z) = put(f, 2)
	x == h(2, 1) and y == h(0, 1) and z == Err(Full)
}

# With a delay of 6 steps the slot of a body removed at step 10 is free at step 16.
expect {
	(a, _) = put(Slots.new(2, 6, {}), 1)
	b = drop(a, { slot: 0, gen: 0 }, 10)
	(c, x) = put(b, 15)
	(_, y) = put(c, 15)
	(_, z) = put(b, 16)
	x == h(1, 0) and y == Err(Full) and z == h(0, 1)
}

# A stale or unknown handle removes nothing.
expect {
	(a, _) = put(Slots.new(2, 0, {}), 1)
	b = drop(a, { slot: 0, gen: 0 }, 2)
	(c, again) = b.remove({ slot: 0, gen: 0 }, 3)
	(d, x) = put(c, 3)
	(_, old) = d.remove({ slot: 0, gen: 0 }, 4)
	(_, unknown) = d.remove({ slot: 1, gen: 0 }, 4)
	!again and !old and !unknown and x == h(0, 1) and d.live({ slot: 0, gen: 1 }) and !d.live({ slot: 0, gen: 0 })
}

# The free ring goes round.
expect {
	var $b = Slots.new(2, 0, {})
	var $last = Err(Full)
	var $i = 0.U32
	while $i < 7 {
		(b1, x) = put($b, 1)
		$last = x
		$b = match x {
			Ok(key) => drop(b1, key, 1)
			Err(_) => b1
		}
		$i = $i + 1
	}
	$last == h(0, 6)
}

# No slots: Full, and nothing to remove.
expect {
	(a, x) = put(Slots.new(0, 0, {}), 1)
	(_, removed) = a.remove({ slot: 0, gen: 0 }, 1)
	x == Err(Full) and !removed and a.is_empty()
}

# `find` gives the item of a live handle only, and `is_empty` counts the live ones.
expect {
	(a, _) = Slots.new(2, 0, 0.U8).add(7, 1)
	(b, _) = a.remove({ slot: 0, gen: 0 }, 2)
	a.find({ slot: 0, gen: 0 }) == Ok(7) and a.find({ slot: 0, gen: 1 }) == Err(Gone) and b.find({ slot: 0, gen: 0 }) == Err(Gone)
		and !a.is_empty() and b.is_empty() and b.touched() == 1
}

# The parts give a table that works as the old one: the free slots come in the order of their
# removal, also from a ring that has gone round.
expect {
	(a, _) = put(Slots.new(3, 0, {}), 1)
	(b, _) = put(a, 1)
	(c, _) = put(b, 1)
	d = drop(c, { slot: 0, gen: 0 }, 2)
	(e, _) = put(d, 3)
	f = drop(drop(e, { slot: 2, gen: 0 }, 4), { slot: 1, gen: 0 }, 4)
	g = Slots.new(3, 0, {}).from_parts(f.parts()) ?? Slots.new(0, 0, {})
	(h1, x) = put(g, 5)
	(_, y) = put(h1, 5)
	f.parts().free == [2, 1] and g.parts() == f.parts() and x == h(2, 1) and y == h(1, 1)
}

# Parts that do not fit the table: too many slots, more free slots than used ones, a free slot
# that was never used.
expect {
	used = { gen: 0, born: 1, died: 0, item: {} }
	fits = |entries, free| Slots.new(2, 0, {}).from_parts({ entries, free }).is_ok()
	fits([used, used], [1, 0]) and !fits([used, used, used], []) and !fits([used], [0, 0]) and !fits([used], [1])
}
