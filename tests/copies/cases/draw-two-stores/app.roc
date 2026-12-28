app [Model, main] {
	assets: "../../../../packages/assets/main.roc",
	draw: "../../../../packages/draw/main.roc",
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	rb: "../../../../packages/core/main.roc",
	roc: "nightly-2026-12-16-0107675",
	stage: "../../../../packages/stage/main.roc",
}

import pf.App
import assets.Library
import assets.Look
import draw.Models
import math.Camera
import rb.Store
import stage.Stage

# The models of two stores with entities of two types, through a record of the app that also has
# the stage. nightly-2026-12-16 copied the lists of `Models` in this form, and not with one store.

Model : { boxes : Store(Crate), balls : Store(Ball), library : Library, models : Models, stage : Stage, handles : Models.Handles }

Crate := { x : F32, z : F32 }.{
	pose3 : Crate -> Store.Pose3
	pose3 = |p| { x: p.x, y: 0, z: p.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	look : Crate -> Look
	look = |_| Look.box(1, 1, 1, 0xFFFF_FFFF)
}

Ball := { x : F32, z : F32 }.{
	pose3 : Ball -> Store.Pose3
	pose3 = |p| { x: p.x, y: 0, z: p.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	look : Ball -> Look
	look = |_| Look.ball(1, 0xFFFF_FFFF)
}

Shown := { stage : Stage, models : Models, library : Library, alpha : F32 }.{
	eye : Shown, Stage.Eye -> Shown
	eye = |{ stage: a, models: b, library, alpha: e }, at| {
		a2 = a.begin(at, { width: 1920, height: 1080, scale: 1 })
		b2 = b.begin(library, a2.eye_of())
		{ stage: a2, models: b2, library, alpha: e }
	}

	add : Shown, Store(e) -> Shown where [e.pose3 : e -> Store.Pose3, e.look : e -> Look]
	add = |{ stage: a, models: b, library, alpha: e }, all| { stage: a, models: b.batch(all, e), library, alpha: e }
}

main : App(Model)
main = App.{ cases: 1, init, turn }

init : U64, U64 -> Model
init = |_, n| {
	pair = { main: 5, cast: 6 }
	{
		boxes: spawn(Store.with_capacity3(n), n, |x, z| Crate.({ x, z })),
		balls: spawn(Store.with_capacity3(n), n // 10, |x, z| Ball.({ x, z })),
		library: Library.new(Library.defaults).builtin(Models.built_in({})),
		models: Models.new(n),
		stage: Stage.new({ ..Stage.solid, frame_bytes: 65536 + 80 * n }).install(Stage.no_parts),
		handles: { ..Models.handles(Stage.no_parts, { pipelines: [], buffers: [1, 2, 3, 4], textures: [], samplers: [], groups: [7] }, 21), kinds: [pair, pair, pair], skinned_kinds: [pair, pair, pair] },
	}
}

spawn : Store(e), U64, (F32, F32 -> e) -> Store(e) where [e.pose3 : e -> Store.Pose3]
spawn = |store, n, make| if (n == 0) store else spawn(store.spawn3(make((n * 37 % 100).to_f32() * 2 - 100, (n // 100).to_f32() * 2)).0, n - 1, make)

turn : Model, U64 -> Model
turn = |{ boxes, balls, library, models, stage, handles }, _| {
	camera = Camera.look_at({ x: 0, y: 12, z: -40 }, { x: 0, y: 0, z: 20 })
	seen = Shown.({ stage: stage.turn(), models, library, alpha: 0.5 }).eye(Deep(camera)).add(boxes).add(balls)
	(models2, s) = seen.models.draw(seen.stage, handles)
	s2 = s.finish()
	if models2.count() == 0 or s2.stats().dropped > 0 {
		crash "draw: the camera does not see the models, or a room was dropped"
	}
	{ boxes, balls, library, models: models2, stage: s2, handles }
}
