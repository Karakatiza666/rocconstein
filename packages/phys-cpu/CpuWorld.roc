## The CPU world of phys: a 3D world of spheres, boxes, capsules and static meshes, with
## characters (`Walker`), continuous collision for `bullet` bodies, a history of
## batches and poses, snapshots and corrections. `run` is a pure function of the world and
## one batch, with a fixed order of operations, so it gives the same bits on every target.
##
## | Part | How |
## | --- | --- |
## | bodies | one list for each field (`Bodies`); loops go over the live slots in slot order |
## | broad phase | a hashed grid of the moving bodies and a tree of the static bodies (`Broad`); the pairs in key order (lower slot, then higher slot) |
## | contacts | `Collide`, with a margin: a gap below it is a contact, so a contact at rest stays |
## | solver | sequential impulses with a warm start (a contact cache by point id), 6 passes island by island, at most 4 points a pair, friction 0.5, no bounce |
## | sleep | an island whose bodies are all slow for 60 steps; a contact with a moving body wakes a body |
## | drives | `Push`, `Aim`, `Move` and the `Place` of a kinematic body are rows of one step, sorted by slot; `Kick` and other `Place` act when read |
## | `Move` | (dx, dz): the speed of a character in m/s over level ground, dy: the speed of a jump (`Walker`) |
## | joints | points of the solver after the contacts, by joint slot (`Joints`) |
## | `Mesh` | static: a mesh body never moves, whatever its kind |
## | `correct` | restore step n, run the kept batches of n + 1 to now - 1, then the batch of now |
## | parts | `split_step` and `join_step`: the narrow phase (`Narrow`) and the solve (`Solve`) can run in parts of bytes, island by island; `once` runs them here, with the bits of the step in place |
import math.Math
import math.Quat
import math.Vec3
import phys.Cast
import phys.Hash
import phys.Layout
import phys.Phys
import phys.Snapshot
import phys.Wire
import Bodies
import Broad
import Islands
import Joints
import Collide
import Keys
import Mesh
import Narrow
import Query
import Solve
import Walker

CpuWorld :: {
	setup : Wire.Setup,
	meshes : Mesh.Table,
	step : U64,
	hot : Bodies.Hot,
	cold : Bodies.Cold,
	index : CpuWorld.Index,
	drives : CpuWorld.Drives,
	pairs : List(U64),
	solv : List(CpuWorld.Solv),
	contacts : List(CpuWorld.Contact),
	scratch : List(Collide.Contact),
	touch : List(CpuWorld.Touch),
	fresh : List(CpuWorld.Touch),
	asks : List({ id : U32, ask : Phys.Ask }),
	kept : List({ step : U64, batch : List(U8) }),
	past : List({ step : U64, bodies : List(CpuWorld.Past) }),
	space : List(CpuWorld.Space),
}.{

	## The live slots in ascending order, the live characters, the live static bodies and the
	## other live bodies. `dirty`: a spawn, a removal or a moved static body since they were
	## made (and the static tree).
	Index : { alive : List(U32), chars : List(U32), statics : List(U32), moving : List(U32), dirty : Bool }

	## The spatial queries (`Broad`): `grid` of the moving bodies with the bounds of this
	## step, `temp` for the queries of characters and asks, `tree` of the static bodies with
	## the bounds `slo`, `shi` (by position in `statics`), and the work lists of a query.
	## `alo`, `ahi`: the bounds of the poses at the end of a step, for asks.
	Space : { grid : Broad.Grid, temp : Broad.Grid, tree : Broad.Tree, near : CpuWorld.Near, slo : List(Vec3.Vec3), shi : List(Vec3.Vec3), alo : List(Vec3.Vec3), ahi : List(Vec3.Vec3), cache : List(CpuWorld.Cached), spare : List(CpuWorld.Cached), isl : Islands.Work, pools : CpuWorld.Pools, joints : Joints.Table, others : List(Walker.Other) }

	## The lists of the parts of a step with forks, kept from step to step: the answers of the
	## last narrow fork and of the last solve fork (the next parts are written into them), the
	## lists of parts that a later fork did not need, and the work lists of the cut of the solve.
	Pools : { narrow : List(List(U8)), solve : List(List(U8)), spare : List(List(U8)), work : Solve.Work }

	## The work lists of a lane that runs parts (`run_part`), and the meshes that it reads.
	Lane : { meshes : Mesh.Table, narrow : Narrow.Lane, solve : Solve.Lane }

	## A solver point of the step before, for the warm start: the pair key `a << 32 | b`, the
	## gens of a and b, the point id, the normal impulse and the tangent impulse (world space).
	## Sorted by key, then in the order of `Collide`.
	Cached : { key : U64, ga : U32, gb : U32, id : U32, jn : F32, jt : Vec3.Vec3 }

	Near : Broad.Near

	## The drives of one step: `rows` in record order, `keys` (slot, row) sorted, the work
	## lists of the sort, the cuts of bullets (slot order) and the kicks of the batch.
	Drives : { rows : List(Bodies.Drive), keys : List(U64), radix : List(U64), counts : List(U64), cuts : List(CpuWorld.Cut), kicks : List(CpuWorld.Kick) }

	## A `Kick` drive of a batch, applied after its other records.
	Kick : { slot : U32, gen : U32, drive : Phys.Drive }

	## A bullet that stops at a share `cut` of its motion, on a body with normal `n`.
	Cut : { slot : U32, cut : F32, n : Vec3.Vec3 }

	## The velocities of a body in the solver (`Solve`).
	Solv : Solve.Solv

	Sym : Solve.Sym

	## A solver point (`Narrow`).
	Contact : Narrow.Contact

	## Two bodies in contact, a below b, for events (`Narrow`).
	Touch : Narrow.Touch

	## A body in the pose history, for `Past` asks.
	Past : { slot : U32, gen : U32, layer : U32, shape : Phys.Shape, pose : Phys.Pose }

	name : Str
	name = "phys-cpu"

	## Counts changes of results; part of a lockstep handshake and of the private block.
	version : U32
	version = 4

	caps : Phys.Caps
	caps = {
		name: CpuWorld.name,
		version: CpuWorld.version,
		determinism: Exact,
		dims3: True,
		shapes: [Sphere, Box, Capsule, Mesh],
		joints: [Ball, Hinge, Rope, Motor, Spring],
		geometry: [Triangles, Heights],
		character: True,
		bullet: True,
		history: 64,
		min_latency: 1,
		capacity: 4096,
		restore: True,
		readback_bytes: 0,
	}

	## An empty world with these meshes. The Setup record of batch 1 gives its size.
	new : List(Mesh.Source) -> CpuWorld
	new = |sources| {
		setup: {
			capacity: 0,
			dims: D3,
			step_ns: 16666667,
			gravity: { x: 0.0, y: -9.81, z: 0.0 },
			history: 0,
			hash_every: 0,
			out: { poses: All, velocities: False },
			events: PerSlot,
			events_cap: 256,
			asks_cap: 64,
			joints_cap: 0,
			geometry_cap: 0,
		},
		meshes: Mesh.table(sources),
		step: 0,
		hot: Bodies.empty_hot,
		cold: Bodies.empty_cold,
		index: { alive: [], chars: [], statics: [], moving: [], dirty: False },
		drives: { rows: List.with_capacity(64), keys: List.with_capacity(64), radix: List.with_capacity(64), counts: List.with_capacity(256), cuts: List.with_capacity(16), kicks: List.with_capacity(64) },
		pairs: [],
		solv: [],
		contacts: List.with_capacity(1024),
		scratch: List.with_capacity(64),
		touch: List.with_capacity(256),
		fresh: List.with_capacity(256),
		asks: List.with_capacity(64),
		kept: [],
		past: [],
		space: [
			{
				grid: Broad.empty_grid,
				temp: Broad.empty_grid,
				tree: Broad.empty_tree,
				near: { found: List.with_capacity(64), radix: List.with_capacity(64), counts: List.with_capacity(256), stack: List.with_capacity(64) },
				slo: [],
				shi: [],
				alo: [],
				ahi: [],
				cache: [],
				spare: [],
				isl: Islands.empty,
				pools: no_pools,
				joints: Joints.none,
				others: List.with_capacity(32),
			},
		],
	}

	## The last step that ran.
	now : CpuWorld -> U64
	now = |w| w.step

	## Run the batch of one step and append its result to `out`. A batch with a `Correct`
	## record appends the results of every step that runs again, then that of this step.
	run : CpuWorld, List(U8), Wire.Writer -> (CpuWorld, Wire.Writer)
	run = |world, batch, out|
		match Wire.batch_head(batch) {
			Err(_) => (world, out)
			Ok(head) => {
				(w1, o1) = after_correct(anew(world, batch), batch, head, out)
				step_here(w1, batch, head.step, head.epoch, False, o1)
			}
		}

	## `run` with these fork bounds: the parts of the steps run one after the other here
	## (the serial runner), so any bounds give the bits of `run`.
	run_with : CpuWorld, List(U8), Wire.Writer, CpuWorld.Forks -> (CpuWorld, Wire.Writer)
	run_with = |world, batch, out, forks|
		match Wire.batch_head(batch) {
			Err(_) => (world, out)
			Ok(head) => {
				(w1, o1) = after_correct(anew(world, batch), batch, head, out)
				CpuWorld.once(w1, batch, head.step, head.epoch, False, o1, forks)
			}
		}

	## Restore the snapshot of step n, then run the kept batches of n + 1 to `now` - 1.
	again : CpuWorld, List(U8), U64, U64, U32, Wire.Writer -> (CpuWorld, Wire.Writer)
	again = |world, data, n, upto, epoch, out|
		match CpuWorld.restore(world, data) {
			Err(_) => (world, out)
			Ok(restored) => {
				var $w = restored
				var $out = out
				var $k = n + 1
				var $more = True
				while $more and $k < upto {
					{ setup, meshes, step, hot, cold, index, drives, pairs, solv, contacts, scratch, touch, fresh, asks, kept, past, space } = $w
					rows = kept.len()
					row = if (rows == 0) 0 else $k % rows
					match kept.replace(row, { step: 0, batch: [] }) {
						Ok({ list, prev }) =>
							if prev.step == $k {
								w2 = { setup, meshes, step, hot, cold, index, drives, pairs, solv, contacts, scratch, touch, fresh, asks, kept: list, past, space }
								(w3, o3) = step_here(w2, prev.batch, $k, epoch, True, $out)
								$w = w3
								$out = o3
								$k = $k + 1
							} else {
								$w = { setup, meshes, step, hot, cold, index, drives, pairs, solv, contacts, scratch, touch, fresh, asks, kept: Keys.put(list, row, prev), past, space }
								$more = False
							}
						Err(_) => {
							$w = { setup, meshes, step, hot, cold, index, drives, pairs, solv, contacts, scratch, touch, fresh, asks, kept: [], past, space }
							$more = False
						}
					}
				}
				($w, $out)
			}
		}

	## The fork bounds of a step (docs/design/perf/cpu-physics.md 8.2, 8.3): the narrow phase
	## forks from `pairs` pair keys, the solve from `points` points and 2 parts; a narrow part
	## closes at a weight of `narrow_chunk`, a solve part at `solve_chunk` points; at most `most`
	## parts. `shuffle`: 0 for tests and hosts; else the serial runner (`once`) runs the parts of
	## a fork in an order from this seed, each on a new lane or on the lane of the part before
	## (as a pool can), and gives the answers to `join_step` in part order.
	Forks : { pairs : U64, points : U64, narrow_chunk : U64, solve_chunk : U64, most : U64, shuffle : U64 }

	## No fork: the step runs in place.
	serial : CpuWorld.Forks
	serial = { pairs: 0xFFFFFFFFFFFFFFFF, points: 0xFFFFFFFFFFFFFFFF, narrow_chunk: 256, solve_chunk: 512, most: 64, shuffle: 0 }

	## The first bounds of a step with a pool (to set from a measure, design 8.3 and section 11).
	pooled : CpuWorld.Forks
	pooled = { pairs: 512, points: 1024, narrow_chunk: 256, solve_chunk: 512, most: 64, shuffle: 0 }

	## What a step between `split_step` and `join_step` needs besides the world: the step, the
	## snapshot ticket of its batch, its fork bounds and its stage (1: after `split_step`, 2:
	## after a fork of the solve, 3: done). The world and the result go in plain arguments and
	## tuples, not in a record with this: with a record or a tag that holds the world,
	## nightly-2026-12-16 copied every list of the world in each step (the copy check,
	## perf-010 W12 S11).
	Pending : { n : U64, epoch : U32, replay : Bool, ticket : U32, forks : CpuWorld.Forks, stage : U8 }

	## One step with the serial runner: `split_step`, then `join_step` until done (at most 2
	## times), each part run here by `run_part`. With `serial` there is no part, so no bytes.
	once : CpuWorld, List(U8), U64, U32, Bool, Wire.Writer, CpuWorld.Forks -> (CpuWorld, Wire.Writer)
	once = |world, batch, n, epoch, replay, out, forks| {
		(w1, k1, p1) = CpuWorld.split_step(world, batch, n, epoch, replay, forks)
		lane0 = CpuWorld.lane(w1.meshes)
		(lane1, a1) = CpuWorld.run_parts(lane0, p1, forks.shuffle)
		(w2, k2, p2, o2) = CpuWorld.join_step(w1, k1, a1, out)
		if k2.stage == 3 {
			(w2, o2)
		} else {
			(_, a2) = CpuWorld.run_parts(lane1, p2, forks.shuffle.plus_wrap(1))
			(w3, _, _, o3) = CpuWorld.join_step(w2, k2, a2, o2)
			(w3, o3)
		}
	}

	## A lane with no work lists yet, for a world with these meshes. A part holds the triangles of
	## `Loaded` geometry that it needs, so a lane does not know what a step loads.
	lane : Mesh.Table -> CpuWorld.Lane
	lane = |meshes| { meshes: { ..meshes, loaded: [], leaving: 0 }, narrow: Narrow.lane, solve: Solve.lane }

	## The answer of a part of a step (the first word names its kind): a pure function of the
	## bytes and the meshes of the lane, whatever parts the lane ran before. The answer is
	## written into the list of the part.
	run_part : CpuWorld.Lane, List(U8) -> (CpuWorld.Lane, List(U8))
	run_part = |lane0, part| {
		{ meshes, narrow, solve } = lane0
		k = Wire.word_at(part, 0)
		if k == Narrow.tag {
			(narrow2, answer) = Narrow.run(narrow, meshes, part)
			({ meshes, narrow: narrow2, solve }, answer)
		} else if k == Solve.tag {
			(solve2, answer) = Solve.run(solve, part)
			({ meshes, narrow, solve: solve2 }, answer)
		} else {
			({ meshes, narrow, solve }, part.clear())
		}
	}

	## The serial runner: the answers of the parts on one lane, in part order, in the list of
	## the parts. `shuffle` 0: in part order; else in an order from this seed, each part on a
	## new lane or on the lane of the part before (a pool runs them so).
	run_parts : CpuWorld.Lane, List(List(U8)), U64 -> (CpuWorld.Lane, List(List(U8)))
	run_parts = |lane0, parts, shuffle| {
		n = parts.len()
		var $lane = lane0
		var $parts = parts
		if shuffle == 0 {
			var $i = 0.U64
			while $i < n {
				(part, rest) = Narrow.take_whole($parts, $i)
				(l2, answer) = CpuWorld.run_part($lane, part)
				$lane = l2
				$parts = Narrow.give(rest, $i, answer)
				$i = $i + 1
			}
			return ($lane, $parts)
		}
		# Fisher-Yates with a 64-bit LCG (its bits do not matter, only that they are fixed).
		var $rng = shuffle
		var $order = []
		while $order.len() < n {
			$order = $order.append($order.len())
		}
		var $k = n
		while $k > 1 {
			$rng = next_rng($rng)
			j = $rng.shr_zf_wrap(33) % $k
			$k = $k - 1
			a = $order.get($k) ?? 0
			b = $order.get(j) ?? 0
			$order = (Keys.put($order, $k, b)).set(j, a) ?? []
		}
		# Part `i` ends as the `$e`-th; its answer goes to place `i`.
		var $e = 0.U64
		while $e < n {
			i = $order.get($e) ?? 0
			$rng = next_rng($rng)
			if $rng.shr_zf_wrap(63) == 1 {
				$lane = CpuWorld.lane($lane.meshes)
			}
			(part, rest) = Narrow.take_whole($parts, i)
			(l2, answer) = CpuWorld.run_part($lane, part)
			$lane = l2
			$parts = Narrow.give(rest, i, answer)
			$e = $e + 1
		}
		($lane, $parts)
	}

	## The first part of a batch for a host with a pool (a Worker service): the steps that a
	## `Correct` record runs again (in place: their parts would give the same bits), then
	## `split_step` of this step, and `join_step` at once while there is no part. `ended` the
	## pending step when the batch is done (a broken batch writes nothing); else the host runs
	## the parts (`run_part`, on any lanes, in any order) and gives the answers in part order
	## to `resume`.
	begin : CpuWorld, List(U8), Wire.Writer, CpuWorld.Forks -> (CpuWorld, CpuWorld.Pending, List(List(U8)), Wire.Writer)
	begin = |world, batch, out, forks|
		match Wire.batch_head(batch) {
			Err(_) => (world, { n: 0, epoch: 0, replay: False, ticket: 0, forks, stage: 3 }, [], out)
			Ok(head) => {
				(w1, o1) = after_correct(anew(world, batch), batch, head, out)
				(w2, k2, p2) = CpuWorld.split_step(w1, batch, head.step, head.epoch, False, forks)
				if p2.is_empty() {
					CpuWorld.join_step(w2, k2, p2, o1)
				} else {
					(w2, k2, p2, o1)
				}
			}
		}

	## The rest of a batch from the answers of the parts of `begin` or of the last `resume`, in
	## part order: `join_step`. Then the batch has ended, or there are new parts.
	resume : CpuWorld, CpuWorld.Pending, List(List(U8)), Wire.Writer -> (CpuWorld, CpuWorld.Pending, List(List(U8)), Wire.Writer)
	resume = |world, pending, answers, out| CpuWorld.join_step(world, pending, answers, out)

	## The batch of this pending step has ended: its results are in the writer.
	ended : CpuWorld.Pending -> Bool
	ended = |pending| pending.stage == 3

	## The first part of a step: the records, characters, velocities and the broad phase; then
	## the parts of the narrow phase (none below `forks.pairs` pair keys).
	split_step : CpuWorld, List(U8), U64, U32, Bool, CpuWorld.Forks -> (CpuWorld, CpuWorld.Pending, List(List(U8)))
	split_step = |world, batch, n, epoch, replay, forks| {
		(w0, ticket) = open_world(world, batch, n, replay)
		(w1, parts) = split_narrow(w0, forks)
		(w1, { n, epoch, replay, ticket, forks, stage: 1 }, parts)
	}

	## The rest of a step from the answers of its parts, in part order. At stage 1: the narrow
	## phase (merged, or in place with no answer), the cache match, the islands; then the solve
	## in place and the end of the step (stage 3), or the parts of the solve (stage 2; none below
	## `forks.points` points or with fewer than 2 parts). At stage 2: the velocities and impulses
	## of the solve, then the end of the step. The end writes the result into `out`.
	join_step : CpuWorld, CpuWorld.Pending, List(List(U8)), Wire.Writer -> (CpuWorld, CpuWorld.Pending, List(List(U8)), Wire.Writer)
	join_step = |world, pending, answers, out| {
		{ n, epoch, replay, ticket, forks, stage } = pending
		if stage == 1 {
			(w2, parts) = narrow_world(world, answers, forks)
			if parts.is_empty() {
				(w3, o3) = finish(w2, out, n, epoch, replay, ticket)
				(w3, { n, epoch, replay, ticket, forks, stage: 3 }, parts, o3)
			} else {
				(w2, { n, epoch, replay, ticket, forks, stage: 2 }, parts, out)
			}
		} else {
			(w3, o3) = finish(solve_world(world, answers), out, n, epoch, replay, ticket)
			(w3, { n, epoch, replay, ticket, forks, stage: 3 }, [], o3)
		}
	}

	## The state after the last step, as a snapshot with the private block of this backend.
	snapshot : CpuWorld -> List(U8)
	snapshot = |w| {
		hot = w.hot
		cold = w.cold
		var $list = []
		var $private = Wire.put([], 0)
		var $count = 0.U32
		var $i = 0.U64
		while $i < hot.flags.len() {
			f = hot.flags.get($i) ?? 0
			if Bodies.is_on(f, Bodies.live) {
				k = cold.kind.get($i) ?? 0
				kind = if (k == 0) Static else if (k == 1) Kinematic else if (k == 2) Dynamic else Character
				$list = $list.append({
					slot: $i.to_u32_wrap(),
					gen: cold.gen.get($i) ?? 0,
					kind,
					shape: cold.shape.get($i) ?? Bodies.no_shape,
					material: cold.material.get($i) ?? 0,
					layer: hot.layer.get($i) ?? 0,
					mask: hot.mask.get($i) ?? 0,
					report: Bodies.is_on(f, Bodies.report),
					bullet: Bodies.is_on(f, Bodies.bullet),
					pose: pose_at(hot, $i),
					velocity: velocity_at(hot, $i),
					asleep: Bodies.is_on(f, Bodies.asleep),
					walk: cold.walk.get($i) ?? Phys.walk,
				})
				fall = cold.fall.get($i) ?? zero
				state = Wire.put(Wire.put(Wire.put($private, $i.to_u32_wrap()), cold.still.get($i) ?? 0), cold.air.get($i) ?? Bodies.no_ground)
				$private = Wire.put_f32(Wire.put_f32(Wire.put_f32(state, fall.x), fall.y), fall.z)
				$count = $count + 1
			}
			$i = $i + 1
		}
		var $p = Wire.patch($private, 0, $count)
		$p = Wire.put($p, w.touch.len().to_u32_wrap())
		for t in w.touch {
			$p = Wire.put(Wire.put(Wire.put(Wire.put($p, t.a), t.ga), t.b), t.gb)
		}
		# The contact cache: 36 bytes a point.
		cache = match w.space.first() {
			Ok(sp) => sp.cache
			Err(_) => []
		}
		joints = match w.space.first() {
			Ok(sp) => sp.joints
			Err(_) => Joints.none
		}
		var $joints = []
		for k in indices_u32(joints.list.len()) {
			match Joints.get(joints, k) {
				Some(j) => {
					$joints = $joints.append({ joint: Phys.Joint.make(k, j.gen), spec: j.spec })
				}
				None => {}
			}
		}
		$p = Wire.put($p, cache.len().to_u32_wrap())
		for c in cache {
			$p = Wire.put(Wire.put(Wire.put(Wire.put_u64($p, c.key), c.ga), c.gb), c.id)
			$p = Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32($p, c.jn), c.jt.x), c.jt.y), c.jt.z)
		}
		# The impulses of the joints, in slot order.
		for x in joints.list {
			match x {
				Some(j) => {
					$p = Joints.put_impulses($p, j)
				}
				None => {}
			}
		}
		Snapshot.encode({ step: w.step, bodies: $list, joints: $joints, geometry: Mesh.names(w.meshes), private: Private({ backend: CpuWorld.name, version: CpuWorld.version, bytes: $p }) })
	}

	## The world of a snapshot, with the meshes and config of `w`. The private block of
	## another backend or version is ignored: then the next contacts start new. `Err` also when
	## `w` does not hold the loaded geometry that the snapshot names.
	restore : CpuWorld, List(U8) -> Try(CpuWorld, [BadSnapshot])
	restore = |w, data| {
		s = Snapshot.decode(data)?
		{ setup, meshes: meshes0, step: _, hot: _, cold: _, index: index0, drives, pairs, solv, contacts, scratch, touch: _, fresh, asks, kept, past, space: spaces0 } = w
		meshes = Mesh.restore(meshes0, s.geometry, s.step).map_err(|_| BadSnapshot)?
		cap = setup.capacity.to_u64()
		var $hot = Bodies.sized_hot(cap)
		var $cold = Bodies.sized_cold(cap)
		for sb in s.bodies {
			i = sb.slot.to_u64()
			if i < cap {
				kind = match sb.kind {
					Static => 0
					Kinematic => 1
					Dynamic => 2
					Character => 3
				}
				spec = { kind: sb.kind, shape: sb.shape, material: sb.material, layer: sb.layer, mask: sb.mask, report: sb.report, bullet: sb.bullet, at: sb.pose, velocity: sb.velocity, walk: sb.walk }
				(h0, c0) = Bodies.spawn($hot, $cold, meshes, i, spec, sb.gen, setup.dims == D2)
				{ p, q, v, w: spin, lo, hi, flags, layer, mask } = h0
				{ gen, kind: kinds, shape, material, inv_m, inv_i, still, air, fall, walk } = c0
				vel = sb.velocity
				f = flags.get(i) ?? 0
				$hot = {
					p,
					q,
					v: Keys.put(v, i, { x: vel.vx, y: vel.vy, z: vel.vz }),
					w: Keys.put(spin, i, { x: vel.wx, y: vel.wy, z: vel.wz }),
					lo,
					hi,
					flags: Keys.put(flags, i, Bodies.set_bit(f, Bodies.asleep, sb.asleep)),
					layer,
					mask,
				}
				$cold = { gen, kind: Keys.put(kinds, i, kind), shape, material, inv_m, inv_i, still, air, fall, walk }
			}
		}
		var $joints = Joints.sized(Joints.none, setup.joints_cap.to_u64())
		for j in s.joints {
			$joints = Joints.set($joints, j.joint.slot(), Some(Joints.new(j.spec, j.joint.gen())))
		}
		$joints = Joints.sort_apart($joints)
		var $touch = []
		var $cache = []
		match Snapshot.private_for(s, CpuWorld.name, CpuWorld.version) {
			Ok(p) => {
				# Each count is bounded by the bytes that there are: a snapshot can come from a file.
				count = Wire.word_at(p, 0).to_u64().min(p.len() / 24)
				{ gen, kind, shape, material, inv_m, inv_i, still: still0, air: air0, fall: fall0, walk } = $cold
				var $still = still0
				var $air = air0
				var $fall = fall0
				var $i = 0.U64
				while $i < count {
					at = 4 + $i * 24
					slot = Wire.word_at(p, at).to_u64()
					if slot < $still.len() and Bodies.is_on($hot.flags.get(slot) ?? 0, Bodies.live) {
						$still = Keys.put($still, slot, Wire.word_at(p, at + 4))
						$air = Keys.put($air, slot, Wire.word_at(p, at + 8))
						$fall = Keys.put($fall, slot, { x: Wire.f32_at(p, at + 12), y: Wire.f32_at(p, at + 16), z: Wire.f32_at(p, at + 20) })
					}
					$i = $i + 1
				}
				$cold = { gen, kind, shape, material, inv_m, inv_i, still: $still, air: $air, fall: $fall, walk }
				t_at = 4 + count * 24
				touch_count = Wire.word_at(p, t_at).to_u64().min(p.len() / 16)
				$i = 0
				while $i < touch_count {
					at = t_at + 4 + $i * 16
					$touch = $touch.append({ a: Wire.word_at(p, at), ga: Wire.word_at(p, at + 4), b: Wire.word_at(p, at + 8), gb: Wire.word_at(p, at + 12), first: 0, count: 0, impulse: 0.0, at: zero, normal: zero })
					$i = $i + 1
				}
				c_at = t_at + 4 + touch_count * 16
				cache_count = if (c_at + 4 <= p.len()) Wire.word_at(p, c_at).to_u64() else 0
				$i = 0
				while $i < cache_count and c_at + 4 + ($i + 1) * 36 <= p.len() {
					at = c_at + 4 + $i * 36
					$cache = $cache.append({
						key: Wire.u64_at(p, at),
						ga: Wire.word_at(p, at + 8),
						gb: Wire.word_at(p, at + 12),
						id: Wire.word_at(p, at + 16),
						jn: Wire.f32_at(p, at + 20),
						jt: { x: Wire.f32_at(p, at + 24), y: Wire.f32_at(p, at + 28), z: Wire.f32_at(p, at + 32) },
					})
					$i = $i + 1
				}
				j_at = c_at + 4 + cache_count * 36
				var $n = 0.U64
				for j in s.joints {
					at = j_at + $n * Joints.impulse_bytes
					match Joints.get($joints, j.joint.slot()) {
						Some(old) =>
							if at + Joints.impulse_bytes <= p.len() {
								$joints = Joints.set($joints, j.joint.slot(), Some(Joints.impulses_at(p, at, old)))
							}
						None => {}
					}
					$n = $n + 1
				}
			}
			Err(_) => {}
		}
		# The next step makes the index and the static tree again; a removal before that needs
		# the live slots now. The grid holds bounds of another state.
		index = { ..reindex({ ..index0, dirty: True }, $hot.flags, $cold.kind), dirty: True }
		(space0, spaces1) = take_space(spaces0)
		{ grid, temp, tree, near, slo, shi, alo, ahi, cache: _, spare, isl, pools, joints: _, others } = space0
		space = Keys.put(spaces1, 0, { grid: { ..grid, ok: False }, temp, tree, near, slo, shi, alo, ahi, cache: $cache, spare, isl, pools, joints: $joints, others })
		Ok({ setup, meshes, step: s.step, hot: $hot, cold: $cold, index, drives, pairs, solv, contacts, scratch, touch: $touch, fresh, asks, kept, past, space })
	}
}

