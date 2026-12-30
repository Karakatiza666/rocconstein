## The bytes of `Sim.freeze`: what the main side holds of a world after one step, and the
## snapshot of that step. They come from a save file, so `decode` checks every count against
## the bytes before it allocates, and `fits` checks the handles that the backend will index
## with.
##
## Words: magic "SIMF", version, byte count and bytes of the config; step (2), epoch, ids,
## tickets, view (2), from (2), done (2), broke_from (2); the slots of bodies, joints and
## geometry, each as used count, free count, then per used slot gen, born (2), died (2) and the
## item, then the free slots; the asks of the held steps; the held result rows; byte count and
## bytes of the snapshot.
import Phys
import Ring
import Slots
import Snapshot
import Wire

Frozen :: [].{

	Placed : { kind : Phys.Kind, shape : Phys.Shape, layer : U32, at : Phys.Pose }

	Joined : { a : Phys.Body, b : [World, To(Phys.Body)], has_motor : Bool }

	Table(a) : { entries : List(Slots.Entry(a)), free : List(U32) }

	Asked : { step : U64, first : U32, count : U32 }

	Row : { head : Ring.Row, words : List(U32) }

	World : {
		config : List(U8),
		step : U64,
		epoch : U32,
		ids : U32,
		tickets : U32,
		view : U64,
		from : U64,
		done : U64,
		broke_from : U64,
		bodies : Frozen.Table(Frozen.Placed),
		joints : Frozen.Table(Frozen.Joined),
		geometry : Frozen.Table({}),
		asked : List(Frozen.Asked),
		rows : List(Frozen.Row),
		snapshot : List(U8),
	}

	## "SIMF".
	magic : U32
	magic = 0x464D4953

	version : U32
	version = 2

	## Steps past this are refused, so that no sum with a step overflows.
	last_step : U64
	last_step = 0x20_0000_0000_0000

	encode : Frozen.World -> List(U8)
	encode = |w| {
		var $b = Wire.put(Wire.put(List.with_capacity(w.snapshot.len() * 2 + 256), Frozen.magic), Frozen.version)
		$b = put_blob($b, w.config)
		$b = Wire.put_u64($b, w.step)
		$b = Wire.put(Wire.put(Wire.put($b, w.epoch), w.ids), w.tickets)
		$b = Wire.put_u64(Wire.put_u64(Wire.put_u64(Wire.put_u64($b, w.view), w.from), w.done), w.broke_from)
		$b = put_table($b, w.bodies, put_placed)
		$b = put_table($b, w.joints, put_joined)
		$b = put_table($b, w.geometry, |out, _| out)
		$b = Wire.put($b, w.asked.len().to_u32_wrap())
		for a in w.asked {
			$b = Wire.put(Wire.put(Wire.put_u64($b, a.step), a.first), a.count)
		}
		$b = Wire.put($b, w.rows.len().to_u32_wrap())
		for row in w.rows {
			h = row.head
			$b = Wire.put_u64(Wire.put(Wire.put_u64($b, h.step), h.epoch), h.hash)
			$b = Wire.put(Wire.put(Wire.put(Wire.put($b, h.poses), h.events), h.answers), row.words.len().to_u32_wrap())
			for word in row.words {
				$b = Wire.put($b, word)
			}
		}
		put_blob($b, w.snapshot)
	}

	## `Other`: bytes of another version. `Bad`: they are cut or their counts are wrong.
	decode : List(U8) -> Try(Frozen.World, [Other, Bad])
	decode = |b| {
		if Wire.word_at(b, 0) != Frozen.magic {
			return Err(Bad)
		}
		if Wire.word_at(b, 4) != Frozen.version {
			return Err(Other)
		}
		(config, at0) = blob_at(b, 8)?
		if at0 + 52 > b.len() {
			return Err(Bad)
		}
		step = step_at(b, at0)?
		view = step_at(b, at0 + 20)?
		from = step_at(b, at0 + 28)?
		done = step_at(b, at0 + 36)?
		broke_from = step_at(b, at0 + 44)?
		(bodies, at1) = table_at(b, at0 + 52, 13, placed_at)?
		(joints, at2) = table_at(b, at1, 6, joined_at)?
		(geometry, at3) = table_at(b, at2, 0, |_, _| Ok({}))?
		asked_count = counted(b, at3, 16)?
		var $asked = List.with_capacity(asked_count)
		var $at = at3 + 4
		var $i = 0.U64
		while $i < asked_count {
			$asked = $asked.append({ step: step_at(b, $at)?, first: Wire.word_at(b, $at + 8), count: Wire.word_at(b, $at + 12) })
			$at = $at + 16
			$i = $i + 1
		}
		row_count = counted(b, $at, 36)?
		var $rows = List.with_capacity(row_count)
		$at = $at + 4
		$i = 0
		while $i < row_count {
			if $at + 36 > b.len() {
				return Err(Bad)
			}
			head = { step: step_at(b, $at)?, epoch: Wire.word_at(b, $at + 8), hash: Wire.u64_at(b, $at + 12), poses: Wire.word_at(b, $at + 20), events: Wire.word_at(b, $at + 24), answers: Wire.word_at(b, $at + 28) }
			count = counted(b, $at + 32, 4)?
			$at = $at + 36
			var $words = List.with_capacity(count)
			var $k = 0.U64
			while $k < count {
				$words = $words.append(Wire.word_at(b, $at))
				$at = $at + 4
				$k = $k + 1
			}
			$rows = $rows.append({ head, words: $words })
			$i = $i + 1
		}
		(snapshot, end) = blob_at(b, $at)?
		if end != b.len() {
			return Err(Bad)
		}
		Ok({ config, step, epoch: Wire.word_at(b, at0 + 8), ids: Wire.word_at(b, at0 + 12), tickets: Wire.word_at(b, at0 + 16), view, from, done, broke_from, bodies, joints, geometry, asked: $asked, rows: $rows, snapshot })
	}

	## True when each body and joint of the snapshot is one of the main side, with loaded
	## geometry that is there, and each joint holds bodies of the snapshot. A backend indexes
	## its lists with these slots.
	fits : Snapshot.World, Slots(Frozen.Placed), Slots(Frozen.Joined), Slots({}) -> Bool
	fits = |state, bodies, joints, geometry| {
		var $next = 0.U64
		var $slots = List.with_capacity(state.bodies.len())
		for body in state.bodies {
			slot = body.slot.to_u64()
			known =
				match bodies.entry(body.slot) {
					Ok(e) => slot >= $next and e.gen == body.gen and e.born <= state.step and (e.died == 0 or e.died > state.step)
					Err(_) => False
				}
			ground =
				match body.shape {
					Loaded(g) => geometry.live({ slot: g.slot(), gen: g.gen() })
					_ => True
				}
			if !known or !ground {
				return False
			}
			$next = slot + 1
			$slots = $slots.append(body.slot)
		}
		# A copy, because a function must not capture a `var`.
		slots = $slots
		state.joints.all(
			|j| {
				known =
					match joints.entry(j.joint.slot()) {
						Ok(e) => e.gen == j.joint.gen()
						Err(_) => False
					}
				other =
					match j.spec.b {
						To(body) => slots.contains(body.slot())
						World => True
					}
				known and other and slots.contains(j.spec.a.slot())
			},
		)
	}
}

