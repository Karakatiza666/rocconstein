## The body tables of the CPU world: one list for each field, indexed by slot (0 to
## `capacity` - 1). The step loops read only the lists that they need (`Hot`: every step;
## `Cold`: on spawn, per pair, in snapshots). `alive` lists the live slots in ascending order,
## so a loop over it keeps the slot order of a loop over all slots.
import math.Quat
import math.Vec3
import phys.Phys
import Collide
import Keys
import Mesh

Bodies :: [].{

	## `flags`: the bits `live`, `act`, `asleep`, `report`, `bullet`.
	Hot : {
		p : List(Vec3.Vec3),
		q : List(Quat.Quat),
		v : List(Vec3.Vec3),
		w : List(Vec3.Vec3),
		lo : List(Vec3.Vec3),
		hi : List(Vec3.Vec3),
		flags : List(U8),
		layer : List(U32),
		mask : List(U32),
	}

	## `kind`: 0 static, 1 kinematic, 2 dynamic, 3 character (as on the wire). `air`,
	## `fall` and `walk`: the state and the rules of a character. `fall` is its velocity in the air
	## without its walk: up, and sideways from the moving body that it left. Zero on the ground.
	Cold : {
		gen : List(U32),
		kind : List(U32),
		shape : List(Phys.Shape),
		material : List(U32),
		inv_m : List(F32),
		inv_i : List(Vec3.Vec3),
		still : List(U32),
		air : List(U32),
		fall : List(Vec3.Vec3),
		walk : List(Phys.Walk),
	}

	## A drive of one step: `Push`, `Aim`, `Move`, and `Place` of a kinematic body. The other
	## drives act when they are read.
	Drive : { slot : U32, drive : Phys.Drive }

	live : U8
	live = 1

	act : U8
	act = 2

	asleep : U8
	asleep = 4

	report : U8
	report = 8

	bullet : U8
	bullet = 16

	is_on : U8, U8 -> Bool
	is_on = |flags, bit| flags.bitwise_and(bit) != 0

	## The flags with `bit` on or off.
	set_bit : U8, U8, Bool -> U8
	set_bit = |flags, bit, on| if (on) flags.bitwise_or(bit) else flags.bitwise_and(bit.bitwise_not())

	## `air` of a character that has not stood since its spawn or its last jump. Else `air` is the
	## number of steps since it last stood on the ground.
	no_ground : U32
	no_ground = 0xFFFFFFFF

	kind_static : U32
	kind_static = 0

	kind_kinematic : U32
	kind_kinematic = 1

	kind_dynamic : U32
	kind_dynamic = 2

	kind_character : U32
	kind_character = 3

	no_shape : Phys.Shape
	no_shape = Sphere({ r: 0.0 })

	empty_hot : Bodies.Hot
	empty_hot = { p: [], q: [], v: [], w: [], lo: [], hi: [], flags: [], layer: [], mask: [] }

	empty_cold : Bodies.Cold
	empty_cold = { gen: [], kind: [], shape: [], material: [], inv_m: [], inv_i: [], still: [], air: [], fall: [], walk: [] }

	## Tables of `cap` vacant slots.
	sized_hot : U64 -> Bodies.Hot
	sized_hot = |cap| {
		p: List.repeat(Vec3.zero, cap),
		q: List.repeat(Quat.identity, cap),
		v: List.repeat(Vec3.zero, cap),
		w: List.repeat(Vec3.zero, cap),
		lo: List.repeat(Vec3.zero, cap),
		hi: List.repeat(Vec3.zero, cap),
		flags: List.repeat(0, cap),
		layer: List.repeat(0, cap),
		mask: List.repeat(0, cap),
	}

	sized_cold : U64 -> Bodies.Cold
	sized_cold = |cap| {
		gen: List.repeat(0, cap),
		kind: List.repeat(0, cap),
		shape: List.repeat(Bodies.no_shape, cap),
		material: List.repeat(0, cap),
		inv_m: List.repeat(0.0, cap),
		inv_i: List.repeat(Vec3.zero, cap),
		still: List.repeat(0, cap),
		air: List.repeat(Bodies.no_ground, cap),
		fall: List.repeat(Vec3.zero, cap),
		walk: List.repeat(Phys.walk, cap),
	}

	## A new body from its spec in slot i (a slot in range). A mesh body is static.
	spawn : Bodies.Hot, Bodies.Cold, Mesh.Table, U64, Phys.Spec, U32, Bool -> (Bodies.Hot, Bodies.Cold)
	spawn = |hot, cold, meshes, i, spec, gen0, flat| {
		{ p, q, v, w, lo, hi, flags, layer, mask } = hot
		{ gen, kind, shape, material, inv_m, inv_i, still, air, fall, walk } = cold
		kind0 = match spec.kind {
			Static => Bodies.kind_static
			Kinematic => Bodies.kind_kinematic
			Dynamic => Bodies.kind_dynamic
			Character => Bodies.kind_character
		}
		k = if (Bodies.is_mesh(spec.shape)) Bodies.kind_static else kind0
		(im, ii) = Bodies.mass_of(spec.shape, k, flat)
		at_p = { x: spec.at.x, y: spec.at.y, z: spec.at.z }
		at_q = { x: spec.at.qx, y: spec.at.qy, z: spec.at.qz, w: spec.at.qw }
		speed = Phys.velocity_of(spec)
		(v0, w0) =
			if k == Bodies.kind_dynamic and flat {
				({ x: speed.vx, y: speed.vy, z: 0.0 }, { x: 0.0, y: 0.0, z: speed.wz })
			} else if k == Bodies.kind_dynamic {
				({ x: speed.vx, y: speed.vy, z: speed.vz }, { x: speed.wx, y: speed.wy, z: speed.wz })
			} else {
				(Vec3.zero, Vec3.zero)
			}
		(l, h) = Collide.bounds(meshes, spec.shape, at_p, at_q)
		f = Bodies.live.bitwise_or(if (spec.report) Bodies.report else 0).bitwise_or(if (spec.bullet) Bodies.bullet else 0)
		(
			{
				p: Keys.put(p, i, at_p),
				q: Keys.put(q, i, at_q),
				v: Keys.put(v, i, v0),
				w: Keys.put(w, i, w0),
				lo: Keys.put(lo, i, l),
				hi: Keys.put(hi, i, h),
				flags: Keys.put(flags, i, f),
				layer: Keys.put(layer, i, spec.layer),
				mask: Keys.put(mask, i, spec.mask),
			},
			{
				gen: Keys.put(gen, i, gen0),
				kind: Keys.put(kind, i, k),
				shape: Keys.put(shape, i, spec.shape),
				material: Keys.put(material, i, spec.material),
				inv_m: Keys.put(inv_m, i, im),
				inv_i: Keys.put(inv_i, i, ii),
				still: Keys.put(still, i, 0),
				air: Keys.put(air, i, Bodies.no_ground),
				fall: Keys.put(fall, i, { x: 0.0, y: if (k == Bodies.kind_character) speed.vy else 0.0, z: 0.0 }),
				walk: Keys.put(walk, i, Phys.walk_of(spec)),
			},
		)
	}

	## Mass is the volume of the 3D shape (density 1); in 2D (`flat`) a box has depth 1. Static,
	## kinematic and character bodies and meshes do not move by impulses.
	mass_of : Phys.Shape, U32, Bool -> (F32, Vec3.Vec3)
	mass_of = |s, kind, flat| {
		pi = 3.1415927
		(m, ix, iy, iz) =
			match s {
				Sphere(x) => {
					mass = 4.0 / 3.0 * pi * x.r * x.r * x.r
					i = 0.4 * mass * x.r * x.r
					(mass, i, i, i)
				}
				Box(h) => {
					hz = if (flat) 0.5 else h.hz
					mass = 8.0 * h.hx * h.hy * hz
					(mass, mass / 3.0 * (h.hy * h.hy + hz * hz), mass / 3.0 * (h.hx * h.hx + hz * hz), mass / 3.0 * (h.hx * h.hx + h.hy * h.hy))
				}
				Capsule(c) => {
					r2 = c.r * c.r
					m_cyl = pi * r2 * 2.0 * c.half
					m_cap = 4.0 / 3.0 * pi * r2 * c.r
					side = m_cyl * (3.0 * r2 + 4.0 * c.half * c.half) / 12.0 + m_cap * (0.4 * r2 + c.half * c.half)
					(m_cyl + m_cap, side, 0.5 * m_cyl * r2 + 0.4 * m_cap * r2, side)
				}
				_ => (0.0, 0.0, 0.0, 0.0)
			}
		inv = |x| if (x > 0.0) 1.0 / x else 0.0
		if kind != Bodies.kind_dynamic or m <= 0.0 {
			(0.0, Vec3.zero)
		} else {
			(inv(m), { x: inv(ix), y: inv(iy), z: inv(iz) })
		}
	}

	## A shape with static geometry of a `Mesh.Table`.
	is_mesh : Phys.Shape -> Bool
	is_mesh = |s|
		match s {
			Mesh(_) | Loaded(_) => True
			_ => False
		}

	pose_of : Vec3.Vec3, Quat.Quat -> Phys.Pose
	pose_of = |p, q| { x: p.x, y: p.y, z: p.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }

	velocity_of : Vec3.Vec3, Vec3.Vec3 -> Phys.Velocity
	velocity_of = |v, w| { vx: v.x, vy: v.y, vz: v.z, wx: w.x, wy: w.y, wz: w.z }

	## The live slots in ascending order, the live characters, the live static bodies and the
	## other live bodies, from the flags.
	index : List(U8), List(U32), Bodies.Index -> Bodies.Index
	index = |flags, kind, lists| {
		{ alive, chars, statics, moving } = lists
		# Room for every slot, so that more bodies later do not grow the lists.
		cap = flags.len()
		var $alive = Keys.room(alive.clear(), cap)
		var $chars = Keys.room(chars.clear(), cap)
		var $statics = Keys.room(statics.clear(), cap)
		var $moving = Keys.room(moving.clear(), cap)
		var $i = 0.U64
		while $i < flags.len() {
			if Bodies.is_on(flags.get($i) ?? 0, Bodies.live) {
				s = $i.to_u32_wrap()
				k = kind.get($i) ?? 0
				$alive = $alive.append(s)
				if k == Bodies.kind_static {
					$statics = $statics.append(s)
				} else {
					$moving = $moving.append(s)
				}
				if k == Bodies.kind_character {
					$chars = $chars.append(s)
				}
			}
			$i = $i + 1
		}
		{ alive: $alive, chars: $chars, statics: $statics, moving: $moving }
	}

	Index : { alive : List(U32), chars : List(U32), statics : List(U32), moving : List(U32) }
}