V : Vec3.Vec3

Q : Quat.Quat

ex : V
ex = { x: 1.0, y: 0.0, z: 0.0 }

ey : V
ey = { x: 0.0, y: 1.0, z: 0.0 }

ez : V
ez = { x: 0.0, y: 0.0, z: 1.0 }

zero : V
zero = Vec3.zero

kind_static : U32
kind_static = Bodies.kind_static

kind_kinematic : U32
kind_kinematic = Bodies.kind_kinematic

kind_dynamic : U32
kind_dynamic = Bodies.kind_dynamic

kind_character : U32
kind_character = Bodies.kind_character

## The room of the lists of pairs and points a step: this many for each slot of the world, so
## that a pile that grows after the start does not grow those lists in a later step (a turn of
## the browser checks makes at most 2 allocations). A box that rests on one box and touches one
## at each side has 2 pairs of 4 points of its own. With 4, the debris of the effects world of
## examples/prophunt (96 slots) made a step of about 400 points and the cache of points grew in
## a counted turn (perf-010; the copy check case fxcpu).
points_room : U64
points_room = 8

## The list with room for n items (an allocation only when it has less).
with_room : List(a), U64 -> List(a)
with_room = |list, n| Keys.room(list, n)

## The room of the drive rows and kicks of a step: one a slot, at least 64.
drives_room : U64 -> U64
drives_room = |cap| cap.max(64)

## The work lists of queries with room for the cells of every slot of the world (a query
## result holds a slot once for each cell of the query that holds it).
room_near : CpuWorld.Near, U64 -> CpuWorld.Near
room_near = |near, cap| {
	{ found, radix, counts, stack } = near
	{ found: with_room(found, Broad.cells_room * cap), radix: with_room(radix, Broad.cells_room * cap), counts, stack }
}

# The `Setup` record is in the first batch of a world and in no other. In a world that ran, it
# is the first batch of the next one, as after a load on the same service: that one starts
# empty, with the meshes of the service.
anew : CpuWorld, List(U8) -> CpuWorld
anew = |world, batch|
	if world.step == 0 {
		world
	} else {
		match Wire.next(batch, Wire.first_record) {
			Next(Setup(_), _) => { ..CpuWorld.new([]), meshes: { made: world.meshes.made, loaded: [], leaving: 0, past: False } }
			_ => world
		}
	}

## The world after the `Correct` record of its batch, if there is one: the steps that it runs
## again append their results.
after_correct : CpuWorld, List(U8), { step : U64, epoch : U32 }, Wire.Writer -> (CpuWorld, Wire.Writer)
after_correct = |world, batch, head, out|
	match correction(batch) {
		Ok(c) => CpuWorld.again(world, batch.sublist({ start: c.at, len: c.len }), c.step, head.step, head.epoch, out)
		Err(_) => (world, out)
	}

## One step without parts. It names no code of the parts, so a game that runs its physics only
## in place does not hold that code.
step_here : CpuWorld, List(U8), U64, U32, Bool, Wire.Writer -> (CpuWorld, Wire.Writer)
step_here = |world, batch, n, epoch, replay, out| {
	(w1, ticket) = open_world(world, batch, n, replay)
	finish(meet_here(w1), out, n, epoch, replay, ticket)
}

## The phases of a step before the narrow phase: the world with their lists, and the snapshot
## ticket of the batch.
open_world : CpuWorld, List(U8), U64, Bool -> (CpuWorld, U32)
open_world = |world, batch, n, replay| {
	{ setup: setup0, meshes: meshes0, step: _, hot: hot0, cold: cold0, index: index0, drives: drives0, pairs: pairs0, solv: solv0, contacts: contacts0, scratch: scratch0, touch, fresh: fresh0, asks: asks0, kept: kept0, past: past0, space: spaces0 } = world
	(space0, spaces1) = take_space(spaces0)
	{ rows: rows0, keys: keys0, radix: radix0, counts: counts0, cuts, kicks: kicks0 } = drives0
	{ grid: grid0, temp: temp0, tree: tree0, near: near0, slo: slo0, shi: shi0, alo, ahi, cache, spare, isl, pools: pools0, joints: joints0, others: others0 } = space0
	# The work lists get room from the capacity of the world (from step 2 on, after the Setup
	# record), so that a later step with more bodies, pairs or drives grows none.
	cap0 = hot0.flags.len()
	near0r = room_near(near0, cap0)
	rows0r = with_room(rows0.clear(), drives_room(cap0))
	kicks0r = with_room(kicks0.clear(), drives_room(cap0))
	asks0r = with_room(asks0.clear(), setup0.asks_cap.to_u64())
	(read, near1, joints) = read_batch({ setup: setup0, hot: hot0, cold: cold0, index: index0, rows: rows0r, kicks: kicks0r, solv: solv0, kept: kept0, past: past0, asks: asks0r, meshes: Mesh.drop_before(meshes0, n - n.min(setup0.history.to_u64())) }, grid0, near0r, joints0, batch, n, replay)
	{ setup, meshes, hot: hot1, cold: cold1, index: index1, rows, kicks, solv, kept: kept1, past, asks, ticket } = read
	dt = setup.step_ns.to_f32() / 1000000000.0
	lock = setup.dims == D2
	was_dirty = index1.dirty
	index = reindex(index1, hot1.flags, cold1.kind)
	alive = index.alive
	(tree, slo, shi) =
		if was_dirty {
			statics_tree(tree0, slo0, shi0, index.statics, hot1, cold1, meshes, dt)
		} else {
			(tree0, slo0, shi0)
		}
	(keys, radix, counts) = sort_drives(rows, keys0, radix0, counts0)
	(hot1p, temp1) =
		if index.chars.is_empty() {
			(hot1, temp0)
		} else {
			placed = platforms(hot1, cold1, index.moving, rows, keys, meshes, dt)
			(placed, Broad.build(temp0, index.moving, placed.lo, placed.hi, Collide.margin))
		}
	ch = characters({ hot: hot1p, cold: cold1, scratch: scratch0, near: near1, others: others0 }, { grid: temp1, tree, chars: index.chars }, alive, rows, keys, meshes, setup.gravity, dt, lock)
	{ hot: hot2, cold: cold2, scratch, near: near2, others } = ch
	(hot2w, cold2w) = wake_joined(hot2, cold2, joints, rows)
	hot3 = prepare(hot2w, cold2w, alive, rows, keys, meshes, setup.gravity, dt, lock)
	grid2 = Broad.build(grid0, index.moving, hot3.lo, hot3.hi, Collide.margin)
	(pairs0a, near3) = pair_keys(pairs0, near2, grid2, tree, index.moving, hot3)
	pairs1 = Joints.filter(joints, pairs0a)
	kept = keep_batch(kept1, n, batch)
	room = points_room * hot3.flags.len()
	contacts = with_room(contacts0.clear(), room)
	fresh = with_room(fresh0.clear(), room)
	drives = { rows, keys, radix, counts, cuts, kicks }
	space = { grid: grid2, temp: temp1, tree, near: near3, slo, shi, alo, ahi, cache, spare, isl, pools: pools0, joints, others }
	({ setup, meshes, step: n, hot: hot3, cold: cold2w, index, drives, pairs: pairs1, solv, contacts, scratch, touch, fresh, asks, kept, past, space: Keys.put(spaces1, 0, space) }, ticket)
}

## The parts of the narrow phase: none below `forks.pairs` pair keys.
split_narrow : CpuWorld, CpuWorld.Forks -> (CpuWorld, List(List(U8)))
split_narrow = |world, forks| {
	if world.pairs.len() < forks.pairs {
		return (world, [])
	}
	{ setup, meshes, step, hot, cold, index, drives, pairs, solv, contacts, scratch, touch, fresh, asks, kept, past, space: spaces0 } = world
	(space0, spaces1) = take_space(spaces0)
	{ grid, temp, tree, near, slo, shi, alo, ahi, cache, spare, isl, pools: { narrow, solve, spare: lists, work }, joints, others } = space0
	(parts, lists2) = Narrow.parts(narrow, lists, pairs, hot, cold, meshes, setup.step_ns.to_f32() / 1000000000.0, forks.narrow_chunk, forks.most)
	space = { grid, temp, tree, near, slo, shi, alo, ahi, cache, spare, isl, pools: { narrow: [], solve, spare: lists2, work }, joints, others }
	({ setup, meshes, step, hot, cold, index, drives, pairs, solv, contacts, scratch, touch, fresh, asks, kept, past, space: Keys.put(spaces1, 0, space) }, parts)
}

## The narrow phase, the points of the joints, the islands and the solve, in place.
meet_here : CpuWorld -> CpuWorld
meet_here = |world| {
	{ setup, meshes, step, hot: hot0, cold: cold0, index, drives, pairs: pairs0, solv: solv0, contacts: contacts0, scratch: scratch0, touch, fresh: fresh0, asks, kept, past, space: spaces0 } = world
	(space0, spaces1) = take_space(spaces0)
	{ grid, temp, tree, near, slo, shi, alo, ahi, cache, spare, isl: isl0, pools, joints, others } = space0
	dt = setup.step_ns.to_f32() / 1000000000.0
	(hot, cold, (pairs, contacts1, scratch, fresh1)) = Narrow.sweep(hot0, cold0, pairs0, contacts0, scratch0, fresh0, meshes, dt)
	(fresh, contacts2, isl, solv1) = ready(fresh1, touch, contacts1, cache, joints, isl0, solv0, hot, cold, index.alive, dt)
	(solv, contacts) = Solve.solve(solv1, contacts2, isl.order, setup.dims == D2)
	space = { grid, temp, tree, near, slo, shi, alo, ahi, cache, spare, isl, pools, joints, others }
	{ setup, meshes, step, hot, cold, index, drives, pairs, solv, contacts, scratch, touch, fresh, asks, kept, past, space: Keys.put(spaces1, 0, space) }
}

## Between the narrow phase and the solve: the touches, the points with the impulses of the step
## before and those of the joints, the islands, and the bodies of the solver.
ready : List(CpuWorld.Touch), List(CpuWorld.Touch), List(CpuWorld.Contact), List(CpuWorld.Cached), Joints.Table, Islands.Work, List(CpuWorld.Solv), Bodies.Hot, Bodies.Cold, List(U32), F32 -> (List(CpuWorld.Touch), List(CpuWorld.Contact), Islands.Work, List(CpuWorld.Solv))
ready = |fresh, touch, contacts, cache, joints, isl, solv, hot, cold, alive, dt| {
	warmed = Joints.points(warm(contacts, cache, cold.gen), joints, hot, cold, dt)
	(carry(fresh, touch, hot.flags, cold.gen), warmed, islands_of(isl, warmed, hot.flags, cold.kind), build_solv(solv, hot, cold, alive))
}

## The narrow phase (in place with no answer, else the answers merged in part order), the
## cache match, the islands; then the solve in place (no part), or the parts of the solve.
narrow_world : CpuWorld, List(List(U8)), CpuWorld.Forks -> (CpuWorld, List(List(U8)))
narrow_world = |world, answers, forks| {
	{ setup, meshes, step, hot: hot3, cold: cold2, index, drives, pairs: pairs1, solv: solv1, contacts: contacts0, scratch: scratch0, touch, fresh: fresh0, asks, kept, past, space: spaces0 } = world
	(space0, spaces1) = take_space(spaces0)
	{ grid, temp, tree, near, slo, shi, alo, ahi, cache, spare, isl: isl0, pools: pools0, joints, others } = space0
	{ narrow: npool0, solve: spool0, spare: spare0, work: work0 } = pools0
	dt = setup.step_ns.to_f32() / 1000000000.0
	lock = setup.dims == D2
	(hot4, cold3, swept) = narrow_of(hot3, cold2, pairs1, contacts0, scratch0, fresh0, meshes, dt, answers)
	(pairs, contacts1, scratch, fresh1) = swept
	(fresh, warmed, isl, solv2) = ready(fresh1, touch, contacts1, cache, joints, isl0, solv1, hot4, cold3, index.alive, dt)
	# The answers of the narrow parts hold the next narrow parts.
	npool = if (answers.is_empty()) npool0 else answers
	(parts0, work, spool1, extra) =
		if warmed.len() < forks.points {
			([], work0, spool0, spare0)
		} else {
			(ps, sp, w2) = Solve.parts(spool0, spare0, work0, solv2, warmed, isl.order, isl.roots, lock, forks.solve_chunk, forks.most)
			(ps, w2, [], sp)
		}
	(parts, spool) = if (parts0.len() < 2) ([], if (parts0.is_empty()) spool1 else parts0) else (parts0, spool1)
	(solv3, contacts2) = if (parts.is_empty()) Solve.solve(solv2, warmed, isl.order, lock) else (solv2, warmed)
	space = { grid, temp, tree, near, slo, shi, alo, ahi, cache, spare, isl, pools: { narrow: npool, solve: spool, spare: extra, work }, joints, others }
	({ setup, meshes, step, hot: hot4, cold: cold3, index, drives, pairs, solv: solv3, contacts: contacts2, scratch, touch, fresh, asks, kept, past, space: Keys.put(spaces1, 0, space) }, parts)
}

## The velocities and impulses from the answers of the solve parts, in part order.
solve_world : CpuWorld, List(List(U8)) -> CpuWorld
solve_world = |world, answers| {
	{ setup, meshes, step, hot, cold, index, drives, pairs, solv: solv0, contacts: contacts0, scratch, touch, fresh, asks, kept, past, space: spaces0 } = world
	var $solv = solv0
	var $contacts = contacts0
	for a in answers {
		(s1, c1) = Solve.merge($solv, $contacts, hot.flags, cold.kind, a)
		$solv = s1
		$contacts = c1
	}
	# The answers of the solve parts hold the next solve parts.
	(space0, spaces1) = take_space(spaces0)
	{ grid, temp, tree, near, slo, shi, alo, ahi, cache, spare, isl, pools: { narrow, solve: _, spare: lists, work }, joints, others } = space0
	space = { grid, temp, tree, near, slo, shi, alo, ahi, cache, spare, isl, pools: { narrow, solve: answers, spare: lists, work }, joints, others }
	{ setup, meshes, step, hot, cold, index, drives, pairs, solv: $solv, contacts: $contacts, scratch, touch, fresh, asks, kept, past, space: Keys.put(spaces1, 0, space) }
}

## The narrow phase: in place with no answer, else the answers merged in part order.
narrow_of : Bodies.Hot, Bodies.Cold, List(U64), List(CpuWorld.Contact), List(Collide.Contact), List(CpuWorld.Touch), Mesh.Table, F32, List(List(U8)) -> (Bodies.Hot, Bodies.Cold, (List(U64), List(CpuWorld.Contact), List(Collide.Contact), List(CpuWorld.Touch)))
narrow_of = |hot, cold, pairs, contacts, scratch, fresh, meshes, dt, answers| {
	if answers.is_empty() {
		return Narrow.sweep(hot, cold, pairs, contacts, scratch, fresh, meshes, dt)
	}
	{ p, q, v, w, lo, hi, flags: flags0, layer, mask } = hot
	{ gen, kind, shape, material, inv_m, inv_i, still: still0, air, fall, walk } = cold
	var $m = { flags: flags0, still: still0, contacts, scratch, fresh }
	for a in answers {
		$m = Narrow.merge($m, gen, a)
	}
	{ flags, still, contacts: contacts2, scratch: scratch2, fresh: fresh2 } = $m
	({ p, q, v, w, lo, hi, flags, layer, mask }, { gen, kind, shape, material, inv_m, inv_i, still, air, fall, walk }, (pairs, contacts2, scratch2, fresh2))
}

## The end of a step after the solve: the contact cache, velocities, bullets, positions, sleep;
## then the result (poses, events, answers), the pose history and the snapshot.
finish : CpuWorld, Wire.Writer, U64, U32, Bool, U32 -> (CpuWorld, Wire.Writer)
finish = |world, out, n, epoch, replay, ticket| {
	{ setup, meshes, step: _, hot: hot4, cold: cold3, index, drives: drives0, pairs, solv, contacts, scratch, touch, fresh: fresh2, asks, kept, past: past1, space: spaces0 } = world
	(space0, spaces1) = take_space(spaces0)
	{ rows, keys, radix, counts, cuts: cuts0, kicks } = drives0
	{ grid, temp: temp1, tree, near: near2, slo, shi, alo: alo0, ahi: ahi0, cache: cache0, spare: spare0, isl: isl1, pools, joints: joints0, others } = space0
	dt = setup.step_ns.to_f32() / 1000000000.0
	alive = index.alive
	first = Joints.contacts_in(contacts)
	joints1 = Joints.keep(joints0, contacts, first)
	(cache1, spare1) = keep_cache(cache0, spare0, contacts, first, hot4.flags, cold3)
	# Before the bodies move, because a contact has its arms from the poses of the narrow phase.
	fresh3 = sorted(impulses(fresh2, contacts, hot4.p))
	hot5 = take_velocities(hot4, cold3.kind, alive, solv)
	(cuts, near3) = bullets(hot5, cold3, alive, with_room(cuts0.clear(), hot5.flags.len()), near2, grid, tree, meshes, joints1, dt)
	(hot6a, cold4a) = integrate(hot5, cold3, alive, rows, keys, cuts, dt)
	(hot6, cold4, isl2) = sleep_islands(hot6a, cold4a, alive, isl1)
	hash = if (Hash.due(n, setup.hash_every)) hash_of(hot6, cold4.gen, alive) else 0
	o1 = write_poses(out.begin(n, epoch, hash), hot6, cold4, alive, setup.out)
	(o1b, joints, broken) = break_joints(o1, joints1, contacts, first, setup.events_cap.to_u64())
	o2 = write_events(o1b, touch, fresh3, broken, setup.events_cap.to_u64())
	answered = write_answers(o2, asks, { hot: hot6, cold: cold4, index, past: past1, meshes }, { temp: temp1, tree, near: near3, alo: alo0, ahi: ahi0 })
	{ out: o3, temp: temp2, near: near4, alo, ahi } = answered
	past2 = keep_poses(past1, n, hot6, cold4, alive)
	drives = { rows, keys, radix, counts, cuts, kicks }
	space = { grid, temp: temp2, tree, near: near4, slo, shi, alo, ahi, cache: cache1, spare: spare1, isl: isl2, pools, joints, others }
	world2 = { setup, meshes, step: n, hot: hot6, cold: cold4, index, drives, pairs, solv, contacts, scratch, touch: fresh3, fresh: touch, asks, kept, past: past2, space: Keys.put(spaces1, 0, space) }
	if ticket != 0 and !replay {
		snap = CpuWorld.snapshot(world2)
		(world2, o3.snapshot(ticket, snap).end())
	} else {
		(world2, o3.end())
	}
}

## A dynamic body slower than this (squared, m/s and rad/s) for `sleep_steps` steps sleeps.
slow : F32
slow = 0.0025

sleep_steps : U32
sleep_steps = 60


no_solv : CpuWorld.Solv
no_solv = Solve.no_solv

no_contact : CpuWorld.Contact
no_contact = Narrow.no_contact

no_row : Bodies.Drive
no_row = { slot: 0xFFFFFFFF, drive: Push({ fx: 0.0, fy: 0.0, fz: 0.0 }) }

pose_at : Bodies.Hot, U64 -> Phys.Pose
pose_at = |hot, i| Bodies.pose_of(hot.p.get(i) ?? zero, hot.q.get(i) ?? Quat.identity)

velocity_at : Bodies.Hot, U64 -> Phys.Velocity
velocity_at = |hot, i| Bodies.velocity_of(hot.v.get(i) ?? zero, hot.w.get(i) ?? zero)

indices_u32 : U64 -> List(U32)
indices_u32 = |n| List.repeat(0, n).map_with_index(|_, i| i.to_u32_wrap())

is_live : List(U8), U64 -> Bool
is_live = |flags, i| Bodies.is_on(flags.get(i) ?? 0, Bodies.live)

## The index after a spawn or a removal; else the same index.
reindex : CpuWorld.Index, List(U8), List(U32) -> CpuWorld.Index
reindex = |index, flags, kind| {
	{ alive, chars, statics, moving, dirty } = index
	if dirty {
		{ alive: a, chars: c, statics: st, moving: mv } = Bodies.index(flags, kind, { alive, chars, statics, moving })
		{ alive: a, chars: c, statics: st, moving: mv, dirty: False }
	} else {
		{ alive, chars, statics, moving, dirty }
	}
}

## The tree of the static bodies. The bounds of each one hold its bounds now and those that
## `prepare` gives it (with the margin and its motion), grown by the margin: so the tree
## holds a static body from its spawn on, until it moves.
## The space of a world, out of its list of one, which keeps the world record small. A world
## record over a size makes the compiler copy the batch of the `Sim` that holds it (perf-010
## W12 S2: nightly-2026-12-16, seen in the copy check).
next_rng : U64 -> U64
next_rng = |x| x.times_wrap(6364136223846793005).plus_wrap(1442695040888963407)

no_pools : CpuWorld.Pools
no_pools = { narrow: [], solve: [], spare: [], work: Solve.work }

take_space : List(CpuWorld.Space) -> (CpuWorld.Space, List(CpuWorld.Space))
take_space = |spaces| {
	none = { grid: Broad.empty_grid, temp: Broad.empty_grid, tree: Broad.empty_tree, near: { found: [], radix: [], counts: [], stack: [] }, slo: [], shi: [], alo: [], ahi: [], cache: [], spare: [], isl: Islands.empty, pools: no_pools, joints: Joints.none, others: [] }
	match spaces.replace(0, none) {
		Ok({ list, prev }) => (prev, list)
		Err(_) => (none, [none])
	}
}

statics_tree : Broad.Tree, List(V), List(V), List(U32), Bodies.Hot, Bodies.Cold, Mesh.Table, F32 -> (Broad.Tree, List(V), List(V))
statics_tree = |tree, slo, shi, statics, hot, cold, meshes, dt| {
	m = Collide.margin
	var $lo = slo.clear()
	var $hi = shi.clear()
	for s in statics {
		i = s.to_u64()
		(b_lo, b_hi) = Collide.bounds(meshes, cold.shape.get(i) ?? Bodies.no_shape, hot.p.get(i) ?? zero, hot.q.get(i) ?? Quat.identity)
		step = Vec3.scale(hot.v.get(i) ?? zero, dt)
		p_lo = { x: b_lo.x - m + step.x.min(0.0), y: b_lo.y - m + step.y.min(0.0), z: b_lo.z - m + step.z.min(0.0) }
		p_hi = { x: b_hi.x + m + step.x.max(0.0), y: b_hi.y + m + step.y.max(0.0), z: b_hi.z + m + step.z.max(0.0) }
		t_lo = hot.lo.get(i) ?? zero
		t_hi = hot.hi.get(i) ?? zero
		$lo = $lo.append({ x: t_lo.x.min(p_lo.x) - m, y: t_lo.y.min(p_lo.y) - m, z: t_lo.z.min(p_lo.z) - m })
		$hi = $hi.append({ x: t_hi.x.max(p_hi.x) + m, y: t_hi.y.max(p_hi.y) + m, z: t_hi.z.max(p_hi.z) + m })
	}
	(Broad.build_tree(tree, statics, $lo, $hi), $lo, $hi)
}

