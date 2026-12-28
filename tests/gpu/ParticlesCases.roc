import particles.Particles
import rbgpu.Cpu
import rbgpu.Rg
import Holds
import Rec

## The cases of particles, with 4,096 of them: a cloud in a box with moving mirrors, the same
## with no mirrors, and a crowded plane with contacts.
ParticlesCases :: [].{}

styles : List(Particles.Style)
styles = [Particles.style, { ..Particles.style, gravity: -0.5, drag: 0.8, bounce: 0.2 }, { ..Particles.style, gravity: 0, drag: 0.1, bounce: 0.9 }]

cloud : Particles.Config
cloud = { ..Particles.config(4096, styles), radius: 0.05, walls: Walls({ low: { x: -3, y: 0, z: -3 }, high: { x: 3, y: 4, z: 3 } }) }

# The same particles live as on the CPU, none is outside of the walls, and the cloud moves as a
# whole as it does there. A contact can push a particle over a wall until its next step.
rules : Particles(Cpu.Buf, U32), Particles.Config -> List(Str)
rules = |fx, cfg| {
	live = Float({ at: 0, low: 0.000001, high: 1.0e9 })
	positions = { buffer: fx.ids().a, stride: 32, first: 0, count: cfg.capacity, at: 20, words: 3, live }
	speeds = { ..positions, at: 8 }
	over = if (Particles.collides(cfg)) 0.5 else 0
	both = |records| [records, { ..records, buffer: fx.ids().b }]
	[
		both(positions).map(|r| Holds.range("a particle is between the walls", { ..r, at: 24, words: 1 }, 0 - over, 4 + over)),
		both(positions).map(|r| Holds.mean("the centre of the cloud", r, 0.001)),
		both(speeds).map(|r| Holds.mean("the momentum of the cloud", r, 0.01)),
		both(speeds).map(|r| Holds.energy("the energy of the cloud", r, 0.99, 1.01)),
	].fold([], |out, some| out.concat(some))
}

# Bursts of the three styles fill the ring in the first frame. Lives end within the run.
shower : Str, Particles.Config, Bool, U32 -> Str
shower = |name, cfg, mirrored, steps| {
	r = Particles.on_cpu(cfg) ?? crash "cpu"
	graph = Particles.graph(cfg)
	ids = (Rg.layout(Particles.spec(cfg)) ?? crash "layout").map_with_index(|_, i| i.to_u64() + 1)
	burst = |style| {
		at: { x: style.to_f32() - 1, y: 1.5, z: 0.2 },
		toward: { x: 0.3, y: 1, z: 0.1 },
		spread: 3,
		speed: { min: 1, max: 9 },
		life: { min: 0.05, max: 1 },
		style,
		count: 1365,
		seed: 11 + style,
	}
	(fx0, rec0) = r.fx.emit(Rec.new(r.cpu), burst(0))
	(fx1, rec1) = fx0.emit(rec0, burst(1))
	(fx2, rec2) = fx1.emit(rec1, burst(2))
	var $fx = if mirrored {
		fx2.mirror_at({ x: 0.5, y: 2, z: 0.1, r: 0.6, vx: 1, vy: -2, vz: 0.5 }).mirror_at({ x: -1, y: 1, z: -0.2, r: 0.4, vx: 0, vy: 0, vz: 0 })
	} else {
		fx2
	}
	var $rec = rec2
	var $frames = []
	var $step = 0.U32
	while $step < steps {
		(fx, rec) = $fx.step($rec, 0.016666667)
		$fx = fx
		(cpu, _) = rec.executor().end_frame()
		$rec = rec.with_cpu(cpu)
		$frames = $frames.append($rec.frame_with(ids, rules($fx, cfg)))
		$rec = $rec.cleared()
		$step = $step + 1
	}
	cpu = $rec.executor()
	Rec.case({ name: "particles ${name}", faults: cpu.faults().len(), kernels: graph.kernels, buffers: Rec.zeroed(cpu, ids), frames: $frames, extra: "" })
}

