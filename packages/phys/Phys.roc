## The records that every backend and the main side share, and what a world may ask of a
## backend. The world is 3D; a 2D game sets `dims: D2`, which locks z.
import core.Late
import math.Vec3
import Layout

Phys :: [].{

	## A body handle. The main thread gives the slot from a deterministic free list, so a
	## handle is known at `add`, with no round trip to the backend.
	Body :: { slot : U32, gen : U32 }.{
		slot : Phys.Body -> U32
		slot = |b| b.slot
		gen : Phys.Body -> U32
		gen = |b| b.gen

		is_eq : Phys.Body, Phys.Body -> Bool
		is_eq = |a, b| a.slot == b.slot and a.gen == b.gen

		## For `Sim` and the wire decoder only: game code gets handles from `add`.
		make : U32, U32 -> Phys.Body
		make = |s, g| { slot: s, gen: g }
	}

	## A joint handle, given by `Sim.join` with no round trip to the backend.
	Joint :: { slot : U32, gen : U32 }.{
		slot : Phys.Joint -> U32
		slot = |j| j.slot
		gen : Phys.Joint -> U32
		gen = |j| j.gen

		is_eq : Phys.Joint, Phys.Joint -> Bool
		is_eq = |a, b| a.slot == b.slot and a.gen == b.gen

		## For `Sim` and the wire decoder only.
		make : U32, U32 -> Phys.Joint
		make = |s, g| { slot: s, gen: g }
	}

	## A handle of geometry that `Sim.load` gave to the world.
	##
	## The codec keeps the two numbers. In another world they name the same geometry only if that
	## world loaded the same geometry in the same order. `Sim.add` refuses a handle that names none.
	Geometry :: { slot : U32, gen : U32 }.{
		encoder_for : _
		parser_for : _

		slot : Phys.Geometry -> U32
		slot = |g| g.slot
		gen : Phys.Geometry -> U32
		gen = |g| g.gen

		is_eq : Phys.Geometry, Phys.Geometry -> Bool
		is_eq = |a, b| a.slot == b.slot and a.gen == b.gen

		## For `Sim` and the wire decoder only.
		make : U32, U32 -> Phys.Geometry
		make = |s, g| { slot: s, gen: g }
	}

	## Geometry for `Sim.load`, in the local space of its body.
	##
	## `Triangles`: the bytes of `Wire.put_triangles`. The front of a triangle is
	## the side from which its corners go counter-clockwise.
	##
	## `Heights`: `side` by `side` F32, little-endian, x first and then z. Sample (i, k) lies at
	## (i * step, height, k * step), so the body stands at the corner of the grid. The square of
	## (i, k) has two triangles that face up, with the edge between them from (i + 1, k) to
	## (i, k + 1): first the one at (i, k), then the one at (i + 1, k + 1). A terrain that is
	## drawn with other triangles does not match its collider.
	Collider : [Triangles(List(U8)), Heights({ side : U32, step : F32, data : List(U8) })]

	ColliderTag : [Triangles, Heights]

	## `Character`: a capsule that `Move` drives, with move-and-slide inside the step.
	Kind : [Static, Kinematic, Dynamic, Character]

	## `Box`: half sizes. `Capsule`: radius and half length of the axis, which is the local y.
	## `Hull` and `Mesh`: ids of geometry that the backend got when it was made. `Loaded`:
	## geometry of `Sim.load`.
	##
	## Mass is the volume of the 3D shape (density 1) on every backend. In a `D2` world a `Sphere`
	## (a circle) of radius r weighs as a sphere of radius r, and a `Box` as a box of depth 1
	## (mass 4 hx hy), whatever its `hz`.
	Shape : [Sphere({ r : F32 }), Box({ hx : F32, hy : F32, hz : F32 }), Capsule({ r : F32, half : F32 }), Hull(U32), Mesh(U32), Loaded(Phys.Geometry)]

	ShapeTag : [Sphere, Box, Capsule, Hull, Mesh]

	Pose : { x : F32, y : F32, z : F32, qx : F32, qy : F32, qz : F32, qw : F32 }

	## Linear and angular velocity.
	Velocity : { vx : F32, vy : F32, vz : F32, wx : F32, wy : F32, wz : F32 }

	## How a character walks.
	##
	## | Field | Meaning |
	## | --- | --- |
	## | `step_up` | the highest step in the way that it climbs, in metres |
	## | `snap` | how far down it follows the ground while it stands and does not jump, in metres. It is at least the length of the move |
	## | `slope` | the steepest ground, in radians from level. Steeper ground is a wall |
	## | `grace` | the steps after it leaves the ground in which a jump still works |
	##
	## A character that walls hold up from below stands on the ground too, so it can jump out of
	## a notch.
	Walk : { step_up : F32, snap : F32, slope : F32, grace : U32 }

	## `report`: give contact events for this body. `bullet`: continuous collision.
	##
	## `velocity`: that of the body at its first step (0 without it). A character keeps only
	## `vy`, as its fall. Static and kinematic bodies do not use it. `walk`: for characters
	## (`Phys.walk` without it).
	##
	## A function that makes a spec needs the annotation `-> Phys.Spec`. Without it, the compiler
	## refuses the record because of the two optional fields.
	Spec : { kind : Phys.Kind, shape : Phys.Shape, material : U32, layer : U32, mask : U32, report : Bool, bullet : Bool, at : Phys.Pose, velocity ?: Phys.Velocity, walk ?: Phys.Walk }

	## Names for the bits of `layer` and `mask`:
	##
	##     layers = Phys.Layers.new(["ground", "player", "shot"])
	##     { ..Phys.solid(ball, at), layer: layers.bits(["shot"]), mask: layers.bits(["ground", "player"]) }
	##
	## In a constant, a wrong name is a compile error.
	Layers :: { names : List(Str) }.{

		## At most 32 names, each once.
		new : List(Str) -> Phys.Layers
		new = |names|
			match Phys.Layers.fault(names) {
				NoFault => { names: names }
				TooMany => crash "phys: ${names.len().to_str()} layers. A mask has 32 bits"
				Twice(name) => crash "phys: the layer ${name} is in the list twice"
			}

		## The bits of these layers together.
		bits : Phys.Layers, List(Str) -> U32
		bits = |layers, names|
			names.fold(
				0,
				|acc, name|
					match layers.bit(name) {
						Ok(one) => acc.bitwise_or(one)
						Err(_) => crash "phys: no layer ${name}. The layers are ${Str.join_with(layers.names, ", ")}"
					},
			)

		bit : Phys.Layers, Str -> Try(U32, [Unknown])
		bit = |layers, name|
			layers.names.fold_with_index(Err(Unknown), |found, n, i| if (n == name) Ok((1.U32).shl_wrap(i.to_u8_wrap())) else found)

		fault : List(Str) -> [NoFault, TooMany, Twice(Str)]
		fault = |names|
			if names.len() > 32 {
				TooMany
			} else {
				names.fold(NoFault, |found, name| if (names.count_if(|n| n == name) > 1) Twice(name) else found)
			}
	}

	## What gameplay puts on a body for one step. `Place` sets the pose. It also stops a dynamic
	## body (linear and angular velocity 0); a `Push` or `Kick` of the same step still acts. A
	## kinematic body moves to the pose in that step, with the velocity of that move.
	Drive : [Push({ fx : F32, fy : F32, fz : F32 }), Kick({ ix : F32, iy : F32, iz : F32 }), Aim({ vx : F32, vy : F32, vz : F32, max_force : F32 }), Move({ dx : F32, dy : F32, dz : F32, jump : Bool }), Place(Phys.Pose)]

	## A query. It hits a body when `mask` and the body's layer share a bit. `at`: `Now` is the
	## step it is asked in; `Past(n)` asks against the pose history of step n.
	Ask : { what : [Ray({ dx : F32, dy : F32, dz : F32, len : F32 }), Overlap({ r : F32 })], from : Phys.Pose, mask : U32, at : [Now, Past(U64)] }

	Answer : [Miss, Hit({ body : Phys.Body, x : F32, y : F32, z : F32, nx : F32, ny : F32, nz : F32 })]

	## `Hit`: the strongest contact of a pair in the step. `at`: its point in the world. `normal`:
	## its unit normal, from `a` to `b`. `Broke`: the joint broke, and its handle is gone.
	Event : [Begin({ a : Phys.Body, b : Phys.Body }), End({ a : Phys.Body, b : Phys.Body }), Hit({ a : Phys.Body, b : Phys.Body, impulse : F32, at : Vec3.Vec3, normal : Vec3.Vec3 }), Broke(Phys.Joint)]

	## A spring by its frequency and its damping ratio (1: no swing past the target).
	Spring : { hertz : F32, damping : F32 }

	## `target`: radians (a second) of a `Hinge`, metres (a second) of a `Slide`. `max`: the
	## strongest torque or force.
	Motor : [Off, Speed({ target : F32, max : F32 }), Hold({ target : F32, spring : Phys.Spring, max : F32 })]

	## The axis of a joint is the local x of its frames. `Ball`: limits in radians, pi for a free
	## one. `Hinge`: turns about the axis, `Slide`: moves along it, both from `lo` to `hi`.
	## `Rope`: keeps the distance between the frames from `min` to `max`.
	JointKind : [
		Ball({ swing : F32, twist : F32 }),
		Hinge({ lo : F32, hi : F32, motor : Phys.Motor }),
		Slide({ lo : F32, hi : F32, motor : Phys.Motor }),
		Fixed,
		Rope({ min : F32, max : F32, spring : [Hard, Soft(Phys.Spring)] }),
	]

	## What a backend can join. `Motor`: a motor that is not `Off`. `Spring`: a `Soft` rope.
	JointTag : [Ball, Hinge, Slide, Fixed, Rope, Motor, Spring]

	## `b`: `World` holds the body in space. `on_a`, `on_b`: the frames of the joint, local to each
	## body (in the world for `World`). `collide`: the two bodies still touch each other.
	## `break_at`: the joint breaks when its impulse in one step is above this, in N s.
	JointSpec : { a : Phys.Body, b : [World, To(Phys.Body)], on_a : Phys.Pose, on_b : Phys.Pose, kind : Phys.JointKind, collide : Bool, break_at : [Never, Impulse(F32)] }

	## When gameplay step m sees the result of physics step n (`Late`).
	Latency : Late.Latency

	## `Local`: one machine. `Lockstep`: every peer runs the same world from the same inputs.
	## `Authority`: the server's world. `Predict`: a client world that the server corrects.
	Sync : [Local, Lockstep, Authority, Predict]

	## `Exact`: the same bits on every host. `Device`: the same bits on one adapter and driver.
	## `Loose`: not repeatable.
	Determinism : [Exact, Device, Loose]

	## A `Cosmetic` world never changes gameplay state.
	Class : [Gameplay, Cosmetic]

	## How a GPU world makes events: one per slot and step, or an append buffer of `cap` items.
	Events : [PerSlot, Append({ sorted : Bool, cap : U32 })]

	## What a result holds: every body, the bodies with `report`, or none.
	Out : { poses : [All, Reporting, NoPoses], velocities : Bool }

	## `max_steps`: that of `Frame.Clock`. `history`: steps the backend keeps for `Past` and
	## `correct`. `keep`: views the main side keeps for `ray_at`. `events_cap`, `asks_cap`: the
	## most events and asks of one step. `joints_cap`, `geometry_cap`: the most joints, and the most
	## geometry of `Sim.load`, at one time. The slot of unloaded geometry is free again after
	## `history` steps. `hash_every`: hash each n-th step (0: never).
	Config : {
		capacity : U32,
		dims : [D2, D3],
		step_ns : U64,
		gravity : { x : F32, y : F32, z : F32 },
		latency : Phys.Latency,
		max_steps : U32,
		stall_frames : U32,
		sync : Phys.Sync,
		class : Phys.Class,
		history : U32,
		keep : U32,
		hash_every : U32,
		events : Phys.Events,
		events_cap : U32,
		asks_cap : U32,
		joints_cap : U32,
		geometry_cap : U32,
		out : Phys.Out,
	}

	## What a backend promises. `version` counts changes of its results, for lockstep peers and
	## snapshots. `readback_bytes`: the most bytes it can read back in one frame (0: no limit).
	Caps : {
		name : Str,
		version : U32,
		determinism : Phys.Determinism,
		dims3 : Bool,
		shapes : List(Phys.ShapeTag),
		joints : List(Phys.JointTag),
		geometry : List(Phys.ColliderTag),
		character : Bool,
		bullet : Bool,
		history : U32,
		min_latency : U32,
		capacity : U32,
		restore : Bool,
		readback_bytes : U64,
	}

	## A local 3D gameplay world at `Fixed(1)`, 60 steps a second, every pose in the result.
	config : U32 -> Phys.Config
	config = |capacity| {
		capacity,
		dims: D3,
		step_ns: 16666667,
		gravity: { x: 0.0, y: -9.81, z: 0.0 },
		latency: Fixed(1),
		max_steps: 4,
		stall_frames: Late.default_stall_frames,
		sync: Local,
		class: Gameplay,
		history: 0,
		keep: 0,
		hash_every: 0,
		events: PerSlot,
		events_cap: 256,
		asks_cap: 64,
		joints_cap: 0,
		geometry_cap: 0,
		out: { poses: All, velocities: False },
	}

	identity : Phys.Pose
	identity = { x: 0.0, y: 0.0, z: 0.0, qx: 0.0, qy: 0.0, qz: 0.0, qw: 1.0 }

	still : Phys.Velocity
	still = { vx: 0.0, vy: 0.0, vz: 0.0, wx: 0.0, wy: 0.0, wz: 0.0 }

	## The walk of a character with no `walk` in its spec: steps of 0.3 m, slopes to 45.6 degrees,
	## and a jump up to 6 steps late.
	walk : Phys.Walk
	walk = { step_up: 0.3, snap: 0.3, slope: 0.7954, grace: 6 }

	## A spec with defaults: a dynamic body of material 0 on layer 1 that touches layer 1. A floor:
	##
	##     { ..Phys.solid(Box({ hx: 50, hy: 1, hz: 50 }), at), kind: Static }
	solid : Phys.Shape, Phys.Pose -> Phys.Spec
	solid = |shape, at| { kind: Dynamic, shape, material: 0, layer: 1, mask: 1, report: False, bullet: False, at }

	velocity_of : Phys.Spec -> Phys.Velocity
	velocity_of = |s| s.?velocity ?? Phys.still

	walk_of : Phys.Spec -> Phys.Walk
	walk_of = |s| s.?walk ?? Phys.walk

	shape_tag : Phys.Shape -> Phys.ShapeTag
	shape_tag = |s|
		match s {
			Sphere(_) => Sphere
			Box(_) => Box
			Capsule(_) => Capsule
			Hull(_) => Hull
			Mesh(_) => Mesh
			Loaded(_) => Mesh
		}

	## The pose records that one result can hold.
	pose_capacity : Phys.Config -> U64
	pose_capacity = |c|
		match c.out.poses {
			NoPoses => 0
			_ => c.capacity.to_u64()
		}

	## The size of one result at capacity, at fixed offsets.
	result_bytes : Phys.Config -> U64
	result_bytes = |c| {
		l = Layout.fixed({ poses: Phys.pose_capacity(c), events: c.events_cap.to_u64(), answers: c.asks_cap.to_u64(), velocities: c.out.velocities })
		l.bytes
	}

	## The determinism of this world on this backend: an append buffer for events can lower it.
	determinism : Phys.Config, Phys.Caps -> Phys.Determinism
	determinism = |c, caps|
		if caps.determinism == Exact {
			Exact
		} else {
			match c.events {
				PerSlot => caps.determinism
				# A sorted append buffer as large as the world cannot overflow; else the kept
				# items depend on the order of the GPU threads.
				Append(a) => if (a.sorted and a.cap >= c.capacity) caps.determinism else Loose
			}
		}

	## The reasons why a backend cannot run a world.
	admit : Phys.Config, Phys.Caps -> Try({}, [Refused(List(Str))])
	admit = |c, caps| {
		(k, when_ready) =
			match c.latency {
				Fixed(n) => (n, False)
				WhenReady(w) => (w.max, True)
			}
		det = Phys.determinism(c, caps)
		reasons = [
			(k < 1 or k > 2, "latency: k or max must be 1 or 2"),
			(k < caps.min_latency, "latency: below the backend's minimum"),
			(c.max_steps == 0, "max_steps: must be 1 or more"),
			(c.capacity == 0 or c.capacity > caps.capacity.min(Layout.slots_max), "capacity: 0 or above the backend's limit"),
			(c.dims == D3 and !caps.dims3, "dims: the backend is 2D only"),
			(c.history > caps.history, "history: above the backend's limit"),
			(c.sync == Lockstep and c.class == Gameplay and det != Exact, "lockstep: a gameplay world needs an Exact backend"),
			(c.sync == Lockstep and when_ready, "lockstep: WhenReady is not deterministic"),
			(c.sync == Predict and !caps.restore, "predict: the backend cannot restore a snapshot"),
			(c.sync == Authority and det == Loose, "authority: a Loose world cannot replay"),
			(c.joints_cap > 0 and caps.joints.is_empty(), "joints: the backend has none"),
			(c.geometry_cap > 0 and caps.geometry.is_empty(), "geometry: the backend loads none in a step"),
			(caps.readback_bytes > 0 and Phys.result_bytes(c) * c.max_steps.to_u64() > caps.readback_bytes, "readback: the results of one frame are above the backend's limit"),
		]
		var $out = []
		for (bad, reason) in reasons {
			if bad {
				$out = $out.append(reason)
			}
		}
		if ($out.is_empty()) Ok({}) else Err(Refused($out))
	}

	## Refuse a body that the backend cannot hold.
	admit_body : Phys.Spec, Phys.Caps -> Try({}, [Unsupported(Str)])
	admit_body = |s, caps|
		if !caps.shapes.contains(Phys.shape_tag(s.shape)) {
			Err(Unsupported("shape"))
		} else if s.kind == Character and !caps.character {
			Err(Unsupported("character body"))
		} else if s.bullet and !caps.bullet {
			Err(Unsupported("continuous collision"))
		} else {
			Ok({})
		}

	## Refuse a joint that the backend cannot solve.
	admit_joint : Phys.JointSpec, Phys.Caps -> Try({}, [Unsupported(Str)])
	admit_joint = |s, caps| {
		(tag, part) =
			match s.kind {
				Ball(_) => (Ball, NoPart)
				Hinge(k) => (Hinge, if (k.motor == Off) NoPart else Part(Motor))
				Slide(k) => (Slide, if (k.motor == Off) NoPart else Part(Motor))
				Fixed => (Fixed, NoPart)
				Rope(k) => (Rope, if (k.spring == Hard) NoPart else Part(Spring))
			}
		part_ok =
			match part {
				NoPart => True
				Part(p) => caps.joints.contains(p)
			}
		if !caps.joints.contains(tag) {
			Err(Unsupported("joint"))
		} else if !part_ok {
			Err(Unsupported("motor or spring of a joint"))
		} else if s.b == To(s.a) {
			Err(Unsupported("joint of a body with itself"))
		} else {
			Ok({})
		}
	}

	## True for a joint with a motor, which `Sim.steer` can change.
	has_motor : Phys.JointKind -> Bool
	has_motor = |kind|
		match kind {
			Hinge(_) => True
			Slide(_) => True
			_ => False
		}
}