## The keys (slot << 32 | row) of the drive rows, sorted: the rows of a slot in record order.
sort_drives : List(Bodies.Drive), List(U64), List(U64), List(U64) -> (List(U64), List(U64), List(U64))
sort_drives = |rows, keys, radix, counts| {
	var $keys = with_room(keys.clear(), rows.capacity())
	var $i = 0.U64
	while $i < rows.len() {
		r = rows.get($i) ?? no_row
		$keys = $keys.append(r.slot.to_u64().shl_wrap(32).bitwise_or($i))
		$i = $i + 1
	}
	Keys.sort($keys, radix, counts)
}

key_slot : U64 -> U64
key_slot = |k| k.shr_zf_wrap(32)

key_row : U64 -> U64
key_row = |k| k.bitwise_and(0xFFFFFFFF)

## The first key at or after `at` whose slot is not below `slot`.
seek : List(U64), U64, U64 -> U64
seek = |keys, at, slot| {
	var $at = at
	while $at < keys.len() and key_slot(keys.get($at) ?? 0) < slot {
		$at = $at + 1
	}
	$at
}

## The last of the step drives of a slot that `pick` takes, from key `at` on.
last_drive : List(Bodies.Drive), List(U64), U64, U64, (Phys.Drive -> Bool) -> [None, Some(Phys.Drive)]
last_drive = |rows, keys, at, slot, pick| {
	var $found = None
	var $k = at
	var $more = True
	while $more and $k < keys.len() {
		key = keys.get($k) ?? 0
		if key_slot(key) == slot {
			d = (rows.get(key_row(key)) ?? no_row).drive
			if pick(d) {
				$found = Some(d)
			}
			$k = $k + 1
		} else {
			$more = False
		}
	}
	$found
}

is_move : Phys.Drive -> Bool
is_move = |d|
	match d {
		Move(_) => True
		_ => False
	}

is_aim : Phys.Drive -> Bool
is_aim = |d|
	match d {
		Aim(_) => True
		_ => False
	}

is_place : Phys.Drive -> Bool
is_place = |d|
	match d {
		Place(_) => True
		_ => False
	}

## The sum of the `Push` rows of a slot in record order, from zero.
pushes : List(Bodies.Drive), List(U64), U64, U64 -> V
pushes = |rows, keys, at, slot| {
	var $force = zero
	var $k = at
	var $more = True
	while $more and $k < keys.len() {
		key = keys.get($k) ?? 0
		if key_slot(key) == slot {
			match (rows.get(key_row(key)) ?? no_row).drive {
				Push(f) => {
					$force = Vec3.add($force, { x: f.fx, y: f.fy, z: f.fz })
				}
				_ => {}
			}
			$k = $k + 1
		} else {
			$more = False
		}
	}
	$force
}

## The goal pose of a placed kinematic body.
goal_of : List(Bodies.Drive), List(U64), U64, U64 -> [None, Some((V, Q))]
goal_of = |rows, keys, at, slot|
	match last_drive(rows, keys, at, slot, is_place) {
		Some(Place(pose)) => Some(({ x: pose.x, y: pose.y, z: pose.z }, { x: pose.qx, y: pose.qy, z: pose.qz, w: pose.qw }))
		_ => None
	}

## The last `Correct` record of a batch.
correction : List(U8) -> Try({ step : U64, at : U64, len : U64 }, [NoCorrection])
correction = |batch| {
	var $found = Err(NoCorrection)
	var $at = Wire.first_record
	var $more = True
	while $more {
		match Wire.next(batch, $at) {
			Next(Correct(c), end) => {
				$found = Ok(c)
				$at = end
			}
			Next(_, end) => {
				$at = end
			}
			_ => {
				$more = False
			}
		}
	}
	$found
}

## Wake the sleeping dynamic bodies whose bounds touch these, as their support may be gone.
## The grid holds the bounds of the sleeping bodies (from the step before); without it, a
## scan of `alive`, which may be from before the spawns of this batch: a new body does not
## sleep.
wake_around : List(U8), List(U32), CpuWorld.Near, List(V), List(V), List(U32), Broad.Grid, V, V -> Woken
wake_around = |flags, still, near, lo_of, hi_of, alive, grid, lo0, hi0| {
	m = { x: Collide.margin, y: Collide.margin, z: Collide.margin }
	lo = Vec3.sub(lo0, m)
	hi = Vec3.add(hi0, m)
	(near2, ok) = Broad.gather(near, grid, Broad.empty_tree, False, [], lo, hi)
	var $flags = flags
	var $still = still
	if ok {
		var $prev = Broad.none_found
		for k in near2.found {
			if k != $prev {
				$prev = k
				(f2, s2) = wake_one($flags, $still, lo_of, hi_of, k, lo, hi)
				$flags = f2
				$still = s2
			}
		}
	} else {
		for s in alive {
			(f2, s2) = wake_one($flags, $still, lo_of, hi_of, s.to_u64(), lo, hi)
			$flags = f2
			$still = s2
		}
	}
	{ flags: $flags, still: $still, near: near2 }
}

Woken : { flags : List(U8), still : List(U32), near : CpuWorld.Near }

wake_one : List(U8), List(U32), List(V), List(V), U64, V, V -> (List(U8), List(U32))
wake_one = |flags, still, lo_of, hi_of, i, lo, hi| {
	f = flags.get(i) ?? 0
	if Bodies.is_on(f, Bodies.live) and Bodies.is_on(f, Bodies.asleep) and Broad.touch(lo, hi, lo_of.get(i) ?? zero, hi_of.get(i) ?? zero) {
		(Keys.put(flags, i, Bodies.set_bit(f, Bodies.asleep, False)), Keys.put(still, i, 0))
	} else {
		(flags, still)
	}
}

Read : {
	setup : Wire.Setup,
	hot : Bodies.Hot,
	cold : Bodies.Cold,
	index : CpuWorld.Index,
	rows : List(Bodies.Drive),
	kicks : List(CpuWorld.Kick),
	solv : List(CpuWorld.Solv),
	kept : List({ step : U64, batch : List(U8) }),
	past : List({ step : U64, bodies : List(CpuWorld.Past) }),
	asks : List({ id : U32, ask : Phys.Ask }),
	meshes : Mesh.Table,
}

## Apply the records of a batch. `Setup` sizes the tables (a second one keeps the bodies).
read_batch : Read, Broad.Grid, CpuWorld.Near, Joints.Table, List(U8), U64, Bool -> ({ setup : Wire.Setup, meshes : Mesh.Table, hot : Bodies.Hot, cold : Bodies.Cold, index : CpuWorld.Index, rows : List(Bodies.Drive), kicks : List(CpuWorld.Kick), solv : List(CpuWorld.Solv), kept : List({ step : U64, batch : List(U8) }), past : List({ step : U64, bodies : List(CpuWorld.Past) }), asks : List({ id : U32, ask : Phys.Ask }), ticket : U32 }, CpuWorld.Near, Joints.Table)
read_batch = |r, grid, near0, joints0, batch, n, replay| {
	{ setup: setup0, hot: hot0, cold: cold0, index: index0, rows: rows0, kicks: kicks0, solv: solv0, kept: kept0, past: past0, asks: asks0, meshes: meshes0 } = r
	{ alive: alive0, chars, statics, moving, dirty: dirty0 } = index0
	var $near = near0
	var $joints = joints0
	var $grid_ok = grid.ok
	var $setup = setup0
	var $meshes = meshes0
	var $hot = hot0
	var $cold = cold0
	var $alive = alive0
	var $dirty = dirty0
	var $rows = rows0
	var $solv = solv0
	var $kept = kept0
	var $past = past0
	var $asks = asks0
	var $ticket = 0.U32
	# Kicks come after the other records, so a `Place` of the same step does not stop them. The
	# list of the world keeps its room from step to step.
	var $kicks = kicks0
	var $at = Wire.first_record
	var $more = True
	while $more {
		match Wire.next(batch, $at) {
			Next(record, end) => {
				$at = end
				match record {
					Setup(s) => {
						$setup = s
						$joints = Joints.sized($joints, s.joints_cap.to_u64())
						$meshes = Mesh.sized($meshes, s.geometry_cap.to_u64())
						cap = s.capacity.to_u64()
						if $hot.flags.len() != cap {
							$hot = Bodies.sized_hot(cap)
							$cold = Bodies.sized_cold(cap)
							$alive = $alive.clear()
							$dirty = True
							$grid_ok = False
							# The extra body is at rest. It stands for the world in a joint with `World`.
							$solv = List.repeat(no_solv, cap + 1)
							$joints = Joints.sized(Joints.none, s.joints_cap.to_u64())
						}
						rows = s.history.to_u64()
						if $kept.len() != rows {
							$kept = List.repeat({ step: 0, batch: [] }, rows)
							$past = List.repeat({ step: 0, bodies: [] }, rows)
						}
					}
					Spawn(s) => {
						slot = s.slot.to_u64()
						if slot < $hot.flags.len() {
							(h, c) = Bodies.spawn($hot, $cold, $meshes, slot, s.spec, s.gen, $setup.dims == D2)
							$hot = h
							$cold = c
							$rows = forget($rows, s.slot)
							$dirty = True
							(h2, c2, js) = leave($hot, $cold, $joints, s.slot)
							$hot = h2
							$cold = c2
							$joints = js
						}
					}
					Remove(x) => {
						i = x.slot.to_u64()
						{ p, q, v, w, lo, hi, flags, layer, mask } = $hot
						{ gen, kind, shape, material, inv_m, inv_i, still, air, fall, walk } = $cold
						f = flags.get(i) ?? 0
						gone = Bodies.is_on(f, Bodies.live) and (gen.get(i) ?? 0) == x.gen
						if gone {
							now_grid = if ($grid_ok) grid else Broad.empty_grid
							woken = wake_around(Keys.put(flags, i, Bodies.set_bit(f, Bodies.live, False)), still, $near, lo, hi, $alive, now_grid, lo.get(i) ?? zero, hi.get(i) ?? zero)
							{ flags: flags2, still: still2, near: near2 } = woken
							$near = near2
							$hot = { p, q, v, w, lo, hi, flags: flags2, layer, mask }
							$cold = { gen, kind, shape, material, inv_m, inv_i, still: still2, air, fall, walk }
							$dirty = True
						} else {
							$hot = { p, q, v, w, lo, hi, flags, layer, mask }
							$cold = { gen, kind, shape, material, inv_m, inv_i, still, air, fall, walk }
						}
						if gone {
							(h2, c2, js) = leave($hot, $cold, $joints, x.slot)
							$hot = h2
							$cold = c2
							$joints = js
						}
					}
					Drive(d) => {
						i = d.slot.to_u64()
						if is_live($hot.flags, i) and ($cold.gen.get(i) ?? 0) == d.gen {
							match d.drive {
								Kick(_) => {
									$kicks = $kicks.append(d)
								}
								_ => {
									now_grid = if ($grid_ok) grid else Broad.empty_grid
									(h, c, rs, nr, moved) = drive($hot, $cold, $rows, $near, $alive, now_grid, i, d.drive, $meshes)
									$hot = h
									$cold = c
									$rows = rs
									$near = nr
									$dirty = $dirty or moved
								}
							}
						}
					}
					Ask(a) => {
						if $asks.len() < $setup.asks_cap.to_u64() {
							$asks = $asks.append(a)
						}
					}
					Snapshot(ticket) => {
						if !replay {
							$ticket = ticket
						}
					}
					Correct(_) => {}
					Load(l) => {
						now_grid = if ($grid_ok) grid else Broad.empty_grid
						(h, c, nr) = wake_on($hot, $cold, $near, $alive, now_grid, l.geometry.slot())
						$hot = h
						$cold = c
						$near = nr
						# A replayed step uses the geometry that its first run loaded.
						again = if (replay) Mesh.revive($meshes, l.geometry) else Err(Missing)
						$meshes =
							match again {
								Ok(m) => m
								Err(_) => Mesh.load($meshes, l.geometry, l.what, batch, l.at, l.len)
							}
						$dirty = True
					}
					Unload(g) => {
						now_grid = if ($grid_ok) grid else Broad.empty_grid
						(h, c, nr) = wake_on($hot, $cold, $near, $alive, now_grid, g.slot())
						$hot = h
						$cold = c
						$near = nr
						$meshes = Mesh.unload($meshes, g, n)
						$dirty = True
					}
					Join(_) | Unjoin(_) | Steer(_) => {
						(h, c, js) = joint_record($hot, $cold, $joints, record)
						$hot = h
						$cold = c
						$joints = js
					}
					Unknown(_) => {}
				}
			}
			_ => {
				$more = False
			}
		}
	}
	for d in $kicks {
		i = d.slot.to_u64()
		if is_live($hot.flags, i) and ($cold.gen.get(i) ?? 0) == d.gen {
			now_grid = if ($grid_ok) grid else Broad.empty_grid
			(h, c, rs, nr, moved) = drive($hot, $cold, $rows, $near, $alive, now_grid, i, d.drive, $meshes)
			$hot = h
			$cold = c
			$rows = rs
			$near = nr
			$dirty = $dirty or moved
		}
	}
	({ setup: $setup, meshes: $meshes, hot: $hot, cold: $cold, index: { alive: $alive, chars, statics, moving, dirty: $dirty }, rows: $rows, kicks: $kicks, solv: $solv, kept: $kept, past: $past, asks: $asks, ticket: $ticket }, $near, $joints)
}

## Wakes body i, when it is a sleeping dynamic body.
wake_body : List(U8), List(U32), U64 -> (List(U8), List(U32))
wake_body = |flags, still, i| {
	f = flags.get(i) ?? 0
	if Bodies.is_on(f, Bodies.live) and Bodies.is_on(f, Bodies.asleep) {
		(Keys.put(flags, i, Bodies.set_bit(f, Bodies.asleep, False)), Keys.put(still, i, 0))
	} else {
		(flags, still)
	}
}

wake_pair : List(U8), List(U32), [None, Some(Joints.Joint)] -> (List(U8), List(U32))
wake_pair = |flags, still, joint|
	match joint {
		Some(j) => {
			(f, s) = wake_body(flags, still, j.spec.a.slot().to_u64())
			wake_body(f, s, Joints.other(j.spec, f.len()))
		}
		None => (flags, still)
	}

## The joint `made` goes into a slot in place of the one that is there. The bodies of both wake.
rejoin : Bodies.Hot, Bodies.Cold, Joints.Table, U32, [None, Some(Joints.Joint)] -> (Bodies.Hot, Bodies.Cold, Joints.Table)
rejoin = |hot, cold, joints, slot, made| {
	{ p, q, v, w, lo, hi, flags: flags0, layer, mask } = hot
	{ gen, kind, shape, material, inv_m, inv_i, still: still0, air, fall, walk } = cold
	(flags1, still1) = wake_pair(flags0, still0, Joints.get(joints, slot))
	(flags, still) = wake_pair(flags1, still1, made)
	({ p, q, v, w, lo, hi, flags, layer, mask }, { gen, kind, shape, material, inv_m, inv_i, still, air, fall, walk }, Joints.put(joints, slot, made))
}

## The handle names a live body.
## An edit of this file can make nightly-2026-12-16 crash on examples/cloth. Build that example
## after each edit (reports/E7.md of the design folder).
is_here : Bodies.Hot, Bodies.Cold, Phys.Body -> Bool
is_here = |hot, cold, b| is_live(hot.flags, b.slot().to_u64()) and (cold.gen.get(b.slot().to_u64()) ?? 0) == b.gen()

## A `Join`, `Unjoin` or `Steer` record. The last two do nothing with a stale handle.
joint_record : Bodies.Hot, Bodies.Cold, Joints.Table, Wire.Record -> (Bodies.Hot, Bodies.Cold, Joints.Table)
joint_record = |hot, cold, joints, record| {
	change =
		match record {
			Join(j) => {
				both =
					is_here(hot, cold, j.spec.a) and (
						match j.spec.b {
							To(b) => is_here(hot, cold, b)
							World => True
						}
					)
				To(j.joint.slot(), if (both) Some(Joints.new(j.spec, j.joint.gen())) else None)
			}
			Unjoin(j) => if (Joints.named(joints, j) == None) Same else To(j.slot(), None)
			Steer(st) =>
				match Joints.named(joints, st.joint) {
					Some(j) => To(st.joint.slot(), Some(Joints.steered(j, st.motor)))
					None => Same
				}
			_ => Same
		}
	match change {
		To(slot, made) => rejoin(hot, cold, joints, slot, made)
		Same => (hot, cold, joints)
	}
}

## Removes the joints of a body that is removed, and wakes the bodies at their other ends.
leave : Bodies.Hot, Bodies.Cold, Joints.Table, U32 -> (Bodies.Hot, Bodies.Cold, Joints.Table)
leave = |hot, cold, joints, slot| {
	var $hot = hot
	var $cold = cold
	var $joints = joints
	var $k = 0.U32
	while $joints.count > 0 and $k.to_u64() < $joints.list.len() {
		match Joints.get($joints, $k) {
			Some(j) =>
				if j.spec.a.slot() == slot or Joints.other(j.spec, $hot.flags.len()) == slot.to_u64() {
					(h, c, js) = rejoin($hot, $cold, $joints, $k, None)
					$hot = h
					$cold = c
					$joints = js
				}
			None => {}
		}
		$k = $k + 1
	}
	($hot, $cold, $joints)
}

## Joined bodies are awake together. A body that moves wakes the bodies at the other ends of its
## joints, and those wake the next ones. A kinematic body counts as moving when it has a velocity
## from the step before or a drive (`rows`) in this step.
wake_joined : Bodies.Hot, Bodies.Cold, Joints.Table, List(Bodies.Drive) -> (Bodies.Hot, Bodies.Cold)
wake_joined = |hot, cold, joints, rows| {
	if joints.count == 0 {
		return (hot, cold)
	}
	{ p, q, v, w, lo, hi, flags: flags0, layer, mask } = hot
	{ gen, kind, shape, material, inv_m, inv_i, still: still0, air, fall, walk } = cold
	var $flags = flags0
	var $still = still0
	is_moving = |i| (kind.get(i) ?? 0) == kind_dynamic or (v.get(i) ?? zero) != zero or (w.get(i) ?? zero) != zero or rows.any(|r| r.slot.to_u64() == i)
	var $again = True
	while $again {
		$again = False
		for x in joints.list {
			match x {
				Some(j) => {
					a = j.spec.a.slot().to_u64()
					b = Joints.other(j.spec, $flags.len())
					rests_a = Bodies.is_on($flags.get(a) ?? 0, Bodies.asleep)
					rests_b = Bodies.is_on($flags.get(b) ?? 0, Bodies.asleep)
					(rests, other) = if (rests_a) (a, b) else (b, a)
					if rests_a != rests_b and is_live($flags, other) and is_moving(other) {
						(f, st) = wake_body($flags, $still, rests)
						$flags = f
						$still = st
						$again = True
					}
				}
				None => {}
			}
		}
	}
	({ p, q, v, w, lo, hi, flags: $flags, layer, mask }, { gen, kind, shape, material, inv_m, inv_i, still: $still, air, fall, walk })
}

## Wakes the bodies that touch a body with the geometry of this slot, before the geometry is
## removed or replaced.
wake_on : Bodies.Hot, Bodies.Cold, CpuWorld.Near, List(U32), Broad.Grid, U32 -> (Bodies.Hot, Bodies.Cold, CpuWorld.Near)
wake_on = |hot, cold, near, alive, grid, slot| {
	{ p, q, v, w, lo, hi, flags: flags0, layer, mask } = hot
	{ gen, kind, shape, material, inv_m, inv_i, still: still0, air, fall, walk } = cold
	var $woken = { flags: flags0, still: still0, near }
	for s in alive {
		i = s.to_u64()
		match shape.get(i) ?? Bodies.no_shape {
			Loaded(g) =>
				if g.slot() == slot {
					$woken = wake_around($woken.flags, $woken.still, $woken.near, lo, hi, alive, grid, lo.get(i) ?? zero, hi.get(i) ?? zero)
				}
			_ => {}
		}
	}
	{ flags, still, near: near2 } = $woken
	({ p, q, v, w, lo, hi, flags, layer, mask }, { gen, kind, shape, material, inv_m, inv_i, still, air, fall, walk }, near2)
}

## A spawn ends the drives of the body that was in the slot before.
forget : List(Bodies.Drive), U32 -> List(Bodies.Drive)
forget = |rows, slot| {
	var $rows = rows
	var $i = 0.U64
	while $i < $rows.len() {
		r = $rows.get($i) ?? no_row
		if r.slot == slot {
			$rows = Keys.put($rows, $i, no_row)
		}
		$i = $i + 1
	}
	$rows
}

## One drive on live body i. A dynamic body wakes. `Push`, `Aim`, `Move` and the `Place` of a
## kinematic body are rows for the step; `Kick` and other `Place` drives act now. `moved`: a
## static body moved, so the static tree is made again.
drive : Bodies.Hot, Bodies.Cold, List(Bodies.Drive), CpuWorld.Near, List(U32), Broad.Grid, U64, Phys.Drive, Mesh.Table -> (Bodies.Hot, Bodies.Cold, List(Bodies.Drive), CpuWorld.Near, Bool)
drive = |hot, cold, rows, near, alive, grid, i, what, meshes| {
	{ p, q, v, w, lo, hi, flags: flags0, layer, mask } = hot
	{ gen, kind, shape, material, inv_m, inv_i, still: still0, air, fall, walk } = cold
	k = kind.get(i) ?? 0
	f0 = flags0.get(i) ?? 0
	(flags, still) =
		if k == kind_dynamic {
			(Keys.put(flags0, i, Bodies.set_bit(f0, Bodies.asleep, False)), Keys.put(still0, i, 0))
		} else {
			(flags0, still0)
		}
	row = { slot: i.to_u32_wrap(), drive: what }
	match what {
		Push(_) | Aim(_) | Move(_) => ({ p, q, v, w, lo, hi, flags, layer, mask }, { gen, kind, shape, material, inv_m, inv_i, still, air, fall, walk }, rows.append(row), near, False)
		Kick(x) => {
			v0 = v.get(i) ?? zero
			v1 = Vec3.add(v0, Vec3.scale({ x: x.ix, y: x.iy, z: x.iz }, inv_m.get(i) ?? 0.0))
			({ p, q, v: Keys.put(v, i, v1), w, lo, hi, flags, layer, mask }, { gen, kind, shape, material, inv_m, inv_i, still, air, fall, walk }, rows, near, False)
		}
		Place(pose) =>
			if k == kind_kinematic {
				({ p, q, v, w, lo, hi, flags, layer, mask }, { gen, kind, shape, material, inv_m, inv_i, still, air, fall, walk }, rows.append(row), near, False)
			} else {
				at_p = { x: pose.x, y: pose.y, z: pose.z }
				at_q = { x: pose.qx, y: pose.qy, z: pose.qz, w: pose.qw }
				s = shape.get(i) ?? Bodies.no_shape
				old_lo = lo.get(i) ?? zero
				old_hi = hi.get(i) ?? zero
				(l, h) = Collide.bounds(meshes, s, at_p, at_q)
				lo2 = Keys.put(lo, i, l)
				hi2 = Keys.put(hi, i, h)
				woken = wake_around(flags, still, near, lo2, hi2, alive, grid, old_lo, old_hi)
				{ flags: flags2, still: still2, near: near2 } = woken
				if Bodies.is_mesh(s) and k == kind_static {
					# A mesh moves only as a static body: at once.
					({ p: Keys.put(p, i, at_p), q: Keys.put(q, i, at_q), v, w, lo: lo2, hi: hi2, flags: flags2, layer, mask }, { gen, kind, shape, material, inv_m, inv_i, still: still2, air, fall, walk }, rows, near2, True)
				} else {
					fall2 = if (k == kind_character) Keys.put(fall, i, zero) else fall
					({ p: Keys.put(p, i, at_p), q: Keys.put(q, i, at_q), v: Keys.put(v, i, zero), w: Keys.put(w, i, zero), lo: lo2, hi: hi2, flags: flags2, layer, mask }, { gen, kind, shape, material, inv_m, inv_i, still: still2, air, fall: fall2, walk }, rows, near2, k == kind_static)
				}
			}
	}
}

## The radius that a body cannot pass in one move: for steps of characters and bullets.
thin : Phys.Shape -> F32
thin = |s|
	match s {
		Sphere(x) => x.r
		Capsule(c) => c.r
		Box(h) => h.hx.min(h.hy).min(h.hz)
		_ => 0.0
	}

## The characters move (`Walker`), one after the other in slot order. The bodies that one may
## touch come from `space`: a grid of the bounds after the records of the batch, the static tree,
## and the characters, which move in this loop.
characters : Moving, Walker.Space, List(U32), List(Bodies.Drive), List(U64), Mesh.Table, V, F32, Bool -> Moving
characters = |state, space, alive, rows, keys, meshes, gravity, dt, lock| {
	{ hot, cold, scratch, near, others } = state
	chars = space.chars
	if chars.is_empty() {
		return { hot, cold, scratch, near, others }
	}
	{ p: p0, q, v: v0, w: w0, lo: lo0, hi: hi0, flags, layer, mask } = hot
	{ gen, kind, shape, material, inv_m, inv_i, still, air: air0, fall: fall0, walk } = cold
	var $p_of = p0
	var $v_of = v0
	var $w_of = w0
	var $lo_of = lo0
	var $hi_of = hi0
	var $air_of = air0
	var $fall_of = fall0
	var $work = { got: scratch, near, others }
	var $at = 0.U64
	for s in chars {
		i = s.to_u64()
		$at = seek(keys, $at, i)
		move =
			match last_drive(rows, keys, $at, i, is_move) {
				Some(Move(m)) => m
				_ => { dx: 0.0, dy: 0.0, dz: 0.0, jump: False }
			}
		start = $p_of.get(i) ?? zero
		who = { i, shape: shape.get(i) ?? Bodies.no_shape, q: q.get(i) ?? Quat.identity, layer: layer.get(i) ?? 0, mask: mask.get(i) ?? 0, walk: walk.get(i) ?? Phys.walk, thin: thin(shape.get(i) ?? Bodies.no_shape) }
		seen = { p: $p_of, q, v: $v_of, w: $w_of, lo: $lo_of, hi: $hi_of, flags, layer, mask, shape, kind }
		was = { p: start, fall: $fall_of.get(i) ?? zero, air: $air_of.get(i) ?? Bodies.no_ground }
		(now, work) = Walker.step(seen, space, alive, meshes, who, was, if (lock) { ..move, dz: 0.0 } else move, gravity.y, dt, $work)
		$work = work
		p = if (lock) { ..now.p, z: start.z } else now.p
		(lo, hi) = Collide.bounds(meshes, who.shape, p, who.q)
		$p_of = Keys.put($p_of, i, p)
		v = Vec3.scale(Vec3.sub(p, start), 1.0 / dt)
		$v_of = Keys.put($v_of, i, if (now.rests) { ..v, y: v.y.max(0.0) } else v)
		$w_of = Keys.put($w_of, i, zero)
		$lo_of = Keys.put($lo_of, i, lo)
		$hi_of = Keys.put($hi_of, i, hi)
		$air_of = Keys.put($air_of, i, now.air)
		$fall_of = Keys.put($fall_of, i, now.fall)
	}
	{
		hot: { p: $p_of, q, v: $v_of, w: $w_of, lo: $lo_of, hi: $hi_of, flags, layer, mask },
		cold: { gen, kind, shape, material, inv_m, inv_i, still, air: $air_of, fall: $fall_of, walk },
		scratch: $work.got,
		near: $work.near,
		others: $work.others,
	}
}

