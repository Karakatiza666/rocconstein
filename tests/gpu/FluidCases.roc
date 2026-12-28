import rbgpu.Cpu
import rbgpu.Rg
import fluid.Smoke
import fluid.Sph
import Holds
import Rec

## The cases of fluid: a falling block of particles that meets a sphere and a box, and a grid
## fluid that two splats push.
FluidCases :: [].{}

# No particle leaves the box, passes the speed limit or is lost, and the fluid moves as a whole
# as it does on the CPU. All masses are equal, so the mean speed is the momentum.
pour_rules : Sph(Cpu.Buf, U32), Sph.Config -> List(Str)
pour_rules = |fx, cfg| {
	pair = fx.buffers()
	live = Float({ at: 24, low: 0.001, high: 1.0e9 })
	positions = { buffer: if (fx.side() == A) pair.a.id else pair.b.id, stride: 32, first: 0, count: cfg.capacity, at: 0, words: 3, live }
	speeds = { ..positions, at: 12 }
	[
		Holds.range("a particle is in the box", positions, cfg.radius, cfg.bounds.width - cfg.radius + 0.000001),
		Holds.length("the speed limit", speeds, 0, cfg.max_speed * 1.01),
		Holds.mean("the centre of the fluid", positions, 0.001),
		Holds.mean("the momentum of the fluid", speeds, 0.01),
		Holds.energy("the energy of the fluid", speeds, 0.98, 1.02),
	]
}

pour : Str, Sph.Config, U32 -> Str
pour = |name, cfg, steps| {
	r = Sph.on_cpu(cfg) ?? crash "cpu"
	graph = Sph.graph(cfg)
	ids = (Rg.layout(Sph.spec(cfg)) ?? crash "layout").map_with_index(|_, i| i.to_u64() + 1)
	start = r.fx
		.sphere({ x: 0.25, y: 0.2, z: 0.25, r: 0.1, vx: 0.2, vy: 0, vz: 0 })
		.box({ x: 0.4, y: 0.1, z: 0.3, hx: 0.08, hy: 0.08, hz: 0.08, vx: 0, vy: 0, vz: 0 })
	(emitted, rec0) = start.emit(Rec.new(r.cpu), { x: 0.15, y: 0.25, z: 0.15, nx: 6, ny: 6, nz: 6, vx: 0.3, vy: -0.5, vz: 0, jitter: 0.1, seed: 7 })
	var $fx = emitted
	var $rec = rec0
	var $frames = []
	var $step = 0.U32
	while $step < steps {
		(fx, rec) = $fx.step($rec, 0.016666667)
		$fx = fx
		(cpu, _) = rec.executor().end_frame()
		$rec = rec.with_cpu(cpu)
		$frames = $frames.append($rec.frame_with(ids, pour_rules($fx, cfg)))
		$rec = $rec.cleared()
		$step = $step + 1
	}
	cpu = $rec.executor()
	Rec.case({ name: "fluid ${name}", faults: cpu.faults().len(), kernels: graph.kernels, buffers: Rec.zeroed(cpu, ids), frames: $frames, extra: "" })
}

# No dye is below 0, and there is as much of it as on the CPU.
stir_rules : Smoke(Cpu.Buf, U32), Smoke.Config -> List(Str)
stir_rules = |fx, cfg| {
	pair = fx.buffers()
	dye = { buffer: if (fx.side() == A) pair.a.id else pair.b.id, stride: 16, first: 0, count: cfg.width * cfg.height, at: 0, words: 3, live: All }
	[
		Holds.range("the dye of a cell", dye, 0, 100),
		Holds.mean("the dye of the grid", dye, 0.00001),
	]
}

