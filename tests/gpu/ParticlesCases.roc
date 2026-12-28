import particles.Particles
import rbgpu.Rg
import Rec

## The cases of particles, with 4,096 of them: a cloud in a box with moving mirrors, the same
## with no mirrors, and a crowded plane with contacts.
ParticlesCases :: [].{}

styles : List(Particles.Style)
styles = [Particles.style, { ..Particles.style, gravity: -0.5, drag: 0.8, bounce: 0.2 }, { ..Particles.style, gravity: 0, drag: 0.1, bounce: 0.9 }]

cloud : Particles.Config
cloud = { ..Particles.config(4096, styles), radius: 0.05, walls: Walls({ low: { x: -3, y: 0, z: -3 }, high: { x: 3, y: 4, z: 3 } }) }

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
		$frames = $frames.append($rec.frame(ids))
		$rec = $rec.cleared()
		$step = $step + 1
	}
	cpu = $rec.executor()
	Rec.case({ name: "particles ${name}", faults: cpu.faults().len(), kernels: graph.kernels, buffers: Rec.zeroed(cpu, ids), frames: $frames, extra: "" })
}

expect {
	dbg shower("4096 in a box", cloud, Bool.False, 8)
	dbg shower("4096 with mirrors", cloud, Bool.True, 8)
	dbg shower("4096 with contacts", { ..cloud, space: Flat, contacts: Contacts({ stiffness: 0.2 }) }, Bool.True, 4)
	Bool.True
}
