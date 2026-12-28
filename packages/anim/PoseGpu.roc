# gpu.Gen: 9867574122608262705 14336391879183974393
# Generated from Pose.roc by scripts/kernels.sh. Do not edit.
import rbgpu.Gen
import rbgpu.Rg
import rbgpu.Words
import Pose
import "pose.wgsl" as pose_wgsl : Str
import "kernels.roc" as text_0 : Str
import "Pose.roc" as text_1 : Str
import "PoseGpu.roc" as own_text : Str

## The kernels of `Pose`, and the bytes of their records.
PoseGpu :: [].{
	actor_bytes : U64
	actor_bytes = 76

	## The record at byte `at`. Bytes past the end count as 0.
	actor_at : List(U8), U64 -> Pose.Actor
	actor_at = |b, at| { base_a: Words.get(b, at), base_b: Words.get(b, at + 4), base_extent: Words.get_f32(b, at + 8), base_t: Words.get_f32(b, at + 12), first: Words.get(b, at + 16), first_joint: Words.get(b, at + 20), from_a: Words.get(b, at + 24), from_b: Words.get(b, at + 28), from_extent: Words.get_f32(b, at + 32), from_t: Words.get_f32(b, at + 36), from_weight: Words.get_f32(b, at + 40), joints: Words.get(b, at + 44), mask: Words.get(b, at + 48), over_a: Words.get(b, at + 52), over_b: Words.get(b, at + 56), over_extent: Words.get_f32(b, at + 60), over_t: Words.get_f32(b, at + 64), over_weight: Words.get_f32(b, at + 68), shrink: Words.get_f32(b, at + 72) }

	actor_put : List(U8), U64, Pose.Actor -> List(U8)
	actor_put = |b, at, r| {
		w0 = Words.set(b, at, r.base_a)
		w1 = Words.set(w0, at + 4, r.base_b)
		w2 = Words.set(w1, at + 8, r.base_extent.to_bits())
		w3 = Words.set(w2, at + 12, r.base_t.to_bits())
		w4 = Words.set(w3, at + 16, r.first)
		w5 = Words.set(w4, at + 20, r.first_joint)
		w6 = Words.set(w5, at + 24, r.from_a)
		w7 = Words.set(w6, at + 28, r.from_b)
		w8 = Words.set(w7, at + 32, r.from_extent.to_bits())
		w9 = Words.set(w8, at + 36, r.from_t.to_bits())
		w10 = Words.set(w9, at + 40, r.from_weight.to_bits())
		w11 = Words.set(w10, at + 44, r.joints)
		w12 = Words.set(w11, at + 48, r.mask)
		w13 = Words.set(w12, at + 52, r.over_a)
		w14 = Words.set(w13, at + 56, r.over_b)
		w15 = Words.set(w14, at + 60, r.over_extent.to_bits())
		w16 = Words.set(w15, at + 64, r.over_t.to_bits())
		w17 = Words.set(w16, at + 68, r.over_weight.to_bits())
		Words.set(w17, at + 72, r.shrink.to_bits())
	}

	## The words of a record, for `core.Encoder` and `Cpu` after a write header.
	actor_pen : e, Pose.Actor -> e where [e.u32 : e, U32 -> e]
	actor_pen = |pen, r| pen.u32(r.base_a).u32(r.base_b).u32(r.base_extent.to_bits()).u32(r.base_t.to_bits()).u32(r.first).u32(r.first_joint).u32(r.from_a).u32(r.from_b).u32(r.from_extent.to_bits()).u32(r.from_t.to_bits()).u32(r.from_weight.to_bits()).u32(r.joints).u32(r.mask).u32(r.over_a).u32(r.over_b).u32(r.over_extent.to_bits()).u32(r.over_t.to_bits()).u32(r.over_weight.to_bits()).u32(r.shrink.to_bits())

	## The struct for WGSL that reads the same buffer.
	actor_wgsl : Str
	actor_wgsl = "struct Actor { base_a : u32, base_b : u32, base_extent : f32, base_t : f32, first : u32, first_joint : u32, from_a : u32, from_b : u32, from_extent : f32, from_t : f32, from_weight : f32, joints : u32, mask : u32, over_a : u32, over_b : u32, over_extent : f32, over_t : f32, over_weight : f32, shrink : f32 };\n"

	## An input of the source functions over the bytes of a buffer.
	ActorView :: { bytes : List(U8) }.{
		of : List(U8) -> PoseGpu.ActorView
		of = |bytes| { bytes: bytes }

		at : PoseGpu.ActorView, U32 -> Pose.Actor
		at = |v, i| PoseGpu.actor_at(v.bytes, 76 * i.to_u64())
	}

	joint_bytes : U64
	joint_bytes = 64

	## The record at byte `at`. Bytes past the end count as 0.
	joint_at : List(U8), U64 -> Pose.Joint
	joint_at = |b, at| { groups: Words.get(b, at), parent: Words.get(b, at + 4), qw: Words.get_f32(b, at + 8), qx: Words.get_f32(b, at + 12), qy: Words.get_f32(b, at + 16), qz: Words.get_f32(b, at + 20), s: Words.get_f32(b, at + 24), x: Words.get_f32(b, at + 28), y: Words.get_f32(b, at + 32), z: Words.get_f32(b, at + 36), zero0: Words.get(b, at + 40), zero1: Words.get(b, at + 44), zero2: Words.get(b, at + 48), zero3: Words.get(b, at + 52), zero4: Words.get(b, at + 56), zero5: Words.get(b, at + 60) }

	joint_put : List(U8), U64, Pose.Joint -> List(U8)
	joint_put = |b, at, r| {
		w0 = Words.set(b, at, r.groups)
		w1 = Words.set(w0, at + 4, r.parent)
		w2 = Words.set(w1, at + 8, r.qw.to_bits())
		w3 = Words.set(w2, at + 12, r.qx.to_bits())
		w4 = Words.set(w3, at + 16, r.qy.to_bits())
		w5 = Words.set(w4, at + 20, r.qz.to_bits())
		w6 = Words.set(w5, at + 24, r.s.to_bits())
		w7 = Words.set(w6, at + 28, r.x.to_bits())
		w8 = Words.set(w7, at + 32, r.y.to_bits())
		w9 = Words.set(w8, at + 36, r.z.to_bits())
		w10 = Words.set(w9, at + 40, r.zero0)
		w11 = Words.set(w10, at + 44, r.zero1)
		w12 = Words.set(w11, at + 48, r.zero2)
		w13 = Words.set(w12, at + 52, r.zero3)
		w14 = Words.set(w13, at + 56, r.zero4)
		Words.set(w14, at + 60, r.zero5)
	}

	## The words of a record, for `core.Encoder` and `Cpu` after a write header.
	joint_pen : e, Pose.Joint -> e where [e.u32 : e, U32 -> e]
	joint_pen = |pen, r| pen.u32(r.groups).u32(r.parent).u32(r.qw.to_bits()).u32(r.qx.to_bits()).u32(r.qy.to_bits()).u32(r.qz.to_bits()).u32(r.s.to_bits()).u32(r.x.to_bits()).u32(r.y.to_bits()).u32(r.z.to_bits()).u32(r.zero0).u32(r.zero1).u32(r.zero2).u32(r.zero3).u32(r.zero4).u32(r.zero5)

	## The struct for WGSL that reads the same buffer.
	joint_wgsl : Str
	joint_wgsl = "struct Joint { groups : u32, parent : u32, qw : f32, qx : f32, qy : f32, qz : f32, s : f32, x : f32, y : f32, z : f32, zero0 : u32, zero1 : u32, zero2 : u32, zero3 : u32, zero4 : u32, zero5 : u32 };\n"

	## An input of the source functions over the bytes of a buffer.
	JointView :: { bytes : List(U8) }.{
		of : List(U8) -> PoseGpu.JointView
		of = |bytes| { bytes: bytes }

		at : PoseGpu.JointView, U32 -> Pose.Joint
		at = |v, i| PoseGpu.joint_at(v.bytes, 64 * i.to_u64())
	}

	key_bytes : U64
	key_bytes = 16

	## The record at byte `at`. Bytes past the end count as 0.
	key_at : List(U8), U64 -> Pose.Key
	key_at = |b, at| { qxy: Words.get(b, at), qzw: Words.get(b, at + 4), txy: Words.get(b, at + 8), tzs: Words.get(b, at + 12) }

	key_put : List(U8), U64, Pose.Key -> List(U8)
	key_put = |b, at, r| {
		w0 = Words.set(b, at, r.qxy)
		w1 = Words.set(w0, at + 4, r.qzw)
		w2 = Words.set(w1, at + 8, r.txy)
		Words.set(w2, at + 12, r.tzs)
	}

	## The words of a record, for `core.Encoder` and `Cpu` after a write header.
	key_pen : e, Pose.Key -> e where [e.u32 : e, U32 -> e]
	key_pen = |pen, r| pen.u32(r.qxy).u32(r.qzw).u32(r.txy).u32(r.tzs)

	## The struct for WGSL that reads the same buffer.
	key_wgsl : Str
	key_wgsl = "struct Key { qxy : u32, qzw : u32, txy : u32, tzs : u32 };\n"

	## An input of the source functions over the bytes of a buffer.
	KeyView :: { bytes : List(U8) }.{
		of : List(U8) -> PoseGpu.KeyView
		of = |bytes| { bytes: bytes }

		at : PoseGpu.KeyView, U32 -> Pose.Key
		at = |v, i| PoseGpu.key_at(v.bytes, 16 * i.to_u64())
	}

	matrix_bytes : U64
	matrix_bytes = 48

	## The record at byte `at`. Bytes past the end count as 0.
	matrix_at : List(U8), U64 -> Pose.Matrix
	matrix_at = |b, at| { m00: Words.get_f32(b, at), m01: Words.get_f32(b, at + 4), m02: Words.get_f32(b, at + 8), m03: Words.get_f32(b, at + 12), m10: Words.get_f32(b, at + 16), m11: Words.get_f32(b, at + 20), m12: Words.get_f32(b, at + 24), m13: Words.get_f32(b, at + 28), m20: Words.get_f32(b, at + 32), m21: Words.get_f32(b, at + 36), m22: Words.get_f32(b, at + 40), m23: Words.get_f32(b, at + 44) }

	matrix_put : List(U8), U64, Pose.Matrix -> List(U8)
	matrix_put = |b, at, r| {
		w0 = Words.set(b, at, r.m00.to_bits())
		w1 = Words.set(w0, at + 4, r.m01.to_bits())
		w2 = Words.set(w1, at + 8, r.m02.to_bits())
		w3 = Words.set(w2, at + 12, r.m03.to_bits())
		w4 = Words.set(w3, at + 16, r.m10.to_bits())
		w5 = Words.set(w4, at + 20, r.m11.to_bits())
		w6 = Words.set(w5, at + 24, r.m12.to_bits())
		w7 = Words.set(w6, at + 28, r.m13.to_bits())
		w8 = Words.set(w7, at + 32, r.m20.to_bits())
		w9 = Words.set(w8, at + 36, r.m21.to_bits())
		w10 = Words.set(w9, at + 40, r.m22.to_bits())
		Words.set(w10, at + 44, r.m23.to_bits())
	}

	## The words of a record, for `core.Encoder` and `Cpu` after a write header.
	matrix_pen : e, Pose.Matrix -> e where [e.u32 : e, U32 -> e]
	matrix_pen = |pen, r| pen.u32(r.m00.to_bits()).u32(r.m01.to_bits()).u32(r.m02.to_bits()).u32(r.m03.to_bits()).u32(r.m10.to_bits()).u32(r.m11.to_bits()).u32(r.m12.to_bits()).u32(r.m13.to_bits()).u32(r.m20.to_bits()).u32(r.m21.to_bits()).u32(r.m22.to_bits()).u32(r.m23.to_bits())

	## The struct for WGSL that reads the same buffer.
	matrix_wgsl : Str
	matrix_wgsl = "struct Matrix { m00 : f32, m01 : f32, m02 : f32, m03 : f32, m10 : f32, m11 : f32, m12 : f32, m13 : f32, m20 : f32, m21 : f32, m22 : f32, m23 : f32 };\n"

	## An input of the source functions over the bytes of a buffer.
	MatrixView :: { bytes : List(U8) }.{
		of : List(U8) -> PoseGpu.MatrixView
		of = |bytes| { bytes: bytes }

		at : PoseGpu.MatrixView, U32 -> Pose.Matrix
		at = |v, i| PoseGpu.matrix_at(v.bytes, 48 * i.to_u64())
	}

	## Bindings: actors, joints, keys, owners, result.
	pose : Rg.Kernel
	pose = {
		gpu: { contract: 1, source: pose_wgsl, entry: "main", workgroup: 64, bindings: [{ slot: 0, access: Read, stride: 76 }, { slot: 1, access: Read, stride: 64 }, { slot: 2, access: Read, stride: 16 }, { slot: 3, access: Read, stride: 4 }, { slot: 4, access: ReadWrite, stride: 48 }] },
		twin: |d, windows| {
			w_actors = windows.get(0) ?? []
			w_joints = windows.get(1) ?? []
			w_keys = windows.get(2) ?? []
			w_owners = windows.get(3) ?? []
			w_result = windows.get(4) ?? []
			n = Gen.items(d, w_result.len() // 48)
			inputs = { actors: PoseGpu.ActorView.of(w_actors), joints: PoseGpu.JointView.of(w_joints), keys: PoseGpu.KeyView.of(w_keys), owners: Gen.U32View.of(w_owners) }
			var $o = w_result
			var $i = 0.U64
			while $i < n {
				$o = PoseGpu.matrix_put($o, 48 * $i, Pose.pose($i.to_u32_wrap(), inputs))
				$i = $i + 1
			}
			[w_actors, w_joints, w_keys, w_owners, $o]
		},
	}

	## The `binds` of a pass, by name.
	pose_binds : { actors : Rg.Role, joints : Rg.Role, keys : Rg.Role, owners : Rg.Role, result : Rg.Role } -> List(Rg.Role)
	pose_binds = |r| [r.actors, r.joints, r.keys, r.owners, r.result]
}

# When this fails, run scripts/kernels.sh.
expect Gen.check({ sources: [{ path: "kernels.roc", text: text_0 }, { path: "Pose.roc", text: text_1 }], wgsl: [{ path: "pose.wgsl", text: pose_wgsl }], own: own_text }) == Ok({})
