import gpu.Cpu
import gpu.Gfx
import gpu.Rg
import gpu.Words
import math.Camera
import math.Math
import math.Vec3
import phys.Phys
import phys.Sim
import prims.Grid
import prims.Scan
import stage.Stage
import Steps
import StepsGpu
import "draw.wgsl" as draw_source : Str

## A population of particles in a ring of `capacity` slots on the GPU (`b`: its buffers, `p`:
## its pipelines). A burst writes new particles at the cursor of the ring, a step runs the graph,
## and a draw reads the particles in the vertex stage. Nothing comes back to the CPU.
##
## ```roc
## # In a load task
## fx = Particles.new!(gpu, compiler, config, |b| b.id)?
## art = Particles.handles(parts, RoccoGpu.make!(gpu, Particles.kit(stage_config, config, fx.ids()))?)
##
## # In a fixed step. `pen` is a `core.Encoder`
## (fx1, pen1) = fx.emit(pen, burst)
## (fx2, pen2) = fx1.clear_mirrors().mirror(sim, hero, 0.5).step(pen1, 1 / 60)
##
## # In a turn that draws
## stage2 = Particles.draw(stage1, art, fx2, Blend(0)).records(pen2.bytes())
## ```
Particles(b, p) :: {
	# The fields that a turn does not write, in a box, so that a turn does not copy their
	# bytes into the new model.
	fixed : Box({
		compiled : Rg.Compiled(p),
		cfg : Particles.Config,
	}),
	store : Rg.Store(b),
	cursor : U64,
	mirrors : List(Steps.Mirror),
}.{

	## `capacity`: slots of the ring. A full ring overwrites its oldest particles.
	## `styles`: at most 16. A burst names one by its place here.
	## `space`: in `Flat`, bursts stay in the plane of x and y, and particles can have contacts.
	## `gravity`: in units per second squared.
	## `radius`: of each particle for walls, mirrors and contacts.
	## `walls`: a box that holds the particles.
	## `contacts`: particles push each other. It needs `Flat`, walls and a radius. `stiffness`
	## is the part of the push that becomes speed.
	## `mirrors`: the most mirrors of a step.
	## `sim`: a point of the physics world is at `offset + scale * point`.
	Config : {
		capacity : U32,
		styles : List(Particles.Style),
		space : [Flat, Deep],
		gravity : Vec3.Vec3,
		radius : F32,
		walls : [NoWalls, Walls({ low : Vec3.Vec3, high : Vec3.Vec3 })],
		contacts : [NoContacts, Contacts({ stiffness : F32 })],
		mirrors : U32,
		sim : { scale : Vec3.Vec3, offset : Vec3.Vec3 },
	}

	## How particles look and move. The size and the colour go from `young` to `old` over the
	## life. Colours are `U32`, sRGB with straight alpha, r in the low byte.
	##
	## - `shape`: a soft glow, a disc, or the picture of a cell of a book (`Book.Image.cell`).
	## - `adds`: the light adds to what is behind, for fire and sparks.
	## - `light`: a factor of the light. Above 1, `Hdr` with bloom spreads it.
	## - `stretch`: a particle is longer by the way that it travels in so many seconds.
	## - `gravity`: a factor of the gravity of the population, negative for smoke that rises.
	## - `drag`: the part of the speed lost per second.
	## - `bounce`: the part of the speed kept at a wall or a mirror.
	Style : {
		shape : [Glow, Disc, Picture(U32)],
		young : { size : F32, colour : U32 },
		old : { size : F32, colour : U32 },
		adds : Bool,
		light : F32,
		stretch : F32,
		gravity : F32,
		drag : F32,
		bounce : F32,
	}

	## `count` new particles at a point. Their directions are within `spread` radians of `toward`,
	## and pi gives all directions. A `toward` of 0 gives no speed. Lives are in seconds. The
	## same `seed` at the same cursor gives the same particles.
	Burst : {
		at : Vec3.Vec3,
		toward : Vec3.Vec3,
		spread : F32,
		speed : { min : F32, max : F32 },
		life : { min : F32, max : F32 },
		style : U32,
		count : U32,
		seed : U32,
	}

	## The objects to draw a population with. `Particles.with_pages` sets `pages`.
	Handles : { world : U64, over : U64, records : U64, pages : U64, a : U64, b : U64 }

	## A white glow of size 1 that fades out.
	style : Particles.Style
	style = {
		shape: Glow,
		young: { size: 1, colour: 0xFFFF_FFFF },
		old: { size: 1, colour: 0x00FF_FFFF },
		adds: Bool.False,
		light: 1,
		stretch: 0,
		gravity: 1,
		drag: 0,
		bounce: 0.5,
	}

	## 3D with y up and no walls, in metres.
	config : U32, List(Particles.Style) -> Particles.Config
	config = |capacity, styles| {
		capacity,
		styles,
		space: Deep,
		gravity: { x: 0, y: -9.81, z: 0 },
		radius: 0.05,
		walls: NoWalls,
		contacts: NoContacts,
		mirrors: 16,
		sim: { scale: Vec3.one, offset: Vec3.zero },
	}

	## True when particles push each other.
	collides : Particles.Config -> Bool
	collides = |c| c.contacts != NoContacts and c.space == Flat and c.walls != NoWalls and c.radius > 0

	## The grid of the contacts: cells of two radii or more, at most 1024 in a row or column.
	grid : Particles.Config -> { cell : F32, cols : U32, rows : U32 }
	grid = |c|
		match c.walls {
			Walls(w) if Particles.collides(c) => {
				width = (w.high.x - w.low.x).max(0)
				height = (w.high.y - w.low.y).max(0)
				cell = (2 * c.radius).max(width.max(height) / 1023)
				{ cell, cols: (width / cell).to_u32_wrap() + 1, rows: (height / cell).to_u32_wrap() + 1 }
			}
			_ => { cell: 1, cols: 1, rows: 1 }
		}

	## The most mirrors of a step: `mirrors`, at most `capacity`.
	mirror_limit : Particles.Config -> U32
	mirror_limit = |c| c.mirrors.min(c.capacity)

	## The store of a population, for `gpu`.
	spec : Particles.Config -> Rg.Spec
	spec = |c| {
		base = [{ stride: 32, doubled: Bool.True }, { stride: 28, doubled: Bool.False }]
		streams =
			if Particles.collides(c) {
				g = Particles.grid(c)
				words = g.cols * g.rows + 1
				wide = |n| { stride: Grid.stride(n, c.capacity), doubled: Bool.False }
				four = { stride: 4, doubled: Bool.False }
				base.concat([four, wide(words), wide(words), four]).concat(Scan.levels(words).map(wide))
			} else {
				base
			}
		{
			capacity: c.capacity,
			streams,
			params_windows: 3,
			events: [],
			reads: [],
			latency: Fixed(1),
			max_steps: 4,
			stall_frames: 30,
			tag: 1,
		}
	}

	## The passes of one step: the move, and with contacts the cell of each particle, the grid
	## and the push.
	graph : Particles.Config -> Rg.Graph
	graph = |c| {
		move = { kernel: 0, binds: StepsGpu.step_binds({ mirrors: Fixed(1), params: Params(0), params_classes: Params(2), particles: Cur(0), result: Next(0) }), items: Slots, repeat: 1 }
		if Particles.collides(c) {
			g = Particles.grid(c)
			cells = g.cols * g.rows
			scratch = Scan.levels(cells + 1).map_with_index(|_, i| Fixed(6 + i.to_u32_wrap()))
			build = Grid.passes({ kernel: 3, params: 1, cells, keys: Fixed(2), counts: Fixed(3), starts: Fixed(4), sorted: Fixed(5), scratch })
			{
				kernels: [StepsGpu.step, StepsGpu.keys, StepsGpu.push].concat(Grid.kernels),
				passes: [move, { kernel: 1, binds: StepsGpu.keys_binds({ params: Params(0), particles: Cur(0), result: Fixed(2) }), items: Slots, repeat: 1 }]
					.concat(build)
					.append({ kernel: 2, binds: StepsGpu.push_binds({ params: Params(0), particles: Cur(0), sorted: Fixed(5), starts: Fixed(4), result: Next(0) }), items: Slots, repeat: 1 }),
			}
		} else {
			{ kernels: [StepsGpu.step], passes: [move] }
		}
	}

	## A population on a store and graph made elsewhere.
	from : Particles.Config, Rg.Store(b), Rg.Compiled(p) -> Particles(b, p)
	from = |cfg, store, compiled| { store, fixed: Box.box({ compiled, cfg }), cursor: 0, mirrors: List.with_capacity(Particles.mirror_limit(cfg).to_u64()) }

	## Load task: the buffers (owner `App`) and pipelines of a population. `maker` has
	## `core.GpuDevice.buffer!`, `compiler` is `core.Gpu`, `id` gives the handle of a buffer.
	new! : g, h, Particles.Config, (b -> U64) => Try(Particles(b, p), [Refused(Rg.Problem), Failed(e)])
		where [g.Rg.GpuMaker(b, sf, e), h.Rg.GpuCompiler(p, e)]
	new! = |maker, compiler, cfg, id| {
		store = Rg.new!(maker, Particles.spec(cfg), id)?
		compiled = Rg.compile!(compiler, store, Particles.graph(cfg))?
		Ok(Particles.from(cfg, store, compiled))
	}

	## A population on the CPU executor of `gpu`, with no GPU compute. Pass the `Cpu` to `emit`
	## and `step` as the pen. `upload` copies its particles to a GPU buffer for a draw.
	on_cpu : Particles.Config -> Try({ fx : Particles(Cpu.Buf, U32), cpu : Cpu }, Rg.Problem)
	on_cpu = |cfg| {
		r = Cpu.start(Particles.spec(cfg), Particles.graph(cfg))?
		Ok({ fx: Particles.from(cfg, r.store, r.compiled), cpu: r.cpu })
	}

	## The handles of the two particle buffers, for `kit`.
	ids : Particles(b, p) -> { a : U64, b : U64 }
	ids = |fx| {
		all = fx.store.handles()
		{ a: all.get(0) ?? 0, b: all.get(1) ?? 0 }
	}

	## The slot that the next new particle takes.
	cursor : Particles(b, p) -> U64
	cursor = |fx| fx.cursor

	## Write the particles of a burst into the ring, at most `capacity` of them.
	emit : Particles(b, p), e, Particles.Burst -> (Particles(b, p), e) where [e.write_header : e, b, U64, U32 -> e, e.u32 : e, U32 -> e]
	emit = |fx, pen, burst| {
		{ store, fixed, cursor: at, mirrors } = fx
		{ cfg, .. } = Box.unbox(fixed)
		cap = cfg.capacity.to_u64()
		count = burst.count.to_u64().min(cap)
		head = count.min(cap - at)
		aim = aim_of(burst, cfg.space)
		first = if (head == 0) pen else write_burst(store.put_range(pen, 0, at.to_u32_wrap(), head.to_u32_wrap()), burst, aim, at, head)
		rest = count - head
		written = if (rest == 0) first else write_burst(store.put_range(first, 0, 0, rest.to_u32_wrap()), burst, aim, at + head, rest)
		next = if (cap == 0) 0 else (at + count) % cap
		({ store, fixed, cursor: next, mirrors }, written)
	}

	## Forget the mirrors. They stay for every step until this.
	clear_mirrors : Particles(b, p) -> Particles(b, p)
	clear_mirrors = |fx| {
		{ store, fixed, cursor: at, mirrors } = fx
		{ store, fixed, cursor: at, mirrors: mirrors.clear() }
	}

	## A ball that particles bounce off, in units of the particles. Past `mirror_limit` it is
	## left out.
	mirror_at : Particles(b, p), Steps.Mirror -> Particles(b, p)
	mirror_at = |fx, m| {
		{ store, fixed, cursor: at, mirrors } = fx
		{ cfg, .. } = Box.unbox(fixed)
		kept = if (mirrors.len() < Particles.mirror_limit(cfg).to_u64()) mirrors.append(m) else mirrors
		{ store, fixed, cursor: at, mirrors: kept }
	}

	## The mirror of a body of a physics world, as a ball of `radius` in world units, at its pose
	## and velocity in the view (`Config.sim`; velocity 0 when the world gives none). A body that
	## is gone or not in the view gives no mirror.
	mirror : Particles(b, p), Sim(s), Phys.Body, F32 -> Particles(b, p)
	mirror = |fx, world, body, radius| {
		at =
			match world.pose(body) {
				Ok(pose) => pose
				Err(_) => return fx
			}
		v = world.velocity(body) ?? Phys.still
		{ scale, offset } = Box.unbox(fx.fixed).cfg.sim
		fx.mirror_at({
			x: offset.x + scale.x * at.x,
			y: offset.y + scale.y * at.y,
			z: offset.z + scale.z * at.z,
			r: radius * scale.x.abs(),
			vx: scale.x * v.vx,
			vy: scale.y * v.vy,
			vz: scale.z * v.vz,
		})
	}

	## One step of `dt` seconds: the params and mirrors, then the passes.
	step : Particles(b, p), e, F32 -> (Particles(b, p), e) where [e.write_header : e, b, U64, U32 -> e, e.u32 : e, U32 -> e, e.Rg.GpuPen(b, p)]
	step = |fx, pen, dt| {
		{ store, fixed, cursor: at, mirrors } = fx
		{ compiled, cfg, .. } = Box.unbox(fixed)
		g = Particles.grid(cfg)
		count = mirrors.len().to_u32_wrap()
		box = match cfg.walls {
			Walls(w) => w
			NoWalls => { low: Vec3.zero, high: Vec3.zero }
		}
		kick = match cfg.contacts {
			Contacts(c) if dt > 0 => c.stiffness / dt
			_ => 0
		}
		params = {
			dt,
			gx: cfg.gravity.x,
			gy: cfg.gravity.y,
			gz: cfg.gravity.z,
			radius: cfg.radius,
			walls: cfg.walls != NoWalls,
			low_x: box.low.x,
			low_y: box.low.y,
			low_z: box.low.z,
			high_x: box.high.x,
			high_y: box.high.y,
			high_z: box.high.z,
			mirrors: count,
			kick,
			cell: g.cell,
			cols: g.cols,
			rows: g.rows,
		}
		p0 = StepsGpu.params_pen(store.params(pen, 0, StepsGpu.params_bytes.to_u32_wrap()), params)
		p1 = if (Particles.collides(cfg)) Grid.params(store, p0, 1, { n: cfg.capacity, cells: g.cols * g.rows }) else p0
		styles = cfg.styles.len().min(most_styles)
		p2 = if (styles == 0) p1 else write_classes(store.params(p1, 2, (StepsGpu.class_bytes * styles).to_u32_wrap()), cfg.styles, 0, styles)
		p3 = if (count == 0) p2 else write_mirrors(store.put_range(p2, 1, 0, count), mirrors, 0)
		(stepped, p4) = store.step(compiled, p3)
		({ store: stepped, fixed, cursor: at, mirrors }, p4)
	}

	## For a CPU population: a `WriteBuffer` of its particles into `buffer` (`capacity` records
	## of 32 bytes). Make the kit with this buffer as both `a` and `b`.
	upload : Particles(Cpu.Buf, U32), Cpu, e, b -> e where [e.write_header : e, b, U64, U32 -> e, e.u32 : e, U32 -> e]
	upload = |fx, cpu, pen, buffer|
		match fx.store.current(0) {
			Ok(c) => write_bytes(pen.write_header(buffer, 0, 32 * Box.unbox(fx.fixed).cfg.capacity), cpu.bytes_of(c.buf), 0)
			Err(_) => pen
		}

	## The objects that draw a population from its two buffers (`ids`).
	kit : Stage.Config, Particles.Config, { a : U64, b : U64 } -> Gfx.Kit
	kit = |stage_config, cfg, buffers| {
		blank = { size: Fixed({ width: 1, height: 1 }), layers: 1, mips: 1, samples: 1, format: Rgba8, usage: [Sampled, CopyDst], data: [255, 255, 255, 255] }
		own = |id| { shape: 0, group: 3, entries: [OldBuf(id), Buf(0)] }
		{
			shapes: [shape(stage_config, Blend(0)), shape(stage_config, Over)],
			buffers: [{ size: 512, usage: [Uniform, CopyDst], data: style_bytes(cfg.styles) }, { size: 32, usage: [Storage, CopyDst], data: List.repeat(0, 32) }],
			textures: [blank],
			samplers: [{ filter: Linear, wrap: Clamp, compare: NoCompare, anisotropy: 1 }],
			groups: [{ shape: 0, group: 1, entries: [Buf(1), Buf(1), Tex(0), Samp(0), Tex(0)] }, own(buffers.a), own(buffers.b)],
		}
	}

	handles : Stage.Parts, Gfx.Made -> Particles.Handles
	handles = |parts, made| {
		group = |i| made.groups.get(i) ?? 0
		{ world: made.pipelines.get(0) ?? 0, over: made.pipelines.get(1) ?? 0, records: parts.records, pages: group(0), a: group(1), b: group(2) }
	}

	## Handles before the load. Nothing is drawn with them.
	no_handles : Particles.Handles
	no_handles = { world: 0, over: 0, records: 0, pages: 0, a: 0, b: 0 }

	## Take the pictures of a book, for styles with `Picture`: `Draw.Handles.group` of `draw`.
	with_pages : Particles.Handles, U64 -> Particles.Handles
	with_pages = |h, pages| { ..h, pages }

	## Draw the particles after the last step, in any phase but `Casters`. The particles of one
	## population have no order by distance.
	draw : Stage, Particles.Handles, Particles(b, p), Stage.Phase -> Stage
	draw = |stage, h, fx, phase| {
		pipeline = match phase {
			Casters => 0
			Over | Screen => h.over
			_ => h.world
		}
		if pipeline == 0 {
			stage
		} else {
			now = match fx.store.current(0) {
				Ok(c) => c.id
				Err(_) => 0
			}
			own = if (now == fx.ids().a) h.a else h.b
			count = Box.unbox(fx.fixed).cfg.capacity
			stage.draw(phase, |d| d.pipeline(pipeline).group(1, h.pages).group(2, h.records).group(3, own).draw({ vertices: 4, instances: count, first_vertex: 0, first_instance: 0 }))
		}
	}
}

