# gpu.Gen: 2246739974510744123 15392688989902335687
# Generated from Steps.roc by scripts/kernels.sh. Do not edit.
import gpu.Gen
import gpu.Rg
import gpu.Words
import Steps
import "step.wgsl" as step_wgsl : Str
import "keys.wgsl" as keys_wgsl : Str
import "push.wgsl" as push_wgsl : Str
import "kernels.roc" as text_0 : Str
import "Steps.roc" as text_1 : Str
import "StepsGpu.roc" as own_text : Str

## The kernels of `Steps`, and the bytes of their records.
StepsGpu :: [].{
	mirror_bytes : U64
	mirror_bytes = 28

	## The record at byte `at`. Bytes past the end count as 0.
	mirror_at : List(U8), U64 -> Steps.Mirror
	mirror_at = |b, at| { r: Words.get_f32(b, at), vx: Words.get_f32(b, at + 4), vy: Words.get_f32(b, at + 8), vz: Words.get_f32(b, at + 12), x: Words.get_f32(b, at + 16), y: Words.get_f32(b, at + 20), z: Words.get_f32(b, at + 24) }

	mirror_put : List(U8), U64, Steps.Mirror -> List(U8)
	mirror_put = |b, at, r| {
		w0 = Words.set(b, at, r.r.to_bits())
		w1 = Words.set(w0, at + 4, r.vx.to_bits())
		w2 = Words.set(w1, at + 8, r.vy.to_bits())
		w3 = Words.set(w2, at + 12, r.vz.to_bits())
		w4 = Words.set(w3, at + 16, r.x.to_bits())
		w5 = Words.set(w4, at + 20, r.y.to_bits())
		Words.set(w5, at + 24, r.z.to_bits())
	}

	## The words of a record, for `core.Encoder` and `Cpu` after a write header.
	mirror_pen : e, Steps.Mirror -> e where [e.u32 : e, U32 -> e]
	mirror_pen = |pen, r| pen.u32(r.r.to_bits()).u32(r.vx.to_bits()).u32(r.vy.to_bits()).u32(r.vz.to_bits()).u32(r.x.to_bits()).u32(r.y.to_bits()).u32(r.z.to_bits())

	## The struct for WGSL that reads the same buffer.
	mirror_wgsl : Str
	mirror_wgsl = "struct Mirror { r : f32, vx : f32, vy : f32, vz : f32, x : f32, y : f32, z : f32 };\n"

	## An input of the source functions over the bytes of a buffer.
	MirrorView :: { bytes : List(U8) }.{
		of : List(U8) -> StepsGpu.MirrorView
		of = |bytes| { bytes: bytes }

		at : StepsGpu.MirrorView, U32 -> Steps.Mirror
		at = |v, i| StepsGpu.mirror_at(v.bytes, 28 * i.to_u64())
	}

	params_bytes : U64
	params_bytes = 68

	## The record at byte `at`. Bytes past the end count as 0.
	params_at : List(U8), U64 -> Steps.Params
	params_at = |b, at| { cell: Words.get_f32(b, at), cols: Words.get(b, at + 4), dt: Words.get_f32(b, at + 8), gx: Words.get_f32(b, at + 12), gy: Words.get_f32(b, at + 16), gz: Words.get_f32(b, at + 20), high_x: Words.get_f32(b, at + 24), high_y: Words.get_f32(b, at + 28), high_z: Words.get_f32(b, at + 32), kick: Words.get_f32(b, at + 36), low_x: Words.get_f32(b, at + 40), low_y: Words.get_f32(b, at + 44), low_z: Words.get_f32(b, at + 48), mirrors: Words.get(b, at + 52), radius: Words.get_f32(b, at + 56), rows: Words.get(b, at + 60), walls: Words.get(b, at + 64) != 0 }

	params_put : List(U8), U64, Steps.Params -> List(U8)
	params_put = |b, at, r| {
		w0 = Words.set(b, at, r.cell.to_bits())
		w1 = Words.set(w0, at + 4, r.cols)
		w2 = Words.set(w1, at + 8, r.dt.to_bits())
		w3 = Words.set(w2, at + 12, r.gx.to_bits())
		w4 = Words.set(w3, at + 16, r.gy.to_bits())
		w5 = Words.set(w4, at + 20, r.gz.to_bits())
		w6 = Words.set(w5, at + 24, r.high_x.to_bits())
		w7 = Words.set(w6, at + 28, r.high_y.to_bits())
		w8 = Words.set(w7, at + 32, r.high_z.to_bits())
		w9 = Words.set(w8, at + 36, r.kick.to_bits())
		w10 = Words.set(w9, at + 40, r.low_x.to_bits())
		w11 = Words.set(w10, at + 44, r.low_y.to_bits())
		w12 = Words.set(w11, at + 48, r.low_z.to_bits())
		w13 = Words.set(w12, at + 52, r.mirrors)
		w14 = Words.set(w13, at + 56, r.radius.to_bits())
		w15 = Words.set(w14, at + 60, r.rows)
		Words.set(w15, at + 64, (if (r.walls) 1 else 0))
	}

	## The words of a record, for `core.Encoder` and `Cpu` after a write header.
	params_pen : e, Steps.Params -> e where [e.u32 : e, U32 -> e]
	params_pen = |pen, r| pen.u32(r.cell.to_bits()).u32(r.cols).u32(r.dt.to_bits()).u32(r.gx.to_bits()).u32(r.gy.to_bits()).u32(r.gz.to_bits()).u32(r.high_x.to_bits()).u32(r.high_y.to_bits()).u32(r.high_z.to_bits()).u32(r.kick.to_bits()).u32(r.low_x.to_bits()).u32(r.low_y.to_bits()).u32(r.low_z.to_bits()).u32(r.mirrors).u32(r.radius.to_bits()).u32(r.rows).u32((if (r.walls) 1 else 0))

	## The struct for WGSL that reads the same buffer.
	params_wgsl : Str
	params_wgsl = "struct Params { cell : f32, cols : u32, dt : f32, gx : f32, gy : f32, gz : f32, high_x : f32, high_y : f32, high_z : f32, kick : f32, low_x : f32, low_y : f32, low_z : f32, mirrors : u32, radius : f32, rows : u32, walls : u32 };\n"

	## An input of the source functions over the bytes of a buffer.
	ParamsView :: { bytes : List(U8) }.{
		of : List(U8) -> StepsGpu.ParamsView
		of = |bytes| { bytes: bytes }

		at : StepsGpu.ParamsView, U32 -> Steps.Params
		at = |v, i| StepsGpu.params_at(v.bytes, 68 * i.to_u64())
	}

	class_bytes : U64
	class_bytes = 12

	## The record at byte `at`. Bytes past the end count as 0.
	class_at : List(U8), U64 -> Steps.Class
	class_at = |b, at| { bounce: Words.get_f32(b, at), drag: Words.get_f32(b, at + 4), gravity: Words.get_f32(b, at + 8) }

	class_put : List(U8), U64, Steps.Class -> List(U8)
	class_put = |b, at, r| {
		w0 = Words.set(b, at, r.bounce.to_bits())
		w1 = Words.set(w0, at + 4, r.drag.to_bits())
		Words.set(w1, at + 8, r.gravity.to_bits())
	}

	## The words of a record, for `core.Encoder` and `Cpu` after a write header.
	class_pen : e, Steps.Class -> e where [e.u32 : e, U32 -> e]
	class_pen = |pen, r| pen.u32(r.bounce.to_bits()).u32(r.drag.to_bits()).u32(r.gravity.to_bits())

	## The struct for WGSL that reads the same buffer.
	class_wgsl : Str
	class_wgsl = "struct Class { bounce : f32, drag : f32, gravity : f32 };\n"

	## An input of the source functions over the bytes of a buffer.
	ClassView :: { bytes : List(U8) }.{
		of : List(U8) -> StepsGpu.ClassView
		of = |bytes| { bytes: bytes }

		at : StepsGpu.ClassView, U32 -> Steps.Class
		at = |v, i| StepsGpu.class_at(v.bytes, 12 * i.to_u64())
	}

	particle_bytes : U64
	particle_bytes = 32

	## The record at byte `at`. Bytes past the end count as 0.
	particle_at : List(U8), U64 -> Steps.Particle
	particle_at = |b, at| { life: Words.get_f32(b, at), look: Words.get(b, at + 4), vx: Words.get_f32(b, at + 8), vy: Words.get_f32(b, at + 12), vz: Words.get_f32(b, at + 16), x: Words.get_f32(b, at + 20), y: Words.get_f32(b, at + 24), z: Words.get_f32(b, at + 28) }

	particle_put : List(U8), U64, Steps.Particle -> List(U8)
	particle_put = |b, at, r| {
		w0 = Words.set(b, at, r.life.to_bits())
		w1 = Words.set(w0, at + 4, r.look)
		w2 = Words.set(w1, at + 8, r.vx.to_bits())
		w3 = Words.set(w2, at + 12, r.vy.to_bits())
		w4 = Words.set(w3, at + 16, r.vz.to_bits())
		w5 = Words.set(w4, at + 20, r.x.to_bits())
		w6 = Words.set(w5, at + 24, r.y.to_bits())
		Words.set(w6, at + 28, r.z.to_bits())
	}

	## The words of a record, for `core.Encoder` and `Cpu` after a write header.
	particle_pen : e, Steps.Particle -> e where [e.u32 : e, U32 -> e]
	particle_pen = |pen, r| pen.u32(r.life.to_bits()).u32(r.look).u32(r.vx.to_bits()).u32(r.vy.to_bits()).u32(r.vz.to_bits()).u32(r.x.to_bits()).u32(r.y.to_bits()).u32(r.z.to_bits())

	## The struct for WGSL that reads the same buffer.
	particle_wgsl : Str
	particle_wgsl = "struct Particle { life : f32, look : u32, vx : f32, vy : f32, vz : f32, x : f32, y : f32, z : f32 };\n"

	## An input of the source functions over the bytes of a buffer.
	ParticleView :: { bytes : List(U8) }.{
		of : List(U8) -> StepsGpu.ParticleView
		of = |bytes| { bytes: bytes }

		at : StepsGpu.ParticleView, U32 -> Steps.Particle
		at = |v, i| StepsGpu.particle_at(v.bytes, 32 * i.to_u64())
	}

	## Bindings: mirrors, params, params_classes, particles, result.
	step : Rg.Kernel
	step = {
		gpu: { contract: 1, source: step_wgsl, entry: "main", workgroup: 64, bindings: [{ slot: 0, access: Read, stride: 28 }, { slot: 1, access: Read, stride: 0 }, { slot: 2, access: Read, stride: 0 }, { slot: 3, access: Read, stride: 32 }, { slot: 4, access: ReadWrite, stride: 32 }] },
		twin: |d, windows| {
			w_mirrors = windows.get(0) ?? []
			w_params = windows.get(1) ?? []
			w_params_classes = windows.get(2) ?? []
			w_particles = windows.get(3) ?? []
			w_result = windows.get(4) ?? []
			n = Gen.items(d, w_result.len() // 32)
			inputs = { mirrors: StepsGpu.MirrorView.of(w_mirrors), params: StepsGpu.ParamsView.of(w_params), params_classes: StepsGpu.ClassView.of(w_params_classes), particles: StepsGpu.ParticleView.of(w_particles) }
			var $o = w_result
			var $i = 0.U64
			while $i < n {
				$o = StepsGpu.particle_put($o, 32 * $i, Steps.step($i.to_u32_wrap(), inputs))
				$i = $i + 1
			}
			[w_mirrors, w_params, w_params_classes, w_particles, $o]
		},
	}

	## The `binds` of a pass, by name.
	step_binds : { mirrors : Rg.Role, params : Rg.Role, params_classes : Rg.Role, particles : Rg.Role, result : Rg.Role } -> List(Rg.Role)
	step_binds = |r| [r.mirrors, r.params, r.params_classes, r.particles, r.result]

	## Bindings: params, particles, result.
	keys : Rg.Kernel
	keys = {
		gpu: { contract: 1, source: keys_wgsl, entry: "main", workgroup: 64, bindings: [{ slot: 0, access: Read, stride: 0 }, { slot: 1, access: Read, stride: 32 }, { slot: 2, access: ReadWrite, stride: 4 }] },
		twin: |d, windows| {
			w_params = windows.get(0) ?? []
			w_particles = windows.get(1) ?? []
			w_result = windows.get(2) ?? []
			n = Gen.items(d, w_result.len() // 4)
			inputs = { params: StepsGpu.ParamsView.of(w_params), particles: StepsGpu.ParticleView.of(w_particles) }
			var $o = w_result
			var $i = 0.U64
			while $i < n {
				$o = Words.set($o, 4 * $i, Steps.keys($i.to_u32_wrap(), inputs))
				$i = $i + 1
			}
			[w_params, w_particles, $o]
		},
	}

	## The `binds` of a pass, by name.
	keys_binds : { params : Rg.Role, particles : Rg.Role, result : Rg.Role } -> List(Rg.Role)
	keys_binds = |r| [r.params, r.particles, r.result]

	## Bindings: params, particles, sorted, starts, result.
	push : Rg.Kernel
	push = {
		gpu: { contract: 1, source: push_wgsl, entry: "main", workgroup: 64, bindings: [{ slot: 0, access: Read, stride: 0 }, { slot: 1, access: Read, stride: 32 }, { slot: 2, access: Read, stride: 4 }, { slot: 3, access: Read, stride: 4 }, { slot: 4, access: ReadWrite, stride: 32 }] },
		twin: |d, windows| {
			w_params = windows.get(0) ?? []
			w_particles = windows.get(1) ?? []
			w_sorted = windows.get(2) ?? []
			w_starts = windows.get(3) ?? []
			w_result = windows.get(4) ?? []
			n = Gen.items(d, w_result.len() // 32)
			inputs = { params: StepsGpu.ParamsView.of(w_params), particles: StepsGpu.ParticleView.of(w_particles), sorted: Gen.U32View.of(w_sorted), starts: Gen.U32View.of(w_starts) }
			var $o = w_result
			var $i = 0.U64
			while $i < n {
				$o = StepsGpu.particle_put($o, 32 * $i, Steps.push($i.to_u32_wrap(), inputs))
				$i = $i + 1
			}
			[w_params, w_particles, w_sorted, w_starts, $o]
		},
	}

	## The `binds` of a pass, by name.
	push_binds : { params : Rg.Role, particles : Rg.Role, sorted : Rg.Role, starts : Rg.Role, result : Rg.Role } -> List(Rg.Role)
	push_binds = |r| [r.params, r.particles, r.sorted, r.starts, r.result]
}

# When this fails, run scripts/kernels.sh.
expect Gen.check({ sources: [{ path: "kernels.roc", text: text_0 }, { path: "Steps.roc", text: text_1 }], wgsl: [{ path: "step.wgsl", text: step_wgsl }, { path: "keys.wgsl", text: keys_wgsl }, { path: "push.wgsl", text: push_wgsl }], own: own_text }) == Ok({})
