## The code of the physics service: its state is a CPU world, and each message is one batch
## of the wire format of `phys`. The answer is the results of that batch. The app makes the
## service of roc-boink from these three:
##
## ```roc
## physics : Worker.Service
## physics = Worker.service(Service.name, Service.start, Service.step)
## ```
##
## A load task opens it with `Worker.open!(io, physics, Service.start_bytes(meshes))`, and
## `Sim.start(config, Port.new(Worker.port_id(port)))` uses it. One service holds one world, so
## each `Sim` needs a port of its own.
##
## On a host with a pool (roc-boink with `Worker.forking`), a large step runs in parts on all
## lanes (docs/design/perf/cpu-physics.md 8.2): `begin` gives the parts of a batch, the host
## runs `work` on each part (on a lane made by `lane` from `consts`), and `resume` takes the
## answers in part order, until `ended`. `answer` is then the answer of the batch. A small
## step makes no part. The bits are those of `step` for any lane count and any order of the
## end of the parts. The app makes the turn of `Worker.forking` from these (roc-boink
## packages/rocco/RoccoWorker.roc):
##
## ```roc
## phys = Worker.forking(Service.name, Service.start, turn, [Worker.kernel(Service.kernel, Service.lane, Service.work)])
##
## turn = |s, batch| {
##     (s1, k, parts) = Service.begin(s, batch)
##     next(s1, k, parts)
## }
##
## next = |s, k, parts|
##     if Service.ended(k) {
##         answer = Service.answer(s)
##         Done(s, answer)
##     } else {
##         consts = Service.consts(s)
##         Fork({ kernel: Service.kernel, stamp: 1, consts, shared: [], chunks: parts, state: s, join: |s2, j| {
##             (s3, k3, p3) = Service.resume(s2, k, j.results)
##             next(s3, k3, p3)
##         } })
##     }
## ```
import cpu.CpuWorld
import cpu.Mesh
import phys.Phys
import phys.Wire

Service :: { world : CpuWorld, out : Wire.Writer, consts : List(U8), forks : CpuWorld.Forks }.{

	## The name of the service in `main.services`.
	name : Str
	name = "phys"

	## The start bytes for a world with these meshes; no bytes for none.
	start_bytes : List(Mesh.Source) -> List(U8)
	start_bytes = |meshes| if (meshes.is_empty()) [] else Mesh.encode(meshes)

	## The first state from the start bytes. `Err` when the bytes hold no mesh list.
	start : List(U8) -> Try(Service, Str)
	start = |bytes|
		if bytes.is_empty() {
			Ok(Service.of([]))
		} else {
			match Mesh.decode(bytes) {
				Ok(meshes) => Ok(Service.of(meshes))
				Err(_) => Err("phys: the start bytes are not a mesh list")
			}
		}

	of : List(Mesh.Source) -> Service
	of = |meshes| { world: CpuWorld.new(meshes), out: Wire.Writer.new(65536), consts: Service.start_bytes(meshes), forks: CpuWorld.pooled }

	## One batch in, its results out. A broken batch gives no bytes, so `Sim` reads a lost step.
	step : Service, List(U8) -> (Service, List(U8))
	step = |s, batch| {
		{ world, out, consts: bytes, forks: bounds } = s
		# The host has dropped the last answer, so the list is cleared in place.
		(world2, out2) = world.run(batch, out.clear())
		got = out2.bytes()
		({ world: world2, out: out2, consts: bytes, forks: bounds }, got)
	}

	## A step between `begin` and `ended`.
	Pending : CpuWorld.Pending

	## The kernel of the parts in `Worker.forking`.
	kernel : Str
	kernel = "phys.part"

	## The constant bytes of the lanes of this service: the start bytes (the meshes). They
	## do not change in the life of the service, so their stamp is always 1.
	consts : Service -> List(U8)
	consts = |s| s.consts

	## A lane from the constant bytes (`consts`): its meshes and work lists.
	lane : List(U8) -> CpuWorld.Lane
	lane = |bytes|
		if bytes.is_empty() {
			CpuWorld.lane(Mesh.table([]))
		} else {
			CpuWorld.lane(Mesh.table(Mesh.decode(bytes) ?? []))
		}

	## The answer of one part on a lane: a pure function of the part and the constant bytes,
	## whatever parts the lane ran before. No shared bytes.
	work : CpuWorld.Lane, List(U8), List(U8) -> (CpuWorld.Lane, List(U8))
	work = |lane0, _shared, part| CpuWorld.run_part(lane0, part)

	## The first part of a batch: the step until its first parts, or to its end.
	begin : Service, List(U8) -> (Service, Service.Pending, List(List(U8)))
	begin = |s, batch| {
		{ world, out, consts: bytes, forks: bounds } = s
		(world2, k, parts, out2) = CpuWorld.begin(world, batch, out.clear(), bounds)
		({ world: world2, out: out2, consts: bytes, forks: bounds }, k, parts)
	}

	## The rest of a batch from the answers of the parts, in part order.
	resume : Service, Service.Pending, List(List(U8)) -> (Service, Service.Pending, List(List(U8)))
	resume = |s, pending, answers| {
		{ world, out, consts: bytes, forks: bounds } = s
		(world2, k, parts, out2) = CpuWorld.resume(world, pending, answers, out)
		({ world: world2, out: out2, consts: bytes, forks: bounds }, k, parts)
	}

	## The batch has ended: `answer` holds its results.
	ended : Service.Pending -> Bool
	ended = |pending| CpuWorld.ended(pending)

	## The answer of the batch that ended (no bytes for a broken batch).
	answer : Service -> List(U8)
	answer = |s| s.out.bytes()

	## The fork bounds of the service.
	forks : Service -> CpuWorld.Forks
	forks = |s| s.forks

	## The service with other fork bounds (tests: bounds that fork small worlds).
	with_forks : Service, CpuWorld.Forks -> Service
	with_forks = |s, new_forks| {
		{ world, out, consts: bytes, forks: _ } = s
		{ world, out, consts: bytes, forks: new_forks }
	}

	## The sequential path of `begin`, `work` and `resume`, on one lane that the caller keeps:
	## the parts run here in part order (or in a shuffled order, by `CpuWorld.Forks.shuffle`
	## of the bounds), the answers go to `resume` in part order. The answer of the batch.
	here : Service, CpuWorld.Lane, List(U8) -> (Service, CpuWorld.Lane, List(U8))
	here = |s, lane0, batch| {
		(s1, k1, p1) = Service.begin(s, batch)
		var $s = s1
		var $k = k1
		var $p = p1
		var $lane = lane0
		var $seed = s1.forks.shuffle
		while !Service.ended($k) {
			(l2, answers) = CpuWorld.run_parts($lane, $p, $seed)
			(s2, k2, p2) = Service.resume($s, $k, answers)
			$lane = l2
			$s = s2
			$k = k2
			$p = p2
			$seed = if ($seed == 0) 0 else $seed.plus_wrap(1)
		}
		got = Service.answer($s)
		($s, $lane, got)
	}
}

