app [Model, main] {
	assets: "../../../../packages/assets/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import assets.Library
import assets.Pack

# The cases of `assets`, in the order of bounds.txt. The index has two packs of `n` models, `n`
# images and `n` clips each, and the room holds one of them.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | lookups | a row, a sound, an image and a clip for each of `n` assets, then `next` with nothing to load |
# | 1 | swap | the other pack is wanted: one job that evicts a pack and loads the other one. A copy of the rows would grow with `n` |

Model : { lib : Library, wanted : U32, seen : U64, n : U64 }

main : App(Model)
main = App.{ cases: 2, init, turn }

entry : Str, U64 -> Pack.Entry
entry = |name, n| {
	raw = |at, len| { file: 0, at, len, size: len, codec: Raw }
	model = { cx: 0, cy: 0, cz: 0, radius: 1, extent: 1, kind: 0, sheet: 0, first_vertex: 0, skinned: False, casts: True, first_material: 0, first_joint: 0, joints: 0, lods: [{ first_index: 0, index_count: 3, error: 0, hero_count: 0 }], sockets: [] }
	{
		name,
		ids: 0,
		needs: [],
		files: [{ variant: Any, path: name, size: 4096 }],
		blocks: [{ pool: Vertices, count: 100, section: raw(0, 2000) }, { pool: Indices, count: 3, section: raw(2000, 12) }, { pool: Keys, count: 1, section: raw(2016, 16) }],
		sheets: [{ width: 4, height: 4, layers: 1, variants: [{ variant: Plain, format: Rgba8, levels: 1, layers: [raw(2048, 64)] }] }],
		models: List.repeat(model, n),
		images: List.repeat({ sheet: 0, layer: 0, x: 0, y: 0, width: 4, height: 4 }, n),
		sounds: [{ section: raw(2112, 8), ns: 1000, mode: Memory }],
		fonts: [],
		clips: List.repeat({ seconds: 1, loops: True, joints: 1, keys_per_second: 30, first_key: 0, samples: 1, extent: 1, markers: [] }, n),
		data: [],
	}
}

load : Library -> Library
load = |lib|
	match lib.next() {
		Ok(job) => lib.begin(job).finish(job, Ok({ clips: job.sounds.map(|_| 7), data: [], textures: job.sheets.map(|_| 9) }))
		Err(Nothing) => lib
	}

want : Library, U32 -> Library
want = |lib, number| lib.release(1).want({ owner: 1, pack: { id: number, ids: 0 }, priority: 1 })

init : U64, U64 -> Model
init = |_, n| {
	bytes = match Pack.write_index({ packs: [entry("a", n), entry("b", n)] }) {
		Ok(written) => written
		Err(BadIndex(problem)) => {
			crash problem
		}
	}
	config = { ..Library.defaults, vertices: 100, sheets: 1 }
	lib = match Library.new(config).indexed(bytes) {
		Ok(indexed) => indexed
		Err(_) => {
			crash "the index is refused"
		}
	}
	{ lib: load(want(lib, 1)), wanted: 1, seen: 0, n }
}

turn : Model, U64 -> Model
turn = |{ lib, wanted, seen, n }, case|
	if case == 0 {
		var $seen = seen
		var $i = 0.U32
		while $i.to_u64() < n {
			id = 65536 + $i
			$seen = $seen + lib.row_of(id).to_u64()
			$seen = $seen + match lib.sound({ id: 65536 }) {
				Ok(found) => found.clip.to_u64()
				Err(Absent) => 0
			}
			$seen = $seen + match lib.image({ id: id }) {
				Ok(found) => found.width.to_u64()
				Err(Absent) => 0
			}
			$seen = $seen + match lib.clip({ id, seconds: 1, loops: True }) {
				Ok(found) => found.samples.to_u64()
				Err(Absent) => 0
			}
			$i = $i + 1
		}
		$seen = $seen + match lib.next() {
			Ok(job) => job.ticket
			Err(Nothing) => 0
		}
		{ lib, wanted, seen: $seen, n }
	} else {
		other = 3 - wanted
		{ lib: load(want(lib, other)), wanted: other, seen, n }
	}