# The places of styles in the params window and in draw.wgsl.
most_styles : U64
most_styles = 16

shape : Stage.Config, Stage.Phase -> Gfx.Shape
shape = |config, phase| {
	fit = Stage.fit_of(config, phase, Premultiplied)
	{
		contract: 1,
		source: Str.join_with([fit.prelude, StepsGpu.particle_wgsl, draw_source], ""),
		vertex: "vertex",
		fragment: "fragment",
		buffers: [],
		groups: [
			fit.group0,
			# As `Draw.page_slots` of `draw`, so that its group fits.
			[
				{ binding: 0, stages: BothStages, kind: Storage({ stride: 32 }) },
				{ binding: 1, stages: BothStages, kind: Storage({ stride: 32 }) },
				{ binding: 2, stages: FragmentStage, kind: Texture2dArray },
				{ binding: 3, stages: FragmentStage, kind: Sampler },
				{ binding: 4, stages: FragmentStage, kind: Texture2dArray },
			],
			fit.records,
			[
				{ binding: 0, stages: VertexStage, kind: Storage({ stride: 32 }) },
				{ binding: 1, stages: BothStages, kind: Uniform({ size: 512, dynamic: Bool.False }) },
			],
		],
		topology: TriangleStrip,
		cull: None,
		depth: fit.depth,
		color_targets: fit.color_targets,
		samples: fit.samples,
		bias: fit.bias,
	}
}