# Tests.

cpu : Phys.Caps
cpu = {
	name: "cpu",
	version: 1,
	determinism: Exact,
	dims3: True,
	shapes: [Sphere, Box, Capsule, Hull, Mesh],
	joints: [Ball, Hinge, Rope],
	geometry: [Triangles, Heights],
	character: True,
	bullet: True,
	history: 64,
	min_latency: 1,
	capacity: 4096,
	restore: True,
	readback_bytes: 0,
}

gpu : Phys.Caps
gpu = { ..cpu, name: "gpu", determinism: Device, dims3: False, shapes: [Sphere, Box], joints: [], geometry: [], character: False, bullet: False, history: 0, capacity: 200000, readback_bytes: 4194304 }

base : Phys.Config
base = Phys.config(1000)

flat : Phys.Config
flat = { ..base, dims: D2 }

ok : Phys.Config, Phys.Caps -> Bool
ok = |c, caps| Phys.admit(c, caps).is_ok()

why : Phys.Config, Phys.Caps -> List(Str)
why = |c, caps|
	match Phys.admit(c, caps) {
		Ok(_) => []
		Err(Refused(r)) => r
	}

expect ok(base, cpu) and ok(flat, gpu)

expect why({ ..base, latency: Fixed(0) }, { ..cpu, min_latency: 0 }) == ["latency: k or max must be 1 or 2"]
expect why({ ..base, latency: Fixed(3) }, cpu) == ["latency: k or max must be 1 or 2"]
expect why({ ..base, latency: WhenReady({ max: 3 }) }, cpu) == ["latency: k or max must be 1 or 2"]
expect ok({ ..base, latency: Fixed(2) }, cpu)

