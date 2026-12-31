app [Model, main] {
	assets: "../../../../packages/assets/main.roc",
	draw: "../../../../packages/draw/main.roc",
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	rb: "../../../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	stage: "../../../../packages/stage/main.roc",
	troops: "../../../../packages/troops/main.roc",
}

import pf.App
import assets.Handle
import assets.Library
import assets.Pack
import draw.Models
import math.Camera
import rb.Store
import stage.Stage
import troops.Fallen
import troops.Troop
import troops.Troops

# The cases of `troops`, in the order of bounds.txt.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | figures | `n` figures that take a step, two in five of which change the clip |
# | 1 | fallen | one figure, and `n` bodies that lie on the field |
# | 2 | falls | the same, with four new bodies in the turn, which take the places of the oldest ones |

Model : { men : Store(Man), fallen : Fallen, troops : Troops, library : Library, stage : Stage, handles : Models.Handles, now : F32 }

Man := { x : F32, z : F32, troop : Troop }.{
	pose3 : Man -> Store.Pose3
	pose3 = |m| at(m.x, m.z)

	troop : Man -> Troop
	troop = |m| m.troop
}

at : F32, F32 -> Store.Pose3
at = |x, z| { x, y: 0, z, qx: 0, qy: 0, qz: 0, qw: 1 }

main : App(Model)
main = App.{ cases: 3, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	config = { ..Stage.solid, frame_bytes: 65536 + 80 * n }
	library = loaded({})
	men = enlist(Store.with_capacity3(n), if (case == 0) n else 1)
	fallen = if (case == 0) Fallen.new(1) else strewn(Fallen.new(n.to_u32_wrap()), n)
	handles = { ..Models.handles(Stage.no_parts, { pipelines: [], buffers: [1, 2, 3, 4], textures: [], samplers: [], groups: [7] }, 21), sheets: [] }
	{
		men,
		fallen,
		troops: Troops.new(n).install({ buffers: [30], textures: [], samplers: [], pipelines: [31, 32, 33], groups: [34] }),
		library,
		stage: Stage.new(config).install(Stage.no_parts),
		handles,
		now: 0,
	}
}

walk : Handle.Clip
walk = { id: 65536, seconds: 1, loops: Bool.True }

aim : Handle.Clip
aim = { id: 65537, seconds: 0.7, loops: Bool.False }

enlist : Store(Man), U64 -> Store(Man)
enlist = |store, n|
	if n == 0 {
		store
	} else {
		troop = Troop.start({ id: 65536 + n.to_u32_wrap() % 5 }, walk, 0 - (n % 10).to_f32() / 10)
		enlist(store.spawn3(Man.({ x: (n % 100).to_f32() - 50, z: (n // 100).to_f32(), troop })).0, n - 1)
	}

strewn : Fallen, U64 -> Fallen
strewn = |fallen, n| if (n == 0) fallen else strewn(fall(fallen, n, 0), n - 1)

fall : Fallen, U64, F32 -> Fallen
fall = |fallen, n, now| fallen.add(Troop.start({ id: 65536 + n.to_u32_wrap() % 5 }, aim, now), at((n * 37 % 100).to_f32() - 50, (n * 61 % 100).to_f32()))

stepped : Man, F32 -> Man
stepped = |m, now| {
	t = m.troop.time(now)
	troop = if (t > 0.6) m.troop.play(aim, { now, fade: 0.2 }) else m.troop.play(walk, { now, fade: 0.2 })
	{ ..m, troop }
}

loaded : {} -> Library
loaded = |{}| {
	part = |len| { file: 0, at: 0, len, size: len, codec: Raw }
	lod = |k| { first_index: 100 * k, index_count: 90 // (k + 1), error: 0.02 * k.to_f32(), hero_count: 0 }
	figure = { cx: 0, cy: 0, cz: 0, radius: 1, extent: 1, kind: 0, sheet: 0xFFFF_FFFF, first_vertex: 0, skinned: Bool.True, casts: Bool.True, first_material: 0, first_joint: 0, joints: 16, lods: [lod(0), lod(1), lod(2)], sockets: [] }
	clip = { seconds: 1, loops: Bool.True, joints: 16, keys_per_second: 10, first_key: 0, samples: 11, extent: 1, markers: [] }
	pack = {
		name: "army",
		ids: 0,
		needs: [],
		files: [{ variant: Any, path: "army", size: 8192 }],
		blocks: [{ pool: Indices, count: 300, section: part(1200) }, { pool: Materials, count: 1, section: part(64) }, { pool: Skinned, count: 100, section: part(2800) }, { pool: Joints, count: 16, section: part(1024) }, { pool: Keys, count: 176, section: part(2816) }],
		sheets: [],
		models: List.repeat(figure, 5),
		images: [],
		sounds: [],
		fonts: [],
		clips: [clip, { ..clip, loops: Bool.False, seconds: 0.7 }],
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
		Ok(job) => library.begin(job).finish(job, Ok({ clips: [], data: [], textures: [] }))
		Err(Nothing) => {
			crash "no job"
		}
	}
}

turn : Model, U64 -> Model
turn = |{ men, fallen, troops, library, stage, handles, now: before }, case| {
	now = before + 0.016
	men2 = men.each(now, stepped)
	fallen2 = if (case == 2) fall(fall(fall(fall(fallen, 1, now), 2, now), 3, now), 4, now) else fallen
	camera = Camera.look_at({ x: 0, y: 40, z: -50 }, { x: 0, y: 0, z: 30 })
	s1 = stage.turn()
		.begin(Deep(camera), { width: 1920, height: 1080, scale: 1 })
		.light(Sun({ toward: { x: 0.3, y: 1, z: 0.2 }, colour: { x: 1, y: 1, z: 1 }, casts: Bool.True }))
	view = s1.eye_of()
	(t2, s2) = troops.begin(now).batch(library, view, men2, 0.5).fallen(s1, library, fallen2)
	(t3, s3) = t2.draw(s2, library, handles)
	s4 = s3.finish()
	stats = s4.stats()
	if stats.dropped > 0 or stats.items < 2 or t3.count() == 0 {
		crash "troops: a room was dropped, or nothing was drawn"
	}
	{ men: men2, fallen: fallen2, troops: t3, library, stage: s4, handles, now }
}