put_blob : List(U8), List(U8) -> List(U8)
put_blob = |b, data| Wire.put_bytes(Wire.put(b, data.len().to_u32_wrap()), data)

blob_at : List(U8), U64 -> Try((List(U8), U64), [Bad])
blob_at = |b, at| {
	len = Wire.word_at(b, at).to_u64()
	end = at + 4 + Wire.words_of(len) * 4
	if at + 4 > b.len() or end > b.len() {
		Err(Bad)
	} else {
		Ok((b.sublist({ start: at + 4, len }), end))
	}
}

# The count at byte `at` of items of at least `size` bytes, which the rest of the bytes holds.
counted : List(U8), U64, U64 -> Try(U64, [Bad])
counted = |b, at, size| {
	n = Wire.word_at(b, at).to_u64()
	if at + 4 > b.len() or n * size > b.len() - (at + 4) {
		Err(Bad)
	} else {
		Ok(n)
	}
}

step_at : List(U8), U64 -> Try(U64, [Bad])
step_at = |b, at| {
	n = Wire.u64_at(b, at)
	if (n > Frozen.last_step) Err(Bad) else Ok(n)
}

put_table : List(U8), Frozen.Table(a), (List(U8), a -> List(U8)) -> List(U8)
put_table = |b, table, put_item| {
	var $b = Wire.put(Wire.put(b, table.entries.len().to_u32_wrap()), table.free.len().to_u32_wrap())
	for e in table.entries {
		$b = put_item(Wire.put_u64(Wire.put_u64(Wire.put($b, e.gen), e.born), e.died), e.item)
	}
	for slot in table.free {
		$b = Wire.put($b, slot)
	}
	$b
}