# A GPU world at Fixed(1) or WhenReady(max 1) is accepted.
expect ok({ ..flat, latency: Fixed(1) }, gpu) and ok({ ..flat, latency: WhenReady({ max: 1 }) }, gpu)

# A backend that does declare a minimum of 2 is held to it.
expect why(base, { ..cpu, min_latency: 2 }) == ["latency: below the backend's minimum"]
expect why({ ..base, latency: WhenReady({ max: 1 }) }, { ..cpu, min_latency: 2 }) == ["latency: below the backend's minimum"]

expect why({ ..base, max_steps: 0 }, cpu) == ["max_steps: must be 1 or more"]
expect ok({ ..base, capacity: 4096 }, cpu)
expect why({ ..base, capacity: 4097 }, cpu) == ["capacity: 0 or above the backend's limit"]
expect why({ ..base, capacity: 0 }, cpu) == ["capacity: 0 or above the backend's limit"]
expect why(base, gpu) == ["dims: the backend is 2D only"]
expect ok({ ..base, history: 64 }, cpu)
expect why({ ..base, history: 65 }, cpu) == ["history: above the backend's limit"]

# Lockstep: a gameplay world needs Exact, with no exception for equal GPUs.
expect why({ ..flat, sync: Lockstep }, gpu) == ["lockstep: a gameplay world needs an Exact backend"]
expect ok({ ..flat, sync: Lockstep, class: Cosmetic }, gpu)
expect ok({ ..base, sync: Lockstep }, cpu)
expect why({ ..base, sync: Lockstep, latency: WhenReady({ max: 2 }) }, cpu) == ["lockstep: WhenReady is not deterministic"]
expect why({ ..base, sync: Predict }, { ..cpu, restore: False }) == ["predict: the backend cannot restore a snapshot"]
expect ok({ ..base, sync: Local }, { ..cpu, restore: False })