Moving : { hot : Bodies.Hot, cold : Bodies.Cold, scratch : List(Collide.Contact), near : CpuWorld.Near, others : List(Walker.Other) }

## The velocities that move a body from one pose to another in a step.
speeds : V, Quat.Quat, V, Quat.Quat, F32 -> (V, V)
speeds = |from_p, from_q, to_p, to_q, dt| {
	d0 = Quat.mul(to_q, Quat.conjugate(from_q))
	d = if (d0.w < 0.0) { x: -d0.x, y: -d0.y, z: -d0.z, w: -d0.w } else d0
	(Vec3.scale(Vec3.sub(to_p, from_p), 1.0 / dt), Vec3.scale({ x: d.x, y: d.y, z: d.z }, 2.0 / dt))
}

## The kinematic bodies for the step of the characters: the velocity of this step, and bounds
## around the poses at both ends of it.
platforms : Bodies.Hot, Bodies.Cold, List(U32), List(Bodies.Drive), List(U64), Mesh.Table, F32 -> Bodies.Hot
platforms = |hot, cold, moving, rows, keys, meshes, dt| {
	{ p, q, v: v0, w: w0, lo: lo0, hi: hi0, flags, layer, mask } = hot
	var $v_of = v0
	var $w_of = w0
	var $lo_of = lo0
	var $hi_of = hi0
	var $at = 0.U64
	for s in moving {
		i = s.to_u64()
		if (cold.kind.get(i) ?? 0) == kind_kinematic {
			$at = seek(keys, $at, i)
			bp = p.get(i) ?? zero
			bq = q.get(i) ?? Quat.identity
			(goal_p, goal_q) =
				match goal_of(rows, keys, $at, i) {
					Some(goal) => goal
					None => (bp, bq)
				}
			(vk, wk) = if (goal_p == bp and goal_q == bq) (zero, zero) else speeds(bp, bq, goal_p, goal_q, dt)
			shape = cold.shape.get(i) ?? Bodies.no_shape
			(a_lo, a_hi) = Collide.bounds(meshes, shape, bp, bq)
			(b_lo, b_hi) = Collide.bounds(meshes, shape, goal_p, goal_q)
			$v_of = Keys.put($v_of, i, vk)
			$w_of = Keys.put($w_of, i, wk)
			$lo_of = Keys.put($lo_of, i, { x: a_lo.x.min(b_lo.x), y: a_lo.y.min(b_lo.y), z: a_lo.z.min(b_lo.z) })
			$hi_of = Keys.put($hi_of, i, { x: a_hi.x.max(b_hi.x), y: a_hi.y.max(b_hi.y), z: a_hi.z.max(b_hi.z) })
		}
	}
	{ p, q, v: $v_of, w: $w_of, lo: $lo_of, hi: $hi_of, flags, layer, mask }
}

## Velocities from gravity and drives, the velocity of a placed kinematic body, the bounds
## (with the margin and the motion of this step), and `act`.
prepare : Bodies.Hot, Bodies.Cold, List(U32), List(Bodies.Drive), List(U64), Mesh.Table, V, F32, Bool -> Bodies.Hot
prepare = |hot, cold, alive, rows, keys, meshes, gravity, dt, lock| {
	{ p, q, v: v0, w: w0, lo: lo0, hi: hi0, flags: flags0, layer, mask } = hot
	var $v_of = v0
	var $w_of = w0
	var $lo_of = lo0
	var $hi_of = hi0
	var $flags = flags0
	var $at = 0.U64
	for s in alive {
		i = s.to_u64()
		$at = seek(keys, $at, i)
		k = cold.kind.get(i) ?? 0
		f = $flags.get(i) ?? 0
		sleeping = Bodies.is_on(f, Bodies.asleep)
		bp = p.get(i) ?? zero
		bq = q.get(i) ?? Quat.identity
		placed =
			if k == kind_kinematic {
				match goal_of(rows, keys, $at, i) {
					Some((goal_p, goal_q)) => {
						(vk, wk) = speeds(bp, bq, goal_p, goal_q, dt)
						$v_of = $v_of.set(i, vk) ?? []
						$w_of = $w_of.set(i, wk) ?? []
						True
					}
					None => {
						$v_of = $v_of.set(i, zero) ?? []
						$w_of = $w_of.set(i, zero) ?? []
						False
					}
				}
			} else {
				if k == kind_dynamic and !sleeping {
					im = cold.inv_m.get(i) ?? 0.0
					accel = Vec3.add(gravity, Vec3.scale(pushes(rows, keys, $at, i), im))
					v1 = Vec3.add($v_of.get(i) ?? zero, Vec3.scale(accel, dt))
					v2 =
						match last_drive(rows, keys, $at, i, is_aim) {
							Some(Aim(a)) => {
								dv = Vec3.sub({ x: a.vx, y: a.vy, z: a.vz }, v1)
								len = Vec3.length(dv)
								most = a.max_force * dt * im
								Vec3.add(v1, if (len > most and len > 0.0) Vec3.scale(dv, most / len) else dv)
							}
							_ => v1
						}
					$v_of = $v_of.set(i, Solve.locked(v2, lock)) ?? []
					$w_of = $w_of.set(i, Solve.spin_locked($w_of.get(i) ?? zero, lock)) ?? []
				}
				False
			}
		(b_lo, b_hi) = Collide.bounds(meshes, cold.shape.get(i) ?? Bodies.no_shape, bp, bq)
		step = Vec3.scale($v_of.get(i) ?? zero, dt)
		m = Collide.margin
		lo = { x: b_lo.x - m + step.x.min(0.0), y: b_lo.y - m + step.y.min(0.0), z: b_lo.z - m + step.z.min(0.0) }
		hi = { x: b_hi.x + m + step.x.max(0.0), y: b_hi.y + m + step.y.max(0.0), z: b_hi.z + m + step.z.max(0.0) }
		act =
			if k == kind_dynamic {
				!sleeping
			} else if k == kind_character {
				True
			} else if k == kind_kinematic {
				placed
			} else {
				False
			}
		$lo_of = $lo_of.set(i, lo) ?? []
		$hi_of = $hi_of.set(i, hi) ?? []
		$flags = $flags.set(i, Bodies.set_bit(f, Bodies.act, act)) ?? []
	}
	{ p, q, v: $v_of, w: $w_of, lo: $lo_of, hi: $hi_of, flags: $flags, layer, mask }
}

## The sorted keys `a << 32 | b` (a below b, with repeats) of the pairs that the broad phase
## gives: the pairs of the grid of the moving bodies, and each `act` moving body with the
## static bodies of the tree that its bounds touch.
pair_keys : List(U64), CpuWorld.Near, Broad.Grid, Broad.Tree, List(U32), Bodies.Hot -> (List(U64), CpuWorld.Near)
pair_keys = |pairs, near, grid, tree, moving, hot| {
	{ found, radix, counts, stack } = near
	var $keys = Broad.pairs(grid, moving, hot.lo, hot.hi, Collide.margin, with_room(pairs.clear(), points_room * hot.flags.len()))
	var $found = found
	var $stack = stack
	if !tree.nodes.is_empty() {
		for s in moving {
			i = s.to_u64()
			if Bodies.is_on(hot.flags.get(i) ?? 0, Bodies.act) {
				(st, f) = Broad.query_tree(tree, $stack, hot.lo.get(i) ?? zero, hot.hi.get(i) ?? zero, $found.clear())
				for t in f {
					$keys = $keys.append(Broad.key(s, t.to_u32_wrap()))
				}
				$stack = st
				$found = f
			}
		}
	}
	(sorted_keys, radix2, counts2) = Keys.sort($keys, with_room(radix, points_room * hot.flags.len()), counts)
	(sorted_keys, { found: $found, radix: radix2, counts: counts2, stack: $stack })
}

## The touches of the step before whose bodies both rest: no pair of them was tested.
carry : List(CpuWorld.Touch), List(CpuWorld.Touch), List(U8), List(U32) -> List(CpuWorld.Touch)
carry = |fresh, touch, flags, gen| {
	var $fresh = fresh
	for t in touch {
		fa = flags.get(t.a.to_u64()) ?? 0
		fb = flags.get(t.b.to_u64()) ?? 0
		if Bodies.is_on(fa, Bodies.live) and Bodies.is_on(fb, Bodies.live) and (gen.get(t.a.to_u64()) ?? 0) == t.ga and (gen.get(t.b.to_u64()) ?? 0) == t.gb and !Bodies.is_on(fa, Bodies.act) and !Bodies.is_on(fb, Bodies.act) {
			$fresh = $fresh.append({ ..t, first: 0, count: 0, impulse: 0.0, at: zero, normal: zero })
		}
	}
	$fresh
}

## The solver velocities: a moving dynamic body has mass; any other body moves at its own
## velocity, as if it had no end of mass.
build_solv : List(CpuWorld.Solv), Bodies.Hot, Bodies.Cold, List(U32) -> List(CpuWorld.Solv)
build_solv = |solv, hot, cold, alive| {
	var $solv = solv
	for s in alive {
		i = s.to_u64()
		k = cold.kind.get(i) ?? 0
		sleeping = Bodies.is_on(hot.flags.get(i) ?? 0, Bodies.asleep)
		x =
			if k == kind_dynamic and !sleeping {
				{ v: hot.v.get(i) ?? zero, w: hot.w.get(i) ?? zero, inv_m: cold.inv_m.get(i) ?? 0.0, ii: Solve.world_inertia(hot.q.get(i) ?? Quat.identity, cold.inv_i.get(i) ?? zero) }
			} else if k == kind_dynamic {
				no_solv
			} else {
				{ ..no_solv, v: hot.v.get(i) ?? zero, w: hot.w.get(i) ?? zero }
			}
		$solv = $solv.set(i, x) ?? []
	}
	$solv
}

## The contacts with the impulses of the same points in the step before: the same pair key and
## gens and the same point id. The tangent impulse goes onto the tangents of now. Both lists
## are in key order, so one walk matches them.
warm : List(CpuWorld.Contact), List(CpuWorld.Cached), List(U32) -> List(CpuWorld.Contact)
warm = |contacts, cache, gen| {
	var $contacts = contacts
	var $at = 0.U64
	var $k = 0.U64
	while $k < $contacts.len() {
		c = $contacts.get($k) ?? no_contact
		key = c.a.to_u64().shl_wrap(32).bitwise_or(c.b.to_u64())
		while (cache.get($at) ?? no_cached).key < key and $at < cache.len() {
			$at = $at + 1
		}
		ga = gen.get(c.a.to_u64()) ?? 0
		gb = gen.get(c.b.to_u64()) ?? 0
		var $j = $at
		var $more = True
		while $more and $j < cache.len() {
			o = cache.get($j) ?? no_cached
			if o.key != key {
				$more = False
			} else {
				if o.id == c.id and o.ga == ga and o.gb == gb {
					$contacts = $contacts.set($k, { ..c, jn: o.jn, jt1: Vec3.dot(o.jt, c.t1), jt2: Vec3.dot(o.jt, c.t2) }) ?? []
					$more = False
				}
				$j = $j + 1
			}
		}
		$k = $k + 1
	}
	$contacts
}

## The cache of the next step: the points of now with their impulses, and the points of the
## pairs of the cache whose bodies both rest (no pair of them was tested), in key order. A
## point with a character is not kept.
## `count`: the number of points in `contacts` before those of the joints.
## The rows go into `spare` (cleared); the old cache comes back as the next spare.
keep_cache : List(CpuWorld.Cached), List(CpuWorld.Cached), List(CpuWorld.Contact), U64, List(U8), Bodies.Cold -> (List(CpuWorld.Cached), List(CpuWorld.Cached))
keep_cache = |cache, spare, contacts, count, flags, cold| {
	gen = cold.gen
	old = cache
	var $at = 0.U64
	var $k = 0.U64
	var $rows = with_room(spare.clear(), points_room * flags.len())
	while $k < count or $at < old.len() {
		c = contacts.get($k) ?? no_contact
		ckey = if ($k < count) c.a.to_u64().shl_wrap(32).bitwise_or(c.b.to_u64()) else Broad.none_found
		o = old.get($at) ?? no_cached
		okey = if ($at < old.len()) o.key else Broad.none_found
		if okey < ckey {
			a = okey.shr_zf_wrap(32)
			b = okey.bitwise_and(0xFFFFFFFF)
			fa = flags.get(a) ?? 0
			fb = flags.get(b) ?? 0
			if Bodies.is_on(fa, Bodies.live) and Bodies.is_on(fb, Bodies.live) and !Bodies.is_on(fa, Bodies.act) and !Bodies.is_on(fb, Bodies.act) and (gen.get(a) ?? 0) == o.ga and (gen.get(b) ?? 0) == o.gb {
				$rows = $rows.append(o)
			}
			$at = $at + 1
		} else {
			# A pair that was tested: its old points are not carried.
			while $at < old.len() and (old.get($at) ?? no_cached).key == ckey {
				$at = $at + 1
			}
			# No warm start with a character: `Walker` moves it, and its push against a body held
			# by another one would grow from step to step.
			if (cold.kind.get(c.a.to_u64()) ?? 0) != kind_character and (cold.kind.get(c.b.to_u64()) ?? 0) != kind_character {
				jt = Vec3.add(Vec3.scale(c.t1, c.jt1), Vec3.scale(c.t2, c.jt2))
				$rows = $rows.append({ key: ckey, ga: gen.get(c.a.to_u64()) ?? 0, gb: gen.get(c.b.to_u64()) ?? 0, id: c.id, jn: c.jn, jt })
			}
			$k = $k + 1
		}
	}
	($rows, old)
}

no_cached : CpuWorld.Cached
no_cached = { key: Broad.none_found, ga: 0, gb: 0, id: 0, jn: 0.0, jt: zero }

## The solved velocities back into the moving dynamic bodies.
take_velocities : Bodies.Hot, List(U32), List(U32), List(CpuWorld.Solv) -> Bodies.Hot
take_velocities = |hot, kind, alive, solv| {
	{ p, q, v: v0, w: w0, lo, hi, flags, layer, mask } = hot
	var $v_of = v0
	var $w_of = w0
	for s in alive {
		i = s.to_u64()
		if (kind.get(i) ?? 0) == kind_dynamic and !Bodies.is_on(flags.get(i) ?? 0, Bodies.asleep) {
			x = solv.get(i) ?? no_solv
			$v_of = $v_of.set(i, x.v) ?? []
			$w_of = $w_of.set(i, x.w) ?? []
		}
	}
	{ p, q, v: $v_of, w: $w_of, lo, hi, flags, layer, mask }
}

## Continuous collision: a moving `bullet` body that would pass more than half its radius in
## this step casts a sphere of its radius along its motion. It stops at the first body that
## the sphere hits (a cut, in slot order), and loses its speed into that body (`integrate`).
## The bodies on the path come from the grid of this step and the static tree.
bullets : Bodies.Hot, Bodies.Cold, List(U32), List(CpuWorld.Cut), CpuWorld.Near, Broad.Grid, Broad.Tree, Mesh.Table, Joints.Table, F32 -> (List(CpuWorld.Cut), CpuWorld.Near)
bullets = |hot, cold, alive, cuts, near, grid, tree, meshes, joints, dt| {
	var $cuts = cuts
	var $near = near
	for s in alive {
		i = s.to_u64()
		f = hot.flags.get(i) ?? 0
		if Bodies.is_on(f, Bodies.bullet) and (cold.kind.get(i) ?? 0) == kind_dynamic and !Bodies.is_on(f, Bodies.asleep) {
			r = thin(cold.shape.get(i) ?? Bodies.no_shape)
			motion = Vec3.scale(hot.v.get(i) ?? zero, dt)
			len = Vec3.length(motion)
			if len > r * 0.5 {
				from = hot.p.get(i) ?? zero
				dir = Vec3.scale(motion, 1.0 / len)
				shot = { from, dir, r, i, layer: hot.layer.get(i) ?? 0, mask: hot.mask.get(i) ?? 0 }
				end = Vec3.add(from, Vec3.scale(dir, len + r))
				g = r + Collide.margin
				box_lo = { x: from.x.min(end.x) - g, y: from.y.min(end.y) - g, z: from.z.min(end.z) - g }
				box_hi = { x: from.x.max(end.x) + g, y: from.y.max(end.y) + g, z: from.z.max(end.z) + g }
				(near2, ok) = Broad.gather($near, grid, tree, True, [], box_lo, box_hi)
				$near = near2
				var $hit = { best: len, normal: zero }
				if ok {
					var $prev = Broad.none_found
					for k in near2.found {
						if k != $prev {
							$prev = k
							if !Joints.is_apart(joints, i.min(k).shl_wrap(32).bitwise_or(i.max(k))) {
								$hit = cast_one(hot, cold, shot, k, $hit, meshes)
							}
						}
					}
				} else {
					for t in alive {
						k = t.to_u64()
						if !Joints.is_apart(joints, i.min(k).shl_wrap(32).bitwise_or(i.max(k))) {
							$hit = cast_one(hot, cold, shot, k, $hit, meshes)
						}
					}
				}
				if $hit.best < len {
					$cuts = $cuts.append({ slot: s, cut: $hit.best / len, n: $hit.normal })
				}
			}
		}
	}
	($cuts, $near)
}

## The cast of a bullet against body j: the nearer hit.
cast_one : Bodies.Hot, Bodies.Cold, { from : V, dir : V, r : F32, i : U64, layer : U32, mask : U32 }, U64, { best : F32, normal : V }, Mesh.Table -> { best : F32, normal : V }
cast_one = |hot, cold, shot, j, hit, meshes| {
	fo = hot.flags.get(j) ?? 0
	if j != shot.i and Bodies.is_on(fo, Bodies.live) and !Bodies.is_on(fo, Bodies.bullet) and shot.mask.bitwise_and(hot.layer.get(j) ?? 0) != 0 and (hot.mask.get(j) ?? 0).bitwise_and(shot.layer) != 0 {
		match sphere_cast(meshes, cold.shape.get(j) ?? Bodies.no_shape, hot.p.get(j) ?? zero, hot.q.get(j) ?? Quat.identity, shot.from, shot.dir, hit.best, shot.r) {
			Hit(h) => if (h.t < hit.best) { best: h.t, normal: h.normal } else hit
			Miss => hit
		}
	} else {
		hit
	}
}

## A sphere of radius r from `from` along `dir` against body o: a ray against o grown by r.
sphere_cast : Mesh.Table, Phys.Shape, V, Q, V, V, F32, F32 -> Cast.Hit
sphere_cast = |meshes, shape, op, oq, from, dir, len, r| {
	pose = Bodies.pose_of(op, oq)
	match shape {
		Sphere(s) => Cast.ray(Sphere({ r: s.r + r }), pose, from, dir, len)
		Capsule(c) => Cast.ray(Capsule({ r: c.r + r, half: c.half }), pose, from, dir, len)
		Box(h) => Cast.ray(Box({ hx: h.hx + r, hy: h.hy + r, hz: h.hz + r }), pose, from, dir, len)
		Mesh(_) | Loaded(_) =>
			match Query.ray(meshes, shape, op, oq, from, dir, len + r) {
				Hit(h) => {
					back = r / Vec3.dot(dir, h.normal).abs().max(0.1)
					t = (h.t - back).max(0.0)
					Hit({ ..h, t, point: Vec3.add(from, Vec3.scale(dir, t)) })
				}
				Miss => Miss
			}
		Hull(_) => Miss
	}
}

## The islands of this step: the awake dynamic bodies joined by the points between two of
## them, and the points in island order (a point goes to the island of its awake dynamic
## body).
islands_of : Islands.Work, List(CpuWorld.Contact), List(U8), List(U32) -> Islands.Work
islands_of = |isl, contacts, flags, kind| {
	cap = flags.len()
	moving = |s| (kind.get(s) ?? 0) == kind_dynamic and !Bodies.is_on(flags.get(s) ?? 0, Bodies.asleep)
	w0 = Islands.reset(isl, cap)
	{ parent: parent0, low, order, counts, roots: roots0 } = w0
	var $parent = parent0
	for c in contacts {
		if moving(c.a.to_u64()) and moving(c.b.to_u64()) {
			$parent = Islands.join($parent, c.a, c.b)
		}
	}
	var $roots = with_room(roots0.clear(), points_room * cap)
	for c in contacts {
		body = if (moving(c.a.to_u64())) c.a else c.b
		(p, r) = Islands.find($parent, body)
		$parent = p
		$roots = $roots.append(r)
	}
	Islands.sort_points({ parent: $parent, low, order, counts, roots: $roots }, $roots, cap)
}

## Sleep by island: an island whose bodies have all been slow for `sleep_steps` steps sleeps
## as one, in this step. A body alone is an island of one.
sleep_islands : Bodies.Hot, Bodies.Cold, List(U32), Islands.Work -> (Bodies.Hot, Bodies.Cold, Islands.Work)
sleep_islands = |hot, cold, alive, isl| {
	{ p, q, v: v0, w: w0, lo, hi, flags: flags0, layer, mask } = hot
	{ parent: parent0, low: low0, order, counts, roots } = isl
	var $parent = parent0
	var $low = low0.clear()
	var $i = 0.U64
	while $i < flags0.len() {
		$low = $low.append(0xFFFFFFFF)
		$i = $i + 1
	}
	for s in alive {
		i = s.to_u64()
		if (cold.kind.get(i) ?? 0) == kind_dynamic and !Bodies.is_on(flags0.get(i) ?? 0, Bodies.asleep) {
			(pr, r) = Islands.find($parent, s)
			$parent = pr
			k = r.to_u64()
			$low = $low.set(k, ($low.get(k) ?? 0).min(cold.still.get(i) ?? 0)) ?? []
		}
	}
	var $v = v0
	var $w = w0
	var $flags = flags0
	for s in alive {
		i = s.to_u64()
		f = $flags.get(i) ?? 0
		if (cold.kind.get(i) ?? 0) == kind_dynamic and !Bodies.is_on(f, Bodies.asleep) {
			(pr, r) = Islands.find($parent, s)
			$parent = pr
			if ($low.get(r.to_u64()) ?? 0) >= sleep_steps {
				$v = $v.set(i, zero) ?? []
				$w = $w.set(i, zero) ?? []
				$flags = $flags.set(i, Bodies.set_bit(f, Bodies.asleep, True)) ?? []
			}
		}
	}
	({ p, q, v: $v, w: $w, lo, hi, flags: $flags, layer, mask }, cold, { parent: $parent, low: $low, order, counts, roots })
}

## Positions from velocities; a placed kinematic body goes to its pose. Sleep comes after it
## (`sleep_islands`).
integrate : Bodies.Hot, Bodies.Cold, List(U32), List(Bodies.Drive), List(U64), List(CpuWorld.Cut), F32 -> (Bodies.Hot, Bodies.Cold)
integrate = |hot, cold, alive, rows, keys, cuts, dt| {
	{ p: p0, q: q0, v: v0, w: w0, lo, hi, flags: flags0, layer, mask } = hot
	{ gen, kind, shape, material, inv_m, inv_i, still: still0, air, fall, walk } = cold
	var $p_of = p0
	var $q_of = q0
	var $v_of = v0
	var $w_of = w0
	var $flags = flags0
	var $still = still0
	var $at = 0.U64
	var $cut_at = 0.U64
	for s in alive {
		i = s.to_u64()
		k = kind.get(i) ?? 0
		f = $flags.get(i) ?? 0
		if k == kind_dynamic and !Bodies.is_on(f, Bodies.asleep) {
			while $cut_at < cuts.len() and (cuts.get($cut_at) ?? { slot: 0, cut: 1.0, n: zero }).slot < s {
				$cut_at = $cut_at + 1
			}
			x = cuts.get($cut_at) ?? { slot: 0xFFFFFFFF, cut: 1.0, n: zero }
			(cut, cut_n) = if (x.slot == s) (x.cut, x.n) else (1.0, zero)
			bp = $p_of.get(i) ?? zero
			bq = $q_of.get(i) ?? Quat.identity
			bv = $v_of.get(i) ?? zero
			bw = $w_of.get(i) ?? zero
			p = Vec3.add(bp, Vec3.scale(bv, dt * cut))
			# A bullet that hit loses its speed into the body.
			into = Vec3.dot(bv, cut_n)
			v = if (cut < 1.0 and into < 0.0) Vec3.sub(bv, Vec3.scale(cut_n, into)) else bv
			spin = Quat.mul({ x: bw.x, y: bw.y, z: bw.z, w: 0.0 }, bq)
			h = 0.5 * dt
			q = Quat.normalize({ x: bq.x + spin.x * h, y: bq.y + spin.y * h, z: bq.z + spin.z * h, w: bq.w + spin.w * h })
			still = if (Vec3.dot(v, v) < slow and Vec3.dot(bw, bw) < slow) ($still.get(i) ?? 0) + 1 else 0
			$p_of = $p_of.set(i, p) ?? []
			$q_of = $q_of.set(i, q) ?? []
			$still = $still.set(i, still) ?? []
			$v_of = $v_of.set(i, v) ?? []
		} else if k == kind_kinematic {
			$at = seek(keys, $at, i)
			match goal_of(rows, keys, $at, i) {
				Some((goal_p, goal_q)) => {
					$p_of = $p_of.set(i, goal_p) ?? []
					$q_of = $q_of.set(i, goal_q) ?? []
				}
				None => {}
			}
		}
	}
	(
		{ p: $p_of, q: $q_of, v: $v_of, w: $w_of, lo, hi, flags: $flags, layer, mask },
		{ gen, kind, shape, material, inv_m, inv_i, still: $still, air, fall, walk },
	)
}