# The 16 records `Style` of draw.wgsl.
style_bytes : List(Particles.Style) -> List(U8)
style_bytes = |styles| {
	words = styles.take_first(most_styles).join_map(
		|s| {
			(kind, cell) = match s.shape {
				Glow => (0, 0)
				Disc => (1, 0)
				Picture(c) => (2, c.bitwise_and(0xFFFF))
			}
			[s.young.size.to_bits(), s.old.size.to_bits(), s.stretch.to_bits(), s.light.to_bits(), s.young.colour, s.old.colour, kind, cell + (if (s.adds) 0x1_0000 else 0)]
		},
	)
	Words.bytes_of(words.concat(List.repeat(0, 8 * most_styles - words.len())))
}

# A number from 0 to 1 for particle `i` of `seed` and `salt`.
noise : U32, U64, U32 -> F32
noise = |seed, i, salt| {
	a = i.to_u32_wrap().times_wrap(2654435761).bitwise_xor(seed.times_wrap(40503)).bitwise_xor(salt.times_wrap(0x9E3779B9))
	b = a.bitwise_xor(a.shr_zf_wrap(15)).times_wrap(2246822519)
	c = b.bitwise_xor(b.shr_zf_wrap(13)).times_wrap(3266489917)
	c.bitwise_xor(c.shr_zf_wrap(16)).shr_zf_wrap(8).to_f32() / 16777216
}

