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

Model : { props : Store(Prop), more : Store(Prop), library : Library, models : Models, gizmo : Gizmo, stage : Stage, handles : Models.Handles, n : U64 }

Prop := { x : F32, z : F32, model : U32 }.{
	pose3 : Prop -> Store.Pose3
	pose3 = |p| { x: p.x, y: 0, z: p.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	look : Prop -> Look
	look = |p| Look.model({ id: p.model })
}

main : App(Model)
main = App.{ cases: 5, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	config = { ..Stage.solid, frame_bytes: 65536 + 80 * n }
	# Pack 1 has 40 opaque models and a blended one. Pack 2 does not exist.
	first = if (case == 2) 131072.U32 else 65536
	pair = { main: 5, cast: 6 }
	handles = { ..Models.handles(Stage.no_parts, { pipelines: [], buffers: [1, 2, 3, 4], textures: [], samplers: [], groups: [7] }), kinds: [pair, pair, { main: 8, cast: 6 }], sheets: [9, 10] }
	{
		props: if (case == 1) spawn(Store.with_capacity3(n), n // 100, 65576, 1) else spawn(Store.with_capacity3(n), n, first, 40),
		more: spawn(Store.with_capacity3(n), n // 10, first, 40),
		library: loaded({}),
		models: Models.new(n),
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

loaded : {} -> Library
loaded = |{}| {
	part = |len| { file: 0, at: 0, len, size: len, codec: Raw }
	lod = |k| { first_index: 100 * k, index_count: 90 // (k + 1), error: 0.02 * k.to_f32() }
	model = |kind, sheet| { cx: 0, cy: 0, cz: 0, radius: 1, extent: 1, kind, sheet, first_vertex: 0, skinned: Bool.False, casts: Bool.True, first_material: 0, first_joint: 0, joints: 0, lods: [lod(0), lod(1), lod(2)], sockets: [] }
	sheet = { width: 4, height: 4, layers: 1, variants: [{ variant: Plain, format: Rgba8Srgb, levels: 1, layers: [part(64)] }] }
	pack = {
		name: "props",
		ids: 0,
		needs: [],
		files: [{ variant: Any, path: "props", size: 4096 }],
		blocks: [{ pool: Vertices, count: 100, section: part(2000) }, { pool: Indices, count: 300, section: part(1200) }, { pool: Materials, count: 1, section: part(48) }],
		sheets: [sheet, sheet],
		models: List.repeat(model(0, 0), 20).concat(List.repeat(model(1, 1), 20)).append(model(2, 1)),
		images: [],
		sounds: [],
		fonts: [],
		clips: [],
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
		Ok(job) => library.begin(job).finish(job, Ok({ clips: [], data: [] }))
		Err(Nothing) => {
			crash "no job"
		}
	}
}

turn : Model, U64 -> Model
turn = |{ props, more, library, models, gizmo, stage, handles, n }, case| {
	camera = Camera.look_at({ x: 0, y: 12, z: -40 }, { x: 0, y: 0, z: 20 })
	s1 = stage.turn()
		.begin(Deep(camera), { width: 1920, height: 1080, scale: 1 })
		.light(Sun({ toward: { x: 0.3, y: 1, z: 0.2 }, colour: { x: 1, y: 1, z: 1 }, casts: Bool.True }))
	(models2, gizmo2, s2) = if case < 3 {
		(m, s) = models.begin(library, s1.eye_of()).batch(props, 0.5).batch(more, 0.5).draw(s1, handles)
		# Each pane is an item, next to those of the two draws of `more`.
		if m.count() == 0 or (case == 1 and s.stats().items < 5) {
			crash "draw: the camera does not see the props"
		}
		(m, gizmo, s)
	} else if case == 3 {
		(models, gizmo, streams(s1, library, handles))
	} else {
		g = lines(gizmo.clear(), n)
		(models, g, Gizmo.draw(s1, { pipeline: 5, empty: 7, records: 6 }, g))
	}
	s3 = s2.finish()
	stats = s3.stats()
	if stats.dropped > 0 or stats.items == 0 {
		crash "draw: a room was dropped, or nothing was drawn"
	}
	{ props, more, library, models: models2, gizmo: gizmo2, stage: s3, handles, n }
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