## The normal impulse of each touch, from its solver contacts, and the point and normal of the
## strongest one.
impulses : List(CpuWorld.Touch), List(CpuWorld.Contact), List(V) -> List(CpuWorld.Touch)
impulses = |fresh, contacts, p| {
	var $fresh = fresh
	var $i = 0.U64
	while $i < $fresh.len() {
		t = $fresh.get($i) ?? { a: 0, ga: 0, b: 0, gb: 0, first: 0, count: 0, impulse: 0.0, at: zero, normal: zero }
		if t.count > 0 {
			var $sum = 0.0
			var $top = no_contact
			var $k = t.first.to_u64()
			while $k < t.first.to_u64() + t.count.to_u64() {
				c = contacts.get($k) ?? no_contact
				$sum = $sum + c.jn
				if c.jn > $top.jn {
					$top = c
				}
				$k = $k + 1
			}
			$fresh = $fresh.set($i, { ..t, impulse: $sum, at: Vec3.add(p.get(t.a.to_u64()) ?? zero, $top.ra), normal: $top.n }) ?? []
		}
		$i = $i + 1
	}
	$fresh
}

before_touch : CpuWorld.Touch, CpuWorld.Touch -> Bool
before_touch = |x, y| x.a < y.a or (x.a == y.a and x.b < y.b)

## By (slot a, slot b); in place for the order that is almost there.
sorted : List(CpuWorld.Touch) -> List(CpuWorld.Touch)
sorted = |list| {
	var $list = list
	var $i = 1.U64
	while $i < $list.len() {
		e = $list.get($i) ?? { a: 0, ga: 0, b: 0, gb: 0, first: 0, count: 0, impulse: 0.0, at: zero, normal: zero }
		var $j = $i
		var $moving = True
		while $moving and $j > 0 {
			prev = $list.get($j - 1) ?? e
			if before_touch(e, prev) {
				$list = Keys.put($list, $j, prev)
				$j = $j - 1
			} else {
				$moving = False
			}
		}
		if $j != $i {
			$list = Keys.put($list, $j, e)
		}
		$i = $i + 1
	}
	$list
}

hash_of : Bodies.Hot, List(U32), List(U32) -> U64
hash_of = |hot, gen, alive| {
	var $h = Hash.start
	for s in alive {
		i = s.to_u64()
		$h = Hash.body($h, s, gen.get(i) ?? 0, pose_at(hot, i), velocity_at(hot, i))
	}
	$h
}

## Every body of the view set, sleeping ones too, in slot order.
write_poses : Wire.Writer, Bodies.Hot, Bodies.Cold, List(U32), Phys.Out -> Wire.Writer
write_poses = |out, hot, cold, alive, set| {
	if set.poses == NoPoses {
		return out
	}
	only_report = set.poses == Reporting
	var $out = out
	for s in alive {
		i = s.to_u64()
		if Bodies.is_on(hot.flags.get(i) ?? 0, Bodies.report) or !only_report {
			who = { slot: s, grounded: (cold.air.get(i) ?? Bodies.no_ground) == 0 }
			$out = if (set.velocities) $out.moving(who, pose_at(hot, i), velocity_at(hot, i)) else $out.pose(who, pose_at(hot, i))
		}
	}
	$out
}

## Removes the joints that broke in this step and writes their `Broke` events, by joint slot. A
## joint without room for its event stays. Also gives the number of events.
break_joints : Wire.Writer, Joints.Table, List(CpuWorld.Contact), U64, U64 -> (Wire.Writer, Joints.Table, U64)
break_joints = |out, joints, contacts, first, cap| {
	var $out = out
	var $joints = joints
	var $count = 0.U64
	var $k = first
	while $k < contacts.len() and $count < cap {
		slot = (contacts.get($k) ?? no_contact).id.shr_zf_wrap(3)
		match Joints.get($joints, slot) {
			Some(j) =>
				if Joints.is_broken(j) {
					$out = $out.event(Broke(Phys.Joint.make(slot, j.gen)))
					$joints = Joints.put($joints, slot, None)
					$count = $count + 1
				}
			None => {}
		}
		$k = $k + 1
	}
	($out, $joints, $count)
}

## Begin, End and Hit from the touches before and now, both sorted, by (slot a, slot b,
## kind). Hit: the first step of a touch with a normal impulse. The first `cap` only,
## with the `written` events before them.
write_events : Wire.Writer, List(CpuWorld.Touch), List(CpuWorld.Touch), U64, U64 -> Wire.Writer
write_events = |out, old, new, written, cap| {
	var $out = out
	var $count = written
	var $i = 0.U64
	var $j = 0.U64
	none = { a: 0, ga: 0, b: 0, gb: 0, first: 0, count: 0, impulse: 0.0, at: zero, normal: zero }
	put = |o, c, e| if (c < cap) (o.event(e), c + 1) else (o, c)
	body = |slot, gen| Phys.Body.make(slot, gen)
	while $i < old.len() or $j < new.len() {
		x = old.get($i) ?? none
		y = new.get($j) ?? none
		take_old = $j >= new.len() or ($i < old.len() and before_touch(x, y))
		take_new = $i >= old.len() or ($j < new.len() and before_touch(y, x))
		if take_old {
			(o, c) = put($out, $count, End({ a: body(x.a, x.ga), b: body(x.b, x.gb) }))
			$out = o
			$count = c
			$i = $i + 1
		} else if take_new {
			(o1, c1) = put($out, $count, Begin({ a: body(y.a, y.ga), b: body(y.b, y.gb) }))
			(o2, c2) = if (y.impulse > 0.0) put(o1, c1, Hit({ a: body(y.a, y.ga), b: body(y.b, y.gb), impulse: y.impulse, at: y.at, normal: y.normal })) else (o1, c1)
			$out = o2
			$count = c2
			$j = $j + 1
		} else {
			# The same two slots: the same bodies go on; new bodies in old slots are a new touch.
			if x.ga != y.ga or x.gb != y.gb {
				(o1, c1) = put($out, $count, Begin({ a: body(y.a, y.ga), b: body(y.b, y.gb) }))
				(o2, c2) = put(o1, c1, End({ a: body(x.a, x.ga), b: body(x.b, x.gb) }))
				(o3, c3) = if (y.impulse > 0.0) put(o2, c2, Hit({ a: body(y.a, y.ga), b: body(y.b, y.gb), impulse: y.impulse, at: y.at, normal: y.normal })) else (o2, c2)
				$out = o3
				$count = c3
			}
			$i = $i + 1
			$j = $j + 1
		}
	}
	$out
}

## The answers of the asks of this step, in their order, against the state after the step
## (`Now`) or the pose history (`Past(n)`; a step out of it gives `Miss`). The bodies of a
## `Now` ask come from a grid of the poses now and the static tree.
write_answers : Wire.Writer, List({ id : U32, ask : Phys.Ask }), Asked, AskSpace -> { out : Wire.Writer, temp : Broad.Grid, near : CpuWorld.Near, alo : List(V), ahi : List(V) }
write_answers = |out, asks, b, space| {
	{ temp, tree, near, alo, ahi } = space
	if !asks.any(|a| is_now(a.ask)) {
		(out1, near1) = answer_all(out, asks, b, temp, tree, near)
		return { out: out1, temp, near: near1, alo, ahi }
	}
	cap = b.hot.flags.len()
	var $lo = if (alo.len() == cap) alo else List.repeat(zero, cap)
	var $hi = if (ahi.len() == cap) ahi else List.repeat(zero, cap)
	for s in b.index.moving {
		i = s.to_u64()
		(l, h) = Collide.bounds(b.meshes, b.cold.shape.get(i) ?? Bodies.no_shape, b.hot.p.get(i) ?? zero, b.hot.q.get(i) ?? Quat.identity)
		$lo = Keys.put($lo, i, l)
		$hi = Keys.put($hi, i, h)
	}
	temp2 = Broad.build(temp, b.index.moving, $lo, $hi, Collide.margin)
	(out2, near2) = answer_all(out, asks, b, temp2, tree, near)
	{ out: out2, temp: temp2, near: near2, alo: $lo, ahi: $hi }
}

Asked : { hot : Bodies.Hot, cold : Bodies.Cold, index : CpuWorld.Index, past : List({ step : U64, bodies : List(CpuWorld.Past) }), meshes : Mesh.Table }

AskSpace : { temp : Broad.Grid, tree : Broad.Tree, near : CpuWorld.Near, alo : List(V), ahi : List(V) }

is_now : Phys.Ask -> Bool
is_now = |ask|
	match ask.at {
		Now => True
		Past(_) => False
	}

## The box that holds every hit of a `Now` ask; `Scan` when it has none that a grid can give.
ask_box : Phys.Ask -> [Box(V, V), Scan, NoHit]
ask_box = |ask| {
	origin = { x: ask.from.x, y: ask.from.y, z: ask.from.z }
	g = Collide.margin
	match ask.what {
		Ray(r) => {
			dir = Vec3.normalize({ x: r.dx, y: r.dy, z: r.dz })
			if dir == zero {
				NoHit
			} else if r.len >= 0.0 and r.len < 1000000.0 {
				end = Vec3.add(origin, Vec3.scale(dir, r.len))
				Box({ x: origin.x.min(end.x) - g, y: origin.y.min(end.y) - g, z: origin.z.min(end.z) - g }, { x: origin.x.max(end.x) + g, y: origin.y.max(end.y) + g, z: origin.z.max(end.z) + g })
			} else {
				Scan
			}
		}
		Overlap(o) =>
			if o.r >= 0.0 and o.r < 1000000.0 {
				Box({ x: origin.x - o.r - g, y: origin.y - o.r - g, z: origin.z - o.r - g }, { x: origin.x + o.r + g, y: origin.y + o.r + g, z: origin.z + o.r + g })
			} else {
				Scan
			}
	}
}

answer_all : Wire.Writer, List({ id : U32, ask : Phys.Ask }), Asked, Broad.Grid, Broad.Tree, CpuWorld.Near -> (Wire.Writer, CpuWorld.Near)
answer_all = |out, asks, b, temp, tree, near| {
	var $out = out
	var $near = near
	for a in asks {
		answer =
			match a.ask.at {
				Now =>
					{
						var $scan = True
						var $best = Nothing
						match ask_box(a.ask) {
							NoHit => {
								$scan = False
							}
							Scan => {}
							Box(lo, hi) => {
								(near2, ok) = Broad.gather($near, temp, tree, True, [], lo, hi)
								$near = near2
								$scan = !ok
								if ok {
									var $prev = Broad.none_found
									for k in near2.found {
										if k != $prev {
											$prev = k
											$best = nearest_slot($best, a.ask, b, k)
										}
									}
								}
							}
						}
						if $scan {
							for s in b.index.alive {
								$best = nearest_slot($best, a.ask, b, s.to_u64())
							}
						}
						$best
					}
				Past(n) => {
					rows = b.past.len()
					row = if (rows == 0) { step: 0, bodies: [] } else b.past.get(n % rows) ?? { step: 0, bodies: [] }
					if row.step == n and n != 0 {
						all = { ..b.meshes, past: True }
						row.bodies.fold(Nothing, |best, x| nearest(best, a.ask, x.slot, x.gen, x.layer, x.shape, x.pose, all))
					} else {
						Nothing
					}
				}
			}
		$out =
			match answer {
				Nothing => $out.answer(a.id, Miss)
				Found(f) => $out.answer(a.id, Hit({ body: Phys.Body.make(f.slot, f.gen), x: f.point.x, y: f.point.y, z: f.point.z, nx: f.normal.x, ny: f.normal.y, nz: f.normal.z }))
			}
	}
	($out, $near)
}

nearest_slot : Nearest, Phys.Ask, Asked, U64 -> Nearest
nearest_slot = |best, ask, b, i|
	if is_live(b.hot.flags, i) {
		nearest(best, ask, i.to_u32_wrap(), b.cold.gen.get(i) ?? 0, b.hot.layer.get(i) ?? 0, b.cold.shape.get(i) ?? Bodies.no_shape, pose_at(b.hot, i), b.meshes)
	} else {
		best
	}

Nearest : [Nothing, Found({ t : F32, slot : U32, gen : U32, point : V, normal : V })]

## The nearer of `best` and the body; the lower slot when they are equal.
nearest : Nearest, Phys.Ask, U32, U32, U32, Phys.Shape, Phys.Pose, Mesh.Table -> Nearest
nearest = |best, ask, slot, gen, layer, shape, pose, meshes| {
	if ask.mask.bitwise_and(layer) == 0 {
		return best
	}
	origin = { x: ask.from.x, y: ask.from.y, z: ask.from.z }
	p = { x: pose.x, y: pose.y, z: pose.z }
	q = { x: pose.qx, y: pose.qy, z: pose.qz, w: pose.qw }
	got =
		match ask.what {
			Ray(r) => {
				dir = Vec3.normalize({ x: r.dx, y: r.dy, z: r.dz })
				if dir == zero {
					Miss
				} else {
					Query.ray(meshes, shape, p, q, origin, dir, r.len)
				}
			}
			Overlap(o) => Query.overlap(meshes, shape, p, q, origin, o.r)
		}
	match got {
		Miss => best
		Hit(h) =>
			match best {
				Found(f) => if (h.t < f.t) Found({ t: h.t, slot, gen, point: h.point, normal: h.normal }) else best
				Nothing => Found({ t: h.t, slot, gen, point: h.point, normal: h.normal })
			}
	}
}

## A copy of the batch of step n, for corrections.
keep_batch : List({ step : U64, batch : List(U8) }), U64, List(U8) -> List({ step : U64, batch : List(U8) })
keep_batch = |kept, n, batch| {
	rows = kept.len()
	if rows == 0 {
		return kept
	}
	row = n % rows
	match kept.replace(row, { step: 0, batch: [] }) {
		Ok({ list, prev }) => {
			# Not `prev.batch.clear().concat(batch)`: a concat onto an empty list gives `batch`
			# itself, and the row then shares the batch of `Sim`, whose next `clear` copies it.
			kept_bytes =
				match batch.first() {
					Ok(b0) => prev.batch.clear().append(b0).concat(batch.drop_first(1))
					Err(_) => prev.batch.clear()
				}
			Keys.put(list, row, { step: n, batch: kept_bytes })
		}
		# Not taken: `row` is in range. Naming `kept` here would copy it on each step.
		Err(_) => []
	}
}

## The poses of step n, for `Past` asks.
keep_poses : List({ step : U64, bodies : List(CpuWorld.Past) }), U64, Bodies.Hot, Bodies.Cold, List(U32) -> List({ step : U64, bodies : List(CpuWorld.Past) })
keep_poses = |past, n, hot, cold, alive| {
	rows = past.len()
	if rows == 0 {
		return past
	}
	row = n % rows
	match past.replace(row, { step: 0, bodies: [] }) {
		Ok({ list, prev }) => {
			var $kept = prev.bodies.clear()
			for s in alive {
				i = s.to_u64()
				$kept = $kept.append({ slot: s, gen: cold.gen.get(i) ?? 0, layer: hot.layer.get(i) ?? 0, shape: cold.shape.get(i) ?? Bodies.no_shape, pose: pose_at(hot, i) })
			}
			Keys.put(list, row, { step: n, bodies: $kept })
		}
		# Not taken: `row` is in range. Naming `past` here would copy it on each step.
		Err(_) => []
	}
}

# Tests.

conf : Phys.Config
conf = { ..Phys.config(16), history: 8, hash_every: 1, out: { poses: All, velocities: True } }

thing : Phys.Kind, Phys.Shape, F32, F32, F32 -> Phys.Spec
thing = |kind, shape, x, y, z| { kind, shape, material: 0, layer: 1, mask: 1, report: False, bullet: False, at: { ..Phys.identity, x, y, z } }

slab : Phys.Spec
slab = thing(Static, Box({ hx: 20.0, hy: 1.0, hz: 20.0 }), 0.0, -1.0, 0.0)

## Batch 1: the config and these bodies in slots 0, 1, ...
opening : Phys.Config, List(Phys.Spec) -> List(U8)
opening = |c, specs| {
	var $b = Wire.put_setup(Wire.put_batch_head([], 1, 0), c)
	var $slot = 0.U32
	for s in specs {
		$b = Wire.put_spawn($b, $slot, 0, s)
		$slot = $slot + 1
	}
	$b
}

## The world after batch 1 and `more` empty steps.
world_of : Phys.Config, List(Phys.Spec), U64 -> CpuWorld
world_of = |c, specs, more| idle(CpuWorld.new([mesh_floor]).run(opening(c, specs), Wire.Writer.new(4096)).0, more)

idle : CpuWorld, U64 -> CpuWorld
idle = |w, more| {
	var $w = w
	var $i = 0.U64
	while $i < more {
		n = $w.step + 1
		$w = $w.run(Wire.put_batch_head([], n, 0), Wire.Writer.new(4096)).0
		$i = $i + 1
	}
	$w
}

## The world after one step with these records (a function of the batch so far).
stepped : CpuWorld, (List(U8) -> List(U8)) -> CpuWorld
stepped = |w, records| w.run(records(Wire.put_batch_head([], w.step + 1, 0)), Wire.Writer.new(4096)).0

## The fields of body i that the tests read.
body_of : CpuWorld, U64 -> { live : Bool, gen : U32, kind : U32, p : V, q : Q, v : V, w : V, asleep : Bool, ground : Bool, inv_m : F32 }
body_of = |world, i| {
	f = world.hot.flags.get(i) ?? 0
	{
		live: Bodies.is_on(f, Bodies.live),
		gen: world.cold.gen.get(i) ?? 0,
		kind: world.cold.kind.get(i) ?? 0,
		p: world.hot.p.get(i) ?? zero,
		q: world.hot.q.get(i) ?? Quat.identity,
		v: world.hot.v.get(i) ?? zero,
		w: world.hot.w.get(i) ?? zero,
		asleep: Bodies.is_on(f, Bodies.asleep),
		ground: (world.cold.air.get(i) ?? Bodies.no_ground) == 0,
		inv_m: world.cold.inv_m.get(i) ?? 0.0,
	}
}

## Every slot of a world, as `body_of` gives it.
bodies_of : CpuWorld -> List({ live : Bool, gen : U32, kind : U32, p : V, q : Q, v : V, w : V, asleep : Bool, ground : Bool, inv_m : F32 })
bodies_of = |world| indices(world.hot.flags.len()).map(|i| body_of(world, i))

about : F32, F32, F32 -> Bool
about = |a, b, tol| (a - b).abs() <= tol

mesh_floor : Mesh.Source
mesh_floor = {
	id: 1,
	points: [{ x: -20.0, y: 0.0, z: -20.0 }, { x: 20.0, y: 0.0, z: -20.0 }, { x: 20.0, y: 0.0, z: 20.0 }, { x: -20.0, y: 0.0, z: 20.0 }],
	triangles: [0, 2, 1, 0, 3, 2],
}

## The result bytes of one step with these records.
result_of : CpuWorld, (List(U8) -> List(U8)) -> (CpuWorld, List(U8))
result_of = |w, records| {
	(w2, o) = w.run(records(Wire.put_batch_head([], w.step + 1, 0)), Wire.Writer.new(4096))
	(w2, o.bytes())
}

head_of : List(U8) -> Wire.Head
head_of = |b| Wire.head(Wire.Bytes.new(b), 0, b.len(), Wire.word_at(b, 36) != 0 and (Wire.word_at(b, 40) - Wire.word_at(b, 36)) == Wire.word_at(b, 24) * 56) ?? { step: 0, epoch: 0, hash: 0, poses: 0, events: 0, answers: 0, pose_at: 0, event_at: 0, answer_at: 0, snapshot_at: 0 }

indices : U64 -> List(U64)
indices = |n| List.repeat(0, n).map_with_index(|_, i| i)

## The events of a result: (kind, slot a, slot b, impulse).
events_in : List(U8) -> List((U32, U32, U32, F32))
events_in = |b| {
	count = Wire.word_at(b, 28).to_u64()
	at = Wire.word_at(b, 40).to_u64()
	indices(count).map(|i| (Wire.word_at(b, at + i * 48), Wire.word_at(b, at + i * 48 + 4), Wire.word_at(b, at + i * 48 + 12), Wire.f32_at(b, at + i * 48 + 20)))
}

## The answers of a result: (id, hit, slot, point, normal).
answers_in : List(U8) -> List((U32, U32, U32, V, V))
answers_in = |b| {
	count = Wire.word_at(b, 32).to_u64()
	at = Wire.word_at(b, 44).to_u64()
	v = |k| { x: Wire.f32_at(b, k), y: Wire.f32_at(b, k + 4), z: Wire.f32_at(b, k + 8) }
	indices(count).map(|i| (Wire.word_at(b, at + i * 40), Wire.word_at(b, at + i * 40 + 4), Wire.word_at(b, at + i * 40 + 8), v(at + i * 40 + 16), v(at + i * 40 + 28)))
}

## The slots of the poses of a result, with pose records of `words` words.
slots_in : List(U8), U64 -> List(U32)
slots_in = |b, words| {
	count = Wire.word_at(b, 24).to_u64()
	at = Wire.word_at(b, 36).to_u64()
	indices(count).map(|i| Wire.word_at(b, at + i * words * 4).bitwise_and(Layout.slot_mask))
}

kick : U32, F32, F32, F32 -> (List(U8) -> List(U8))
kick = |s, x, y, z| |b| Wire.put_drive(b, s, 0, Kick({ ix: x, iy: y, iz: z }))

nothing : List(U8) -> List(U8)
nothing = |b| b

ball : F32, F32, F32, F32 -> Phys.Spec
ball = |r, x, y, z| thing(Dynamic, Sphere({ r: r }), x, y, z)

cube : F32, F32, F32, F32 -> Phys.Spec
cube = |h, x, y, z| thing(Dynamic, Box({ hx: h, hy: h, hz: h }), x, y, z)

# A quarter turn about z: the axis of a capsule lies along x.
lying : Phys.Pose -> Phys.Pose
lying = |p| { ..p, qz: 0.70710677, qw: 0.70710677 }

weightless : Phys.Config
weightless = { ..conf, gravity: { x: 0.0, y: 0.0, z: 0.0 } }

# Sphere on a box: it falls and rests on the top face.
expect {
	b = body_of(world_of(conf, [slab, ball(0.5, 0.0, 3.0, 0.0)], 180), 1)
	about(b.p.y, 0.5, 0.03) and about(b.p.x, 0.0, 0.001) and Vec3.length(b.v) < 0.05
}

# Box on a box: it rests flat.
expect {
	b = body_of(world_of(conf, [slab, cube(0.5, 1.0, 2.0, -1.0)], 180), 1)
	about(b.p.y, 0.5, 0.03) and b.q.w.abs() > 0.9999 and about(b.p.x, 1.0, 0.01)
}

# Capsule on a box: lying, it rests on its side; standing, on its lower end.
expect {
	c = thing(Dynamic, Capsule({ r: 0.3, half: 1.0 }), 0.0, 2.0, 0.0)
	b = body_of(world_of(conf, [slab, { ..c, at: lying(c.at) }], 180), 1)
	about(b.p.y, 0.3, 0.03) and Quat.rotate(ey, b.q).x.abs() > 0.99
}
expect {
	b = body_of(world_of(conf, [slab, thing(Dynamic, Capsule({ r: 0.3, half: 1.0 }), 0.0, 1.5, 0.0)], 60), 1)
	about(b.p.y, 1.3, 0.03)
}

# On a static mesh: a sphere, a box, a lying capsule.
expect {
	w = world_of(conf, [thing(Static, Mesh(1), 0.0, 0.0, 0.0), ball(0.5, 0.0, 2.0, 0.0), cube(0.5, 3.0, 2.0, 0.0), { ..thing(Dynamic, Capsule({ r: 0.3, half: 1.0 }), -3.0, 2.0, 2.0), at: lying({ ..Phys.identity, x: -3.0, y: 2.0, z: 2.0 }) }], 180)
	about(body_of(w, 1).p.y, 0.5, 0.03) and about(body_of(w, 2).p.y, 0.5, 0.03) and about(body_of(w, 3).p.y, 0.3, 0.03)
}

# A stack: a sphere on a box on the floor; a capsule on a box.
expect {
	w = world_of(conf, [slab, cube(0.5, 0.0, 0.5, 0.0), ball(0.5, 0.0, 1.6, 0.0), cube(0.5, 4.0, 0.5, 0.0), { ..thing(Dynamic, Capsule({ r: 0.3, half: 0.4 }), 4.0, 1.4, 0.0), at: lying({ ..Phys.identity, x: 4.0, y: 1.4, z: 0.0 }) }], 120)
	about(body_of(w, 1).p.y, 0.5, 0.03) and about(body_of(w, 2).p.y, 1.5, 0.05) and about(body_of(w, 4).p.y, 1.3, 0.05)
}

# Two capsules crossed on the floor.
expect {
	low_pill = { ..thing(Dynamic, Capsule({ r: 0.3, half: 1.0 }), 0.0, 0.3, 0.0), at: lying({ ..Phys.identity, y: 0.3 }) }
	high_pill = { ..thing(Dynamic, Capsule({ r: 0.3, half: 1.0 }), 0.0, 1.0, 0.0), at: { ..Phys.identity, y: 1.0, qx: 0.70710677, qw: 0.70710677 } }
	w = world_of(conf, [slab, low_pill, high_pill], 120)
	about(body_of(w, 2).p.y, 0.9, 0.05)
}

# Two equal spheres meet head on with no gravity: no bounce, so both stop, and they do not
# pass into each other.
expect {
	w0 = world_of(weightless, [ball(0.5, -2.0, 0.0, 0.0), ball(0.5, 2.0, 0.0, 0.0)], 0)
	w = idle(stepped(w0, |b| kick(1, -1.0, 0.0, 0.0)(kick(0, 1.0, 0.0, 0.0)(b))), 60)
	a = body_of(w, 0)
	b = body_of(w, 1)
	Vec3.length(a.v) < 0.05 and Vec3.length(b.v) < 0.05 and b.p.x - a.p.x >= 0.98 and about(a.p.x, -b.p.x, 0.001)
}

