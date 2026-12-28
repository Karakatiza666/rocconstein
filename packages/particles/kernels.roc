# The kernels of this package, for scripts/kernels.sh. It needs the reify compiler. A build of
# the package does not read this file.
app [main!] {
	gpu: "../gpu/main.roc",
	wgsl: "../../.tmp/roc-boink/packages/wgsl/main.roc",
}

import gpu.Gen
import wgsl.Wgsl
import Steps
import "Steps.roc" as steps_text : Str
import "kernels.roc" as own_text : Str

step : Wgsl.Id, { mirrors : Wgsl.Buffer(Steps.Mirror), params : Wgsl.Buffer(Steps.Params), params_classes : Wgsl.Buffer(Steps.Class), particles : Wgsl.Buffer(Steps.Particle) } -> Steps.Particle
step = |id, b| Steps.step(id.index, b)

keys : Wgsl.Id, { params : Wgsl.Buffer(Steps.Params), particles : Wgsl.Buffer(Steps.Particle) } -> U32
keys = |id, b| Steps.keys(id.index, b)

push : Wgsl.Id, { params : Wgsl.Buffer(Steps.Params), particles : Wgsl.Buffer(Steps.Particle), sorted : Wgsl.Buffer(U32), starts : Wgsl.Buffer(U32) } -> Steps.Particle
push = |id, b| Steps.push(id.index, b)

main! = |_| {
	echo!(
		Gen.print(
			Gen.files({
				from: "Steps",
				gpu: "gpu",
				tool: { path: "kernels.roc", text: own_text },
				sources: [{ path: "Steps.roc", text: steps_text }],
				kernels: [
					{ function: "step", made: Wgsl.kernel(step) },
					{ function: "keys", made: Wgsl.kernel(keys) },
					{ function: "push", made: Wgsl.kernel(push) },
				],
			}),
		),
	)
	Ok({})
}
