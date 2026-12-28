# The kernels of this package, for scripts/kernels.sh. It needs the reify compiler. A build of
# the package does not read this file.
app [main!] {
	gpu: "../gpu/main.roc",
	wgsl: "../../.tmp/roc-boink/packages/wgsl/main.roc",
}

import gpu.Gen
import wgsl.Wgsl
import Pose
import "Pose.roc" as pose_text : Str
import "kernels.roc" as own_text : Str

pose : Wgsl.Id, { actors : Wgsl.Buffer(Pose.Actor), joints : Wgsl.Buffer(Pose.Joint), keys : Wgsl.Buffer(Pose.Key), owners : Wgsl.Buffer(U32) } -> Pose.Matrix
pose = |id, b| Pose.pose(id.index, b)

main! = |_| {
	echo!(
		Gen.print(
			Gen.files({
				from: "Pose",
				gpu: "rbgpu",
				tool: { path: "kernels.roc", text: own_text },
				sources: [{ path: "Pose.roc", text: pose_text }],
				kernels: [{ function: "pose", made: Wgsl.kernel(pose) }],
			}),
		),
	)
	Ok({})
}
