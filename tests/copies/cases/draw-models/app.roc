app [Model, main] {
	anim: "../../../../packages/anim/main.roc",
	assets: "../../../../packages/assets/main.roc",
	draw: "../../../../packages/draw/main.roc",
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	rb: "../../../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	stage: "../../../../packages/stage/main.roc",
}

import pf.App
import anim.Anim
import assets.Handle
import assets.Library
import assets.Look
import assets.Pack
import draw.Gizmo
import draw.Models
import draw.Streams
import math.Camera
import rb.Store
import stage.Stage

# The cases of the 3D modules of `draw`, in the order of bounds.txt.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | props | `n` props of 40 models with 3 levels in one store, and `n` / 10 in a second one |
# | 1 | glass | `n` / 100 blended props, each with a draw of its own |
# | 2 | missing | `n` props whose pack is not loaded |
# | 3 | streams | `stream`, `listed` and `mesh` |
# | 4 | gizmo | `n` lines |
# | 5 | actors | `n` / 5 actors with a fade and an overlay that take a step, and 64 with a model in the hand |
# | 6 | actors_twice | the actors of `actors` in two draws with the same handles, each with its own `Models` |

Model : { props : Store(Prop), more : Store(Prop), actors : Store(Actor), armed : Store(Actor), library : Library, models : Models, second : Models, gizmo : Gizmo, stage : Stage, handles : Models.Handles, n : U64 }

