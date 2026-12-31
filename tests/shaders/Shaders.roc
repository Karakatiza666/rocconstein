import anim.PoseGpu
import areas.Areas
import cloth.Cloth
import crowd.Field as CrowdField
import crowd.Steer
import cull.Cull
import field.Field
import fluid.Dye
import fluid.Smoke
import fluid.Sph
import gpu.Gfx
import gpu.Rg
import library.Library
import particles.Particles
import physgpu.Kernels
import physgpu.Kernels3
import prims.Compact
import prims.Grid
import prims.Lbvh
import prims.Reduce
import prims.Scan
import prims.Sort
import rbdraw.Canvas
import rbdraw.Draw
import rbdraw.Floor
import rbdraw.Gizmo
import rbdraw.Marks
import rbdraw.Models
import rbdraw.Streams
import stage.Stage
import terrain.Terrain
import terrain.Water
import text.Book
import troops.Troops

## Each line `SHADER <name>|<text>` is one WGSL module, with `\n` for a line break. A pipeline
## comes from the public `kit` or kernel list of its package. A new package with shaders adds
## its `expect` here: run.py fails for a `.wgsl` file that is in no printed module.
Shaders :: [].{}

# Each picture and tone curve, so each prelude of `Stage.fit_of`.
configs : List((Str, Stage.Config))
configs = [("flat", Stage.flat), ("direct", Stage.light_solid), ("hdr", Stage.solid), ("plain", { ..Stage.solid, picture: Hdr({ bloom: Bool.False, scale: 1 }) }), ("through", { ..Stage.solid, through: Stage.light_through, shine: Stage.sky_map }), ("veil", { ..Stage.solid, veil: Stage.veil_over({ x: 0, z: 0, cell: 2, width: 8, height: 8 }) }), ("above", { ..Stage.above, haze: Stage.haze_over({ near: 9, far: 90, colour: 0xFFE0_C29E }) }), ("shine", { ..Stage.solid, shine: Stage.sky_shine }), ("map", { ..Stage.solid, shine: Stage.sky_map, veil: Stage.veil_over({ x: 0, z: 0, cell: 2, width: 8, height: 8 }) })]
	.join_map(|(name, c)| [("${name}-keep", c), ("${name}-clamp", { ..c, tone: Clamp })])

line : Str, Str -> Str
line = |name, source| "SHADER ${name}|${source.replace_each("\r", "").replace_each("\n", "\\n")}"

# Prints the sources of the kit that `make` gives for each config.
kits : Str, (Stage.Config -> Gfx.Kit) -> Bool
kits = |pkg, make| {
	for (config, c) in configs {
		var $i = 0.U64
		for shape in make(c).shapes {
			dbg line("${pkg}-${config}-${$i.to_str()}", shape.source)
			$i = $i + 1
		}
	}
	Bool.True
}

kernels : Str, List(Rg.Kernel) -> Bool
kernels = |pkg, list| {
	var $i = 0.U64
	for kernel in list {
		dbg line("${pkg}-${$i.to_str()}", kernel.gpu.source)
		$i = $i + 1
	}
	Bool.True
}

book : {} -> Book.Built
book = |{}| {
	sheets = Book.jobs(Book.tiny, |_| "").map(
		|j| match j {
			Tiny(r) | Host(r) => Book.tiny_sheet(r).sheet
			File({ metrics: _, image: _, request: r }) => Book.tiny_sheet(r).sheet
		},
	)
	match Book.build(Book.tiny, |_| "", sheets, [], Book.no_packs) {
		Ok(b) => b
		Err(e) => crash Str.inspect(e)
	}
}

expect kits("stage", Stage.kit)

expect {
	built = book({})
	kits("draw", |c| Draw.kit(c, built))
}

expect kits("models", |c| Models.kit(c, Library.defaults))

expect kits("streams", Streams.kit)

expect kits("gizmo", Gizmo.kit)

expect kits("marks", Marks.kit)

expect kits("canvas", |c| Canvas.kit(c, { width: 8, height: 8 }))

expect kits("terrain", |c| Terrain.kit(c, { edge: 32, slots: 1, materials: [] }))

expect kits("water", Water.kit)

# The paint of a map of areas, on the flat ground of `draw` and on a terrain.
paint : {} -> Areas.Layer
paint = |{}| Areas.new({ side: 8, below: 0.U32 }).build().picture({ look: |_| Areas.look(1) })

expect {
	layer = paint({})
	kits("floor", |c| Floor.kit(c, layer))
}

expect {
	layer = paint({})
	kits("painted", |c| Terrain.painted(Terrain.kit(c, { edge: 32, slots: 1, materials: [] }), layer))
}

expect kits("troops", |c| Troops.kit(c, { fallen: 1 }, Models.handles(Stage.no_parts, { buffers: [1, 2, 3, 4], textures: [], samplers: [], pipelines: [], groups: [] }, 1)))

expect kits("particles", |c| Particles.kit(c, Particles.config(8, [Particles.style]), { a: 1, b: 2 }))

expect kits("dye", |c| Dye.kit(c, { a: 1, b: 2 }))

expect kernels("anim", [PoseGpu.pose])

expect kernels("cloth", Cloth.graph(Cloth.config(4, 4)).kernels)

expect kernels("crowd-field", CrowdField.kernels)

expect kernels("crowd-steer", Steer.kernels)

expect kernels("cull", Cull.kernels)

# With contacts, so that the graph has the grid and the push.
expect kernels("particles-step", Particles.graph({ ..Particles.config(8, [Particles.style]), space: Flat, contacts: Contacts({ stiffness: 0.2 }), walls: Walls({ low: { x: -1, y: -1, z: -1 }, high: { x: 1, y: 1, z: 1 } }) }).kernels)

expect kernels("smoke", Smoke.graph(Smoke.config(8, 8)).kernels)

expect kernels("sph", Sph.graph(Sph.config(64)).kernels)

expect kernels("phys", Kernels.all)

expect kernels("phys3", Kernels3.all)

expect kernels("compact", Compact.kernels(1))

expect kernels("reduce", [Reduce.kernel(Reduce.sum)])

expect kernels("scan", Scan.kernels)

expect kernels("sort", Sort.bitonic_kernels.concat(Sort.radix_kernels))

expect kernels("grid", Grid.kernels)

expect kernels("lbvh", Lbvh.kernels)

expect kernels("rays", Field.kernels({}))
