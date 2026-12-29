app [Model, main] {
	cpu: "../../../../packages/phys-cpu/main.roc",
	pf: platform "../../platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import cpu.Inline
import phys.Phys
import phys.Sim
import phys.Wire

# The cases of `phys-cpu`, in the order of bounds.txt. A turn is `frames` steps of a world with
# 2 bodies for 5 entities, on the main thread (`Inline`).
#
# | Case | Name | What a step does |
# | --- | --- | --- |
# | 0 | land | balls rest on a loaded height grid |
# | 1 | stream | as `land`, and each step loads a grid with its body and unloads the one before |
# | 2 | joints | as `land`, and each ball is on a rope with the ball before it |
# | 3 | walk | as `land`, and every eighth body is a character that walks. The first one rides on a kinematic body |

Model : { sim : Sim(Inline), chars : List(Phys.Body), deck : List(Phys.Body), patch : [NoPatch, Patch({ geometry : Phys.Geometry, body : Phys.Body })] }

main : App(Model)
main = App.{ cases: 4, init, turn }

frames : U64
frames = 4

side_of : U64 -> U64
side_of = |n| {
	var $s = 1.U64
	while $s * $s < n {
		$s = $s + 1
	}
	$s
}

ball : U64, U64 -> Phys.Spec
ball = |i, s| Phys.solid(Sphere({ r: 0.5 }), { ..Phys.identity, x: 1 + 1.5 * (i % s).to_f32(), y: 1.5, z: 1 + 1.5 * (i // s).to_f32() })

## A grid of `side` samples, 2 m apart, with low hills.
grid : U64 -> Phys.Collider
grid = |side| {
	var $data = List.with_capacity(4 * side * side)
	var $i = 0.U64
	while $i < side * side {
		$data = Wire.put_f32($data, 0.2 * (($i % side * 3 + $i // side * 5) % 4).to_f32())
		$i = $i + 1
	}
	Heights({ side: side.to_u32_wrap(), step: 2, data: $data })
}

ground : Phys.Geometry -> Phys.Spec
ground = |g| { ..Phys.solid(Loaded(g), Phys.identity), kind: Static }

small : Phys.Collider
small = grid(17)

init : U64, U64 -> Model
init = |case, n| {
	count = n * 2 // 5
	s = side_of(count)
	config = { ..Phys.config(count.to_u32_wrap() + 8), geometry_cap: 4, joints_cap: if (case == 2) count.to_u32_wrap() else 0, history: 2 }
	sim0 = Sim.start(config, Inline.new([])) ?? crash "refused"
	(sim1, land) = sim0.load(grid(s + 2))
	(sim2, _) = sim1.add(ground(land ?? crash "geometry"))
	var $sim = sim2
	var $i = 0.U64
	var $chars = []
	var $before = Err(None)
	while $i < count {
		walker = case == 3 and $i % 8 == 0
		(next, got) = $sim.add(if (walker) { ..ball($i, s), kind: Character } else ball($i, s))
		body = got ?? crash "full"
		$chars = if (walker) $chars.append(body) else $chars
		$sim =
			match $before {
				Ok(b) if case == 2 => next.join({ a: body, b: To(b), on_a: Phys.identity, on_b: Phys.identity, kind: Rope({ min: 0, max: 1.6, spring: Hard }), collide: False, break_at: Never }).0
				_ => next
			}
		$before = Ok(body)
		$i = $i + 1
	}
	(sim, deck) =
		if case == 3 {
			(with_deck, got) = $sim.add({ ..Phys.solid(Box({ hx: 0.7, hy: 0.25, hz: 0.7 }), deck_at(0)), kind: Kinematic })
			(with_deck, [got ?? crash "full"])
		} else {
			($sim, [])
		}
	{ sim, chars: $chars, deck, patch: NoPatch }
}

## Under the first body, 6 cm to the side in every second step.
deck_at : U64 -> Phys.Pose
deck_at = |step| { ..Phys.identity, x: 1 + 0.06 * (step % 2).to_f32(), y: 0.75, z: 1 }

turn : Model, U64 -> Model
turn = |m, case| steps(m, case, frames)

steps : Model, U64, U64 -> Model
steps = |m, case, left| {
	if left == 0 {
		return m
	}
	{ sim, chars, deck, patch } = m
	(s1, _) = sim.turn(Vsync).take({}).gate()
	(s2, patch2) = if (case == 1) stream(s1, patch) else (s1, patch)
	walked = chars.fold(s2, |w, b| w.drive(b, Move({ dx: 0.5, dy: 0, dz: 0, jump: False })))
	pose = deck_at(walked.now())
	moved = deck.fold(walked, |w, b| w.drive(b, Place(pose)))
	(s3, _) = moved.seal({})
	steps({ sim: s3.take({}), chars, deck, patch: patch2 }, case, left - 1)
}

stream : Sim(Inline), [NoPatch, Patch({ geometry : Phys.Geometry, body : Phys.Body })] -> (Sim(Inline), [NoPatch, Patch({ geometry : Phys.Geometry, body : Phys.Body })])
stream = |sim, patch| {
	s1 =
		match patch {
			Patch(p) => sim.remove(p.body).unload(p.geometry)
			NoPatch => sim
		}
	(s2, got) = s1.load(small)
	geometry = got ?? crash "geometry"
	(s3, body) = s2.add({ ..ground(geometry), at: { ..Phys.identity, y: -20 } })
	(s3, Patch({ geometry, body: body ?? crash "full" }))
}