# Two particles, and a third with a mirror, at one point or 1e-20 apart. The square of such a
# distance is a denormal number, which a GPU can flush to 0.
meet : Str, F32 -> Str
meet = |name, off| {
	cfg = { ..cloud, capacity: 4, styles: [{ ..Particles.style, gravity: 0 }], space: Flat, contacts: Contacts({ stiffness: 0.2 }) }
	r = Particles.on_cpu(cfg) ?? crash "cpu"
	ids = (Rg.layout(Particles.spec(cfg)) ?? crash "layout").map_with_index(|_, i| i.to_u64() + 1)
	burst = |x, y| { at: { x, y, z: 0 }, toward: { x: 1, y: 0, z: 0 }, spread: 0, speed: { min: 0, max: 0 }, life: { min: 1, max: 1 }, style: 0, count: 1, seed: 1 }
	(fx1, rec1) = r.fx.emit(Rec.new(r.cpu), burst(0, 2))
	(fx2, rec2) = fx1.emit(rec1, burst(off, 2))
	(fx3, rec3) = fx2.emit(rec2, burst(off, 1))
	(fx4, rec) = fx3.mirror_at({ x: 0, y: 1, z: 0, r: 0.3, vx: 0, vy: 0, vz: 0 }).step(rec3, 0.016666667)
	(cpu, _) = rec.executor().end_frame()
	words = |id| Holds.range("a particle is finite", { buffer: id, stride: 32, first: 0, count: 3, at: 8, words: 6, live: All }, -5, 5)
	Rec.case({ name: "particles ${name}", faults: cpu.faults().len(), kernels: Particles.graph(cfg).kernels, buffers: Rec.zeroed(cpu, ids), frames: [rec.with_cpu(cpu).frame_with(ids, [words(fx4.ids().a), words(fx4.ids().b)])], extra: "" })
}

# Particles at rest between walls of no thickness, which push them from side to side.
squeezed : Str
squeezed = {
	cfg = { ..cloud, capacity: 4, styles: [{ ..Particles.style, gravity: 0 }], walls: Walls({ low: { x: -3, y: 0, z: 0 }, high: { x: 3, y: 4, z: 0 } }) }
	r = Particles.on_cpu(cfg) ?? crash "cpu"
	ids = (Rg.layout(Particles.spec(cfg)) ?? crash "layout").map_with_index(|_, i| i.to_u64() + 1)
	(fx0, rec0) = r.fx.emit(Rec.new(r.cpu), { at: { x: 0, y: 2, z: 0 }, toward: { x: 1, y: 0, z: 0 }, spread: 0, speed: { min: 0, max: 0 }, life: { min: 1, max: 1 }, style: 0, count: 4, seed: 1 })
	var $fx = fx0
	var $rec = rec0
	var $frames = []
	for _ in 0.U32..<3 {
		(fx, rec) = $fx.step($rec, 0.016666667)
		$fx = fx
		(cpu, _) = rec.executor().end_frame()
		$rec = rec.with_cpu(cpu)
		$frames = $frames.append($rec.frame(ids))
		$rec = $rec.cleared()
	}
	cpu = $rec.executor()
	Rec.case({ name: "particles between walls of no thickness", faults: cpu.faults().len(), kernels: Particles.graph(cfg).kernels, buffers: Rec.zeroed(cpu, ids), frames: $frames, extra: "" })
}

expect {
	dbg squeezed
	dbg meet("on one point", 0)
	dbg meet("1e-20 apart", 1.0e-20)
	dbg shower("4096 in a box", cloud, Bool.False, 8)
	dbg shower("4096 with mirrors", cloud, Bool.True, 8)
	dbg shower("4096 with contacts", { ..cloud, space: Flat, contacts: Contacts({ stiffness: 0.2 }) }, Bool.True, 4)
	Bool.True
}