# Append buffers: unsorted is Loose; sorted is Device only when it cannot overflow.
expect Phys.determinism(flat, gpu) == Device
expect Phys.determinism({ ..flat, events: Append({ sorted: False, cap: 5000 }) }, gpu) == Loose
expect Phys.determinism({ ..flat, events: Append({ sorted: True, cap: 1000 }) }, gpu) == Device
expect Phys.determinism({ ..flat, events: Append({ sorted: True, cap: 999 }) }, gpu) == Loose
expect Phys.determinism({ ..base, events: Append({ sorted: False, cap: 1 }) }, cpu) == Exact

# A Loose world is refused for Authority.
expect ok({ ..flat, sync: Authority }, gpu)
expect why({ ..flat, sync: Authority, events: Append({ sorted: False, cap: 5000 }) }, gpu) == ["authority: a Loose world cannot replay"]
expect ok({ ..flat, sync: Local, events: Append({ sorted: False, cap: 5000 }) }, gpu)

# The results of max_steps steps must fit one frame of readbacks.
expect {
	c = { ..flat, capacity: 40000 }
	need = Phys.result_bytes(c) * 4
	ok(c, { ..gpu, readback_bytes: need }) and why(c, { ..gpu, readback_bytes: need - 1 }) == ["readback: the results of one frame are above the backend's limit"]
}
expect ok({ ..flat, capacity: 200000, out: { poses: NoPoses, velocities: False } }, gpu)
expect Phys.pose_capacity({ ..base, out: { poses: Reporting, velocities: False } }) == 1000

