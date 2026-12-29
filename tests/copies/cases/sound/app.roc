app [Model, main] {
	assets: "../../../../packages/assets/main.roc",
	core: "../../../../packages/core/main.roc",
	pf: platform "../../platform/main.roc",
	sound: "../../../../packages/sound/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import assets.Library
import assets.Pack
import core.Cues
import core.Store
import sound.Sound
import sound.Speakers

# The cases of `sound`, in the order of bounds.txt. Both have a table of 64 voices and `n`
# entities that have a voice, so the table is full and most entities find no room.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | loops | `n` entities that move and name a loop, a cue, a held sound, music, a bus and a post |
# | 1 | once | `n` entities that name a sound that plays once, over voices that end and start |

Model : { speakers : Speakers, lib : Library, mobs : Store(Mob), cues : Cues(Note), pen : Pen, turns : U64 }

main : App(Model)
main = App.{ cases: 2, init, turn }

Mob := { x : F32, loops : Bool }.{
	pose : Mob -> Store.Pose
	pose = |m| { x: m.x, y: 0, angle: 0 }

	alive : Mob -> Bool
	alive = |_| True

	voice : Mob -> Speakers.Voice
	voice = |m| Voice(if (m.loops) hum else chirp, { gain: 1, pitch: 1 })
}

hum : Sound
hum = Sound.of({ id: 0x1_0000 }).loop()

chirp : Sound
chirp = Sound.of({ id: 0x1_0001 })

theme : Sound
theme = Sound.of({ id: 0x1_0000 }).on(Music).loop()

Note := [Boom].{
	index : Note -> U64
	index = |_| 0

	sound : Note -> Speakers.Say
	sound = |_| Say(chirp, Here)
}

# Keeps the bytes of the last post in its own list, as an encoder does.
Pen := { data : List(U8) }.{
	post : Pen, U32, U64, List(U8) -> Pen
	post = |{ data }, _, _, commands| {
		n = commands.len()
		var $data = data.clear()
		var $i = 0.U64
		while $i < n {
			$data = $data.append(commands.get($i) ?? 0)
			$i = $i + 1
		}
		{ data: $data }
	}
}

sounds : U64 -> Library
sounds = |ns| {
	raw = |at| { file: 0, at, len: 8, size: 8, codec: Raw }
	entry = {
		name: "a",
		ids: 0,
		needs: [],
		files: [{ variant: Any, path: "a", size: 4096 }],
		blocks: [],
		sheets: [],
		models: [],
		images: [],
		sounds: [{ section: raw(0), ns, mode: Memory }, { section: raw(8), ns: 40000000, mode: Memory }],
		fonts: [],
		clips: [],
		data: [],
	}
	bytes = match Pack.write_index({ packs: [entry] }) {
		Ok(written) => written
		Err(BadIndex(problem)) => {
			crash problem
		}
	}
	lib = match Library.new(Library.defaults).indexed(bytes) {
		Ok(indexed) => indexed
		Err(_) => {
			crash "the index is refused"
		}
	}
	wanted = lib.want({ owner: 1, pack: { id: 1, ids: 0 }, priority: 1 })
	match wanted.next() {
		Ok(job) => wanted.begin(job).finish(job, Ok({ clips: [7, 8], data: [], textures: job.sheets.map(|_| 9) }))
		Err(Nothing) => {
			crash "nothing to load"
		}
	}
}

init : U64, U64 -> Model
init = |case, n| {
	var $mobs = Store.with_capacity(n)
	var $i = 0.U64
	while $i < n {
		$mobs = $mobs.spawn(Mob.({ x: ($i % 400).to_f32() * 0.1, loops: case == 0 })).0
		$i = $i + 1
	}
	{
		speakers: Speakers.new({ voices: 64 }).on_port(9),
		lib: sounds(2000000000),
		mobs: $mobs,
		cues: Cues.new({ room: 16, window: 0 }),
		pen: { data: List.with_capacity(16384) },
		turns: 0,
	}
}

turn : Model, U64 -> Model
turn = |{ speakers, lib, mobs, cues, pen, turns }, _| {
	tick = turns + 1
	moved = mobs.each({}, |m, _| { ..m, x: if (m.x > 40) 0 else m.x + 0.05 })
	noted = cues.begin(tick).put(0, Boom)
	now = tick * 16666667
	(heard, pen2) = speakers
		.begin({ now_ns: now, audio_ns: now, epoch: 1, running: True, tick, alpha: 0.5, step_ns: 16666667 })
		.hear2({ x: (tick % 7).to_f32(), y: 0, height: 1 })
		.take(lib, noted)
		.batch(lib, 0, moved, 1)
		.hold(lib, 1, hum, Here)
		.music(lib, 0, Track(theme, { fade_ns: 100000000, start: Now }))
		.bus(Effects, { gain: (tick % 2).to_f32(), lowpass_hz: 0, paused: False })
		.finish(pen)
	{ speakers: heard, lib, mobs: moved, cues: noted.sent(), pen: pen2, turns: tick }
}
