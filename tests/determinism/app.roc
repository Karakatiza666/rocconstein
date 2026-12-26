app [main!] {
	cpu: "../../packages/phys-cpu/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
}

import pf.Out
import cpu.CpuWorld
import cpu.Golden
import math.Golden as MathGolden

## Words, in order: the math results, the hashes of the small scene, those of the large one
## (golden.txt); then the scenes with each step in parts (docs/design/perf/cpu-physics.md 8.2,
## 10.3), which must give the same hashes (compare.py): the small scene in small parts, in part
## order and in 5 shuffled orders, and the large one with the first bounds of a pool, in part
## order and in a shuffled order.
main! : U32 => {}
main! = |seed| {
	inputs = MathGolden.inputs.map(|w| w.plus_wrap(seed))
	for w in MathGolden.words(inputs) {
		Out.emit!(w.to_u64())
	}
	for h in Golden.hashes(Golden.small, seed) {
		Out.emit!(h)
	}
	for h in Golden.hashes(Golden.large, seed) {
		Out.emit!(h)
	}
	small_parts = { ..CpuWorld.pooled, pairs: 0, points: 0, narrow_chunk: 8, solve_chunk: 8 }
	for shuffle in [0, 1, 2, 3, 4, 5] {
		for h in Golden.hashes_in_parts(Golden.small, seed, { ..small_parts, shuffle }) {
			Out.emit!(h)
		}
	}
	for shuffle in [0, 7] {
		for h in Golden.hashes_in_parts(Golden.large, seed, { ..CpuWorld.pooled, shuffle }) {
			Out.emit!(h)
		}
	}
}