# A sphere hits the side of a capsule: the capsule moves away.
expect {
	w0 = world_of(weightless, [ball(0.5, -2.0, 0.0, 0.0), thing(Dynamic, Capsule({ r: 0.5, half: 1.0 }), 0.0, 0.0, 0.0)], 0)
	m = 1.0 / body_of(w0, 0).inv_m
	w = idle(stepped(w0, kick(0, 3.0 * m, 0.0, 0.0)), 60)
	body_of(w, 1).v.x > 0.1 and body_of(w, 1).p.x > 0.2
}

# Sleep: a body at rest stops exactly and keeps its pose; a removed support wakes it.
expect {
	w = world_of(conf, [slab, cube(0.5, 0.0, 0.5, 0.0), cube(0.5, 0.0, 1.5, 0.0)], 200)
	top = body_of(w, 2)
	w2 = idle(w, 5)
	asleep = top.asleep and top.v == zero and body_of(w2, 2).p == top.p
	w3 = idle(stepped(w2, |b| Wire.put_remove(b, 1, 0)), 30)
	asleep and !body_of(w3, 2).asleep and body_of(w3, 2).p.y < 1.0
}

# Characters.

hunter : F32, F32, F32 -> Phys.Spec
hunter = |x, y, z| thing(Character, Capsule({ r: 0.4, half: 0.5 }), x, y, z)

stride : F32, F32, F32, Bool -> (List(U8) -> List(U8))
stride = |dx, dy, dz, jump| |b| Wire.put_drive(b, 1, 0, Move({ dx, dy, dz, jump }))

walking : CpuWorld, U64, (List(U8) -> List(U8)) -> CpuWorld
walking = |w, steps, move| {
	var $w = w
	var $i = 0.U64
	while $i < steps {
		$w = stepped($w, move)
		$i = $i + 1
	}
	$w
}

# A character stands on the floor and walks at its speed.
expect {
	w = walking(world_of(conf, [slab, hunter(0.0, 0.9, 0.0)], 10), 60, stride(2.0, 0.0, 0.0, False))
	c = body_of(w, 1)
	about(c.p.x, 2.0, 0.05) and about(c.p.y, 0.9, 0.03) and c.ground and about(c.v.x, 2.0, 0.01)
}

# A wall stops it; it slides along the wall.
expect {
	wall = thing(Static, Box({ hx: 0.1, hy: 2.0, hz: 5.0 }), 2.0, 2.0, 0.0)
	w = walking(world_of(conf, [slab, hunter(0.0, 0.9, 0.0), wall], 10), 120, stride(3.0, 0.0, 1.0, False))
	c = body_of(w, 1)
	c.p.x <= 1.5 + 0.02 and c.p.x > 1.4 and c.p.z > 1.5
}

# A jump from the ground goes up, and the character lands again.
expect {
	w0 = world_of(conf, [slab, hunter(0.0, 0.9, 0.0)], 10)
	up = walking(stepped(w0, stride(0.0, 5.0, 0.0, True)), 10, nothing)
	down = idle(up, 120)
	body_of(up, 1).p.y > 1.5 and !body_of(up, 1).ground and about(body_of(down, 1).p.y, 0.9, 0.03) and body_of(down, 1).ground
}

# A jump in the air does nothing.
expect {
	w0 = world_of(conf, [slab, hunter(0.0, 5.0, 0.0)], 2)
	w = stepped(w0, stride(0.0, 5.0, 0.0, True))
	body_of(w, 1).v.y < 0.0
}

# A character falls to the floor, then stands on a static mesh too.
expect {
	w = world_of(conf, [slab, hunter(0.0, 4.0, 0.0), thing(Static, Mesh(1), 30.0, 1.0, 30.0), hunter(30.0, 3.0, 30.0)], 120)
	about(body_of(w, 1).p.y, 0.9, 0.03) and about(body_of(w, 3).p.y, 1.9, 0.03)
}

# A character pushes a dynamic box out of its way.
expect {
	w = walking(world_of(conf, [slab, hunter(0.0, 0.9, 0.0), cube(0.4, 1.5, 0.4, 0.0)], 30), 60, stride(2.0, 0.0, 0.0, False))
	body_of(w, 2).p.x > 2.0 and body_of(w, 1).p.x > 1.5
}

# Moving platforms. The platform is slot 0 and its top is at y = 0. The character is slot 1.
deck : Phys.Spec
deck = thing(Kinematic, Box({ hx: 3.0, hy: 0.5, hz: 3.0 }), 0.0, -0.5, 0.0)

rider : F32, F32 -> Phys.Spec
rider = |x, z| hunter(x, 0.9001, z)

level_at : F32, F32, F32 -> Phys.Pose
level_at = |x, y, z| { ..Phys.identity, x, y: y - 0.5, z }

## `steps` steps after 5 steps at rest. `goal` gives the pose of the platform at the end of step
## k, k = 1 first, and `walk` the move of the character.
aboard : List(Phys.Spec), U64, (U64 -> Phys.Pose), (U64 -> { dx : F32, dy : F32, dz : F32, jump : Bool }) -> CpuWorld
aboard = |specs, steps, goal, walk| {
	var $w = world_of(conf, specs, 5)
	for k in 1.U64..=steps {
		$w = stepped($w, |b| Wire.put_drive(Wire.put_drive(b, 0, 0, Place(goal(k))), 1, 0, Move(walk(k))))
	}
	$w
}

stay : U64 -> { dx : F32, dy : F32, dz : F32, jump : Bool }
stay = |_| { dx: 0.0, dy: 0.0, dz: 0.0, jump: False }

## 3 m/s along x.
sideways : U64 -> Phys.Pose
sideways = |k| level_at(0.05 * k.to_f32(), 0.0, 0.0)

# Sideways: the character stays at its place on the platform, and its walk adds to the motion.
expect {
	rests = body_of(aboard([deck, rider(0.5, 0.0)], 60, sideways, stay), 1)
	walks = body_of(aboard([deck, rider(0.5, 0.0)], 60, sideways, |_| { ..stay(0), dx: -1.0, dz: 2.0 }), 1)
	rests.ground and about(rests.p.x, 3.5, 0.001) and about(rests.v.x, 3.0, 0.01) and walks.ground and about(walks.p.x, 2.5, 0.001) and about(walks.p.z, 2.0, 0.001)
}

# An elevator: on the ground and at the same height above it in each step, at 12 m/s up and down.
expect {
	lift = |k| if (k <= 30) 0.2 * k.to_f32() else 6.0 - 0.2 * (k - 30).to_f32()
	indices(60).all(
		|n| {
			c = body_of(aboard([deck, rider(0.0, 0.0)], n + 1, |k| level_at(0.0, lift(k), 0.0), stay), 1)
			c.ground and about(c.p.y, 0.9 + lift(n + 1), 0.005)
		},
	)
}

# A turntable at 2 rad/s: the character goes around the axis on its circle and does not turn
# itself.
expect {
	spin = |k| { ..level_at(0.0, 0.0, 0.0), qx: 0.0, qy: Math.sin(k.to_f32() / 60.0), qz: 0.0, qw: Math.cos(k.to_f32() / 60.0) }
	c = body_of(aboard([deck, rider(2.0, 0.0)], 90, spin, stay), 1)
	c.ground and about(c.p.x, 2.0 * Math.cos(3.0), 0.005) and about(c.p.z, -2.0 * Math.sin(3.0), 0.005) and c.q == Quat.identity
}

# A jump keeps the velocity of the platform: the character lands where it stood on it. On an
# elevator the jump adds to the speed of the platform.
expect {
	jump_at = |n| |k| { ..stay(0), dy: 5.0, jump: k == n }
	air = body_of(aboard([deck, rider(0.5, 0.0)], 30, sideways, jump_at(10)), 1)
	landed = body_of(aboard([deck, rider(0.5, 0.0)], 100, sideways, jump_at(10)), 1)
	rising = body_of(aboard([deck, rider(0.0, 0.0)], 10, |k| level_at(0.0, 0.05 * k.to_f32(), 0.0), jump_at(10)), 1)
	!air.ground and about(air.p.x, 2.0, 0.001) and landed.ground and about(landed.p.x, 5.5, 0.001) and about(rising.v.y, 8.0, 0.01)
}

# Off the edge of the platform it keeps the velocity too, and steers with its walk in the air.
# On the ground below the velocity ends.
expect {
	off = |n| body_of(aboard([deck, rider(2.5, 0.0)], n, |k| level_at(0.05 * k.to_f32(), 5.0, 0.0), |k| { ..stay(0), dx: if (k <= 30) 3.0 else 0.0 }), 1)
	w = aboard([deck, rider(2.5, 0.0), thing(Static, Box({ hx: 50.0, hy: 1.0, hz: 50.0 }), 0.0, -9.0, 0.0)], 150, sideways, |k| { ..stay(0), dx: if (k <= 30) 3.0 else 0.0 })
	falling = off(50)
	below = body_of(w, 1)
	!falling.ground and about(falling.v.x, 3.0, 0.01) and below.ground and about(below.p.y, -7.1, 0.03) and about(below.v.x, 0.0, 0.001)
}

# A wall at rest stops a character on a platform, and ends the velocity that it kept in the air.
expect {
	wall = thing(Static, Box({ hx: 0.02, hy: 4.0, hz: 9.0 }), 2.5, 4.2, 0.0)
	fast = |k| level_at(0.5 * k.to_f32(), 0.0, 0.0)
	stops = body_of(aboard([{ ..deck, shape: Box({ hx: 60.0, hy: 0.5, hz: 3.0 }) }, rider(0.0, 0.0), wall], 40, fast, stay), 1)
	hop = body_of(aboard([deck, rider(0.5, 0.0), wall], 60, sideways, |k| { ..stay(0), dy: 9.0, jump: k == 5 }), 1)
	back = body_of(aboard([deck, rider(0.5, 0.0), wall], 60, sideways, |k| { dx: if (k > 50) -1.0 else 0.0, dy: 9.0, dz: 0.0, jump: k == 5 }), 1)
	stops.p.x < 2.1 and stops.p.x > 2.0 and hop.p.x < 2.1 and !back.ground and about(back.v.x, -1.0, 0.05)
}

# A wall of the platform takes the character along and pushes it at the same speed.
expect {
	cart = |b, k| Wire.put_drive(Wire.put_drive(b, 0, 0, Place(sideways(k))), 2, 0, Place({ ..Phys.identity, x: 0.05 * k.to_f32() - 1.0, y: 1.0 }))
	back_wall = thing(Kinematic, Box({ hx: 0.1, hy: 1.0, hz: 3.0 }), -1.0, 1.0, 0.0)
	w = indices(60).fold(world_of(conf, [deck, rider(-0.49, 0.0), back_wall], 5), |acc, i| stepped(acc, |b| cart(b, i + 1)))
	c = body_of(w, 1)
	c.ground and about(c.p.x, 2.51, 0.01)
}

# On a dynamic body: a character rides a sliding box, and does not push the box on by its walk.
expect {
	ice = { ..conf, gravity: { x: 0.0, y: -9.81, z: 0.0 } }
	raft = { ..cube(1.0, 0.0, 1.0, 0.0), shape: Box({ hx: 3.0, hy: 1.0, hz: 3.0 }) }
	w0 = world_of(ice, [slab, raft, hunter(0.0, 2.9001, 0.0)], 10)
	m = 1.0 / body_of(w0, 1).inv_m
	w = idle(stepped(w0, kick(1, 4.0 * m, 0.0, 0.0)), 20)
	(box_at, c) = (body_of(w, 1).p.x, body_of(w, 2))
	on_foot = indices(60).fold(w0, |acc, _| stepped(acc, |b| Wire.put_drive(b, 2, 0, Move({ dx: 1.0, dy: 0.0, dz: 0.0, jump: False }))))
	box_at > 0.5 and about(c.p.x, box_at, 0.12) and about(body_of(on_foot, 1).p.x, 0.0, 0.02) and about(body_of(on_foot, 2).p.x, 1.0, 0.05)
}

# Snapshots of a character on a platform, in the jump from it and after that go on with the same
# bits in a world that had another past.
expect {
	jump = |k| { ..stay(0), dy: 5.0, jump: k == 10 }
	all = [deck, rider(0.5, 0.0)]
	ride_step = |w, k| stepped(w, |b| Wire.put_drive(Wire.put_drive(b, 0, 0, Place(sideways(k))), 1, 0, Move(jump(k))))
	on_from = |w, n| indices(90 - n).fold(w, |acc, i| ride_step(acc, n + i + 1))
	[5, 9, 10, 25, 59].all(
		|n| {
			w = aboard(all, n, sideways, jump)
			again = CpuWorld.restore(world_of(conf, all, 5), CpuWorld.snapshot(w)) ?? CpuWorld.new([])
			a = body_of(on_from(w, n), 1)
			b = body_of(on_from(again, n), 1)
			a.ground and about(a.p.x, 5.0, 0.001) and a.p == b.p and a.v == b.v
		},
	)
}

# Bullets: a fast small sphere stops at a thin wall; without `bullet` it passes through.
expect {
	wall = thing(Static, Box({ hx: 0.05, hy: 5.0, hz: 5.0 }), 5.0, 0.0, 0.0)
	shot = { ..ball(0.1, 0.0, 0.0, 0.0), bullet: True }
	m = 1.0 / body_of(world_of(weightless, [shot], 0), 0).inv_m
	fly = |s| idle(stepped(world_of(weightless, [s, wall], 0), kick(0, 300.0 * m, 0.0, 0.0)), 3)
	stopped = body_of(fly(shot), 0)
	passed = body_of(fly({ ..shot, bullet: False }), 0)
	stopped.p.x < 4.95 and stopped.p.x > 4.5 and passed.p.x > 5.05
}

# A bullet falling fast onto a mesh stops above it.
expect {
	shot = { ..ball(0.1, 0.0, 5.0, 0.0), bullet: True }
	w0 = world_of(conf, [thing(Static, Mesh(1), 0.0, 0.0, 0.0), shot], 0)
	m = 1.0 / body_of(w0, 1).inv_m
	w = idle(stepped(w0, kick(1, 0.0, -600.0 * m, 0.0)), 2)
	body_of(w, 1).p.y > 0.0
}

# Asks.

ray : F32, F32, F32, U32 -> Phys.Ask
ray = |dx, dy, dz, mask| { what: Ray({ dx, dy, dz, len: 100.0 }), from: Phys.identity, mask, at: Now }

asked : CpuWorld, List(Phys.Ask) -> List((U32, U32, U32, V, V))
asked = |w, asks| {
	(_, bytes) = result_of(w, |b| asks.fold((b, 0.U32), |(acc, id), a| (Wire.put_ask(acc, id, a), id + 1)).0)
	answers_in(bytes)
}

# A ray hits the nearest body that its mask sees; a ray along nothing misses.
expect {
	far = { ..ball(0.5, 0.0, 0.0, 9.0), layer: 2 }
	w = world_of(weightless, [ball(0.5, 0.0, 0.0, 5.0), far, thing(Static, Mesh(1), 0.0, -3.0, 0.0)], 0)
	got = asked(w, [ray(0.0, 0.0, 1.0, 3), ray(0.0, 0.0, 1.0, 2), ray(0.0, 0.0, 1.0, 4), ray(0.0, -1.0, 0.0, 1), ray(0.0, 0.0, 0.0, 1)])
	match got {
		[(0, 1, 0, p0, n0), (1, 1, 1, p1, _), (2, 0, _, _, _), (3, 1, 2, p3, n3), (4, 0, _, _, _)] =>
			about(p0.z, 4.5, 0.001) and about(n0.z, -1.0, 0.001) and about(p1.z, 8.5, 0.001) and about(p3.y, -3.0, 0.001) and about(n3.y, 1.0, 0.001)
		_ => False
	}
}

# Overlap: the nearest body within r, a box and a mesh included.
expect {
	w = world_of(weightless, [cube(1.0, 3.0, 0.0, 0.0), thing(Static, Mesh(1), 0.0, -5.0, 0.0)], 0)
	near_box = { what: Overlap({ r: 2.5 }), from: Phys.identity, mask: 1, at: Now }
	near_floor = { ..near_box, from: { ..Phys.identity, x: -10.0, y: -4.0 } }
	match asked(w, [near_box, near_floor, { ..near_box, what: Overlap({ r: 0.5 }) }]) {
		[(0, 1, 0, p0, _), (1, 1, 1, p1, n1), (2, 0, _, _, _)] => about(p0.x, 2.0, 0.001) and about(p1.y, -5.0, 0.001) and about(n1.y, 1.0, 0.001)
		_ => False
	}
}

# Past asks read the pose history; a step out of it gives Miss.
expect {
	place = |b, x| Wire.put_drive(b, 0, 0, Place({ ..Phys.identity, x }))
	w0 = world_of(weightless, [thing(Kinematic, Sphere({ r: 0.5 }), 0.0, 0.0, 0.0)], 0)
	w = indices(10).fold(w0, |acc, i| stepped(acc, |b| place(b, (i + 2).to_f32())))
	along = { what: Ray({ dx: 1.0, dy: 0.0, dz: 0.0, len: 100.0 }), from: { ..Phys.identity, x: -10.0 }, mask: 1, at: Past(6) }
	got = asked(w, [along, { ..along, at: Past(2) }, { ..along, at: Now }])
	match got {
		[(0, 1, 0, p0, _), (1, 0, _, _, _), (2, 1, 0, p2, _)] => w.step == 11 and about(p0.x, 5.5, 0.001) and about(p2.x, 10.5, 0.001)
		_ => False
	}
}

## Step 1: a floor, three balls, a box, a character; then kicks, walks and a snapshot at 4.
script : U64 -> List(U8)
script = |n| {
	b = Wire.put_batch_head([], n, 0)
	if n == 1 {
		[slab, ball(0.5, 0.0, 2.0, 0.0), ball(0.5, 0.3, 3.2, 0.1), ball(0.3, 2.0, 1.0, 0.0), cube(0.5, -2.0, 1.0, 0.5), hunter(4.0, 0.9, 0.0)]
			.map_with_index(|s, i| (s, i))
			.fold(Wire.put_setup(b, { ..conf, history: 16, out: { poses: All, velocities: True } }), |acc, (s, i)| Wire.put_spawn(acc, i.to_u32_wrap(), 0, { ..s, report: True }))
	} else if n == 3 {
		Wire.put_drive(b, 3, 0, Kick({ ix: 0.0, iy: 0.0, iz: 1.0 }))
	} else if n == 4 {
		Wire.put_snapshot(b, 7)
	} else if n >= 5 and n <= 8 {
		Wire.put_drive(Wire.put_drive(b, 5, 0, Move({ dx: -1.0, dy: 0.0, dz: 0.5, jump: False })), 4, 0, Push({ fx: 1.0, fy: 0.0, fz: 0.0 }))
	} else {
		b
	}
}

## Run batches from..to (each a function of the step), each result in its own list.
script_run : CpuWorld, U64, U64, (U64 -> List(U8)) -> (CpuWorld, List(List(U8)))
script_run = |w, from, to, batch_of| {
	var $w = w
	var $out = []
	var $n = from
	while $n <= to {
		(w2, o) = $w.run(batch_of($n), Wire.Writer.new(4096))
		$w = w2
		$out = $out.append(o.bytes())
		$n = $n + 1
	}
	($w, $out)
}

## The snapshot bytes in a result.
snapshot_in : List(U8) -> List(U8)
snapshot_in = |b| {
	at = Wire.word_at(b, 48).to_u64()
	b.sublist({ start: at + 8, len: Wire.word_at(b, at + 4).to_u64() })
}

## The step and hash of each result in a run of results, one after the other.
heads_in : List(U8) -> List((U64, U32, U64))
heads_in = |b| {
	src = Wire.Bytes.new(b)
	var $at = 0.U64
	var $out = []
	var $more = True
	while $more and $at < b.len() {
		match Wire.head(src, $at, b.len() - $at, True) {
			Ok(h) => {
				$out = $out.append((h.step, h.epoch, h.hash))
				$at = $at + Wire.result_end(src, $at, h, True)
			}
			Err(_) => {
				$more = False
			}
		}
	}
	$out
}

# correct: restore the snapshot of step 4 and run 5 to 9 again. A world that took other
# batches before step 5 then has the same bits as the world that made the snapshot.
expect {
	(a, results) = script_run(CpuWorld.new([]), 1, 9, script)
	snap = snapshot_in(results.get(3) ?? [])
	other = |n| if (n == 2) Wire.put_drive(script(n), 1, 0, Kick({ ix: 3.0, iy: 0.0, iz: 0.0 })) else script(n)
	(b0, _) = script_run(CpuWorld.new([]), 1, 8, other)
	(b, out) = b0.run(Wire.put_correct(Wire.patch(script(9), 12, 1), 4, snap), Wire.Writer.new(4096))
	hashes_a = results.drop_first(4).map(|r| (heads_in(r).get(0) ?? (0, 0, 0)).2)
	heads = heads_in(out.bytes())
	bodies_of(b0) != bodies_of(a) and bodies_of(b) == bodies_of(a) and heads.map(|(n, e, _)| (n, e)) == [(5, 1), (6, 1), (7, 1), (8, 1), (9, 1)] and heads.map(|(_, _, h)| h) == hashes_a
}

# Beyond the history: the snapshot is restored and only the step of the batch runs.
expect {
	short = |n| if (n == 1) Wire.put_setup(script(1), { ..conf, history: 2, out: { poses: All, velocities: True } }) else script(n)
	(a, results) = script_run(CpuWorld.new([]), 1, 9, short)
	snap = snapshot_in(results.get(3) ?? [])
	(b, out) = a.run(Wire.put_correct(Wire.patch(script(10), 12, 1), 4, snap), Wire.Writer.new(4096))
	heads_in(out.bytes()).map(|(n, e, _)| (n, e)) == [(10, 1)] and b.step == 10
}

# A broken snapshot changes nothing; a broken batch gives no result.
expect {
	(a, _) = script_run(CpuWorld.new([]), 1, 6, script)
	(b, out) = a.run(Wire.put_correct(script(7), 4, [1, 2, 3]), Wire.Writer.new(4096))
	(c, out2) = a.run([1, 2, 3], Wire.Writer.new(4096))
	(d, _) = a.run(script(7), Wire.Writer.new(4096))
	heads_in(out.bytes()).map(|(n, _, _)| n) == [7] and bodies_of(b) == bodies_of(d) and out2.bytes() == [] and c.step == 6
}

# A snapshot restores to the same bits: the next step gives the same result.
expect {
	(a, _) = script_run(CpuWorld.new([]), 1, 30, script)
	snap = CpuWorld.snapshot(a)
	b = CpuWorld.restore(a, snap) ?? a
	(_, ra) = a.run(script(31), Wire.Writer.new(4096))
	(_, rb) = b.run(script(31), Wire.Writer.new(4096))
	CpuWorld.snapshot(b) == snap and ra.bytes() == rb.bytes() and !a.touch.is_empty() and b.touch == a.touch.map(|t| { ..t, first: 0, count: 0, impulse: 0.0, at: zero, normal: zero })
}

# A snapshot with the private block of another backend restores the bodies, not the contacts.
expect {
	(a, _) = script_run(CpuWorld.new([]), 1, 30, script)
	world = Snapshot.decode(CpuWorld.snapshot(a)) ?? { step: 0, bodies: [], joints: [], geometry: [], private: NoPrivate }
	b = CpuWorld.restore(a, Snapshot.encode({ ..world, private: Private({ backend: "other", version: 1, bytes: [] }) })) ?? a
	b.touch == [] and b.hot.p == a.hot.p and b.step == 30
}

# The same batches give the same bytes.
expect {
	(_, r1) = script_run(CpuWorld.new([]), 1, 40, script)
	(_, r2) = script_run(CpuWorld.new([]), 1, 40, script)
	r1 == r2 and r1.len() == 40
}

# The hash of each due step is that of Hash.body over the live bodies in slot order.
expect {
	(a, results) = script_run(CpuWorld.new([]), 1, 3, |n| if (n == 1) Wire.put_setup(script(1), { ..conf, hash_every: 2 }) else script(n))
	hashes = results.map(|r| Wire.u64_at(r, 16))
	match hashes {
		[h1, h2, h3] => h1 == 0 and h3 == 0 and h2 != 0 and h2 != Hash.start and hash_of(a.hot, a.cold.gen, a.index.alive) != h2
		_ => False
	}
}
expect {
	(a, results) = script_run(CpuWorld.new([]), 1, 3, script)
	Wire.u64_at(results.get(2) ?? [], 16) == hash_of(a.hot, a.cold.gen, a.index.alive)
}

# The pose set: every body, the reporting ones, or none; with velocities 14 words a pose.
expect {
	specs = [slab, { ..ball(0.5, 0.0, 2.0, 0.0), report: True }, ball(0.5, 3.0, 2.0, 0.0)]
	poses = |out| {
		(_, results) = script_run(CpuWorld.new([]), 1, 1, |_| opening({ ..conf, out }, specs))
		r = results.get(0) ?? []
		slots_in(r, if (out.velocities) 14 else 8)
	}
	poses({ poses: All, velocities: True }) == [0, 1, 2] and poses({ poses: Reporting, velocities: False }) == [1] and poses({ poses: NoPoses, velocities: False }) == [] and poses({ poses: All, velocities: False }) == [0, 1, 2]
}

# Events: Begin and Hit when a reporting ball lands, nothing while it rests and sleeps, End
# when it leaves. events_cap keeps the first ones.
expect {
	specs = [slab, { ..ball(0.5, 0.0, 1.0, 0.0), report: True }]
	(w, fall) = script_run(CpuWorld.new([]), 1, 200, |n| if (n == 1) opening(conf, specs) else Wire.put_batch_head([], n, 0))
	landed = fall.map(events_in).keep_if(|e| !e.is_empty())
	asleep = body_of(w, 1).asleep
	(_, up) = script_run(w, 201, 260, |n| if (n == 201) kick(1, 0.0, 5.0, 0.0)(Wire.put_batch_head([], n, 0)) else Wire.put_batch_head([], n, 0))
	left = up.map(events_in).keep_if(|e| !e.is_empty())
	(_, capped) = script_run(CpuWorld.new([]), 1, 30, |n| if (n == 1) opening({ ..conf, events_cap: 1 }, specs) else Wire.put_batch_head([], n, 0))
	match (landed, left) {
		([[(1, 0, 1, _), (3, 0, 1, impulse)]], [[(2, 0, 1, _)]]) => impulse > 0.0 and asleep and capped.map(events_in).keep_if(|e| !e.is_empty()) == [[(1, 0, 1, 0.0)]]
		_ => False
	}
}

