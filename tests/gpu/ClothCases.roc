import rbgpu.Cpu
import rbgpu.Rg
import cloth.Cloth
import Holds
import Rec

## The cases of cloth: a curtain with a sphere, a capsule and a box collider, wind, and a pin
## that is released and set again.
ClothCases :: [].{}

# The cloth stays above the ground, hangs where it does on the CPU, and its pins hold.
rules : Cloth(Cpu.Buf, U32), Cloth.Config -> List(Str)
rules = |c, cfg| {
	records = |id, live| { buffer: id, stride: 16, first: 0, count: cfg.cols * cfg.rows, at: 0, words: 3, live }
	positions = (c.positions() ?? crash "positions").id
	free = records(positions, Float({ at: 12, low: 0.001, high: 1.0e9 }))
	pinned = records(positions, Float({ at: 12, low: 0, high: 0 }))
	normals = records((c.normals() ?? crash "normals").id, All)
	low = match cfg.ground {
		Ground(y) => y + cfg.thickness
		NoGround => 0
	}
	[
		Holds.range("free vertices are above the ground", { ..free, at: 4, words: 1 }, low - 0.000001, 3),
		Holds.length("a normal has the length 1", normals, 0.999999, 1.000001),
		Holds.place("a pinned vertex does not move", pinned, 0),
		Holds.place("the shape of the cloth", free, 0.01),
	]
}

curtain : Str, Cloth.Config, U32 -> Str
curtain = |name, cfg, steps| {
	r = Cloth.on_cpu(cfg) ?? crash "cpu"
	graph = Cloth.graph(cfg)
	ids = (Rg.layout(Cloth.spec(cfg)) ?? crash "layout").map_with_index(|_, i| i.to_u64() + 1)
	h = 0.38268343
	w = 0.9238795
	var $cloth = r.cloth
		.add_collider(Sphere({ at: { x: -0.2, y: 1.6, z: -0.08 }, r: 0.2 }))
		.add_collider(Capsule({ a: { x: 0.1, y: 1.4, z: -0.1 }, b: { x: 0.4, y: 1.5, z: 0.05 }, r: 0.1 }))
		.add_collider(Box({ at: { x: 0.2, y: 1.75, z: 0.06 }, half: { x: 0.15, y: 0.1, z: 0.08 }, turn: { x: 0, y: h, z: 0, w } }))
	# The commands of `init` are those of the first frame.
	var $rec = $cloth.init(Rec.new(r.cpu))
	var $frames = []
	var $step = 0.U32
	while $step < steps {
		$cloth = $cloth.set_wind({ x: 0.5, y: 0, z: if ($step % 10 < 5) 3 else -1 })
		(c2, rec) = $cloth.step($rec, 0.016666667)
		$cloth = c2
		$rec = rec
		if $step == 8 {
			$rec = $cloth.release($rec, 0)
		}
		if $step == 12 {
			$rec = $cloth.pin($rec, 0, { x: -0.6, y: 1.9, z: 0.1 })
		}
		(cpu, _) = $rec.executor().end_frame()
		$rec = $rec.with_cpu(cpu)
		$frames = $frames.append($rec.frame_with(ids, rules($cloth, cfg)))
		$rec = $rec.cleared()
		$step = $step + 1
	}
	cpu = $rec.executor()
	Rec.case({ name: "cloth ${name}", faults: cpu.faults().len(), kernels: graph.kernels, buffers: Rec.zeroed(cpu, ids), frames: $frames, extra: "" })
}

# A cloth at rest with a pin and three colliders on its vertices, at the same place or 1e-20 off:
# the square of such a distance is a denormal number, which a GPU can flush to 0. The
# coordinates and edge lengths are exact in F32, so no rounding moves the vertices before they
# meet. Vertices 0, 6, 12 and 18 have z = 0.
on_vertices : Str, F32 -> Str
on_vertices = |name, off| {
	cfg = { ..Cloth.config(5, 4), origin: { x: 0, y: 0, z: 0 }, right: { x: 0.0625, y: 0.125, z: 0.125 }, down: { x: 0.125, y: 0.0625, z: -0.125 }, pins: [], gravity: { x: 0, y: 0, z: 0 }, substeps: 1, iterations: 2 }
	r = Cloth.on_cpu(cfg) ?? crash "cpu"
	ids = (Rg.layout(Cloth.spec(cfg)) ?? crash "layout").map_with_index(|_, i| i.to_u64() + 1)
	cloth = r.cloth
		.add_collider(Sphere({ at: { x: 0, y: 0, z: off }, r: 0.01 }))
		.add_collider(Capsule({ a: { x: 0.375, y: 0.375, z: 0 }, b: { x: 0.375, y: 0.375, z: off }, r: 0.01 }))
		.add_collider(Box({ at: { x: 0.5625, y: 0.5625, z: off }, half: { x: 0.01, y: 0.01, z: 0.01 }, turn: { x: 0, y: 0, z: 0, w: 1 } }))
	pinned = cloth.pin(cloth.init(Rec.new(r.cpu)), 7, { x: 0.1875, y: 0.1875, z: off })
	(c2, rec) = cloth.step(pinned, 0.016666667)
	(cpu, _) = rec.executor().end_frame()
	records = |id| { buffer: id, stride: 16, first: 0, count: 20, at: 0, words: 4, live: All }
	holds = [
		Holds.range("a vertex is finite", records((c2.positions() ?? crash "positions").id), -5, 5),
		Holds.range("a normal is finite", records((c2.normals() ?? crash "normals").id), -1.01, 1.01),
	]
	Rec.case({ name: "cloth ${name}", faults: cpu.faults().len(), kernels: Cloth.graph(cfg).kernels, buffers: Rec.zeroed(cpu, ids), frames: [rec.with_cpu(cpu).frame_with(ids, holds)], extra: "" })
}

expect {
	dbg on_vertices("on one point", 0)
	dbg on_vertices("1e-20 apart", 1.0e-20)
	dbg curtain("curtain 12x10", { ..Cloth.config(12, 10), substeps: 4, iterations: 2, ground: Ground(1.2) }, 30)
	dbg curtain("curtain 8x8 default", Cloth.config(8, 8), 16)
	Bool.True
}