# `words`: the words of one item.
table_at : List(U8), U64, U64, (List(U8), U64 -> Try(a, [Bad])) -> Try((Frozen.Table(a), U64), [Bad])
table_at = |b, at, words, item_at| {
	size = 20 + words * 4
	used = Wire.word_at(b, at).to_u64()
	free = Wire.word_at(b, at + 4).to_u64()
	if at + 8 > b.len() or used * size + free * 4 > b.len() - (at + 8) {
		return Err(Bad)
	}
	var $entries = List.with_capacity(used)
	var $at = at + 8
	var $i = 0.U64
	while $i < used {
		born = step_at(b, $at + 4)?
		died = step_at(b, $at + 12)?
		item = item_at(b, $at + 20)?
		$entries = $entries.append({ gen: Wire.word_at(b, $at), born, died, item })
		$at = $at + size
		$i = $i + 1
	}
	var $free = List.with_capacity(free)
	$i = 0
	while $i < free {
		$free = $free.append(Wire.word_at(b, $at))
		$at = $at + 4
		$i = $i + 1
	}
	Ok(({ entries: $entries, free: $free }, $at))
}

put_placed : List(U8), Frozen.Placed -> List(U8)
put_placed = |b, p| {
	kind = match p.kind {
		Static => 0
		Kinematic => 1
		Dynamic => 2
		Character => 3
	}
	Wire.put(Wire.put_pose(Wire.put(Wire.put_shape(b, p.shape), p.layer), p.at), kind)
}

placed_at : List(U8), U64 -> Try(Frozen.Placed, [Bad])
placed_at = |b, at| {
	kind = match Wire.word_at(b, at + 48) {
		0 => Static
		1 => Kinematic
		2 => Dynamic
		3 => Character
		_ => return Err(Bad)
	}
	match Wire.shape_at(b, at) {
		Ok(shape) => Ok({ kind, shape, layer: Wire.word_at(b, at + 16), at: Wire.read_pose(b, at + 20) })
		Err(_) => Err(Bad)
	}
}

put_joined : List(U8), Frozen.Joined -> List(U8)
put_joined = |b, j| {
	(tag, other) =
		match j.b {
			World => (0, Phys.Body.make(0, 0))
			To(body) => (1, body)
		}
	b1 = Wire.put(Wire.put(Wire.put(b, j.a.slot()), j.a.gen()), tag)
	Wire.put(Wire.put(Wire.put(b1, other.slot()), other.gen()), if (j.has_motor) 1 else 0)
}

joined_at : List(U8), U64 -> Try(Frozen.Joined, [Bad])
joined_at = |b, at| {
	w = |k| Wire.word_at(b, at + 4 * k)
	other = if (w(2) == 0) World else To(Phys.Body.make(w(3), w(4)))
	Ok({ a: Phys.Body.make(w(0), w(1)), b: other, has_motor: w(5) != 0 })
}

# Tests.

sample : Frozen.World
sample = {
	config: [1, 2, 3, 4, 5],
	step: 9,
	epoch: 2,
	ids: 3,
	tickets: 4,
	view: 8,
	from: 7,
	done: 8,
	broke_from: 9,
	bodies: { entries: [{ gen: 1, born: 1, died: 0, item: { kind: Kinematic, shape: Box({ hx: 1.0, hy: 2.0, hz: 3.0 }), layer: 5, at: { ..Phys.identity, x: 4.0 } } }, { gen: 0, born: 1, died: 2, item: { kind: Character, shape: Sphere({ r: 1.0 }), layer: 1, at: Phys.identity } }], free: [1] },
	joints: { entries: [{ gen: 2, born: 3, died: 0, item: { a: Phys.Body.make(0, 1), b: World, has_motor: True } }, { gen: 0, born: 3, died: 0, item: { a: Phys.Body.make(0, 1), b: To(Phys.Body.make(4, 5)), has_motor: False } }], free: [] },
	geometry: { entries: [{ gen: 6, born: 1, died: 0, item: {} }], free: [] },
	asked: [{ step: 9, first: 1, count: 2 }],
	rows: [{ head: { step: 9, epoch: 2, hash: 0x1_0000_0002, poses: 1, events: 0, answers: 0 }, words: [10, 11, 12] }],
	snapshot: [7, 7, 7],
}

## The bytes of `world` with the word at byte `at` replaced.
patched : Frozen.World, U64, U32 -> Try(Frozen.World, [Other, Bad])
patched = |world, at, word| Frozen.decode(Wire.patch(Frozen.encode(world), at, word))

# Every field comes back, and each kind of body.
expect Frozen.decode(Frozen.encode(sample)) == Ok(sample)
expect {
	kinds = [Static, Kinematic, Dynamic, Character]
	world = { ..sample, bodies: { entries: kinds.map(|kind| { gen: 1, born: 1, died: 0, item: { kind, shape: Sphere({ r: 1.0 }), layer: 1, at: Phys.identity } }), free: [] } }
	Frozen.decode(Frozen.encode(world)) == Ok(world)
}

# A body of a kind that does not exist is damage.
expect patched(sample, 8 + 4 + 8 + 52 + 8 + 20 + 48, 4) == Err(Bad)