# A removed body ends its touches; a body that neither reports gives no events.
expect {
	specs = [slab, { ..ball(0.5, 0.0, 0.5, 0.0), report: True }, ball(0.5, 3.0, 0.5, 0.0)]
	(w, first_steps) = script_run(CpuWorld.new([]), 1, 5, |n| if (n == 1) opening(conf, specs) else Wire.put_batch_head([], n, 0))
	(_, gone) = result_of(w, |b| Wire.put_remove(b, 1, 0))
	first_steps.map(events_in).keep_if(|e| !e.is_empty()).map(|e| e.map(|(k, _, _, _)| k)) == [[1, 3]] and events_in(gone) == [(2, 0, 1, 0.0)]
}

# D2: z and the turns about x and y stay locked.
expect {
	flat = { ..conf, dims: D2, gravity: { x: 0.0, y: -9.81, z: 3.0 } }
	w = world_of(flat, [slab, cube(0.5, 0.0, 2.0, 1.0), ball(0.5, 0.3, 4.0, 1.2)], 120)
	a = body_of(w, 1)
	b = body_of(w, 2)
	a.p.z == 1.0 and b.p.z == 1.2 and a.w.x == 0.0 and a.w.y == 0.0 and b.v.z == 0.0
}

# D2 in parts: the solve locks the same way in place and in parts.
expect {
	flat = { ..conf, dims: D2, gravity: { x: 0.0, y: -9.81, z: 3.0 } }
	specs = [slab, cube(0.5, -3.0, 0.6, 1.0), ball(0.5, 3.0, 0.6, 1.2)]
	run = |forks| indices(30).fold(
		CpuWorld.new([]).run_with(opening(flat, specs), Wire.Writer.new(4096), forks).0,
		|w, i| w.run_with(Wire.put_batch_head([], i.to_u64() + 2, 0), Wire.Writer.new(4096), forks).0,
	)
	(here, split) = (run(CpuWorld.serial), run(split_all))
	here.snapshot() == split.snapshot() and body_of(split, 1).p.z == 1.0 and body_of(here, 1).p.z == 1.0
}

# A kinematic body goes to its placed pose and pushes a dynamic body.
expect {
	w0 = world_of(conf, [slab, thing(Kinematic, Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), -2.0, 0.5, 0.0), ball(0.4, 0.0, 0.4, 0.0)], 10)
	w = indices(40).fold(w0, |acc, i| stepped(acc, |b| Wire.put_drive(b, 1, 0, Place({ ..Phys.identity, x: -2.0 + 0.05 * (i + 1).to_f32(), y: 0.5 }))))
	k = body_of(w, 1)
	k.p == { x: -2.0 + 0.05 * 40.0, y: 0.5, z: 0.0 } and body_of(w, 2).p.x > 0.85
}

# Drives: Kick changes the velocity by I / m, Push by F dt / m, Aim reaches its target
# within its force.
expect {
	w0 = world_of(weightless, [ball(0.5, 0.0, 0.0, 0.0), ball(0.5, 5.0, 0.0, 0.0), ball(0.5, 10.0, 0.0, 0.0), ball(0.5, 15.0, 0.0, 0.0)], 0)
	im = body_of(w0, 0).inv_m
	dt = conf.step_ns.to_f32() / 1000000000.0
	w = stepped(w0, |b| Wire.put_drive(Wire.put_drive(Wire.put_drive(Wire.put_drive(b, 0, 0, Kick({ ix: 2.0, iy: 0.0, iz: 0.0 })), 1, 0, Push({ fx: 0.0, fy: 6.0, fz: 0.0 })), 2, 0, Aim({ vx: 3.0, vy: 0.0, vz: 0.0, max_force: 100000.0 })), 3, 0, Aim({ vx: 3.0, vy: 0.0, vz: 0.0, max_force: 1.0 })))
	next = idle(w, 1)
	body_of(w, 0).v.x == 2.0 * im and body_of(w, 1).v.y == 6.0 * im * dt and body_of(w, 2).v.x == 3.0 and about(body_of(w, 3).v.x, dt * im, 0.00001) and body_of(next, 1).v.y == 6.0 * im * dt and body_of(next, 2).v.x == 3.0
}

# Place stops a moving, spinning dynamic body; a Kick of the same step, before or after it, stays.
expect {
	w0 = world_of(weightless, [ball(0.5, 0.0, 0.0, 0.0)], 0)
	m = 1.0 / body_of(w0, 0).inv_m
	w1 = { ..w0, hot: { ..w0.hot, v: w0.hot.v.set(0, { x: 3.0, y: 0.0, z: 1.0 }) ?? [], w: w0.hot.w.set(0, { x: 0.0, y: 2.0, z: 5.0 }) ?? [] } }
	place = |b| Wire.put_drive(b, 0, 0, Place({ ..Phys.identity, x: 8.0 }))
	still = body_of(stepped(w1, place), 0)
	before = body_of(stepped(w1, |b| place(kick(0, 2.0 * m, 0.0, 0.0)(b))), 0)
	after = body_of(stepped(w1, |b| kick(0, 2.0 * m, 0.0, 0.0)(place(b))), 0)
	still.v == zero and still.w == zero and still.p.x == 8.0 and about(before.v.x, 2.0, 0.00001) and before.v.z == 0.0 and after.v == before.v
}

# Mass is the volume: in 2D a box has depth 1, whatever its hz; in 3D it has its own depth.
expect {
	specs = [ball(0.5, 0.0, 0.0, 0.0), thing(Dynamic, Box({ hx: 0.5, hy: 0.25, hz: 2.0 }), 5.0, 0.0, 0.0)]
	flat = world_of({ ..weightless, dims: D2 }, specs, 0)
	deep = world_of(weightless, specs, 0)
	mass = |w, i| 1.0 / body_of(w, i).inv_m
	back = CpuWorld.restore(flat, CpuWorld.snapshot(flat)) ?? deep
	about(mass(flat, 0), 0.5235988, 0.00001) and mass(flat, 0) == mass(deep, 0) and about(mass(flat, 1), 0.5, 0.00001) and about(mass(deep, 1), 2.0, 0.00001) and mass(back, 1) == mass(flat, 1)
}

# A drive with a stale generation does nothing.
expect {
	w0 = world_of(weightless, [ball(0.5, 0.0, 0.0, 0.0)], 0)
	w = stepped(w0, |b| Wire.put_drive(b, 0, 1, Kick({ ix: 2.0, iy: 0.0, iz: 0.0 })))
	body_of(w, 0).v == zero
}

# asks_cap asks a step; a mesh that is not in the table holds nothing; a mesh body never
# moves, whatever its kind.
expect {
	w = world_of({ ..weightless, asks_cap: 1 }, [ball(0.5, 0.0, 0.0, 5.0)], 0)
	asked(w, [ray(0.0, 0.0, 1.0, 1), ray(0.0, 0.0, 1.0, 1)]).len() == 1
}
expect {
	w = world_of(conf, [thing(Static, Mesh(9), 0.0, 0.0, 0.0), ball(0.5, 0.0, 1.0, 0.0), thing(Dynamic, Mesh(1), 50.0, 0.0, 0.0)], 60)
	body_of(w, 1).p.y < -1.0 and body_of(w, 2).kind == kind_static and body_of(w, 2).p == { x: 50.0, y: 0.0, z: 0.0 }
}

# Friction: a box that slides on the floor stops, after it slid some way.
expect {
	w0 = world_of(conf, [slab, cube(0.5, 0.0, 0.5, 0.0)], 5)
	m = 1.0 / body_of(w0, 1).inv_m
	w = idle(stepped(w0, kick(1, 3.0 * m, 0.0, 0.0)), 90)
	b = body_of(w, 1)
	Vec3.length(b.v) < 0.01 and b.p.x > 0.5 and b.p.x < 1.5
}

# A body that falls for a long time does not sleep.
expect {
	b = body_of(world_of(conf, [ball(0.5, 0.0, 100.0, 0.0)], 90), 0)
	!b.asleep and b.v.y < -5.0
}

# A ball that falls onto a sleeping box wakes it.
expect {
	w = world_of(conf, [slab, cube(0.5, 0.0, 0.5, 0.0)], 100)
	slept = body_of(w, 1).asleep
	w2 = idle(stepped(w, |b| Wire.put_spawn(b, 2, 0, ball(0.3, 0.4, 2.0, 0.0))), 25)
	slept and !body_of(w2, 1).asleep
}

# A fast character does not pass a thin wall: it moves in steps of half its radius.
expect {
	wall = thing(Static, Box({ hx: 0.05, hy: 2.0, hz: 5.0 }), 2.0, 2.0, 0.0)
	w = walking(world_of(conf, [slab, hunter(0.0, 0.9, 0.0), wall], 5), 10, stride(60.0, 0.0, 0.0, False))
	body_of(w, 1).p.x < 2.0
}

# Bodies whose layers and masks do not meet pass through each other.
expect {
	ground_all = { ..slab, layer: 3, mask: 3 }
	low = { ..ball(0.5, 0.0, 0.5, 0.0), layer: 1, mask: 1 }
	high = { ..ball(0.5, 0.0, 3.0, 0.0), layer: 2, mask: 2 }
	w = world_of(conf, [ground_all, low, high], 120)
	about(body_of(w, 2).p.y, 0.5, 0.03) and about(body_of(w, 1).p.y, 0.5, 0.03)
}

# A box over the edge of the floor tips and turns as it falls.
expect {
	w = world_of(conf, [thing(Static, Box({ hx: 2.0, hy: 0.5, hz: 2.0 }), 0.0, -0.5, 0.0), cube(0.5, 2.3, 0.6, 0.0)], 60)
	body_of(w, 1).q.w < 0.99
}

# A ball that falls past a box 0.03 away gives no events: a speculative contact is no touch.
expect {
	w0 = world_of(conf, [thing(Static, Box({ hx: 0.5, hy: 3.0, hz: 0.5 }), 0.0, 0.0, 0.0), { ..ball(0.3, 0.83, 6.0, 0.0), report: True }], 40)
	var $w = w0
	var $seen = 0.U64
	var $i = 0.U64
	while $i < 30 {
		(w2, o) = result_of($w, |b| b)
		$seen = $seen + events_in(o).len()
		$w = w2
		$i = $i + 1
	}
	$seen == 0 and body_of($w, 1).p.y < 3.0
}

# A character stands on a dynamic box.
expect {
	w = walking(world_of(conf, [slab, hunter(0.0, 3.0, 0.0), cube(1.0, 0.0, 1.0, 0.0)], 30), 60, stride(0.0, 0.0, 0.0, False))
	c = body_of(w, 1)
	box = body_of(w, 2)
	c.ground and about(c.p.y, 2.84, 0.1) and about(box.p.y, 1.0, 0.1) and box.p.x.abs() < 0.3
}

# A character walks into a big dynamic box and pushes it.
expect {
	w = walking(world_of(conf, [slab, hunter(0.0, 0.9, 0.0), cube(1.0, 2.0, 1.0, 0.0)], 30), 60, stride(2.0, 0.0, 0.0, False))
	body_of(w, 2).p.x > 2.5
}

# The contact cache: a box at rest on the slab keeps its points from step to step, each with
# its own id and a normal impulse that holds the box up (S5).
expect {
	w = world_of(conf, [slab, cube(1.0, 0.0, 1.0, 0.0)], 40)
	cache =
		match w.space.first() {
			Ok(sp) => sp.cache
			Err(_) => []
		}
	ids = cache.map(|c| c.id)
	cache.len() >= 4 and cache.all(|c| c.key == 1 and c.jn > 0.0) and ids.all(|i| ids.keep_if(|j| j == i).len() == 1)
}

# At most 4 points a pair (S6): of the 8 corners of a square ring, the deepest point and three
# others that span the square; 4 or fewer points stay as they are.
expect {
	ring = [
		{ x: -1.0, z: -1.0, d: 0.01 },
		{ x: 0.0, z: -1.0, d: 0.02 },
		{ x: 1.0, z: -1.0, d: 0.01 },
		{ x: 1.0, z: 0.0, d: 0.01 },
		{ x: 1.0, z: 1.0, d: 0.03 },
		{ x: 0.0, z: 1.0, d: 0.01 },
		{ x: -1.0, z: 1.0, d: 0.01 },
		{ x: -1.0, z: 0.0, d: 0.01 },
	]
	got = ring.map(|r| { point: { x: r.x, y: 0.0, z: r.z }, normal: ey, depth: r.d, id: 0 })
	(a, b, c, d) = Narrow.four(got)
	picked = [a, b, c, d]
	a == 4 and b == 0 and picked.all(|i| i < 8) and picked.all(|i| picked.keep_if(|j| j == i).len() == 1) and Narrow.four(got.take_first(3)) == (0, 1, 2, 3)
}

# Sleep by island: two boxes at rest under a box that a push slides along the top one
# are in the island of the moving box, so the lowest box stays awake while the top box moves
# (alone, it would sleep after 60 slow steps: the pair of two resting boxes is not tested);
# when the push stops, all three sleep in the same step.
expect {
	w0 = world_of(conf, [slab, cube(1.0, 0.0, 1.0, 0.0), cube(0.5, 0.0, 2.5, 0.0), cube(0.25, 0.0, 3.25, 0.0)], 30)
	m = 1.0 / body_of(w0, 3).inv_m
	push = |b| Wire.put_drive(b, 3, 0, Push({ fx: 0.55 * 9.81 * m, fy: 0.0, fz: 0.0 }))
	w1 = walking(w0, 75, push)
	moving = !body_of(w1, 1).asleep and !body_of(w1, 2).asleep and body_of(w1, 3).v.x > 0.05 and body_of(w1, 3).p.y > 2.9
	w2 = idle(w1, 200)
	moving and body_of(w2, 1).asleep and body_of(w2, 2).asleep and body_of(w2, 3).asleep
}

# The step with forks (split_step, join_step and the parts of Narrow and Solve, run here one
# after the other) gives the results of the step in place, bit for bit.

## Bounds that fork each step into small parts.
split_all : CpuWorld.Forks
split_all = { pairs: 0, points: 0, narrow_chunk: 3, solve_chunk: 2, most: 64, shuffle: 0 }

## Bounds that fork each step into at most `most` parts.
split_in : U64 -> CpuWorld.Forks
split_in = |most| { pairs: 0, points: 0, narrow_chunk: 1, solve_chunk: 1, most, shuffle: 0 }