Prop := { x : F32, z : F32, model : U32 }.{
	pose3 : Prop -> Store.Pose3
	pose3 = |p| { x: p.x, y: 0, z: p.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	look : Prop -> Look
	look = |p| Look.model({ id: p.model })
}

Actor := { x : F32, z : F32, anim : Anim, steps : U32 }.{
	pose3 : Actor -> Store.Pose3
	pose3 = |p| { x: p.x, y: 0, z: p.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	look : Actor -> Look
	look = |_| Look.model({ id: 65577 })

	anim : Actor -> Anim
	anim = |a| a.anim
}

main : App(Model)
main = App.{ cases: 7, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	config = { ..Stage.solid, frame_bytes: 65536 + 80 * n }
	# Pack 1 has 40 opaque models and a blended one. Pack 2 does not exist.
	first = if (case == 2) 131072.U32 else 65536
	pair = { main: 5, cast: 6 }
	handles = { ..Models.handles(Stage.no_parts, { pipelines: [], buffers: [1, 2, 3, 4], textures: [], samplers: [], groups: [7] }, 21), kinds: [pair, pair, { main: 8, cast: 6 }], skinned_kinds: [pair, pair, pair], sheets: [9, 10] }
	{
		props: if (case == 1) spawn(Store.with_capacity3(n), n // 100, 65576, 1) else spawn(Store.with_capacity3(n), n, first, 40),
		actors: if (case >= 5) enlist(Store.with_capacity3(n), n // 5) else Store.with_capacity3(1),
		armed: if (case >= 5) enlist(Store.with_capacity3(64), 64) else Store.with_capacity3(1),
		more: spawn(Store.with_capacity3(n), n // 10, first, 40),
		library: loaded({}),
		models: Models.new(n),
		second: Models.new(n),
		gizmo: Gizmo.new(n),
		stage: Stage.new(config).install(Stage.no_parts),
		handles,
		n,
	}
}

spawn : Store(Prop), U64, U32, U32 -> Store(Prop)
spawn = |store, n, first, models|
	if n == 0 {
		store
	} else {
		spawn(store.spawn3(Prop.({ x: (n * 37 % 100).to_f32() * 2 - 100, z: (n // 100).to_f32() * 2, model: first + n.to_u32_wrap() % models })).0, n - 1, first, models)
	}

walk : Handle.Clip
walk = { id: 65536, seconds: 1, loops: Bool.True }

run : Handle.Clip
run = { id: 65537, seconds: 0.7, loops: Bool.True }

step : Handle.Marker
step = { marks: [{ clip: 65536, at: 0.5 }, { clip: 65537, at: 0.3 }] }

enlist : Store(Actor), U64 -> Store(Actor)
enlist = |store, n|
	if n == 0 {
		store
	} else {
		anim = Anim.start(if (n % 2 == 0) walk else run).overlay(walk, { mask: { groups: 2 }, fade: 0.2 })
		enlist(store.spawn3(Actor.({ x: (n * 37 % 100).to_f32() / 5 - 10, z: (n // 100).to_f32(), anim, steps: 0 })).0, n - 1)
	}

# One step of an actor, which goes from one clip to the other.
stepped : Actor, {} -> Actor
stepped = |a, _| {
	next = if (a.anim.time() > 0.6) a.anim.play_synced(run, 0.3) else a.anim.play(walk, 0.3)
	anim = next.advance(0.016)
	Actor.({ x: a.x, z: a.z, anim, steps: if (anim.passed(step)) a.steps + 1 else a.steps })
}

loaded : {} -> Library
loaded = |{}| {
	part = |len| { file: 0, at: 0, len, size: len, codec: Raw }
	lod = |k| { first_index: 100 * k, index_count: 90 // (k + 1), error: 0.02 * k.to_f32(), hero_count: 0 }
	model = |kind, sheet| { cx: 0, cy: 0, cz: 0, radius: 1, extent: 1, kind, sheet, first_vertex: 0, skinned: Bool.False, casts: Bool.True, first_material: 0, first_joint: 0, joints: 0, lods: [lod(0), lod(1), lod(2)], sockets: [] }
	hero = { ..model(0, 0xFFFF_FFFF), skinned: Bool.True, joints: 24, sockets: [{ joint: 5, x: 1, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }] }
	clip = { seconds: 1, loops: Bool.True, joints: 24, keys_per_second: 10, first_key: 0, samples: 11, extent: 1, markers: [] }
	sheet = { width: 4, height: 4, layers: 1, variants: [{ variant: Plain, format: Rgba8Srgb, levels: 1, layers: [part(64)] }] }
	pack = {
		name: "props",
		ids: 0,
		needs: [],
		files: [{ variant: Any, path: "props", size: 8192 }],
		blocks: [{ pool: Vertices, count: 100, section: part(2000) }, { pool: Indices, count: 300, section: part(1200) }, { pool: Materials, count: 1, section: part(64) }, { pool: Skinned, count: 100, section: part(2800) }, { pool: Joints, count: 24, section: part(1536) }, { pool: Keys, count: 264, section: part(4224) }],
		sheets: [sheet, sheet],
		models: List.repeat(model(0, 0), 20).concat(List.repeat(model(1, 1), 20)).append(model(2, 1)).append(hero),
		images: [],
		sounds: [],
		fonts: [],
		clips: [clip, { ..clip, seconds: 0.7 }],
		data: [],
	}
	bytes = match Pack.write_index({ packs: [pack] }) {
		Ok(written) => written
		Err(BadIndex(problem)) => {
			crash problem
		}
	}
	library = match Library.new(Library.defaults).builtin(Models.built_in({})).indexed(bytes) {
		Ok(indexed) => indexed.want({ owner: 1, pack: { id: 1, ids: 0 }, priority: 1 })
		Err(_) => {
			crash "the index is refused"
		}
	}
	match library.next() {
		Ok(job) => library.begin(job).finish(job, Ok({ clips: [], data: [], textures: job.sheets.map(|_| 9) }))
		Err(Nothing) => {
			crash "no job"
		}
	}
}

turn : Model, U64 -> Model
turn = |{ props, more, actors, armed, library, models, second, gizmo, stage, handles, n }, case| {
	camera = Camera.look_at({ x: 0, y: 12, z: -40 }, { x: 0, y: 0, z: 20 })
	s1 = stage.turn()
		.begin(Deep(camera), { width: 1920, height: 1080, scale: 1 })
		.light(Sun({ toward: { x: 0.3, y: 1, z: 0.2 }, colour: { x: 1, y: 1, z: 1 }, casts: Bool.True }))
	actors2 = actors.each({}, stepped)
	armed2 = armed.each({}, stepped)
	hold = |now, _, to| now.attach(to, { model: 65577, index: 0 }, Look.box(1, 0.1, 0.1, 0xFFFF_FFFF))
	(models2, second2, gizmo2, s2) = if case < 3 {
		(m, s) = models.begin(library, s1.eye_of()).batch(props, 0.5).batch(more, 0.5).draw(s1, handles)
		# Each pane is an item, next to those of the two draws of `more`.
		if m.count() == 0 or (case == 1 and s.stats().items < 5) {
			crash "draw: the camera does not see the props"
		}
		(m, second, gizmo, s)
	} else if case == 3 {
		(models, second, gizmo, streams(s1, library, handles))
	} else if case == 5 {
		(m, s) = models.begin(library, s1.eye_of())
			.actors(actors2, 0.5)
			.actors_with(armed2, 0.5, hold)
			.draw(s1, handles)
		if m.unposed() > 0 or s.stats().items < 2 {
			crash "draw: an actor found no room for its joints, or nothing was drawn"
		}
		(m, second, gizmo, s)
	} else if case == 6 {
		# A read of `s1` after the first draw would copy the stage.
		view = s1.eye_of()
		(m, a) = models.begin(library, view).actors(actors2, 0.5).draw(s1, handles)
		(o, b) = second.begin(library, view).actors_with(armed2, 0.5, hold).draw(a, handles)
		if o.unposed() > 0 or m.count() == 0 or o.count() == 0 {
			crash "draw: an actor found no room for its joints, or nothing was drawn"
		}
		(m, o, gizmo, b)
	} else {
		g = lines(gizmo.clear(), n)
		(models, second, g, Gizmo.draw(s1, { pipeline: 5, empty: 7, records: 6 }, g))
	}
	s3 = s2.finish()
	stats = s3.stats()
	if stats.dropped > 0 or stats.items == 0 {
		crash "draw: a room was dropped, or nothing was drawn"
	}
	{ props, more, actors: actors2, armed: armed2, library, models: models2, second: second2, gizmo: gizmo2, stage: s3, handles, n }
}

lines : Gizmo, U64 -> Gizmo
lines = |g, n| if (n == 0) g else lines(g.line({ x: 0, y: 0, z: 0 }, { x: n.to_f32(), y: 1, z: 0 }, 0xFFFF_FFFF), n - 1)

streams : Stage, Library, Models.Handles -> Stage
streams = |stage, library, handles| {
	pair = { main: 11, cast: 12 }
	set = { stream: pair, mesh: pair }
	stage
		|> Streams.stream(set, handles, library, { group: 13, offset: 0, count: 100, layout: { stride: 76, position: Xyz(0), rotation: Quat(12), only: All }, look: Look.ball(1, 0xFFFF_FFFF), casts: Bool.True })
		|> Streams.listed(handles, library, { model: 65537, group: 14, slots: { buffer: 15, offset: 256 }, args: { buffer: 16, offset: 20 }, casts: Bool.False })
		|> Streams.mesh(set, handles, { groups: { positions: 17, normals: 18 }, positions: { offset: 0, stride: 16, at: 0 }, normals: { offset: 0, stride: 16, at: 0 }, indices: { buffer: 19, format: Index32, count: 600 }, colour: 0xFFFF_FFFF, casts: Bool.True })
}