# Bytes cut anywhere are refused, and so are bytes after the end.
expect {
	b = Frozen.encode(sample)
	var $len = 0.U64
	var $refused = True
	while $len < b.len() {
		$refused = $refused and Frozen.decode(b.sublist({ start: 0, len: $len })).is_err()
		$len = $len + 1
	}
	$refused and Frozen.decode(b.append(0)).is_err()
}

# Another magic is damage, another version another writer. A huge count is refused before
# anything is allocated for it: of the config, of a table and of its free list.
expect {
	tables = 8 + 4 + 8 + 52
	patched(sample, 0, 0) == Err(Bad) and patched(sample, 4, 1) == Err(Other) and patched(sample, 8, 0xFFFF_FFFF) == Err(Bad)
		and patched(sample, tables, 0xFFFF_FFFF) == Err(Bad) and patched(sample, tables + 4, 0xFFFF_FFFF) == Err(Bad)
}

# So are the counts of the asks, of the rows and of the words of a row.
expect {
	len = Frozen.encode(sample).len()
	[len - 80, len - 60, len - 24].all(|at| patched(sample, at, 0xFFFF_FFFF) == Err(Bad))
}

# A step past the limit is refused: the step of the world and that of a slot.
expect {
	tables = 8 + 4 + 8 + 52
	patched(sample, 24, 0x7FFF_FFFF) == Err(Bad) and patched(sample, tables + 8 + 8, 0x7FFF_FFFF) == Err(Bad)
}

scene : Snapshot.World
scene = {
	step: 5,
	bodies: [ball_of(0, Sphere({ r: 1.0 })), ball_of(1, Loaded(Phys.Geometry.make(0, 6)))],
	joints: [{ joint: Phys.Joint.make(0, 2), spec: { a: Phys.Body.make(0, 1), b: To(Phys.Body.make(1, 1)), on_a: Phys.identity, on_b: Phys.identity, kind: Fixed, collide: False, break_at: Never } }],
	geometry: [Phys.Geometry.make(0, 6)],
	private: NoPrivate,
}

ball_of : U32, Phys.Shape -> Snapshot.Body
ball_of = |slot, shape| { slot, gen: 1, kind: Dynamic, shape, material: 0, layer: 1, mask: 1, report: False, bullet: False, pose: Phys.identity, velocity: Phys.still, asleep: False, walk: Phys.walk }

fit : Snapshot.World -> Bool
fit = |state| {
	# From the state, so that the compiler does not work out the tables before the test runs.
	room = state.bodies.len().max(4).to_u32_wrap()
	entry = |gen, born, died, item| { gen, born, died, item }
	ball = { kind: Dynamic, shape: Sphere({ r: 1.0 }), layer: 1, at: Phys.identity }
	joined = { a: Phys.Body.make(0, 1), b: To(Phys.Body.make(1, 1)), has_motor: False }
	bodies = Slots.new(room, 0, ball).from_parts({ entries: [entry(1, 1, 0, ball), entry(1, 5, 6, ball), entry(1, 6, 0, ball)], free: [] })
	joints = Slots.new(2, 0, joined).from_parts({ entries: [entry(2, 1, 0, joined)], free: [] })
	geometry = Slots.new(1, 0, {}).from_parts({ entries: [entry(6, 1, 0, {})], free: [] })
	match (bodies, joints, geometry) {
		(Ok(b), Ok(j), Ok(g)) => Frozen.fits(state, b, j, g)
		_ => False
	}
}

# Bodies and joints of the snapshot that the main side knows, also a body removed after its step.
expect fit(scene)

# Refused: a slot twice or out of order, a wrong or unknown handle, a body born after the step,
# geometry that is not there, a joint with a body that the snapshot does not have.
expect {
	first = ball_of(0, Sphere({ r: 1.0 }))
	second = ball_of(1, Sphere({ r: 1.0 }))
	joint = |spec| scene.joints.map(|j| { ..j, spec: { ..j.spec, a: spec } })
	!fit({ ..scene, bodies: [second, first] }) and !fit({ ..scene, bodies: [first, first, second] })
		and !fit({ ..scene, bodies: [first, { ..second, gen: 2 }] }) and !fit({ ..scene, bodies: [first, second, ball_of(9, Sphere({ r: 1.0 }))] })
		and !fit({ ..scene, bodies: [first, second, ball_of(2, Sphere({ r: 1.0 }))] })
		and !fit({ ..scene, bodies: [first, ball_of(1, Loaded(Phys.Geometry.make(0, 7)))] })
		and !fit({ ..scene, joints: joint(Phys.Body.make(3, 1)) })
		and !fit({ ..scene, joints: scene.joints.map(|j| { ..j, joint: Phys.Joint.make(0, 3) }) })
		and !fit({ ..scene, bodies: [first] })
}