## Two piles of mixed shapes on the mesh floor (two islands and more), a character that walks
## into one of them, and kicks now and then.
fork_scene : List(Phys.Spec)
fork_scene = {
	var $specs = [thing(Static, Mesh(1), 0.0, 0.0, 0.0), hunter(-1.0, 1.0, 0.0)]
	var $i = 0.U64
	while $i < 36 {
		x = (if ($i < 18) -3.0 else 3.0) + ($i % 3).to_f32() * 0.9
		z = (($i // 3) % 3).to_f32() * 0.9
		y = 0.5 + (($i % 18) // 9).to_f32() * 1.0
		shape =
			if $i % 3 == 0 {
				Sphere({ r: 0.4 })
			} else if $i % 3 == 1 {
				Box({ hx: 0.4, hy: 0.4, hz: 0.4 })
			} else {
				Capsule({ r: 0.3, half: 0.2 })
			}
		$specs = $specs.append({ ..thing(Dynamic, shape, x, y, z), report: True })
		$i = $i + 1
	}
	$specs
}

fork_batch : U64 -> List(U8)
fork_batch = |n| {
	b = Wire.put_drive(Wire.put_batch_head([], n, 0), 1, 0, Move({ dx: 1.5, dy: 0.0, dz: 0.2, jump: False }))
	if n % 25 == 10 {
		Wire.put_drive(b, (2 + n % 36).to_u32_wrap(), 0, Kick({ ix: 0.5, iy: 2.0, iz: -0.3 }))
	} else {
		b
	}
}

## The results of steps 2 to `last` with these bounds.
fork_run : CpuWorld.Forks, U64 -> (CpuWorld, List(List(U8)))
fork_run = |forks, last| {
	(w1, _) = CpuWorld.new([mesh_floor]).run_with(opening({ ..conf, capacity: 64, history: 0 }, fork_scene), Wire.Writer.new(4096), forks)
	var $w = w1
	var $out = []
	var $n = 2.U64
	while $n <= last {
		(w2, o) = $w.run_with(fork_batch($n), Wire.Writer.new(4096), forks)
		$w = w2
		$out = $out.append(o.bytes())
		$n = $n + 1
	}
	($w, $out)
}

expect {
	(a, ra) = fork_run(CpuWorld.serial, 90)
	(b, rb) = fork_run(split_all, 90)
	ra == rb and bodies_of(a) == bodies_of(b) and ra.len() == 89
}

# The forked step has parts of both kinds: narrow parts, then a fork of the solve with 2 parts
# or more, then the end of the step.
expect {
	(w, _) = fork_run(CpuWorld.serial, 40)
	(w1, k1, parts) = CpuWorld.split_step(w, fork_batch(41), 41, 0, False, split_all)
	n_parts = parts.len()
	(lane1, answers) = CpuWorld.run_parts(CpuWorld.lane(w.meshes), parts, 0)
	(w2, k2, solve_parts, o2) = CpuWorld.join_step(w1, k1, answers, Wire.Writer.new(4096))
	solve_tags = solve_parts.all(|p| Wire.word_at(p, 0) == Solve.tag)
	n_solve = solve_parts.len()
	(_, answers2) = CpuWorld.run_parts(lane1, solve_parts, 0)
	(_, k3, rest, o3) = CpuWorld.join_step(w2, k2, answers2, o2)
	n_parts >= 2 and k2.stage == 2 and n_solve >= 2 and solve_tags and k3.stage == 3 and rest.is_empty() and o3.bytes().len() > 0
}

# Chunk invariance (design 10.3): forced part counts 1, 2, 3, 7 and 64 give the bits of the
# step in place.
expect {
	(a, ra) = fork_run(CpuWorld.serial, 60)
	[1, 2, 3, 7, 64].all(
		|most| {
			(b, rb) = fork_run(split_in(most), 60)
			ra == rb and bodies_of(a) == bodies_of(b)
		},
	)
}

# The order of the end of jobs (design 10.3): the parts run in a shuffled order, each on a new
# lane or on a lane that ran other parts, and the answers go to `join_step` in part order.
expect {
	(a, ra) = fork_run(CpuWorld.serial, 60)
	[1, 7, 12345].all(
		|seed| {
			(b, rb) = fork_run({ ..split_all, shuffle: seed }, 60)
			ra == rb and bodies_of(a) == bodies_of(b)
		},
	)
}

# A lane that ran other parts gives the answer of a new lane (a lane holds only work lists).
expect {
	(w, _) = fork_run(CpuWorld.serial, 30)
	(_, _, parts) = CpuWorld.split_step(w, fork_batch(31), 31, 0, False, split_all)
	# One lane runs every part after the others; each answer against that of a new lane.
	(_, used) = CpuWorld.run_parts(CpuWorld.lane(w.meshes), parts, 0)
	fresh = parts.map(|p| CpuWorld.run_part(CpuWorld.lane(w.meshes), p).1)
	parts.len() >= 2 and fresh == used
}

# `begin` and `resume` with the answers of the parts give the bits of `run`, also for a batch
# with a `Correct` record; a broken batch ends at once with no result.
fork_drive : CpuWorld, List(U8), CpuWorld.Forks -> (CpuWorld, List(U8), U64)
fork_drive = |world, batch, forks| {
	lane0 = CpuWorld.lane(world.meshes)
	(w1, k1, p1, o1) = CpuWorld.begin(world, batch, Wire.Writer.new(4096), forks)
	var $w = w1
	var $k = k1
	var $p = p1
	var $o = o1
	var $lane = lane0
	var $forks = 0.U64
	while !CpuWorld.ended($k) {
		(l2, answers) = CpuWorld.run_parts($lane, $p, 0)
		(w2, k2, p2, o2) = CpuWorld.resume($w, $k, answers, $o)
		$lane = l2
		$w = w2
		$k = k2
		$p = p2
		$o = o2
		$forks = $forks + 1
	}
	($w, $o.bytes(), $forks)
}

expect {
	(w, _) = fork_run(CpuWorld.serial, 30)
	(a, ra) = w.run_with(fork_batch(31), Wire.Writer.new(4096), CpuWorld.serial)
	(b, rb, forks) = fork_drive(w, fork_batch(31), split_all)
	(_, rc, none) = fork_drive(w, fork_batch(31), CpuWorld.pooled)
	(_, rd, broken) = fork_drive(w, [9, 9, 9], split_all)
	ra.bytes() == rb and bodies_of(a) == bodies_of(b) and forks == 2 and rc == rb and none == 0 and rd.is_empty() and broken == 0
}

# A correction: restore step 20, run steps 21 to 29 again (in place), then step 30 in parts.
expect {
	conf_h = { ..conf, capacity: 64, history: 16 }
	(w0, _) = CpuWorld.new([mesh_floor]).run(opening(conf_h, fork_scene), Wire.Writer.new(4096))
	var $w = w0
	var $snap = []
	var $n = 2.U64
	while $n < 30 {
		(w2, _) = $w.run(fork_batch($n), Wire.Writer.new(4096))
		$w = w2
		if $n == 20 {
			$snap = CpuWorld.snapshot($w)
		}
		$n = $n + 1
	}
	batch = Wire.put_correct(fork_batch(30), 20, $snap)
	(a, ra) = $w.run(batch, Wire.Writer.new(4096))
	(b, rb, forks) = fork_drive($w, batch, split_all)
	!$snap.is_empty() and ra.bytes() == rb and bodies_of(a) == bodies_of(b) and forks == 2
}

# Loaded geometry: a flat mesh and a grid of hills.

land : Phys.Config
land = { ..conf, geometry_cap: 4 }

geo : U32, U32 -> Phys.Geometry
geo = |slot, gen| Phys.Geometry.make(slot, gen)

grid_height : U64, U64 -> F32
grid_height = |i, k| 0.4 * ((i * 3 + k * 5) % 4).to_f32()

## A grid of 9 by 9 samples, 2 m apart.
hill_grid : Phys.Collider
hill_grid = Heights({ side: 9, step: 2.0, data: indices(81).fold([], |b, n| Wire.put_f32(b, grid_height(n % 9, n // 9))) })

## The triangles of `hill_grid`, as a mesh.
hill_tris : Phys.Collider
hill_tris = {
	points = indices(81).map(|n| { x: 2.0 * (n % 9).to_f32(), y: grid_height(n % 9, n // 9), z: 2.0 * (n // 9).to_f32() })
	squares = indices(64).fold(
		[],
		|list, c| {
			a = ((c // 8) * 9 + c % 8).to_u32_wrap()
			list.concat([a, a + 9, a + 1, a + 10, a + 1, a + 9])
		},
	)
	Triangles(Wire.put_triangles([], points, squares))
}

on_land : Phys.Geometry -> Phys.Spec
on_land = |g| thing(Static, Loaded(g), 0.0, 0.0, 0.0)

## Step 1 loads the geometry in slot 0 and spawns its body in slot 0. Balls, boxes and capsules
## in the slots after it fall onto the hills.
landing : Phys.Collider, Phys.Config -> List(U8)
landing = |collider, c| {
	loaded = Wire.put_load(Wire.put_setup(Wire.put_batch_head([], 1, 0), c), geo(0, 0), collider)
	indices(12).fold(
		Wire.put_spawn(loaded, 0, 0, on_land(geo(0, 0))),
		|b, n| {
			(x, z) = (2.3 + 3.7 * (n % 4).to_f32(), 2.9 + 4.1 * (n // 4).to_f32())
			spec = if (n % 3 == 0) ball(0.4, x, 2.5, z) else if (n % 3 == 1) cube(0.35, x, 2.5, z) else { ..thing(Dynamic, Capsule({ r: 0.3, half: 0.3 }), x, 2.5, z), at: lying({ ..Phys.identity, x, y: 2.5, z }) }
			Wire.put_spawn(b, n.to_u32_wrap() + 1, 0, spec)
		},
	)
}

landed_on : Phys.Collider, Phys.Config, CpuWorld.Forks, U64 -> CpuWorld
landed_on = |collider, c, forks, steps| {
	var $w = CpuWorld.new([]).run_with(landing(collider, c), Wire.Writer.new(4096), forks).0
	while $w.step < steps {
		$w = $w.run_with(Wire.put_batch_head([], $w.step + 1, 0), Wire.Writer.new(4096), forks).0
	}
	$w
}

# Bodies rest on the hills of a grid, and the parts of a step give the bits of the step in place.
expect {
	a = landed_on(hill_grid, land, CpuWorld.serial, 90)
	b = landed_on(hill_grid, land, split_all, 90)
	c = landed_on(hill_tris, land, split_all, 90)
	d = landed_on(hill_tris, land, CpuWorld.serial, 90)
	# All the pairs in one part, which keeps the triangles of many pairs in one list.
	one_part = landed_on(hill_grid, land, { ..split_all, narrow_chunk: 100000 }, 90)
	on_hills = indices(12).all(|n| body_of(a, n + 1).p.y > 0.2 and body_of(a, n + 1).p.y < 2.0)
	on_hills and bodies_of(a) == bodies_of(b) and bodies_of(c) == bodies_of(d) and bodies_of(a) == bodies_of(one_part)
}

# With one pair a part, the list for a next part gets no pair. It is not lost: each list of the
# pools is a part or a spare list after the cut.
expect {
	w = landed_on(hill_grid, land, CpuWorld.serial, 60)
	(cut, left) = Narrow.parts([[1], [2]], [[3]], w.pairs, w.hot, w.cold, w.meshes, 1.0 / 60.0, 1, 64)
	cut.len() > 3 and left.len() == 1
}

ball_on_flat : Phys.Collider -> CpuWorld
ball_on_flat = |collider| {
	spawned = |b| Wire.put_spawn(Wire.put_spawn(Wire.put_load(b, geo(1, 3), collider), 0, 0, on_land(geo(1, 3))), 1, 0, ball(0.5, 3.0, 0.5, 3.0))
	idle(CpuWorld.new([]).run(spawned(Wire.put_setup(Wire.put_batch_head([], 1, 0), land)), Wire.Writer.new(4096)).0, 80)
}

flat_grid : Phys.Collider
flat_grid = Heights({ side: 4, step: 2.0, data: List.repeat(0, 64) })

# `Unload` wakes a sleeping body on the geometry, which then falls. A stale handle does nothing.
expect {
	w = ball_on_flat(flat_grid)
	rests = body_of(w, 1).asleep and about(body_of(w, 1).p.y, 0.5, 0.03)
	stale = idle(stepped(w, |b| Wire.put_unload(b, geo(1, 2))), 20)
	gone = idle(stepped(w, |b| Wire.put_unload(b, geo(1, 3))), 20)
	rests and about(body_of(stale, 1).p.y, 0.5, 0.03) and body_of(gone, 1).p.y < 0.0
}

# A load on a used slot replaces the geometry: the body with the handle from before has none.
expect {
	w = ball_on_flat(flat_grid)
	other = idle(stepped(w, |b| Wire.put_load(b, geo(1, 4), flat_grid)), 20)
	body_of(other, 1).p.y < 0.0
}

# A ball whose centre is below the surface of a grid comes up. One below a mesh does not.
expect {
	sunk = |collider| body_of(idle(stepped(ball_on_flat(collider), |b| Wire.put_drive(b, 1, 0, Place({ ..Phys.identity, x: 3.1, y: -0.2, z: 3.2 }))), 240), 1).p.y
	flat_mesh = Triangles(Wire.put_triangles([], [{ x: 0.0, y: 0.0, z: 0.0 }, { x: 6.0, y: 0.0, z: 0.0 }, { x: 0.0, y: 0.0, z: 6.0 }, { x: 6.0, y: 0.0, z: 6.0 }], [0, 2, 1, 3, 1, 2]))
	about(sunk(flat_grid), 0.5, 0.05) and sunk(flat_mesh) < -0.4
}

# The parts of a step know that a grid is solid.
expect {
	sunk = stepped(ball_on_flat(flat_grid), |b| Wire.put_drive(b, 1, 0, Place({ ..Phys.identity, x: 3.1, y: -0.2, z: 3.2 })))
	parts = sunk.run_with(Wire.put_batch_head([], sunk.step + 1, 0), Wire.Writer.new(4096), split_all).0
	bodies_of(parts) == bodies_of(idle(sunk, 1)) and body_of(parts, 1).v.y > 0.0
}

# A snapshot names the loaded geometry. A world without that geometry refuses it.
expect {
	w = ball_on_flat(flat_grid)
	snap = CpuWorld.snapshot(w)
	named = (Snapshot.decode(snap) ?? { step: 0, bodies: [], joints: [], geometry: [], private: NoPrivate }).geometry
	refused = |x| match CpuWorld.restore(x, snap) {
		Ok(_) => False
		Err(_) => True
	}
	named == [geo(1, 3)] and !refused(w) and refused(world_of(land, [], 1))
}

# A correction to a step before a load and an unload runs both again, with the same bits.
expect {
	w0 = ball_on_flat(hill_grid)
	snap = CpuWorld.snapshot(w0)
	change = |w| {
		w1 = stepped(w, |b| Wire.put_spawn(Wire.put_load(Wire.put_unload(b, geo(1, 3)), geo(2, 0), flat_grid), 2, 0, { ..on_land(geo(2, 0)), at: { ..Phys.identity, y: -1.0 } }))
		idle(w1, 4)
	}
	w = change(w0)
	n = w.step + 1
	plain = stepped(w, |b| b)
	again = stepped(w, |b| Wire.put_correct(b, w0.step, snap))
	n == again.step and bodies_of(plain) == bodies_of(again) and body_of(again, 1).p.y < body_of(w0, 1).p.y and Mesh.names(again.meshes) == [geo(2, 0)]
}

# A ray against a step of the past hits geometry that is unloaded now. After `history` steps the
# world has freed the geometry.
expect {
	down = |at| |b| Wire.put_ask(b, 1, { what: Ray({ dx: 0.0, dy: -1.0, dz: 0.0, len: 10.0 }), from: { ..Phys.identity, x: 5.0, y: 5.0, z: 1.0 }, mask: 1, at })
	w = ball_on_flat(flat_grid)
	past = w.step
	gone = stepped(w, |b| Wire.put_unload(b, geo(1, 3)))
	hit = |x, at| answers_in(result_of(x, down(at)).1).map(|a| a.1)
	hit(w, Now) == [1] and hit(gone, Now) == [0] and hit(gone, Past(past)) == [1] and gone.meshes.leaving == 1 and idle(gone, 9).meshes.leaving == 0
}

## The point and the normal of each `Hit` of a result.
hits_in : List(U8) -> List({ at : V, normal : V })
hits_in = |b| {
	at = Wire.word_at(b, 40).to_u64()
	vec = |k| { x: Wire.f32_at(b, k), y: Wire.f32_at(b, k + 4), z: Wire.f32_at(b, k + 8) }
	indices(Wire.word_at(b, 28).to_u64()).keep_if(|i| Wire.word_at(b, at + i * 48) == 3).map(|i| { at: vec(at + i * 48 + 24), normal: vec(at + i * 48 + 36) })
}

# `Hit` has the point and the normal (from a to b) of the strongest contact, in place and in parts.
expect {
	hits = |forks| {
		w = world_of(conf, [slab, { ..ball(0.5, 3.0, 0.9, -2.0), report: True, velocity: { ..Phys.still, vy: -5.0 } }], 1)
		var $w = w
		var $hits = []
		var $n = 0.U64
		while $n < 12 {
			(w2, out) = $w.run_with(Wire.put_batch_head([], $w.step + 1, 0), Wire.Writer.new(4096), forks)
			$hits = $hits.concat(hits_in(out.bytes()))
			$w = w2
			$n = $n + 1
		}
		$hits
	}
	here = hits(CpuWorld.serial)
	good = |h| about(h.at.x, 3.0, 0.01) and about(h.at.y, 0.0, 0.05) and about(h.at.z, -2.0, 0.01) and about(h.normal.y, 1.0, 0.001)
	!here.is_empty() and here.all(good) and here == hits(split_all)
}

# Joints.

jointed : Phys.Config
jointed = { ..conf, capacity: 40, joints_cap: 32, history: 8 }

body0 : U32 -> Phys.Body
body0 = |slot| Phys.Body.make(slot, 0)

spot : F32, F32, F32 -> Phys.Pose
spot = |x, y, z| { ..Phys.identity, x, y, z }

## A frame whose x axis is the world y, or the world z.
up_axis : Phys.Pose -> Phys.Pose
up_axis = |at| {
	q = Quat.from_axis_angle({ x: 0.0, y: 0.0, z: 1.0 }, 1.5707964)
	{ ..at, qx: q.x, qy: q.y, qz: q.z, qw: q.w }
}

z_axis : Phys.Pose -> Phys.Pose
z_axis = |at| {
	q = Quat.from_axis_angle({ x: 0.0, y: 1.0, z: 0.0 }, -1.5707964)
	{ ..at, qx: q.x, qy: q.y, qz: q.z, qw: q.w }
}

free_ball : Phys.JointKind
free_ball = Ball({ swing: 3.2, twist: 3.2 })

## Body `slot` at a point of the world.
held : U32, Phys.JointKind, Phys.Pose, Phys.Pose -> Phys.JointSpec
held = |slot, kind, on_body, in_world| { a: body0(slot), b: World, on_a: on_body, on_b: in_world, kind, collide: True, break_at: Never }

## A world after its first step with these bodies and joints (slot and gen by position, gen 0).
joined : Phys.Config, List(Phys.Spec), List(Phys.JointSpec) -> CpuWorld
joined = |c, specs, joints| {
	var $b = opening(c, specs)
	var $k = 0.U32
	for j in joints {
		$b = Wire.put_join($b, Phys.Joint.make($k, 0), j)
		$k = $k + 1
	}
	CpuWorld.new([]).run($b, Wire.Writer.new(4096)).0
}

joints_of : CpuWorld -> Joints.Table
joints_of = |w| (w.space.first() ?? crash "no space").joints

gone_from : CpuWorld, U64, V -> F32
gone_from = |w, i, at| Vec3.length(Vec3.sub(body_of(w, i).p, at))

## `f` of the world after each of `n` steps, all true.
always : CpuWorld, U64, (CpuWorld -> Bool) -> Bool
always = |w, n, f| {
	var $w = w
	var $ok = True
	var $i = 0.U64
	while $i < n {
		$w = idle($w, 1)
		$ok = $ok and f($w)
		$i = $i + 1
	}
	$ok
}

# A pendulum keeps its length, swings to the other side and gains no height.
expect {
	w = joined(jointed, [ball(0.2, 1.0, 5.0, 0.0)], [held(0, free_ball, spot(-1.0, 0.0, 0.0), spot(0.0, 5.0, 0.0))])
	keeps = always(w, 400, |x| about(gone_from(x, 0, { x: 0.0, y: 5.0, z: 0.0 }), 1.0, 0.02) and body_of(x, 0).p.y < 5.02)
	keeps and !always(w, 100, |x| body_of(x, 0).p.x > -0.8)
}

## The largest gap between the links of a chain of 12 links of 1 m, with a weight of 10 times
## the mass of a link at its end.
gap : CpuWorld -> F32
gap = |w| indices(12).fold(
	0.0.F32,
	|most, i| {
		end = |k, x| Vec3.add(body_of(w, k).p, Quat.rotate({ x, y: 0.0, z: 0.0 }, body_of(w, k).q))
		most.max(Vec3.length(Vec3.sub(end(i, 0.5), end(i + 1, -0.5))))
	},
)

# A chain that hangs, with a weight that swings a little, keeps its links within 4 cm. A chain
# that falls from level whips around with gaps of up to half a link, and closes them again.
expect {
	chain = |down| {
		place = |i| if (down) { ..spot(0.0, 19.5 - i.to_f32(), 0.0), qx: 0.0, qy: 0.0, qz: -0.70710677, qw: 0.70710677 } else spot(0.5 + i.to_f32(), 20.0, 0.0)
		bodies = indices(13).map(|i| { ..ball(if (i == 12) 0.43 else 0.2, 0.0, 0.0, 0.0), at: place(i), velocity: { ..Phys.still, vx: if (down and i == 12) 2.0 else 0.0 } })
		pins = indices(12).map(|i| { a: body0(i.to_u32_wrap()), b: To(body0(i.to_u32_wrap() + 1)), on_a: spot(0.5, 0.0, 0.0), on_b: spot(-0.5, 0.0, 0.0), kind: free_ball, collide: False, break_at: Never })
		joined(jointed, bodies, [held(0, free_ball, spot(-0.5, 0.0, 0.0), spot(0.0, 20.0, 0.0))].concat(pins))
	}
	whip = chain(False)
	always(chain(True), 300, |w| gap(w) < 0.04) and always(whip, 250, |w| gap(w) < 0.6) and always(idle(whip, 250), 50, |w| gap(w) < 0.03)
}

## A door of 1 m on a vertical hinge at the origin.
door : Phys.Motor -> CpuWorld
door = |motor| {
	leaf = { ..thing(Dynamic, Box({ hx: 0.5, hy: 1.0, hz: 0.05 }), 0.5, 2.0, 0.0), report: False }
	joined(jointed, [leaf], [{ a: body0(0), b: World, on_a: up_axis(spot(-0.5, 0.0, 0.0)), on_b: up_axis(spot(0.0, 2.0, 0.0)), kind: Hinge({ lo: -1.0, hi: 0.5, motor }), collide: True, break_at: Never }])
}

## The turn of the door around y.
yaw : CpuWorld -> F32
yaw = |w| {
	x = Quat.rotate(ex, body_of(w, 0).q)
	Math.atan2({ x: x.x, y: -x.z })
}

# A hinge holds a door against gravity, lets it turn, and stops it at both limits. The angle is
# that of `b` (the world) against `a` (the door), so the door turns from -0.5 to 1.
expect {
	push = |w, iz| stepped(w, |b| Wire.put_drive(b, 0, 0, Kick({ ix: 0.0, iy: 0.0, iz })))
	upright = |w| about(body_of(w, 0).p.y, 2.0, 0.02) and Quat.rotate(ey, body_of(w, 0).q).y > 0.9995 and yaw(w) > -0.53 and yaw(w) < 1.03
	still = door(Off)
	one = push(still, -0.5)
	two = push(still, 0.5)
	always(still, 120, |w| yaw(w).abs() < 0.001 and upright(w)) and always(one, 120, upright) and always(two, 120, upright) and !always(one, 120, |w| yaw(w) < 0.9) and !always(two, 120, |w| yaw(w) > -0.4)
}

# Motors: a speed, no more than their torque, an angle with a spring, and `Steer`.
expect {
	turning = idle(door(Speed({ target: -1.0, max: 10000.0 })), 20)
	weak = idle(door(Speed({ target: -1.0, max: 0.01 })), 20)
	spring = { hertz: 2.0, damping: 1.0 }
	there = idle(door(Hold({ target: -0.6, spring, max: 100000.0 })), 200)
	back = idle(stepped(there, |b| Wire.put_steer(b, Phys.Joint.make(0, 0), Hold({ target: 0.3, spring, max: 100000.0 }))), 200)
	stale = idle(stepped(there, |b| Wire.put_steer(b, Phys.Joint.make(0, 1), Hold({ target: 0.3, spring, max: 100000.0 }))), 200)
	about(body_of(turning, 0).w.y, 1.0, 0.01) and body_of(weak, 0).w.y < 0.1 and about(yaw(there), 0.6, 0.02) and about(yaw(back), -0.3, 0.02) and about(yaw(stale), 0.6, 0.02)
}

# A motor lifts an arm against gravity only when its torque is enough. In 2D the axis is z.
expect {
	arm = |max| {
		bar = { ..thing(Dynamic, Box({ hx: 0.5, hy: 0.1, hz: 0.5 }), 0.5, 5.0, 0.0), report: False }
		w = joined({ ..jointed, dims: D2 }, [bar], [{ a: body0(0), b: World, on_a: z_axis(spot(-0.5, 0.0, 0.0)), on_b: z_axis(spot(0.0, 5.0, 0.0)), kind: Hinge({ lo: -4.0, hi: 4.0, motor: Speed({ target: -1.0, max }) }), collide: True, break_at: Never }])
		body_of(idle(w, 60), 0)
	}
	mass = 1.0 / arm(0.0).inv_m
	torque = mass * 9.81 * 0.5
	arm(torque * 1.2).p.y > 5.3 and arm(torque * 0.8).p.y < 4.9 and arm(torque * 1.2).p.z == 0.0
}

# A hard rope lets a body fall until it is tight. A rope with a least length is also a strut.
expect {
	hung = |kind, y| idle(joined(jointed, [ball(0.2, 0.0, y, 0.0)], [held(0, kind, Phys.identity, spot(0.0, 10.0, 0.0))]), 240)
	loose = joined(jointed, [ball(0.2, 0.0, 9.5, 0.0)], [held(0, Rope({ min: 0.0, max: 2.0, spring: Hard }), Phys.identity, spot(0.0, 10.0, 0.0))])
	fell = body_of(idle(loose, 15), 0).p.y
	strut = hung(Rope({ min: 1.5, max: 3.0, spring: Hard }), 11.5)
	about(fell, 9.5 - 0.5 * 9.81 * 0.0711, 0.05) and always(loose, 240, |w| body_of(w, 0).p.y > 7.9) and about(body_of(idle(loose, 240), 0).p.y, 8.0, 0.01) and about(body_of(strut, 0).p.y, 11.5, 0.01)
}

# A soft rope hangs at g / (2 pi hertz)^2 below its length, at any mass.
expect {
	at = |r| body_of(idle(joined(jointed, [ball(r, 0.0, 9.0, 0.0)], [held(0, Rope({ min: 0.0, max: 1.0, spring: Soft({ hertz: 1.0, damping: 0.7 }) }), Phys.identity, spot(0.0, 10.0, 0.0))]), 400), 0).p.y
	about(at(0.2), 9.0 - 9.81 / 39.478, 0.01) and about(at(0.6), 9.0 - 9.81 / 39.478, 0.01)
}

# The limits of a ball joint: how far the axis swings, and the twist around it.
expect {
	stick = { ..thing(Dynamic, Box({ hx: 0.5, hy: 0.1, hz: 0.1 }), 0.5, 5.0, 0.0), report: False }
	hang = |kind| joined(jointed, [stick], [held(0, kind, spot(-0.5, 0.0, 0.0), spot(0.0, 5.0, 0.0))])
	swing = hang(Ball({ swing: 0.6, twist: 3.2 }))
	dips = |w| Quat.rotate(ex, body_of(w, 0).q)
	limited = always(swing, 200, |w| dips(w).x > Math.cos(0.64)) and dips(idle(swing, 200)).y < -0.5
	spun = |kind| stepped(joined(jointed, [{ ..stick, velocity: { ..Phys.still, wx: 6.0 } }], [held(0, kind, spot(-0.5, 0.0, 0.0), spot(0.0, 5.0, 0.0))]), |b| b)
	turn = |w| 2.0 * Math.atan2({ x: body_of(w, 0).q.w, y: body_of(w, 0).q.x }).abs()
	limited and always(spun(Ball({ swing: 0.1, twist: 0.5 })), 200, |w| turn(w) < 0.55) and !always(spun(Ball({ swing: 0.1, twist: 3.2 })), 30, |w| turn(w) < 1.5)
}

# `collide: False`: the two bodies pass each other. With `True` they push apart.
expect {
	pair = |collide| {
		tie = { a: body0(0), b: To(body0(1)), on_a: Phys.identity, on_b: Phys.identity, kind: Rope({ min: 0.0, max: 5.0, spring: Hard }), collide, break_at: Never }
		w = idle(joined({ ..jointed, gravity: zero }, [ball(0.5, 0.0, 0.0, 0.0), ball(0.5, 0.6, 0.0, 0.0)], [tie]), 60)
		(w, body_of(w, 1).p.x - body_of(w, 0).p.x)
	}
	untied = idle(stepped(pair(False).0, |b| Wire.put_unjoin(b, Phys.Joint.make(0, 0))), 60)
	about(pair(False).1, 0.6, 0.0001) and pair(True).1 > 0.95 and body_of(untied, 1).p.x - body_of(untied, 0).p.x > 0.95
}

## The slots of the joints that broke in a result.
broken_in : List(U8) -> List(U32)
broken_in = |b| events_in(b).keep_if(|e| e.0 == 4).map(|e| e.1)

# A joint breaks above its impulse, and its event is in the same result. Three joints that
# break at once with room for 2 events need two steps.
expect {
	weight = 9.81 / 60.0 / (Bodies.mass_of(Sphere({ r: 0.2 }), kind_dynamic, False).0)
	tie = |slot, break_at| { ..held(slot, Rope({ min: 0.0, max: 1.0, spring: Hard }), Phys.identity, spot(2.0 * slot.to_f32(), 10.0, 0.0)), break_at }
	bodies = [0.0, 2.0, 4.0].map(|x| ball(0.2, x, 9.0, 0.0))
	strong = idle(joined(jointed, bodies, [0, 1, 2].map(|s| tie(s, Impulse(weight * 1.2)))), 60)
	hang = |cap, share| joined({ ..jointed, events_cap: cap }, bodies, [0, 1, 2].map(|s| tie(s, Impulse(weight * share))))
	(w2, r2) = result_of(hang(2, 0.1), |b| b)
	(w3, r3) = result_of(w2, |b| b)
	first = result_of(CpuWorld.new([]), |_| Wire.put_join(opening({ ..jointed, events_cap: 8 }, bodies), Phys.Joint.make(5, 7), tie(1, Impulse(weight * 0.1)))).1
	joints_of(strong).count == 3 and joints_of(w2).count == 0 and broken_in(r2) == [2] and broken_in(r3) == [] and joints_of(w3).count == 0 and broken_in(first) == [5]
}

# `Join` wakes the bodies of the new joint.
expect {
	w = idle(joined(jointed, [slab, cube(0.5, 0.0, 0.5, 0.0)], []), 100)
	tied = stepped(w, |b| Wire.put_join(b, Phys.Joint.make(0, 0), { a: body0(1), b: World, on_a: Phys.identity, on_b: { ..Phys.identity, y: 5.0 }, kind: Rope({ min: 0.0, max: 9.0, spring: Hard }), collide: True, break_at: Never }))
	body_of(w, 1).asleep and !body_of(tied, 1).asleep
}

# The removal of a body removes its joints and wakes the body at the other end. `Unjoin` wakes
# both. A stale handle changes nothing. A join on a used slot replaces the joint.
expect {
	tie = { a: body0(1), b: To(body0(0)), on_a: Phys.identity, on_b: Phys.identity, kind: Rope({ min: 0.0, max: 2.0, spring: Hard }), collide: True, break_at: Never }
	hook = thing(Static, Sphere({ r: 0.1 }), 0.0, 10.0, 0.0)
	w = idle(joined(jointed, [hook, ball(0.2, 0.0, 8.0, 0.0)], [tie]), 200)
	falls = |x| body_of(idle(x, 30), 1).p.y < 7.0
	stale = stepped(w, |b| Wire.put_unjoin(b, Phys.Joint.make(0, 1)))
	dead = stepped(w, |b| Wire.put_join(b, Phys.Joint.make(1, 0), { ..tie, a: Phys.Body.make(1, 5) }))
	longer = stepped(w, |b| Wire.put_join(b, Phys.Joint.make(0, 1), { ..tie, kind: Rope({ min: 0.0, max: 3.0, spring: Hard }) }))
	body_of(w, 1).asleep and falls(stepped(w, |b| Wire.put_remove(b, 0, 0))) and falls(stepped(w, |b| Wire.put_unjoin(b, Phys.Joint.make(0, 0)))) and !falls(stale) and !falls(dead) and joints_of(dead).count == 1
		and about(body_of(idle(longer, 300), 1).p.y, 7.0, 0.02) and joints_of(stepped(w, |b| Wire.put_remove(b, 1, 0))).count == 0
}

# A push on one end of a sleeping chain wakes all of it, and a kinematic hook pulls a sleeping
# body along.
expect {
	tie = |a, b| { a: body0(a), b: To(body0(b)), on_a: Phys.identity, on_b: Phys.identity, kind: Rope({ min: 0.0, max: 1.0, spring: Hard }), collide: True, break_at: Never }
	floor = thing(Static, Box({ hx: 20.0, hy: 1.0, hz: 20.0 }), 0.0, -1.0, 0.0)
	hook = thing(Kinematic, Sphere({ r: 0.2 }), 4.0, 0.2, 0.0)
	w = idle(joined(jointed, [floor, cube(0.2, 1.0, 0.2, 0.0), cube(0.2, 2.0, 0.2, 0.0), cube(0.2, 3.0, 0.2, 0.0), hook], [tie(3, 4), tie(1, 2), tie(2, 3)]), 100)
	asleep = |x| [1, 2, 3].map(|i| body_of(x, i).asleep)
	kicked = stepped(w, |b| Wire.put_drive(b, 1, 0, Kick({ ix: 0.0, iy: 0.0, iz: 30.0 })))
	pull = |x, n| stepped(x, |b| Wire.put_drive(b, 4, 0, Place(spot(4.0 + 0.05 * n.to_f32(), 0.2, 0.0))))
	pulled = indices(40).fold(w, |x, n| pull(x, n + 1))
	asleep(w) == [True, True, True] and asleep(kicked) == [False, False, False] and body_of(pulled, 1).p.x > 2.0
}

## Ropes, a hinge with a motor, a ball joint and a pile, with joints that come and go.
rig : CpuWorld.Forks, U64 -> List(CpuWorld)
rig = |forks, steps| {
	specs = [slab].concat(indices(9).map(|i| if (i % 2 == 0) ball(0.3, i.to_f32() * 0.7, 3.0, 0.0) else cube(0.3, i.to_f32() * 0.7, 3.1, 0.1)))
	tie = |a, b, kind| { a: body0(a), b: To(body0(b)), on_a: spot(0.3, 0.0, 0.0), on_b: spot(-0.3, 0.0, 0.1), kind, collide: False, break_at: Never }
	first = Wire.put_join(
		Wire.put_join(
			Wire.put_join(opening(jointed, specs), Phys.Joint.make(0, 0), tie(1, 2, Hinge({ lo: -0.5, hi: 0.5, motor: Speed({ target: 2.0, max: 40.0 }) }))),
			Phys.Joint.make(3, 0),
			tie(2, 3, Ball({ swing: 0.5, twist: 0.3 })),
		),
		Phys.Joint.make(1, 0),
		{ ..tie(5, 6, Rope({ min: 0.4, max: 0.6, spring: Soft({ hertz: 4.0, damping: 0.5 }) })), collide: True },
	)
	var $w = CpuWorld.new([]).run_with(first, Wire.Writer.new(4096), forks).0
	var $all = [$w]
	while $w.step < steps {
		b = Wire.put_batch_head([], $w.step + 1, 0)
		batch = if ($w.step == 20) Wire.put_join(b, Phys.Joint.make(4, 0), tie(7, 8, Rope({ min: 0.0, max: 0.5, spring: Hard }))) else if ($w.step == 30) Wire.put_unjoin(b, Phys.Joint.make(3, 0)) else b
		$w = $w.run_with(batch, Wire.Writer.new(4096), forks).0
		$all = $all.append($w)
	}
	$all
}

# The parts of a step give the bits of the step in place.
expect {
	a = rig(CpuWorld.serial, 60)
	b = rig(split_all, 60)
	indices(60).all(|i| bodies_of(a.get(i) ?? crash "a") == bodies_of(b.get(i) ?? crash "b"))
}

# A snapshot goes back with the joints, their motors and impulses. The world goes on with the
# same bits, and so does a correction.
expect {
	all = rig(CpuWorld.serial, 50)
	at = |n| all.get(n - 1) ?? crash "step"
	snap = CpuWorld.snapshot(at(45))
	back = CpuWorld.restore(world_of(jointed, [], 1), snap) ?? crash "restore"
	names = (Snapshot.decode(snap) ?? crash "decode").joints.map(|j| (j.joint.slot(), j.spec.kind))
	corrected = stepped(at(48), |b| Wire.put_correct(b, 45, snap))
	bodies_of(idle(back, 5)) == bodies_of(at(50)) and bodies_of(corrected) == bodies_of(at(49)) and names.len() == 3 and joints_of(back) == joints_of(at(45))
}