stir : Str, Smoke.Config, U32 -> Str
stir = |name, cfg, steps| {
	r = Smoke.on_cpu(cfg) ?? crash "cpu"
	graph = Smoke.graph(cfg)
	ids = (Rg.layout(Smoke.spec(cfg)) ?? crash "layout").map_with_index(|_, i| i.to_u64() + 1)
	var $fx = r.fx
	var $rec = Rec.new(r.cpu)
	var $frames = []
	var $step = 0.U32
	while $step < steps {
		t = $step.to_f32()
		(fx1, rec1) = $fx.splat($rec, { x: 4 + t, y: 7, radius: 4, vx: 6 - t, vy: -20, r: 1, g: 0.5, b: 0.1 })
		(fx2, rec2) = fx1.splat(rec1, { x: 11, y: 4 + t, radius: 5, vx: -15, vy: 4, r: 0.1, g: 0.3, b: 0.9 })
		(fx3, rec3) = fx2.step(rec2, 0.05)
		$fx = fx3
		(cpu, _) = rec3.executor().end_frame()
		$rec = rec3.with_cpu(cpu)
		$frames = $frames.append($rec.frame_with(ids, stir_rules($fx, cfg)))
		$rec = $rec.cleared()
		$step = $step + 1
	}
	cpu = $rec.executor()
	Rec.case({ name: "fluid ${name}", faults: cpu.faults().len(), kernels: graph.kernels, buffers: Rec.zeroed(cpu, ids), frames: $frames, extra: "" })
}

expect {
	dbg stir("Smoke 32x24", { ..Smoke.config(32, 24), iterations: 20, drag: 0.3 }, 8)
	dbg stir("Smoke viscous 17x11, odd turns", { ..Smoke.config(17, 11), iterations: 7, viscosity: 8, diffuse_iterations: 5 }, 4)
	Bool.True
}

# Two particles, and a third with a collider, at one point or 1e-20 apart. The square of such a
# distance is a denormal number, which a GPU can flush to 0.
meet : Str, F32 -> Str
meet = |name, off| {
	cfg = { ..Sph.config(4), gravity: { x: 0, y: 0, z: 0 }, substeps: 1 }
	r = Sph.on_cpu(cfg) ?? crash "cpu"
	ids = (Rg.layout(Sph.spec(cfg)) ?? crash "layout").map_with_index(|_, i| i.to_u64() + 1)
	at = |x, y| { x, y, z: 0.5, nx: 1, ny: 1, nz: 1, vx: 0, vy: 0, vz: 0, jitter: 0, seed: 7 }
	start = r.fx.sphere({ x: 0, y: 0.5, z: 0.5, r: 0.1, vx: 0, vy: 0, vz: 0 })
	(fx1, rec1) = start.emit(Rec.new(r.cpu), at(0.5, 0))
	(fx2, rec2) = fx1.emit(rec1, at(0.5, off))
	(fx3, rec3) = fx2.emit(rec2, at(off, 0.5))
	(fx4, rec) = fx3.step(rec3, 0.016666667)
	(cpu, _) = rec.executor().end_frame()
	pair = fx4.buffers()
	words = { buffer: if (fx4.side() == A) pair.a.id else pair.b.id, stride: 32, first: 0, count: 3, at: 0, words: 6, live: All }
	Rec.case({ name: "fluid ${name}", faults: cpu.faults().len(), kernels: Sph.graph(cfg).kernels, buffers: Rec.zeroed(cpu, ids), frames: [rec.with_cpu(cpu).frame_with(ids, [Holds.range("a particle is finite", words, -5, 5)])], extra: "" })
}

expect {
	dbg meet("Sph on one point", 0)
	dbg meet("Sph 1e-20 apart", 1.0e-20)
	dbg pour("D3 512", { ..Sph.config(512), substeps: 2, bounds: { width: 0.6, height: 0.6, depth: 0.6 } }, 8)
	dbg pour("D2 256", { ..Sph.config(256), dims: D2, substeps: 2, bounds: { width: 0.6, height: 0.6, depth: 0.6 } }, 8)
	Bool.True
}