# The unit directions of a burst: `x` along `toward`, and `y` and `z` across it. In `Flat`,
# `z` is 0.
Aim : { x : Vec3.Vec3, y : Vec3.Vec3, z : Vec3.Vec3 }

aim_of : Particles.Burst, [Flat, Deep] -> Aim
aim_of = |burst, space|
	match space {
		Flat => {
			x = Vec3.normalize({ ..burst.toward, z: 0 })
			{ x, y: { x: -x.y, y: x.x, z: 0 }, z: Vec3.zero }
		}
		Deep => {
			x = Vec3.normalize(burst.toward)
			side = if (x.y.abs() < 0.9) { x: 0, y: 1, z: 0 } else { x: 1, y: 0, z: 0 }
			y = Vec3.normalize(Vec3.cross(side, x))
			{ x, y, z: Vec3.cross(x, y) }
		}
	}

# A direction within `spread` of `aim.x`: in `Flat` any angle is as likely as another, else any
# part of the sphere.
direction : Particles.Burst, Aim, U64 -> Vec3.Vec3
direction = |burst, aim, key|
	if aim.z == Vec3.zero {
		angle = burst.spread * (2 * noise(burst.seed, key, 1) - 1)
		Vec3.add(Vec3.scale(aim.x, Math.cos(angle)), Vec3.scale(aim.y, Math.sin(angle)))
	} else {
		along = 1 - noise(burst.seed, key, 1) * (1 - Math.cos(burst.spread))
		across = Math.sqrt((1 - along * along).max(0))
		turn = 6.2831853 * noise(burst.seed, key, 4)
		Vec3.add(Vec3.scale(aim.x, along), Vec3.add(Vec3.scale(aim.y, across * Math.cos(turn)), Vec3.scale(aim.z, across * Math.sin(turn))))
	}

# `left` particles of a burst from particle `key`. This and the writers below recurse, so that
# the pen keeps one owner.
write_burst : e, Particles.Burst, Aim, U64, U64 -> e where [e.u32 : e, U32 -> e]
write_burst = |pen, burst, aim, key, left|
	if left == 0 {
		pen
	} else {
		speed = burst.speed.min + (burst.speed.max - burst.speed.min) * noise(burst.seed, key, 2)
		life = burst.life.min + (burst.life.max - burst.life.min) * noise(burst.seed, key, 3)
		v = Vec3.scale(direction(burst, aim, key), speed)
		# 24 bits hold 16,777 seconds.
		whole = (life * 1000).max(0).min(16777215).to_u32_wrap()
		look = burst.style.min(15) + whole.shl_wrap(8)
		next = StepsGpu.particle_pen(pen, { x: burst.at.x, y: burst.at.y, z: burst.at.z, life, vx: v.x, vy: v.y, vz: v.z, look })
		write_burst(next, burst, aim, key + 1, left - 1)
	}

write_classes : e, List(Particles.Style), U64, U64 -> e where [e.u32 : e, U32 -> e]
write_classes = |pen, styles, i, end|
	match styles.get(i) {
		Ok(s) if i < end => write_classes(StepsGpu.class_pen(pen, { gravity: s.gravity, drag: s.drag, bounce: s.bounce }), styles, i + 1, end)
		_ => pen
	}

write_mirrors : e, List(Steps.Mirror), U64 -> e where [e.u32 : e, U32 -> e]
write_mirrors = |pen, mirrors, i|
	match mirrors.get(i) {
		Ok(m) => write_mirrors(StepsGpu.mirror_pen(pen, m), mirrors, i + 1)
		Err(_) => pen
	}