prop : Phys.Spec
prop = Phys.solid(Box({ hx: 1.0, hy: 1.0, hz: 1.0 }), Phys.identity)

expect Phys.admit_body(prop, gpu) == Ok({})
expect Phys.admit_body({ ..prop, shape: Capsule({ r: 1.0, half: 1.0 }) }, gpu) == Err(Unsupported("shape"))
expect Phys.admit_body({ ..prop, kind: Character }, gpu) == Err(Unsupported("character body"))
expect Phys.admit_body({ ..prop, bullet: True }, gpu) == Err(Unsupported("continuous collision"))
expect Phys.admit_body({ ..prop, kind: Character, bullet: True }, cpu) == Ok({})
expect Phys.admit_body({ ..prop, shape: Loaded(Phys.Geometry.make(0, 0)), kind: Static }, gpu) == Err(Unsupported("shape"))

# A floor in one line. A field that the caller does not set has its default.
expect {
	floor = { ..Phys.solid(Box({ hx: 50.0, hy: 1.0, hz: 50.0 }), Phys.identity), kind: Static }
	floor == { kind: Static, shape: Box({ hx: 50.0, hy: 1.0, hz: 50.0 }), material: 0, layer: 1, mask: 1, report: False, bullet: False, at: Phys.identity }
		and Phys.velocity_of(floor) == Phys.still and Phys.walk_of(floor) == Phys.walk
}
expect Phys.velocity_of({ ..prop, velocity: { ..Phys.still, vy: 2.0 } }).vy == 2.0 and Phys.walk_of({ ..prop, walk: { ..Phys.walk, grace: 0 } }).grace == 0