expect Service.start([1, 0, 0, 0]).is_err() and Service.start([]).is_ok()
expect Service.start_bytes([]) == []

# A batch that is not one gives no answer bytes, also after a good one.
expect {
	match Service.start([]) {
		Ok(s) => {
			(s1, a1) = s.step(Wire.put_batch_head([], 1, 0))
			(_, a2) = s1.step([9, 9, 9])
			!a1.is_empty() and a2.is_empty()
		}
		Err(_) => False
	}
}

# A pile in parts: 12 stacks of 3 boxes on a mesh floor, with kicks. Each step forks the narrow
# phase and the solve into 2 parts or more; the answers are those of `step` at every step, with
# the parts in part order and in shuffled orders.
pile_floor : Mesh.Source
pile_floor = { id: 2, points: [{ x: -8.0, y: 0.0, z: -8.0 }, { x: 8.0, y: 0.0, z: -8.0 }, { x: 8.0, y: 0.0, z: 8.0 }, { x: -8.0, y: 0.0, z: 8.0 }], triangles: [0, 2, 1, 0, 3, 2] }

pile_batch : U64 -> List(U8)
pile_batch = |n|
	if n == 1 {
		at = |x, y, z| { x, y, z, qx: 0.0, qy: 0.0, qz: 0.0, qw: 1.0 }
		var $b = Wire.put_setup(Wire.put_batch_head([], 1, 0), { ..Phys.config(64), hash_every: 1 })
		$b = Wire.put_spawn($b, 0, 0, { kind: Static, shape: Mesh(2), material: 0, layer: 1, mask: 1, report: False, bullet: False, at: at(0.0, 0.0, 0.0) })
		var $i = 0.U64
		while $i < 36 {
			col = $i // 3
			spec : Phys.Spec
			spec = { kind: Dynamic, shape: Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), material: 0, layer: 1, mask: 1, report: $i % 5 == 0, bullet: False, at: at((col % 4).to_f32() * 1.3 - 2.0, 0.5 + ($i % 3).to_f32(), (col // 4).to_f32() * 1.3 - 2.0) }
			$b = Wire.put_spawn($b, ($i + 1).to_u32_wrap(), 0, spec)
			$i = $i + 1
		}
		$b
	} else {
		head = Wire.put_batch_head([], n, 0)
		if (n % 4 == 0) Wire.put_drive(head, (1 + (n * 7) % 36).to_u32_wrap(), 0, Kick({ ix: 0.8, iy: 2.0, iz: -0.4 })) else head
	}

## The answers of steps 1 to 30 by `step`, and by `here` with these bounds; the forks of each
## phase with 2 parts or more.
pile_run : CpuWorld.Forks -> (List(List(U8)), List(List(U8)), U64, U64)
pile_run = |forks| {
	start = Service.start_bytes([pile_floor])
	var $a = Service.start(start) ?? crash "no start"
	var $b = (Service.start(start) ?? crash "no start").with_forks(forks)
	var $lane = Service.lane(start)
	var $want = []
	var $got = []
	var $narrow = 0.U64
	var $solve = 0.U64
	var $n = 1.U64
	while $n <= 30 {
		batch = pile_batch($n)
		(a2, w) = $a.step(batch)
		$a = a2
		$want = $want.append(w)
		(_, k1, p1) = Service.begin($b, batch)
		if !Service.ended(k1) and p1.len() >= 2 {
			$narrow = $narrow + 1
			(_, answers) = CpuWorld.run_parts(Service.lane(start), p1, 0)
			(_, k2, p2) = Service.resume(Service.begin($b, batch).0, k1, answers)
			if !Service.ended(k2) and p2.len() >= 2 {
				$solve = $solve + 1
			}
		}
		(b2, l2, g) = Service.here($b, $lane, batch)
		$b = b2
		$lane = l2
		$got = $got.append(g)
		$n = $n + 1
	}
	($want, $got, $narrow, $solve)
}

expect {
	split = { pairs: 0, points: 0, narrow_chunk: 4, solve_chunk: 8, most: 64, shuffle: 0 }
	(want, got, narrow, solve) = pile_run(split)
	(_, shuffled, _, _) = pile_run({ ..split, shuffle: 5 })
	want.len() == 30 and got == want and shuffled == want and narrow >= 25 and solve >= 25
}