write_bytes : e, List(U8), U64 -> e where [e.u32 : e, U32 -> e]
write_bytes = |pen, bytes, at|
	if at + 4 > bytes.len() {
		pen
	} else {
		write_bytes(pen.u32(Words.get(bytes, at)), bytes, at + 4)
	}

# ---- Tests

Rec :: { words : List(U32) }.{
	write_header : Rec, Cpu.Buf, U64, U32 -> Rec
	write_header = |r, buf, offset, count| { words: r.words.append(0x0201).append(buf.id.to_u32_wrap()).append(offset.to_u32_wrap()).append(count) }

	u32 : Rec, U32 -> Rec
	u32 = |r, w| { words: r.words.append(w) }
}

rec : Rec
rec = { words: [] }

Run : { fx : Particles(Cpu.Buf, U32), cpu : Cpu }

# No gravity, walls or drag: each test turns on what it looks at.
bare : U32 -> Particles.Config
bare = |capacity| { ..Particles.config(capacity, [Particles.style]), gravity: Vec3.zero, radius: 1, mirrors: 4 }

boxed : Particles.Config -> Particles.Config
boxed = |c| { ..c, walls: Walls({ low: { x: -10, y: 0, z: 10 }, high: { x: 10, y: 10, z: 40 } }) }

run_of : Particles.Config -> Run
run_of = |cfg| Particles.on_cpu(cfg) ?? crash "on_cpu"

still : F32, F32, F32 -> Steps.Particle
still = |x, y, z| { x, y, z, life: 10, vx: 0, vy: 0, vz: 0, look: 10_000 * 256 }

moving : Steps.Particle, F32, F32, F32 -> Steps.Particle
moving = |p, vx, vy, vz| { x: p.x, y: p.y, z: p.z, life: p.life, vx, vy, vz, look: p.look }

# The records of `ps` from slot 0.
seed_with : Run, List(Steps.Particle) -> Run
seed_with = |r, ps| { fx: r.fx, cpu: ps.fold(r.fx.store.put_range(r.cpu, 0, 0, ps.len().to_u32_wrap()), StepsGpu.particle_pen) }

advance : Run, F32 -> Run
advance = |r, dt| {
	(fx, cpu) = r.fx.step(r.cpu, dt)
	{ fx, cpu }
}

mirrored : Run, List(Steps.Mirror) -> Run
mirrored = |r, ms| { fx: ms.fold(r.fx, |fx, m| fx.mirror_at(m)), cpu: r.cpu }

bytes_now : Run -> List(U8)
bytes_now = |r|
	match r.fx.store.current(0) {
		Ok(c) => r.cpu.bytes_of(c.buf)
		Err(_) => []
	}

one : Run, U64 -> Steps.Particle
one = |r, i| StepsGpu.particle_at(bytes_now(r), 32 * i)

# Particle 0 after one step of half a second.
after : Particles.Config, Steps.Particle -> Steps.Particle
after = |cfg, p| one(advance(seed_with(run_of(cfg), [p]), 0.5), 0)

close : F32, F32 -> Bool
close = |a, b| (a - b).abs() < 0.001

is_at : Steps.Particle, Vec3.Vec3, Vec3.Vec3 -> Bool
is_at = |p, at, v| close(p.x, at.x) and close(p.y, at.y) and close(p.z, at.z) and close(p.vx, v.x) and close(p.vy, v.y) and close(p.vz, v.z)

vec : F32, F32, F32 -> Vec3.Vec3
vec = |x, y, z| { x, y, z }

burst_of : U32 -> Particles.Burst
burst_of = |count| { at: vec(3, 4, 5), toward: vec(2, 0, 0), spread: 0, speed: { min: 2, max: 2 }, life: { min: 1, max: 1 }, style: 3, count, seed: 9 }

touching : Particles.Config
touching = { ..bare(8), space: Flat, contacts: Contacts({ stiffness: 0.5 }), walls: Walls({ low: vec(-10, -10, -10), high: vec(10, 10, 10) }) }

expect Particles.collides(touching) and Particles.grid(touching) == { cell: 2, cols: 11, rows: 11 }

# Contacts need all of their conditions.
expect
	[{ ..touching, contacts: NoContacts }, { ..touching, space: Deep }, { ..touching, walls: NoWalls }, { ..touching, radius: 0 }]
		.all(|c| !Particles.collides(c) and Particles.grid(c).cols == 1)

# Small particles in a wide field: the cells grow, at most 1024 in a row.
expect Particles.grid({ ..touching, radius: 0.25, walls: Walls({ low: vec(-1023, 0, 0), high: vec(1023, 1023, 1) }) }) == { cell: 2, cols: 1024, rows: 512 }

expect Particles.mirror_limit(Particles.config(8, [])) == 8 and Particles.mirror_limit(Particles.config(1000, [])) == 16

# Both graphs pass the checks at the default limits of WebGPU.
expect [{ ..bare(100000), walls: touching.walls }, { ..touching, capacity: 100000 }].all(|c| Rg.check(Particles.spec(c), Particles.graph(c), Rg.default_limits).is_ok())

# A burst is a header for its slots, then 8 words a particle in the order of their names. The
# look has the style and 1,000 ms.
expect {
	r = run_of(bare(8))
	(fx, pen) = r.fx.emit(rec, burst_of(2))
	f = |x| F32.to_bits(x)
	pen.words.take_first(12) == [0x0201, 1, 0, 64, f(1), 3 + 1000 * 256, f(2), 0, 0, f(3), f(4), f(5)] and pen.words.len() == 4 + 16 and fx.cursor() == 2
}

# The ring wraps with a second header from slot 0. A burst has at most `capacity` particles.
expect {
	r = run_of(bare(8))
	(fx, _) = r.fx.emit(rec, burst_of(6))
	(fx2, pen) = fx.emit(rec, burst_of(3))
	(fx3, full) = fx2.emit(rec, burst_of(100))
	pen.words.take_first(4) == [0x0201, 1, 192, 64] and pen.words.drop_first(4 + 16).take_first(4) == [0x0201, 1, 0, 32] and pen.words.len() == 8 + 24 and fx2.cursor() == 1 and full.words.len() == 8 + 64 and fx3.cursor() == 1
}

