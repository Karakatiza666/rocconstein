import rb.Store
import Row
import Troop

## The bodies on the field, for a world that keeps thousands of them. A step adds a body when an
## entity dies and removes the entity. No step reads the list again, so a body costs the simulation
## its bytes in a save, and nothing else. `Troops` shows the bodies: the GPU plays the clip of a fall
## and keeps its last pose.
##
## ```roc
## # In the step that finds a man dead
## fallen = w.fallen.add(man.troop.play(Foot.fall, { now, fade: 0.1 }), man.pose3())
## ```
##
## The list has room for a number of bodies. A new one then takes the place of the oldest.
Fallen :: { rows : List(Row), added : U32, most : U32 }.{
	is_eq : _
	encoder_for : _
	parser_for : _

	## `most` is `fallen` of `Troops.Config`. Call it at run time, because it reserves its memory.
	new : U32 -> Fallen
	new = |most| { rows: List.with_capacity(most.to_u64()), added: 0, most: most.max(1) }

	add : Fallen, Troop, Store.Pose3 -> Fallen
	add = |{ rows, added, most }, troop, at| {
		body = Row.of(troop, at)
		next = if rows.len() < most.to_u64() {
			rows.append(body)
		} else {
			rows.set((added % most).to_u64(), body) ?? crash "troops: the list of the fallen has no such place"
		}
		{ rows: next, added: added + 1, most }
	}

	## Where the body lies whose place the next `add` takes: the oldest one of a full list.
	## `Room` while the list has a free place. A game that counts the bodies of an area takes
	## it off there.
	oldest : Fallen -> Try({ x : F32, z : F32 }, [Room])
	oldest = |{ rows, added, most }|
		if rows.len() < most.to_u64() {
			Err(Room)
		} else {
			match rows.get((added % most).to_u64()) {
				Ok(r) => Ok({ x: r.x, z: r.z })
				Err(_) => crash "troops: the list of the fallen has no such place"
			}
		}

	## All bodies that were ever added.
	count : Fallen -> U32
	count = |f| f.added

	## The bodies on the field.
	len : Fallen -> U64
	len = |f| f.rows.len()

	## For the package only: body `n` of all that were added.
	row : Fallen, U32 -> Try(Row, [OutOfBounds])
	row = |f, n| f.rows.get((n % f.most).to_u64())

	## The most bodies that the list holds.
	room : Fallen -> U32
	room = |f| f.most
}

# ---- Tests

man_at : F32 -> (Troop, Store.Pose3)
man_at = |x| (Troop.start({ id: 1 }, { id: 2, seconds: 1, loops: Bool.False }, x), { x, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 })

# The third body takes the place of the first one.
expect {
	f = [1.F32, 2, 3].fold(Fallen.new(2), |list, x| {
		(troop, at) = man_at(x)
		list.add(troop, at)
	})
	f.count() == 3 and f.len() == 2 and [1, 2].map(|n| f.row(n).map_ok(|r| r.x)) == [Ok(2), Ok(3)]
}

# The body that goes is the oldest of a full list.
expect {
	after = |xs| xs.fold(Fallen.new(2), |list, x| {
		(troop, at) = man_at(x)
		list.add(troop, at)
	}).oldest()
	after([1]) == Err(Room) and after([1, 2]) == Ok({ x: 1, z: 0 }) and after([1, 2, 3]) == Ok({ x: 2, z: 0 })
}

# A save keeps the bodies.
expect {
	(troop, at) = man_at(4)
	f = Fallen.new(2).add(troop, at)
	back : Try(Fallen, [InvalidJson(Str)])
	back = Json.parse(Json.to_str_try(f) ?? crash "the fallen cannot be saved")
	back == Ok(f)
}