# A pose record names at most 2^24 slots.
expect !ok({ ..base, capacity: 0x1000001 }, { ..cpu, capacity: 0xFFFFFFFF }) and ok({ ..base, capacity: 0x1000000 }, { ..cpu, capacity: 0xFFFFFFFF })

# A cap above 0 for joints or geometry needs a backend that has them.
expect ok({ ..base, joints_cap: 4, geometry_cap: 4 }, cpu) and ok(flat, gpu)
expect why({ ..flat, joints_cap: 1 }, gpu) == ["joints: the backend has none"]
expect why({ ..flat, geometry_cap: 1 }, gpu) == ["geometry: the backend loads none in a step"]

rope : Phys.JointSpec
rope = { a: Phys.Body.make(0, 0), b: To(Phys.Body.make(1, 0)), on_a: Phys.identity, on_b: Phys.identity, kind: Rope({ min: 0.0, max: 2.0, spring: Hard }), collide: True, break_at: Never }

expect {
	spring = { hertz: 2.0, damping: 1.0 }
	soft = { ..rope, kind: Rope({ min: 0.0, max: 2.0, spring: Soft(spring) }) }
	hinge = { ..rope, kind: Hinge({ lo: 0.0, hi: 1.0, motor: Off }) }
	driven = { ..rope, kind: Hinge({ lo: 0.0, hi: 1.0, motor: Speed({ target: 1.0, max: 2.0 }) }) }
	slide = { ..rope, kind: Slide({ lo: 0.0, hi: 1.0, motor: Hold({ target: 1.0, spring, max: 2.0 }) }) }
	all = { ..cpu, joints: [Slide, Hinge, Rope, Motor, Spring] }
	[rope, hinge].all(|j| Phys.admit_joint(j, cpu) == Ok({})) and [soft, driven].all(|j| Phys.admit_joint(j, cpu) == Err(Unsupported("motor or spring of a joint")))
		and [soft, driven, slide].all(|j| Phys.admit_joint(j, all) == Ok({}))
		and Phys.admit_joint(slide, cpu) == Err(Unsupported("joint")) and Phys.admit_joint({ ..rope, kind: Fixed }, all) == Err(Unsupported("joint"))
}
expect Phys.admit_joint({ ..rope, b: To(rope.a) }, cpu).is_err() and Phys.admit_joint({ ..rope, b: World }, cpu) == Ok({})

named : Phys.Layers
named = Phys.Layers.new(["ground", "player", "shot"])

expect named.bits(["ground"]) == 1 and named.bits(["shot", "player", "shot"]) == 6 and named.bits([]) == 0 and named.bit("Shot") == Err(Unknown)
expect Phys.Layers.fault(["a", "b", "a"]) == Twice("a") and Phys.Layers.fault(List.repeat("a", 33)) == TooMany

# The codec of a spec with loaded geometry keeps the handle, also one with the largest numbers.
expect {
	spec : Phys.Spec
	spec = { ..Phys.solid(Loaded(Phys.Geometry.make(3, 0xFFFF_FFFF)), { ..Phys.identity, y: 2 }), velocity: { ..Phys.still, vx: 7 } }
	back : Try(Phys.Spec, [InvalidJson(Str)])
	back = Json.parse(Json.to_str_try(spec) ?? crash "the spec cannot be saved")
	back.map_ok(|b| (b.shape == spec.shape, b.at.y, Phys.velocity_of(b).vx, Phys.walk_of(b) == Phys.walk)) == Ok((True, 2, 7, True))
}