expect {
	r = run_of(bare(8))
	(fx, pen) = r.fx.emit(rec, burst_of(0))
	pen.words == [] and fx.cursor() == 0
}

# A style and a life past their ends take the last value.
expect {
	r = run_of(bare(8))
	(_, pen) = r.fx.emit(rec, { ..burst_of(1), style: 99, life: { min: 99999, max: 99999 } })
	pen.words.get(5) == Ok(0xFFFF_FF0F)
}

Spray : { least_along : F32, most_along : F32, least_speed : F32, most_speed : F32, least_life : F32, most_life : F32, across : Vec3.Vec3, deep : F32 }

# The ranges of the 64 particles of a burst. `along` is the cosine to `toward`.
spray_of : [Flat, Deep], Particles.Burst -> Spray
spray_of = |space, burst| {
	r = run_of({ ..bare(64), space })
	(fx, cpu) = r.fx.emit(r.cpu, { ..burst, count: 64 })
	run = { fx, cpu }
	aim = Vec3.normalize(burst.toward)
	first = { least_along: 2, most_along: -2, least_speed: 99, most_speed: 0, least_life: 99, most_life: 0, across: Vec3.zero, deep: 0 }
	List.repeat(0.U32, 64).map_with_index(|_, i| one(run, i)).fold(
		first,
		|s, p| {
			v = vec(p.vx, p.vy, p.vz)
			speed = Vec3.length(v)
			along = Vec3.dot(v, aim) / speed
			{
				least_along: s.least_along.min(along),
				most_along: s.most_along.max(along),
				least_speed: s.least_speed.min(speed),
				most_speed: s.most_speed.max(speed),
				least_life: s.least_life.min(p.life),
				most_life: s.most_life.max(p.life),
				across: Vec3.add(s.across, Vec3.scale(v, 1 / (64 * speed))),
				deep: s.deep.max(p.vz.abs()),
			}
		},
	)
}

# Directions within the spread and around all of `toward`, speeds and lives in their ranges.
expect {
	s = spray_of(Deep, { ..burst_of(0), toward: vec(0, 3, 0), spread: 0.5, speed: { min: 3, max: 5 }, life: { min: 1, max: 2 } })
	s.least_along > 0.877 and s.least_along < 0.9 and s.most_along > 0.99 and s.across.x.abs() < 0.1 and s.across.z.abs() < 0.1
		and s.least_speed > 2.999 and s.least_speed < 3.2 and s.most_speed < 5.001 and s.most_speed > 4.8
		and s.least_life >= 1 and s.least_life < 1.1 and s.most_life <= 2 and s.most_life > 1.9
}

# pi gives the whole sphere, or the whole circle in `Flat`, which stays in its plane.
expect {
	sphere = spray_of(Deep, { ..burst_of(0), spread: 3.1415927 })
	circle = spray_of(Flat, { ..burst_of(0), toward: vec(1, 1, 0), spread: 3.1415927 })
	narrow = spray_of(Flat, { ..burst_of(0), toward: vec(0, -1, 0), spread: 0.5 })
	sphere.least_along < -0.9 and sphere.most_along > 0.9 and Vec3.length(sphere.across) < 0.25 and sphere.deep > 1.5
		and circle.least_along < -0.9 and circle.most_along > 0.9 and Vec3.length(circle.across) < 0.25 and circle.deep == 0
		and narrow.least_along > 0.877 and narrow.least_along < 0.9 and narrow.across.x.abs() < 0.1
}

# Gravity, then drag, then the move with the new speed. The life goes down.
expect {
	style = { ..Particles.style, drag: 0.5 }
	p = after({ ..bare(4), styles: [style], gravity: vec(2, 4, 6) }, moving(still(1, 1, 1), 3, 0, 0))
	is_at(p, vec(2.5, 1.75, 2.125), vec(3, 1.5, 2.25)) and p.life == 9.5 and p.look == 10_000 * 256
}

# Each particle moves by its own style. A style without a record has no gravity.
expect {
	styles = [Particles.style, { ..Particles.style, gravity: -1 }, { ..Particles.style, drag: 4 }]
	look = |p, n| { ..p, look: p.look + n }
	p = moving(still(0, 0, 0), 2, 0, 0)
	r = advance(seed_with(run_of({ ..bare(4), styles, gravity: vec(0, -4, 0) }), [p, look(p, 1), look(p, 2), look(p, 3)]), 0.5)
	is_at(one(r, 0), vec(1, -1, 0), vec(2, -2, 0)) and is_at(one(r, 1), vec(1, 1, 0), vec(2, 2, 0)) and is_at(one(r, 2), vec(0, 0, 0), vec(0, 0, 0)) and is_at(one(r, 3), vec(1, 0, 0), vec(2, 0, 0)) and r.cpu.faults() == []
}

# More than 16 styles do not write past the window.
expect {
	r = advance(seed_with(run_of({ ..bare(4), styles: List.repeat(Particles.style, 40) }), [still(1, 2, 3)]), 0.5)
	r.cpu.faults() == [] and is_at(one(r, 0), vec(1, 2, 3), Vec3.zero)
}

# A dead particle does not move, and the second step goes on from the first.
expect {
	r = seed_with(run_of({ ..bare(4), gravity: vec(0, 4, 0) }), [{ ..still(1, 1, 1), life: 0 }, still(5, 5, 5)])
	r2 = advance(advance(r, 0.5), 0.5)
	is_at(one(r2, 0), vec(1, 1, 1), Vec3.zero) and one(r2, 0).life == 0 and is_at(one(r2, 1), vec(5, 8, 5), vec(0, 4, 0))
}

# The six walls, a radius away. The speed turns back, times the bounce.
expect {
	at = |p, v| after(boxed(bare(4)), moving(still(p.x, p.y, p.z), v.x, v.y, v.z))
	is_at(at(vec(-8, 5, 20), vec(-4, 0, 0)), vec(-9, 5, 20), vec(2, 0, 0))
		and is_at(at(vec(8, 5, 20), vec(4, 0, 0)), vec(9, 5, 20), vec(-2, 0, 0))
		and is_at(at(vec(0, 2, 20), vec(0, -4, 0)), vec(0, 1, 20), vec(0, 2, 0))
		and is_at(at(vec(0, 8, 20), vec(0, 4, 0)), vec(0, 9, 20), vec(0, -2, 0))
		and is_at(at(vec(0, 5, 12), vec(0, 0, -4)), vec(0, 5, 11), vec(0, 0, 2))
		and is_at(at(vec(0, 5, 38), vec(0, 0, 4)), vec(0, 5, 39), vec(0, 0, -2))
}

