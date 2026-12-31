# The check of equal bits of `areas`: 6 random maps, each with and without an index, then with
# a changed kind and laid areas. The words are a hash of the areas at 4,000 points, of the
# nearest outlines, of the places of a scatter and of the outlines. Also the number of points
# where the map with the index differs from the one without, which is 0.
#
# `SCENE=tests/areas tests/determinism/run.sh x64 wasm32` builds this program, runs it and
# compares its words with golden.txt.
app [main!] {
	areas: "../../packages/areas/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../determinism/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../packages/scene/main.roc",
}

import pf.Out
import areas.Areas
import scene.Ref
import Maps

mix : U64, U64 -> U64
mix = |h, v| h.bitwise_xor(v).times_wrap(0x100_0000_01b3)

number : F32 -> U64
number = |v| (v * 256).floor_to_i64_try().map_ok(|n| n.to_u64_wrap()) ?? 0

# The hash of the answers of two maps, and the points where they differ.
answers : Areas.Built(U32), Areas.Built(U32), U32 -> (U64, U64)
answers = |plain, fast, seed| {
	var $hash = 0xcbf2_9ce4_8422_2325.U64
	var $wrong = 0.U64
	for i in 0.U32..<4000 {
		p = Maps.point(seed, 256, i)
		here = plain.at(p)
		if fast.at(p) != here {
			$wrong = $wrong + 1
		}
		$hash = mix($hash, here.to_u64())
		if i % 8 == 0 {
			$hash =
				match plain.edge(p, 6) {
					Edge(e) => mix(mix(mix(mix($hash, e.number), number(e.distance)), number(e.x)), number(e.z))
					NoEdge => mix($hash, 1)
				}
		}
	}
	($hash, $wrong)
}

# The hash of all bits of the heights at 4,000 points, with each form on the others.
heights_of : U32 -> U64
heights_of = |seed| {
	map = Maps.make(seed, 256, 10)
		.lay(Areas.outline(1, [(40, 40), (200, 60), (170, 190), (60, 170)]).round(12).level({ at: 7.3, bank: 21 }).raise({ height: 3.1, bank: 17 }))
		.lay(Areas.line(2, 7, [(10, 20), (120, 140), (250, 90)]).round(30).flat({ by: -0.7, bank: 5 }).cut({ depth: 1.9, bank: 3 }).add([Areas.circle(3, 120, 140, 9).raise({ height: 2.2, bank: 4 })]))
		.heights()
	List.repeat({}, 4000).map_with_index(|_, i| i.to_u32_wrap()).fold(
		0xcbf2_9ce4_8422_2325.U64,
		|hash, i| {
			{ x, z } = Maps.point(seed, 256, i)
			mix(hash, map.at(|a, b| a * 0.031 + b * 0.017, x, z).to_bits().to_u64())
		},
	)
}

made : Areas.Built(U32) -> U64
made = |map| {
	o = map.outlines(0.25)
	hash = o.points.fold(0xcbf2_9ce4_8422_2325, |h, p| mix(mix(h, p.x.to_u64_wrap()), p.z.to_u64_wrap()))
	trees = map.scatter({ seed: 7, most: 2, clear: 0.5 }, |k| if (k % 2 == 1) 1.5 else 0)
	trees.fold(hash, |h, t| mix(mix(mix(h, number(t.x)), number(t.z)), t.kind.to_u64()))
}

main! : U32 => {}
main! = |seed| {
	var $wrong = 0.U64
	for m in 0.U32..<6 {
		plain = Maps.make(seed + m, 256, 60)
		fast = plain.indexed(2)
		(first, w1) = answers(plain, fast, m)
		crater = Areas.circle(5000, 100 + m.to_f32() * 9, 120, 14).add([Areas.circle(5001, 104 + m.to_f32() * 9, 118, 4)])
		road = Areas.line(5002, 3, [(0, 20), (130, 140), (256, 90)]).round(30).named(Ref.of("road"))
		changed = plain.lay(crater).lay(road).set(Ref.of("road"), 6000)
		changed_fast = fast.lay(crater).lay(road).set(Ref.of("road"), 6000)
		(second, w2) = answers(changed, changed_fast, m + 50)
		$wrong = $wrong + w1 + w2
		Out.emit!(first)
		Out.emit!(second)
		Out.emit!(made(plain))
	}
	Out.emit!($wrong)
	Out.emit!(heights_of(seed))
}