ball : F32, F32, F32, F32 -> Steps.Mirror
ball = |x, y, z, r| { x, y, z, r, vx: 0, vy: 0, vz: 0 }

# A mirror pushes a particle to its rim (its radius and that of the particle) and turns the
# speed into it back, along each axis.
expect {
	hit = |v, m| one(advance(mirrored(seed_with(run_of(bare(4)), [moving(still(0, 0, 0), v.x, v.y, v.z)]), [m]), 0.5), 0)
	is_at(hit(vec(4, 0, 0), ball(4, 0, 0, 2)), vec(1, 0, 0), vec(-2, 0, 0))
		and is_at(hit(vec(0, 4, 0), ball(0, 4, 0, 2)), vec(0, 1, 0), vec(0, -2, 0))
		and is_at(hit(vec(0, 0, 4), ball(0, 0, 4, 2)), vec(0, 0, 1), vec(0, 0, -2))
}

# A moving mirror gives a particle at rest its speed and the bounce. One that moves away leaves
# the speed.
expect {
	r0 = seed_with(run_of(bare(4)), [still(1, 0, 0), still(9, 0, 0), still(0, 0, 41)])
	along = |m, vx, vz| { x: m.x, y: m.y, z: m.z, r: m.r, vx, vy: 0, vz }
	r = advance(mirrored(r0, [along(ball(0, 0, 0, 1), 3, 0), along(ball(10, 0, 0, 1), 3, 0), along(ball(0, 0, 40, 1), 0, 3)]), 0.5)
	is_at(one(r, 0), vec(2, 0, 0), vec(4.5, 0, 0)) and is_at(one(r, 1), vec(8, 0, 0), Vec3.zero) and is_at(one(r, 2), vec(0, 0, 42), vec(0, 0, 4.5))
}

# A particle in the middle of a mirror leaves it toward -y.
expect is_at(one(advance(mirrored(seed_with(run_of(bare(4)), [still(3, 3, 3)]), [ball(3, 3, 3, 2)]), 0.5), 0), vec(3, 0, 3), Vec3.zero)

# Mirrors stay until cleared, and at most `mirror_limit` of them.
expect {
	r0 = seed_with(run_of(bare(4)), [still(40, 0, 0)])
	full = mirrored(r0, [ball(0, 0, 0, 1), ball(10, 0, 0, 1), ball(20, 0, 0, 1), ball(30, 0, 0, 1), ball(40, 0, 0, 1)])
	gone = full.fx.clear_mirrors()
	last = mirrored({ fx: gone, cpu: r0.cpu }, [ball(40, 0, 0, 1)])
	is_at(one(advance(full, 0.5), 0), vec(40, 0, 0), Vec3.zero) and full.fx.mirrors.len() == 4 and gone.mirrors.is_empty() and is_at(one(advance(last, 0.5), 0), vec(40, -2, 0), Vec3.zero)
}

pushed : List(Steps.Particle) -> Run
pushed = |ps| advance(seed_with(run_of(touching), ps), 0.5)

# Two that overlap part by half each, and the push becomes speed.
expect {
	r = pushed([still(-5, 5, 0), still(-4, 5, 0)])
	is_at(one(r, 0), vec(-5.5, 5, 0), vec(-0.5, 0, 0)) and is_at(one(r, 1), vec(-3.5, 5, 0), vec(0.5, 0, 0)) and r.cpu.faults() == []
}

# In two cells, across and down: both find each other. Two on one point part by slot.
expect {
	r = pushed([still(3.5, 3.5, 0), still(4.5, 4.5, 0), still(0, 0, 0), still(0, 0, 0)])
	(a, b) = (one(r, 0), one(r, 1))
	a.x < 3.5 and a.y < 3.5 and close(a.x, a.y) and close(a.vy, a.y - 3.5) and b.x > 4.5 and close(b.x + a.x, 8) and is_at(one(r, 2), vec(-1, 0, 0), vec(-1, 0, 0)) and is_at(one(r, 3), vec(1, 0, 0), vec(1, 0, 0))
}

# Two particles 1e-20 apart part by slot, and one 1e-20 from the middle of a mirror leaves it
# toward -y, as on one point.
expect {
	r = pushed([still(5, 1.0e-20, 0), still(5, 0, 0)])
	hit = one(advance(mirrored(seed_with(run_of(bare(4)), [still(1.0e-20, 3, 0)]), [ball(0, 3, 0, 2)]), 0.5), 0)
	is_at(one(r, 0), vec(4, 0, 0), vec(-1, 0, 0)) and is_at(one(r, 1), vec(6, 0, 0), vec(1, 0, 0)) and is_at(hit, Vec3.zero, Vec3.zero)
}

# Two that only touch and a dead one inside another stay.
expect {
	r = pushed([still(5, 5, 0), still(7, 5, 0), { ..still(0, 0, 0), life: -1 }, still(0.5, 0, 0)])
	is_at(one(r, 0), vec(5, 5, 0), Vec3.zero) and is_at(one(r, 1), vec(7, 5, 0), Vec3.zero) and is_at(one(r, 2), Vec3.zero, Vec3.zero) and is_at(one(r, 3), vec(0.5, 0, 0), Vec3.zero)
}

# The cell of a live particle is its row times the columns plus its column, held inside the
# grid. A dead one is in none.
expect {
	r = seed_with(run_of(touching), [still(-5, 3, 0), still(90, 90, 0), still(-90, -90, 0), { ..still(5, 5, 0), life: 0 }])
	k : Steps.Params
	k = { dt: 0, gx: 0, gy: 0, gz: 0, radius: 1, walls: Bool.True, low_x: -10, low_y: -10, low_z: 0, high_x: 10, high_y: 10, high_z: 0, mirrors: 0, kick: 0, cell: 2, cols: 11, rows: 11 }
	b = { params: StepsGpu.ParamsView.of(StepsGpu.params_put(List.repeat(0, 68), 0, k)), particles: StepsGpu.ParticleView.of(bytes_now(r)) }
	[0, 1, 2, 3].map(|i| Steps.keys(i, b)) == [6 * 11 + 2, 120, 0, 0xFFFF_FFFF]
}

flat_stage : Stage.Config
flat_stage = { ..Stage.flat, frame_bytes: 8192 }

art : Particles.Handles
art = { world: 40, over: 41, records: 42, pages: 43, a: 44, b: 45 }

drawn : Run, Particles.Handles, Stage.Phase -> List(U32)
drawn = |r, h, phase| drawn_on(flat_stage, r, h, phase)

# With a sun, so that a stage with shadows has the pass for them.
drawn_on : Stage.Config, Run, Particles.Handles, Stage.Phase -> List(U32)
drawn_on = |on, r, h, phase| {
	eye = Deep(Camera.look_at({ x: 0, y: 2, z: -9 }, Vec3.zero))
	lit = Stage.new(on).install(Stage.no_parts).turn().begin(eye, { width: 10, height: 10, scale: 1 }).light(Sun({ toward: vec(1, 2, 0), colour: Vec3.one, casts: True }))
	Words.words_of(Particles.draw(lit, h, r.fx, phase).finish().commands())
}

holds : List(U32), List(U32) -> Bool
holds = |list, part| {
	var $found = Bool.False
	var $i = 0.U64
	while $i + part.len() <= list.len() {
		$found = $found or list.sublist({ start: $i, len: part.len() }) == part
		$i = $i + 1
	}
	$found
}

draw_words : U32, U32 -> List(U32)
draw_words = |pipeline, own| [0x0002_0103, pipeline, 0x0004_0104, 1, 43, 0, 0x0004_0104, 2, 42, 0, 0x0004_0104, 3, own, 0, 0x0005_0107, 4, 8, 0, 0]

# One draw of every slot, from the buffer that holds the last step, with the pipeline of the
# phase.
expect {
	r = run_of(bare(8))
	r1 = advance(r, 0.5)
	holds(drawn(r, art, Blend(0)), draw_words(40, 44)) and holds(drawn(r1, art, Opaque), draw_words(40, 45)) and holds(drawn(advance(r1, 0.5), art, Screen), draw_words(41, 44)) and holds(drawn(r, art, Over), draw_words(41, 44))
}

# Nothing before the load, and no shadows.
expect {
	r = run_of(bare(8))
	empty = drawn(r, Particles.no_handles, Blend(0))
	!holds(empty, [0x0005_0107, 4, 8]) and !holds(drawn_on(Stage.solid, r, art, Casters), [0x0005_0107, 4, 8]) and holds(drawn_on(Stage.solid, r, art, Opaque), draw_words(40, 44))
}

# The kit has the slots of the pipelines, the styles in 512 bytes, and a group for each buffer.
expect {
	picture = { ..Particles.style, shape: Picture(7), adds: Bool.True, light: 2, stretch: 0.5, young: { size: 3, colour: 5 }, old: { size: 4, colour: 6 } }
	kit = Particles.kit(flat_stage, { ..bare(8), styles: [{ ..picture, shape: Disc, adds: Bool.False }, picture] }, { a: 8, b: 9 })
	made = { pipelines: [40, 41], buffers: [], textures: [], samplers: [], groups: [43, 44, 45] }
	f = |x| F32.to_bits(x)
	styles = (kit.buffers.get(0) ?? { size: 0, usage: [], data: [] }).data
	kit.shapes.len() == 2 and styles.len() == 512 and Words.words_of(styles.take_first(64)) == [f(3), f(4), f(0.5), f(2), 5, 6, 1, 0, f(3), f(4), f(0.5), f(2), 5, 6, 2, 0x1_0007]
		and kit.groups.map(|g| (g.group, g.entries)) == [(1, [Buf(1), Buf(1), Tex(0), Samp(0), Tex(0)]), (3, [OldBuf(8), Buf(0)]), (3, [OldBuf(9), Buf(0)])]
		and Particles.handles({ ..Stage.no_parts, records: 42 }, made) == art
		and Particles.with_pages(art, 99) == { ..art, pages: 99 }
}

# A CPU population: its particles go to a GPU buffer.
expect {
	r = advance(seed_with(run_of(bare(2)), [still(1, 2, 3), still(4, 5, 6)]), 0.5)
	target : Cpu.Buf
	target = { id: 50, len: 64 }
	words = r.fx.upload(r.cpu, rec, target).words
	words.take_first(4) == [0x0201, 50, 0, 64] and words.drop_first(4) == Words.words_of(bytes_now(r)) and r.fx.ids() == { a: 1, b: 2 }
}

# A physics backend that runs nothing: the poses of a new world are those of the specs.
Idle := {}.{
	caps : Idle -> Phys.Caps
	caps = |_| {
		name: "idle",
		version: 1,
		determinism: Exact,
		dims3: True,
		shapes: [Sphere],
		joints: [],
		geometry: [],
		character: False,
		bullet: False,
		history: 0,
		min_latency: 1,
		capacity: 8,
		restore: False,
		readback_bytes: 0,
	}

	send : Idle, p, U64, List(U8) -> (Idle, p)
	send = |b, p, _, _| (b, p)
}

# The mirror of a body: its place scaled and moved, its radius scaled. A removed body has none.
expect {
	spec : Phys.Spec
	spec = { ..Phys.solid(Sphere({ r: 1.0 }), { ..Phys.identity, x: 2, y: 3, z: 4 }), kind: Kinematic }
	world = match Sim.start(Phys.config(8), Idle.{}) {
		Ok(w) => w
		Err(_) => crash "sim"
	}
	(world2, added) = world.add(spec)
	body = added ?? crash "add"
	mirrors = |sim, from| run_of({ ..bare(4), sim }).fx.mirror(from, body, 0.5).mirrors.map(|m| (m.x, m.y, m.z, m.r, m.vx))
	scaled = { scale: vec(10, -10, 2), offset: vec(100, 200, 300) }
	mirrors(scaled, world2) == [(120, 170, 308, 5, 0)] and mirrors(scaled, world2.remove(body)) == [] and mirrors({ scale: vec(-10, 10, 1), offset: Vec3.zero }, world2) == [(-20, 30, 4, 5, 0)]
}
