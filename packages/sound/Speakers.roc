import assets.Library
import assets.Pack
import core.Cues
import core.Store
import math.Camera
import Sound

## The sounds that play, against those that the game wants to hear. `Speakers` lives in the
## model outside the world, so a restored world does not change it. A turn that draws calls, in
## this order:
##
##     (speakers2, pen2) = speakers
##         .begin(clock)
##         .hear3(camera)
##         .take(library, state.cues)
##         .batch3(library, 0, w.trucks, Game.alpha(state))
##         .hold(library, 1, wind, Here)
##         .music(library, 0, Track(calm, { fade_ns: 1000000000, start: Now }))
##         .bus(Effects, { gain: volume, lowpass_hz: 0, paused: False })
##         .finish(pen)
##
## `finish` posts one list of commands to the port of the audio. Its layout is that of the
## `Audio` module of roc-boink core. A turn with no change posts nothing, and a frame allocates
## nothing after the first ones.
##
## One-shot sounds are cues of the game (`take`). Looped sounds and sounds of entities are
## named again in each frame (`batch`, `hold`), and a voice that nothing names stops.
Speakers :: {
	voices : List(Speakers.Slot),
	spent : List(Speakers.Spent),
	decks : List(Speakers.Deck),
	buses : List(Speakers.Level),
	out : List(U8),
	mixer : Speakers.Mixer,
}.{

	## Where a sound is. `Here` has no position: the interface, the weapon of the player.
	Place : [Here, At2({ x : F32, y : F32 }), At3({ x : F32, y : F32, z : F32 })]

	## What a cue sounds like. The cue type of a game has `sound : c -> Speakers.Say`.
	Say : [Quiet, Say(Sound, Speakers.Place)]

	## What an entity sounds like now, `voice : e -> Speakers.Voice`. `gain` and `pitch` scale
	## those of the sound.
	Voice : [Silent, Voice(Sound, { gain : F32, pitch : F32 })]

	## The ear in the plane: `height` above it, x to the right.
	Ear2 : { x : F32, y : F32, height : F32 }

	## The clocks of a frame. `now_ns` and `audio_ns` are the same moment on the clock of the
	## frame and of the mixer. `tick`, `alpha` and `step_ns` are those of the game. `epoch` and
	## `running` are those of `Frame.Input.audio`.
	Clock : { now_ns : U64, audio_ns : U64, epoch : U32, running : Bool, tick : U64, alpha : F32, step_ns : U64 }

	## When a new track starts: now, at the next multiple of `every_ns` from the start of the
	## track that plays on the deck, or at the play position of another deck.
	Start : [Now, OnBeat({ every_ns : U64 }), With(U32)]

	## What a music deck plays. A change crossfades over `fade_ns`. A track repeats only with
	## `Sound.loop`.
	Music : [Silence({ fade_ns : U64 }), Track(Sound, { fade_ns : U64, start : Speakers.Start })]

	Level : { gain : F32, lowpass_hz : F32, paused : Bool, known : Bool, dirty : Bool }

	Slot : {
		key : U64,
		id : U32,
		sound : Sound,
		# The clip in the host, 0 while it is not loaded, and its length.
		clip : U32,
		clip_ns : U64,
		here : Bool,
		start_ns : U64,
		end_ns : U64,
		gain : F32,
		pitch : F32,
		x : F32,
		y : F32,
		z : F32,
		loudness : F32,
		seen : U32,
		cue : Bool,
		state : [Waiting, Playing, Done],
		moved : Bool,
	}

	## A sound of `batch` or `hold` that had its turn and is still named, so it does not start
	## again.
	Spent : { key : U64, clip : U32, seen : U32 }

	Deck : { id : U32, sound : U32, origin_ns : U64, gain : F32, pitch : F32 }

	Ear : { x : F32, y : F32, z : F32, right : { x : F32, y : F32, z : F32 }, forward : { x : F32, y : F32, z : F32 } }

	Mixer : {
		port : U32,
		# `At2` places and heights are multiplied by it.
		unit : F32,
		room : U64,
		# Where `admit` put its voice, past the table when it found no room.
		made : U64,
		next : U32,
		frame : U32,
		clock : Speakers.Clock,
		lead : [Step, Ns(U64)],
		ear : Speakers.Ear,
		ear_state : [Unset, Changed, Sent],
		dropped : U32,
		late : U32,
	}

	## Room for `voices` voices at once, at most 1,024. Without `on_port` nothing is posted.
	new : { voices : U64 } -> Speakers
	new = |{ voices }| {
		room = voices.min(1024)
		{
			voices: List.with_capacity(room),
			spent: List.with_capacity(1024),
			decks: List.repeat(no_deck, 4),
			buses: List.repeat({ gain: 1, lowpass_hz: 0, paused: False, known: False, dirty: False }, 32),
			out: List.with_capacity(2048 + 128 * room),
			mixer: {
				port: 0,
				unit: 1,
				room,
				made: 0,
				next: 1,
				frame: 0,
				clock: { now_ns: 0, audio_ns: 0, epoch: 0, running: False, tick: 0, alpha: 0, step_ns: 0 },
				lead: Step,
				ear: { x: 0, y: 0, z: 0, right: { x: 1, y: 0, z: 0 }, forward: { x: 0, y: 0, z: -1 } },
				ear_state: Unset,
				dropped: 0,
				late: 0,
			},
		}
	}

	## The port of `Audio.open!`, 0 for no audio.
	on_port : Speakers, U32 -> Speakers
	on_port = |s, port| {
		{ voices, spent, decks, buses, out, mixer } = s
		{ voices, spent, decks, buses, out, mixer: { ..mixer, port } }
	}

	## The time from the tick of a cue to its sound. The default is one step, so cues sound in
	## the rhythm of the steps also when frames are uneven. 0 starts them at once.
	lead : Speakers, U64 -> Speakers
	lead = |s, ns| {
		{ voices, spent, decks, buses, out, mixer } = s
		{ voices, spent, decks, buses, out, mixer: { ..mixer, lead: Ns(ns) } }
	}

	## Start the frame. A new `epoch` says that the mixer lost its voices and buses: loops,
	## music, buses and the ear go out again, and one-shot sounds are forgotten.
	begin : Speakers, Speakers.Clock -> Speakers
	begin = |s, clock| {
		{ voices, spent, decks, buses, out, mixer } = s
		lost = clock.epoch != mixer.clock.epoch
		ear_state = if (lost and mixer.ear_state == Sent) Changed else mixer.ear_state
		{
			voices: if (lost) forget(voices, 0) else voices,
			spent,
			decks: if (lost) silent_decks(decks, 0) else decks,
			buses: if (lost) resend(buses, 0) else buses,
			out: word(out.clear(), 1),
			mixer: { ..mixer, clock, ear_state, frame: mixer.frame.plus_wrap(1) },
		}
	}

	## The ear of a game in the plane. Call it before the sounds of the frame.
	hear2 : Speakers, Speakers.Ear2 -> Speakers
	hear2 = |s, { x, y, height }| above(s, { x, y, height }, 1)

	## The ear above the middle of a picture of a 2D game that is `width` units wide. The unit of
	## a plane can be a pixel or a metre, so for the sounds the picture is always 40 units wide,
	## with the ear 20 units above it: `near` and `far` of a sound fit a picture of any size, and
	## a sound without them is heard in the whole picture.
	hear_picture : Speakers, { x : F32, y : F32, width : F32 } -> Speakers
	hear_picture = |s, { x, y, width }| above(s, { x, y, height: width / 2 }, 40 / width.max(0.000001))

	## The ear of a game in 3D, at the camera of the picture: the `Camera` that `Stage` draws
	## with, as `Deep(camera)`. What the picture shows on the right sounds on the right.
	hear3 : Speakers, Camera.Camera -> Speakers
	hear3 = |s, camera| {
		{ c0, c1, c2, .. } = Camera.view(camera)
		{ x, y, z } = camera.eye
		hear(s, { x, y, z, right: { x: c0.x, y: c1.x, z: c2.x }, forward: { x: -c0.z, y: -c1.z, z: -c2.z } })
	}

	## The news of the cues: each new one plays once, and one that a rollback took back stops.
	## A cue whose clip is not loaded is silent.
	take : Speakers, Library, Cues(c) -> Speakers where [c.sound : c -> Speakers.Say]
	take = |s, lib, cues| s.take_with(lib, cues, |cue| cue.sound())

	## `take` with the sounds in a function of their own. The rules of the game then have only
	## the names of the cues, and a server or a test needs no pack of sounds.
	take_with : Speakers, Library, Cues(c), (c -> Speakers.Say) -> Speakers
	take_with = |s, lib, cues, sound_of|
		cues.fold(
			s,
			|acc, news|
				match news {
					Start({ id, tick, what }) =>
						match sound_of(what) {
							Quiet => acc
							Say(sound, place) => start_cue(acc, lib, cue_key(id), sound, place, tick)
						}
					Stop(id) => stop_key(acc, cue_key(id))
				},
		)

	## Each entity of a store says what it sounds like. `store_tag`, below 63, tells two stores
	## apart. A looped sound plays while the entity names it and is within `far`. Any other
	## sound plays once, and again after a frame with `Silent`.
	batch : Speakers, Library, U64, Store(e), F32 -> Speakers
		where [e.pose : e -> Store.Pose, e.voice : e -> Speakers.Voice]
	batch = |s, lib, store_tag, store, alpha|
		store.fold_drawn(
			alpha,
			s,
			|acc, id, item, at|
				match item.voice() {
					Silent => acc
					Voice(sound, now) => keep_voice(acc, lib, entity_key(store_tag, id), sound, now.gain, now.pitch, At2({ x: at.x, y: at.y }))
				},
		)

	## `batch` for a store in 3D.
	batch3 : Speakers, Library, U64, Store(e), F32 -> Speakers
		where [e.pose3 : e -> Store.Pose3, e.voice : e -> Speakers.Voice]
	batch3 = |s, lib, store_tag, store, alpha|
		store.fold_drawn3(
			alpha,
			s,
			|acc, id, item, at|
				match item.voice() {
					Silent => acc
					Voice(sound, now) => keep_voice(acc, lib, entity_key(store_tag, id), sound, now.gain, now.pitch, At3({ x: at.x, y: at.y, z: at.z }))
				},
		)

	## One sound with no store, named in each frame that it lasts: wind, the engine of the
	## vehicle of the player. `key`, below 2 to the power 62, tells these sounds apart.
	hold : Speakers, Library, U64, Sound, Speakers.Place -> Speakers
	hold = |s, lib, key, sound, place| keep_voice(s, lib, held_key.bitwise_or(key), sound, 1, 1, place)

	## What music deck `deck` (0 to 3) plays. Call it in each frame or at each change. A track
	## whose clip is not loaded waits, and the old one plays on.
	music : Speakers, Library, U32, Speakers.Music -> Speakers
	music = |s, lib, deck, want|
		match s.decks.get(deck.to_u64()) {
			Err(_) => s
			Ok(now) =>
				match want {
					Silence({ fade_ns }) => if now.id == 0 s else end_deck(s, deck, now.id, fade_ns)
					Track(sound, how) =>
						if now.id != 0 and now.sound == sound.clip.id {
							tune_deck(s, deck, now, sound)
						} else {
							start_track(s, lib, deck, now, sound, how)
						}
				}
		}

	## Gain, low-pass (0 for none) and pause of a bus, one of the first 32. They go out when they
	## change.
	bus : Speakers, Sound.Bus, { gain : F32, lowpass_hz : F32, paused : Bool } -> Speakers
	bus = |s, which, { gain, lowpass_hz, paused }| {
		at = Sound.number(which).to_u64()
		same = match s.buses.get(at) {
			Ok(old) => old.known and old.gain == gain and old.lowpass_hz == lowpass_hz and old.paused == paused
			Err(_) => True
		}
		if same {
			s
		} else {
			{ voices, spent, decks, buses, out, mixer } = s
			{ voices, spent, decks, buses: buses.set(at, { gain, lowpass_hz, paused, known: True, dirty: True }) ?? [], out, mixer }
		}
	}

	## Stop all voices and music of `Speakers` with a fade, for a change of scene. Sounds of
	## `Audio.play!` go on. Call it between `begin` and `finish`.
	silence : Speakers, U64 -> Speakers
	silence = |s, fade_ns| {
		{ voices, spent, decks, buses, out, mixer } = s
		{
			voices: voices.clear(),
			spent: spent.clear(),
			decks: silent_decks(decks, 0),
			buses,
			out: word(word(word(word(out, 0x0004_0006), millis(fade_ns)), 1), 0x7FFF_FFFF),
			mixer,
		}
	}

	## Stop the voices that nothing named, add the positions, the ear and the buses that
	## changed, and post the list, with the tick as its stamp.
	finish : Speakers, p -> (Speakers, p) where [p.post : p, U32, U64, List(U8) -> p]
	finish = |s, pen| {
		swept = sweep(s)
		started = start_waiting(swept)
		placed = place_moved(started)
		done = write_state(placed)
		{ voices, spent, decks, buses, out, mixer } = done
		if mixer.port == 0 or out.len() <= 4 {
			({ voices, spent, decks, buses, out, mixer }, pen)
		} else {
			pen2 = pen.post(mixer.port, mixer.clock.tick, out)
			({ voices, spent, decks, buses, out, mixer }, pen2)
		}
	}

	## For a debug overlay: the voices in the table, and since the start the requests that found
	## no room and the cues that were too late.
	stats : Speakers -> { active : U32, dropped : U32, late : U32 }
	stats = |s| { active: s.voices.len().to_u32_wrap(), dropped: s.mixer.dropped, late: s.mixer.late }
}

cue_key : U32 -> U64
cue_key = |id| 0x8000_0000_0000_0000 + id.to_u64()

held_key : U64
held_key = 0x4000_0000_0000_0000

entity_key : U64, Store.Id -> U64
entity_key = |store_tag, id| (store_tag + 1).shl_wrap(56) + id.key()

no_deck : Speakers.Deck
no_deck = { id: 0, sound: 0, origin_ns: 0, gain: 0, pitch: 0 }

word : List(U8), U32 -> List(U8)
word = |b, x| x.to_u64().append_le_bytes_to(b, 4) ?? []

float : List(U8), F32 -> List(U8)
float = |b, x| word(b, x.to_bits())

wide : List(U8), U64 -> List(U8)
wide = |b, x| x.append_le_bytes_to(b, 8) ?? []

millis : U64 -> U32
millis = |ns| (ns // 1000000).to_u32_wrap()

# The play record. A voice with no position has the pan 0 in `x`.
play : List(U8), { id : U32, clip : U32, sound : Sound, here : Bool, start_ns : U64, offset_us : U32, gain : F32, pitch : F32, x : F32, y : F32, z : F32, fade_in_ns : U64 } -> List(U8)
play = |out, v| {
	s = v.sound
	flags = (if (s.looped) 1.U32 else 0) + (if (v.here) 2 else 0)
	ids = word(word(word(word(word(out, 0x0014_0001), v.id), v.clip), Sound.number(s.to)), flags)
	when = word(wide(ids, v.start_ns), v.offset_us)
	tone = float(float(float(float(when, v.gain), v.pitch), s.cut_hz), s.wet)
	reach = float(float(float(tone, s.inner), s.outer), s.shift)
	kind = word(reach, s.rank.to_u32() + s.most.to_u32().shl_wrap(16))
	word(float(float(float(kind, v.x), v.y), v.z), millis(v.fade_in_ns))
}

stop_record : List(U8), U32, U64, U64 -> List(U8)
stop_record = |out, id, time_ns, fade_ns| word(wide(word(word(out, 0x0005_0003), id), time_ns), millis(fade_ns))

place_entry : List(U8), U32, { x : F32, y : F32, z : F32 }, F32, F32 -> List(U8)
place_entry = |out, id, at, gain, pitch| float(float(float(float(float(word(out, id), at.x), at.y), at.z), gain), pitch)

place_header : List(U8), U32 -> List(U8)
place_header = |out, count| word(word(out, 0x0002 + (2 + 6 * count).shl_wrap(16)), count)

# The ear above a plane whose places are multiplied by `unit`.
above : Speakers, Speakers.Ear2, F32 -> Speakers
above = |s, { x, y, height }, unit| {
	{ voices, spent, decks, buses, out, mixer } = s
	hear({ voices, spent, decks, buses, out, mixer: { ..mixer, unit } }, { x: x * unit, y: y * unit, z: height * unit, right: { x: 1, y: 0, z: 0 }, forward: { x: 0, y: 0, z: -1 } })
}

hear : Speakers, Speakers.Ear -> Speakers
hear = |s, ear| {
	{ voices, spent, decks, buses, out, mixer } = s
	ear_state = if (mixer.ear_state == Sent and mixer.ear == ear) Sent else Changed
	{ voices, spent, decks, buses, out, mixer: { ..mixer, ear, ear_state } }
}

# A recursion, and not a `for` loop, over each list that changes: nightly-2026-12-16 can copy a
# list that a loop carries.
forget : List(Speakers.Slot), U64 -> List(Speakers.Slot)
forget = |voices, at|
	match voices.get(at) {
		Err(_) => voices
		Ok(v) => {
			state = if (!v.cue and v.sound.looped) Waiting else Done
			forget(voices.set(at, { ..v, state }) ?? [], at + 1)
		}
	}

silent_decks : List(Speakers.Deck), U64 -> List(Speakers.Deck)
silent_decks = |decks, at|
	if at >= decks.len() decks else silent_decks(decks.set(at, no_deck) ?? [], at + 1)

resend : List(Speakers.Level), U64 -> List(Speakers.Level)
resend = |buses, at|
	match buses.get(at) {
		Err(_) => buses
		Ok(level) => resend(buses.set(at, { ..level, dirty: level.known }) ?? [], at + 1)
	}

find : List(Speakers.Slot), U64, U64 -> Try({ at : U64, v : Speakers.Slot }, [NotFound])
find = |voices, key, at|
	match voices.get(at) {
		Ok(v) => if (v.key == key) Ok({ at, v }) else find(voices, key, at + 1)
		Err(_) => Err(NotFound)
	}

find_spent : List(Speakers.Spent), U64, U64 -> Try(U64, [NotFound])
find_spent = |spent, key, at|
	match spent.get(at) {
		Ok(e) => if (e.key == key) Ok(at) else find_spent(spent, key, at + 1)
		Err(_) => Err(NotFound)
	}

# Keep the key of a voice of `batch` or `hold` that does not loop, so it does not start again.
spend : List(Speakers.Spent), Speakers.Slot -> List(Speakers.Spent)
spend = |spent, v|
	if (v.cue or v.sound.looped or spent.len() >= 1024) spent else spent.append({ key: v.key, clip: v.sound.clip.id, seen: v.seen })

# Where a place is in space.
point : Speakers.Place, F32 -> { x : F32, y : F32, z : F32 }
point = |place, unit|
	match place {
		Here => { x: 0, y: 0, z: 0 }
		At2({ x, y }) => { x: x * unit, y: y * unit, z: 0 }
		At3(at) => at
	}

distance : Speakers.Ear, { x : F32, y : F32, z : F32 } -> F32
distance = |ear, at| {
	dx = at.x - ear.x
	dy = at.y - ear.y
	dz = at.z - ear.z
	(dx * dx + dy * dy + dz * dz).sqrt()
}

# The gain at the ear, as far as `Speakers` needs it to pick the quietest voice.
loudness : Sound, F32, [Flat, Away(F32)] -> F32
loudness = |sound, gain, spot|
	match spot {
		Flat => gain
		Away(d) => if d <= sound.inner gain else if d >= sound.outer 0 else gain * (sound.outer - d) / (sound.outer - sound.inner)
	}

# The factors of gain and pitch of `Sound.vary`, from the identity of the voice.
varied : U64, F32 -> (F32, F32)
varied = |key, spread| {
	h = key.times_wrap(0x9E37_79B9_7F4A_7C15)
	mixed = h.bitwise_xor(h.shr_zf_wrap(29)).times_wrap(0xBF58_476D_1CE4_E5B9)
	part = |bits| 1 + spread * (bits.bitwise_and(0xFFFF).to_f32() / 32767.5 - 1)
	(part(mixed.shr_zf_wrap(48)), part(mixed.shr_zf_wrap(32)))
}

# How long the clip sounds at this rate.
length : U64, F32 -> U64
length = |ns, pitch| if pitch > 0 (ns.to_f32() / pitch).to_u64_wrap() else ns

# Put a voice into the table, at `mixer.made`. A full table gives up its least voice: the lowest
# priority, then the quietest, then the oldest. A voice that sounds no more goes first. A cue
# takes the place of a voice that is as loud. A voice that is named in each frame must be a
# quarter louder, so two voices do not take each other's place in turn.
admit : Speakers, Speakers.Slot -> Speakers
admit = |s, slot| {
	{ voices, spent, decks, buses, out, mixer } = s
	id = mixer.next
	new_slot = { ..slot, id }
	len = voices.len()
	if len < mixer.room {
		{ voices: voices.append(new_slot), spent, decks, buses, out, mixer: { ..mixer, next: after(id), made: len } }
	} else {
		at = least(voices, mixer.clock.audio_ns, 1, 0) ?? len
		match voices.get(at) {
			Ok(old) => {
				free = silent(old, mixer.clock.audio_ns)
				enough = if (slot.cue) slot.loudness >= old.loudness else slot.loudness > old.loudness * 1.25
				if free or slot.sound.rank > old.sound.rank or (slot.sound.rank == old.sound.rank and enough) {
					out2 = if (old.state == Playing and !free) stop_record(out, old.id, 0, old.sound.release_ns) else out
					{ voices: voices.set(at, new_slot) ?? [], spent: if (old.state == Waiting) spent else spend(spent, old), decks, buses, out: out2, mixer: { ..mixer, next: after(id), made: at } }
				} else {
					{ voices, spent, decks, buses, out, mixer: { ..mixer, made: len, dropped: mixer.dropped.plus_wrap(1) } }
				}
			}
			Err(_) => { voices, spent, decks, buses, out, mixer: { ..mixer, made: len, dropped: mixer.dropped.plus_wrap(1) } }
		}
	}
}

# True when the voice makes no sound any more.
silent : Speakers.Slot, U64 -> Bool
silent = |v, audio_ns| v.state == Done or (v.end_ns != 0 and audio_ns >= v.end_ns)

least : List(Speakers.Slot), U64, U64, U64 -> Try(U64, [Empty])
least = |voices, audio_ns, at, best|
	match (voices.get(at), voices.get(best)) {
		(Ok(v), Ok(b)) => least(voices, audio_ns, at + 1, if (below(v, b, audio_ns)) at else best)
		(_, Ok(_)) => Ok(best)
		_ => Err(Empty)
	}

below : Speakers.Slot, Speakers.Slot, U64 -> Bool
below = |a, b, audio_ns| {
	quiet_a = silent(a, audio_ns)
	quiet_b = silent(b, audio_ns)
	if quiet_a != quiet_b {
		quiet_a
	} else if a.sound.rank != b.sound.rank {
		a.sound.rank < b.sound.rank
	} else if a.loudness < b.loudness or a.loudness > b.loudness {
		a.loudness < b.loudness
	} else {
		a.id < b.id
	}
}

# True when a voice of the clip starts less than `gap` from `start_ns`.
crowded : List(Speakers.Slot), U32, U64, U64, U64 -> Bool
crowded = |voices, clip, start_ns, gap, at|
	match voices.get(at) {
		Err(_) => False
		Ok(v) => {
			apart = if (v.start_ns > start_ns) v.start_ns - start_ns else start_ns - v.start_ns
			(v.cue and v.sound.clip.id == clip and apart < gap) or crowded(voices, clip, start_ns, gap, at + 1)
		}
	}

lead_ns : Speakers.Mixer -> U64
lead_ns = |mixer|
	match mixer.lead {
		Step => mixer.clock.step_ns
		Ns(ns) => ns
	}

# A new cue. The end of step `tick` is `alpha` of a step plus the later steps before now. The cue
# sounds `lead` after that moment, on the clock of the mixer.
start_cue : Speakers, Library, U64, Sound, Speakers.Place, U64 -> Speakers
start_cue = |s, lib, key, sound, place, tick| {
	clock = s.mixer.clock
	if !clock.running {
		return s
	}
	found = match lib.sound(sound.clip) {
		Ok(clip) => clip
		Err(Absent) => return s
	}
	behind = (clock.tick - tick.min(clock.tick)) * clock.step_ns + (clock.alpha * clock.step_ns.to_f32()).to_u64_wrap()
	ahead = lead_ns(s.mixer)
	if behind > ahead + sound.late_ns {
		{ voices, spent, decks, buses, out, mixer } = s
		return { voices, spent, decks, buses, out, mixer: { ..mixer, late: mixer.late.plus_wrap(1) } }
	}
	start_ns = (clock.audio_ns + ahead) - behind.min(clock.audio_ns + ahead)
	if sound.gap_ns > 0 and crowded(s.voices, sound.clip.id, start_ns, sound.gap_ns, 0) {
		return s
	}
	(by_gain, by_pitch) = varied(key, sound.spread)
	gain = sound.volume * by_gain
	pitch = sound.rate * by_pitch
	at = point(place, s.mixer.unit)
	here = place == Here
	slot = {
		key,
		id: 0,
		sound: { ..sound, looped: False },
		clip: found.clip,
		clip_ns: found.ns,
		here,
		start_ns,
		end_ns: start_ns + length(found.ns, pitch),
		gain,
		pitch,
		x: at.x,
		y: at.y,
		z: at.z,
		loudness: loudness(sound, gain, if (here) Flat else Away(distance(s.mixer.ear, at))),
		seen: s.mixer.frame,
		cue: True,
		state: Playing,
		moved: False,
	}
	{ voices, spent, decks, buses, out, mixer } = admit(s, slot)
	match voices.get(mixer.made) {
		Ok(v) => {
			out2 = play(out, { id: v.id, clip: found.clip, sound: v.sound, here, start_ns, offset_us: 0, gain, pitch, x: at.x, y: at.y, z: at.z, fade_in_ns: 0 })
			{ voices, spent, decks, buses, out: out2, mixer }
		}
		Err(_) => { voices, spent, decks, buses, out, mixer }
	}
}

stop_key : Speakers, U64 -> Speakers
stop_key = |s, key|
	match find(s.voices, key, 0) {
		Err(_) => s
		Ok({ at, v }) => {
			{ voices, spent, decks, buses, out, mixer } = s
			out2 = if (v.state == Playing and !silent(v, mixer.clock.audio_ns)) stop_record(out, v.id, 0, v.sound.release_ns) else out
			{ voices: voices.set(at, { ..v, state: Done }) ?? [], spent, decks, buses, out: out2, mixer }
		}
	}

# A voice that is named in this frame: a sound of an entity or of `hold`. A new one waits for
# `finish`, so a voice that loses its place to a later one in the same frame is never sent.
keep_voice : Speakers, Library, U64, Sound, F32, F32, Speakers.Place -> Speakers
keep_voice = |s, lib, key, sound, gain_by, pitch_by, place| {
	at = point(place, s.mixer.unit)
	here = place == Here
	spot = if (here) Flat else Away(distance(s.mixer.ear, at))
	out_of_reach = match spot {
		Away(d) => sound.looped and d > sound.outer
		Flat => False
	}
	if out_of_reach {
		return s
	}
	(by_gain, by_pitch) = varied(key, sound.spread)
	gain = sound.volume * gain_by * by_gain
	pitch = sound.rate * pitch_by * by_pitch
	loud = loudness(sound, gain, spot)
	found = lib.sound(sound.clip)
	clip = found.map_ok(|c| c.clip) ?? 0
	clip_ns = found.map_ok(|c| c.ns) ?? 0
	new_voice = { key, id: 0, sound, clip, clip_ns, here, start_ns: 0, end_ns: 0, gain, pitch, x: at.x, y: at.y, z: at.z, loudness: loud, seen: s.mixer.frame, cue: False, state: Waiting, moved: False }
	match find(s.voices, key, 0) {
		Ok({ at: index, v }) => {
			{ voices, spent, decks, buses, out, mixer } = s
			if v.sound.clip.id == sound.clip.id and v.sound.to == sound.to and v.sound.looped == sound.looped {
				moved = v.moved or v.x != at.x or v.y != at.y or v.z != at.z or v.gain != gain or v.pitch != pitch
				kept = { ..v, sound, clip, clip_ns, here, gain, pitch, x: at.x, y: at.y, z: at.z, loudness: loud, seen: mixer.frame, moved }
				{ voices: voices.set(index, kept) ?? [], spent, decks, buses, out, mixer }
			} else {
				# The entity names another sound now.
				id = mixer.next
				out2 = if (v.state == Playing and !silent(v, mixer.clock.audio_ns)) stop_record(out, v.id, 0, v.sound.release_ns) else out
				{ voices: voices.set(index, { ..new_voice, id }) ?? [], spent, decks, buses, out: out2, mixer: { ..mixer, next: after(id) } }
			}
		}
		Err(NotFound) =>
			match find_spent(s.spent, key, 0) {
				Ok(index) => {
					{ voices, spent, decks, buses, out, mixer } = s
					if spent.get(index).map_ok(|e| e.clip) == Ok(sound.clip.id) and !sound.looped {
						{ voices, spent: spent.update(index, |e| { ..e, seen: mixer.frame }) ?? [], decks, buses, out, mixer }
					} else {
						admit({ voices, spent: spent.update(index, |e| { ..e, key: 0, seen: 0 }) ?? [], decks, buses, out, mixer }, new_voice)
					}
				}
				Err(NotFound) => admit(s, new_voice)
			}
	}
}

# The number of the voice after `id`.
after : U32 -> U32
after = |id| if (id >= 0x7FFF_FFFF) 1 else id + 1

# Play the voices that wait. A loop waits until the mixer runs and its clip is loaded. A sound
# that plays once and cannot start now stays silent.
start_waiting : Speakers -> Speakers
start_waiting = |s| {
	{ voices, spent, decks, buses, out, mixer } = s
	running = mixer.clock.running
	n = voices.len()
	var $voices = voices
	var $out = out
	var $i = 0.U64
	while $i < n {
		match $voices.get($i) {
			Ok(v) => if v.state == Waiting {
				if running and v.clip != 0 {
					start_ns = mixer.clock.audio_ns
					end_ns = if (v.sound.looped) 0 else start_ns + length(v.clip_ns, v.pitch)
					$out = play($out, { id: v.id, clip: v.clip, sound: v.sound, here: v.here, start_ns: 0, offset_us: 0, gain: v.gain, pitch: v.pitch, x: v.x, y: v.y, z: v.z, fade_in_ns: 0 })
					$voices = $voices.set($i, { ..v, start_ns, end_ns, state: Playing, moved: False }) ?? []
				} else if !v.sound.looped {
					$voices = $voices.set($i, { ..v, state: Done }) ?? []
				}
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	{ voices: $voices, spent, decks, buses, out: $out, mixer }
}

end_deck : Speakers, U32, U32, U64 -> Speakers
end_deck = |s, deck, id, fade_ns| {
	{ voices, spent, decks, buses, out, mixer } = s
	{ voices, spent, decks: decks.set(deck.to_u64(), no_deck) ?? [], buses, out: stop_record(out, id, 0, fade_ns), mixer }
}

# The track of the deck plays on, at the gain and pitch of the sound.
tune_deck : Speakers, U32, Speakers.Deck, Sound -> Speakers
tune_deck = |s, deck, now, sound|
	if now.gain == sound.volume and now.pitch == sound.rate {
		s
	} else {
		{ voices, spent, decks, buses, out, mixer } = s
		out2 = place_entry(place_header(out, 1), now.id, { x: 0, y: 0, z: 0 }, sound.volume, sound.rate)
		{ voices, spent, decks: decks.set(deck.to_u64(), { ..now, gain: sound.volume, pitch: sound.rate }) ?? [], buses, out: out2, mixer }
	}

start_track : Speakers, Library, U32, Speakers.Deck, Sound, { fade_ns : U64, start : Speakers.Start } -> Speakers
start_track = |s, lib, deck, old, sound, { fade_ns, start }| {
	clock = s.mixer.clock
	if !clock.running {
		return s
	}
	found = match lib.sound(sound.clip) {
		Ok(clip) => clip
		Err(Absent) => return s
	}
	now = clock.audio_ns
	start_ns = match start {
		OnBeat({ every_ns }) =>
			if old.id != 0 and every_ns > 0 {
				since = now - old.origin_ns.min(now)
				old.origin_ns + (since + every_ns - 1) // every_ns * every_ns
			} else {
				now
			}
		_ => now
	}
	offset_ns = match start {
		With(other) =>
			match s.decks.get(other.to_u64()) {
				Ok(d) => if d.id != 0 and found.ns > 0 (now - d.origin_ns.min(now)) % found.ns else 0
				Err(_) => 0
			}
		_ => 0
	}
	{ voices, spent, decks, buses, out, mixer } = s
	id = mixer.next
	next = after(id)
	faded = if (old.id == 0) out else stop_record(out, old.id, start_ns, fade_ns)
	out2 = play(faded, { id, clip: found.clip, sound: { ..sound, rank: 255 }, here: True, start_ns, offset_us: (offset_ns // 1000).to_u32_wrap(), gain: sound.volume, pitch: sound.rate, x: 0, y: 0, z: 0, fade_in_ns: fade_ns })
	new_deck = { id, sound: sound.clip.id, origin_ns: start_ns - offset_ns.min(start_ns), gain: sound.volume, pitch: sound.rate }
	{ voices, spent, decks: decks.set(deck.to_u64(), new_deck) ?? [], buses, out: out2, mixer: { ..mixer, next } }
}

# Remove the voices that are over: a cue that has ended (or whose gap has passed), a voice that
# no call named in this frame, which stops with its release, and a sound that does not loop and
# is done, whose key moves to `spent`. The order of the rest stays. Then forget the spent keys
# that nothing named.
sweep : Speakers -> Speakers
sweep = |s| {
	{ voices, spent, decks, buses, out, mixer } = s
	audio_ns = mixer.clock.audio_ns
	frame = mixer.frame
	n = voices.len()
	var $voices = voices
	var $spent = spent
	var $out = out
	var $kept = 0.U64
	var $i = 0.U64
	while $i < n {
		match $voices.get($i) {
			Ok(v) => {
				named = v.seen == frame
				done = !v.cue and !v.sound.looped and silent(v, audio_ns) and $spent.len() < 1024
				keep = if (v.cue) v.state != Done and audio_ns < v.end_ns.max(v.start_ns + v.sound.gap_ns) else named and !done
				if keep {
					$voices = $voices.set($kept, v) ?? []
					$kept = $kept + 1
				} else if !v.cue and named {
					$spent = spend($spent, v)
				} else if !v.cue and v.state == Playing and !silent(v, audio_ns) {
					$out = stop_record($out, v.id, 0, v.sound.release_ns)
				}
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	{ voices: truncate($voices, $kept), spent: unnamed($spent, frame), decks, buses, out: $out, mixer }
}

# The first `count` items. `clear` keeps the memory, and `drop_last` of all items frees it.
truncate : List(a), U64 -> List(a)
truncate = |list, count| {
	n = list.len()
	if (count == 0) list.clear() else if (count < n) list.drop_last(n - count) else list
}

# The spent keys that this frame named.
unnamed : List(Speakers.Spent), U32 -> List(Speakers.Spent)
unnamed = |spent, frame| {
	n = spent.len()
	var $spent = spent
	var $kept = 0.U64
	var $i = 0.U64
	while $i < n {
		match $spent.get($i) {
			Ok(e) => if e.seen == frame {
				$spent = $spent.set($kept, e) ?? []
				$kept = $kept + 1
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	truncate($spent, $kept)
}

# One record with the new position, gain and pitch of each voice that changed.
place_moved : Speakers -> Speakers
place_moved = |s| {
	audio_ns = s.mixer.clock.audio_ns
	count = s.voices.count_if(|v| placeable(v, audio_ns))
	if count == 0 {
		return s
	}
	{ voices, spent, decks, buses, out, mixer } = s
	n = voices.len()
	var $voices = voices
	var $out = place_header(out, count.to_u32_wrap())
	var $i = 0.U64
	while $i < n {
		match $voices.get($i) {
			Ok(v) => if placeable(v, audio_ns) {
				$out = place_entry($out, v.id, { x: v.x, y: v.y, z: v.z }, v.gain, v.pitch)
				$voices = $voices.set($i, { ..v, moved: False }) ?? []
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	{ voices: $voices, spent, decks, buses, out: $out, mixer }
}

placeable : Speakers.Slot, U64 -> Bool
placeable = |v, audio_ns| v.moved and v.state == Playing and !silent(v, audio_ns)

# The ear and the buses that changed, when the mixer runs. A mixer that does not run drops them.
write_state : Speakers -> Speakers
write_state = |s| {
	if !s.mixer.clock.running {
		return s
	}
	{ voices, spent, decks, buses, out, mixer } = s
	ear = mixer.ear
	heard = if mixer.ear_state == Changed {
		at = float(float(float(word(out, 0x000A_0005), ear.x), ear.y), ear.z)
		side = float(float(float(at, ear.right.x), ear.right.y), ear.right.z)
		float(float(float(side, ear.forward.x), ear.forward.y), ear.forward.z)
	} else {
		out
	}
	n = buses.len()
	var $buses = buses
	var $out = heard
	var $i = 0.U64
	while $i < n {
		match $buses.get($i) {
			Ok(level) => if level.dirty {
				$out = word(word(float(float(word(word($out, 0x0006_0004), $i.to_u32_wrap()), level.gain), level.lowpass_hz), if (level.paused) 1 else 0), 50)
				$buses = $buses.set($i, { ..level, dirty: False }) ?? []
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	ear_state = if (mixer.ear_state == Changed) Sent else mixer.ear_state
	{ voices, spent, decks, buses: $buses, out: $out, mixer: { ..mixer, ear_state } }
}

# ------------------------------------------------------------ tests

# The golden lists (golden.txt), also for the tests of the hosts.
import "golden.txt" as golden : Str

# The bytes of the line of golden.txt that starts with `name`.
listed : Str -> List(U8)
listed = |name| {
	found = golden.split_on("\n").keep_if(|l| l.starts_with("${name} "))
	text = found.first() ?? ""
	text.split_on(" ").drop_first(1).fold([], |out, hex| pairs(hex.to_utf8(), 0, out))
}

pairs : List(U8), U64, List(U8) -> List(U8)
pairs = |text, at, out|
	match (text.get(at), text.get(at + 1)) {
		(Ok(high), Ok(low)) => pairs(text, at + 2, out.append(digit(high) * 16 + digit(low)))
		_ => out
	}

digit : U8 -> U8
digit = |c| if (c >= 'a') c - 'a' + 10 else c - '0'

# Keeps the posts.
Tape := { posts : List({ port : U32, stamp : U64, data : List(U8) }) }.{
	post : Tape, U32, U64, List(U8) -> Tape
	post = |t, port, stamp, data| { posts: t.posts.append({ port, stamp, data }) }
}

tape : Tape
tape = { posts: [] }

# A library with the clips 7 (2 s) and 8 (1 s) as the sounds 0x10000 and 0x10001.
library : U64 -> Library
library = |first_ns| {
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
		sounds: [{ section: raw(0), ns: first_ns, mode: Memory }, { section: raw(8), ns: 1000000000, mode: Memory }],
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

first_sound : Sound
first_sound = Sound.of({ id: 0x1_0000 })

second_sound : Sound
second_sound = Sound.of({ id: 0x1_0001 })

wind : Sound
wind = first_sound.on(Music).loop().near(2).far(40).priority(200).limit(3).lowpass(500).send(0.25).doppler(1).gain(0.5).pitch(2)

at_time : U64 -> Speakers.Clock
at_time = |audio_ns| { now_ns: 1000000000, audio_ns, epoch: 1, running: True, tick: 60, alpha: 0.5, step_ns: 16000000 }

clock0 : Speakers.Clock
clock0 = at_time(5000000000)

fresh : U64 -> Speakers
fresh = |n| Speakers.new({ voices: n }).on_port(9)

# The commands that `finish` posted, [] for none.
posted : Speakers -> List(U8)
posted = |s| {
	(_, t) = s.finish(tape)
	t.posts.first().map_ok(|p| p.data) ?? []
}

next_frame : Speakers -> Speakers
next_frame = |s| s.finish(tape).0

Note := [Boom(Speakers.Place), Hum, Hush].{
	index : Note -> U64
	index = |n| match n {
		Boom(_) => 0
		Hum => 1
		Hush => 2
	}

	sound : Note -> Speakers.Say
	sound = |n| match n {
		Boom(place) => Say(second_sound, place)
		Hum => Say(second_sound.loop(), Here)
		Hush => Quiet
	}
}

cues_of : U64, List(Note) -> Cues(Note)
cues_of = |tick, notes| notes.fold(Cues.new({ room: 16, window: 8 }).begin(tick), |q, n| q.put(0, n))

# A loop that starts, moves and stops: the golden lists of play, place and stop.
expect {
	lib = library(2000000000)
	hum = |s, x| s.begin(clock0).hold(lib, 1, wind, At3({ x, y: x + 1, z: x + 2 }))
	one = hum(fresh(4), 1)
	two = hum(next_frame(one), 4)
	three = next_frame(two).begin(clock0)
	still = posted(hum(next_frame(two), 4))
	posted(one) == listed("play-loop") and posted(two) == listed("place") and still == [] and posted(three) == listed("stop")
}

# A frame with no change posts nothing, and the stamp of a post is the tick.
expect {
	lib = library(2000000000)
	one = fresh(4).begin(clock0).hold(lib, 1, wind, Here)
	(sent, t) = one.finish(tape)
	stamped = t.posts.map(|p| (p.port, p.stamp))
	still = sent.begin(clock0).hold(lib, 1, wind, Here)
	stamped == [(9, 60)] and posted(still) == [] and sent.stats().active == 1
}

expect posted(fresh(4).begin(clock0).take(library(2000000000), cues_of(60, [Boom(Here)]))) == listed("play-cue")

expect posted(fresh(4).begin(clock0).bus(Voice, { gain: 0.5, lowpass_hz: 1000, paused: True })) == listed("bus")

expect posted(fresh(4).begin(clock0).hear2({ x: 1, y: 2, height: 10 })) == listed("ear")

expect posted(fresh(4).begin(clock0).silence(100000000)) == listed("stop-all")

expect {
	lib = library(2000000000)
	start = fresh(4).begin(clock0).music(lib, 0, Track(second_sound.on(Music), { fade_ns: 1000000000, start: Now }))
	beat = next_frame(start).begin(at_time(5200000000)).music(lib, 0, Track(first_sound.on(Music), { fade_ns: 250000000, start: OnBeat({ every_ns: 500000000 }) }))
	posted(start) == listed("music-start") and posted(beat) == listed("music-cross")
}

# No port, no post.
expect posted(Speakers.new({ voices: 4 }).begin(clock0).hold(library(2000000000), 1, wind, Here)) == []

# The records of a list: the op and the words after the header.
records : List(U8) -> List({ op : U32, args : List(U32) })
records = |data| {
	words = List.repeat(0, data.len() // 4).map_with_index(|_, i| U32.from_le_bytes(data, 4 * i) ?? 0)
	split(words, 1, [])
}

split : List(U32), U64, List({ op : U32, args : List(U32) }) -> List({ op : U32, args : List(U32) })
split = |words, at, out|
	match words.get(at) {
		Err(_) => out
		Ok(header) => {
			len = header.shr_zf_wrap(16).to_u64().max(1)
			split(words, at + len, out.append({ op: header.bitwise_and(0xFFFF), args: words.sublist({ start: at + 1, len: len - 1 }) }))
		}
	}

# The word `i` of each record with the op `op`.
words_of : List(U8), U32, U64 -> List(U32)
words_of = |data, op, i| records(data).keep_if(|r| r.op == op).map(|r| r.args.get(i) ?? 99999)

played : List(U8) -> List(U32)
played = |data| words_of(data, 1, 0)

stopped : List(U8) -> List(U32)
stopped = |data| words_of(data, 3, 0)

ops : List(U8) -> List(U32)
ops = |data| records(data).map(|r| r.op)

# The start of each play, on the clock of the mixer.
starts : List(U8) -> List(U64)
starts = |data| records(data).keep_if(|r| r.op == 1).map(|r| (r.args.get(4) ?? 0).to_u64() + (r.args.get(5) ?? 0).to_u64().shl_wrap(32))

gains : List(U8) -> List(F32)
gains = |data| words_of(data, 1, 7).map(F32.from_bits)

# A game of 60 steps a second whose frames come `rate` times a second, with a cue in every sixth
# step. It gives the time from the end of the step of each cue to its start.
waits : U64 -> List(U64)
waits = |rate| frames(rate, 1, fresh(64), Cues.new({ room: 64, window: 0 }), 0, [])

step : U64
step = 16666667

# The mixer clock minus the frame clock.
skew : U64
skew = 7000000000

frames : U64, U64, Speakers, Cues(Note), U64, List(U64) -> List(U64)
frames = |rate, frame, speakers, cues, ticked, out| {
	now = frame * 1000000000 / rate
	tick = now // step
	alpha = (now % step).to_f32() / step.to_f32()
	new_cues = run_steps(cues, ticked + 1, tick)
	s = speakers.begin({ now_ns: now, audio_ns: now + skew, epoch: 1, running: True, tick, alpha, step_ns: step }).take(library(2000000000), new_cues)
	(after_post, t) = s.finish(tape)
	made = (ticked + 1).to(tick).fold([], |l, n| if (n % 6 == 0) l.append(n) else l)
	found = starts(t.posts.first().map_ok(|p| p.data) ?? []).map_with_index(|start, i| start - skew - (made.get(i) ?? 0) * step)
	all = if (found.len() == made.len()) out.concat(found) else out.append(0)
	if frame >= rate all else frames(rate, frame + 1, after_post, new_cues.sent(), tick, all)
}

run_steps : Cues(Note), U64, U64 -> Cues(Note)
run_steps = |cues, tick, last|
	if tick > last {
		cues
	} else {
		q = cues.begin(tick)
		run_steps(if (tick % 6 == 0) q.put(0, Boom(Here)) else q, tick + 1, last)
	}

# A cue starts one step after its tick at frame rates of 30, 60 and 144, up to the rounding of
# `alpha`.
expect [30, 60, 144].map(|rate| {
	found = waits(rate)
	(found.len() >= 9, found.keep_if(|w| w + 8 < step or w > step + 8))
}) == [(True, []), (True, []), (True, [])]

# `lead` changes the delay, and a cue that is later than `late` is dropped and counted.
expect {
	at = |s, tick| s.begin(clock0).take(library(2000000000), cues_of(tick, [Boom(Here)]))
	soon = at(fresh(4).lead(0), 60)
	edge = at(fresh(4), 54)
	over = at(fresh(4), 53)
	starts(posted(soon)) == [4992000000] and starts(posted(edge)) == [4912000000] and posted(over) == [] and over.stats().late == 1
}

# A rollback that takes a cue back stops its voice. One that repeats it changes nothing.
expect {
	lib = library(2000000000)
	sent = cues_of(60, [Boom(Here)])
	one = next_frame(fresh(4).begin(clock0).take(lib, sent))
	back = sent.sent().rewind(59).begin(60)
	gone = one.begin(clock0).take(lib, back)
	again = one.begin(clock0).take(lib, back.put(0, Boom(Here)))
	stopped(posted(gone)) == [1] and words_of(posted(gone), 3, 3) == [30] and posted(again) == [] and next_frame(gone).stats().active == 0
}

# A cue stays in the table until its clip has ended.
expect {
	one = next_frame(fresh(4).begin(clock0).take(library(2000000000), cues_of(60, [Boom(Here)])))
	end = 5008000000 + 1000000000
	active = |audio_ns| next_frame(one.begin(at_time(audio_ns))).stats().active
	active(end - 1) == 1 and active(end) == 0
}

# An unloaded clip is silent. A loop starts when its clip arrives. A cue for it is lost.
expect {
	empty = Library.new(Library.defaults)
	waiting = fresh(4).begin(clock0).hold(empty, 1, wind, Here).take(empty, cues_of(60, [Boom(Here)]))
	later = next_frame(waiting).begin(clock0).hold(library(2000000000), 1, wind, Here)
	posted(waiting) == [] and waiting.stats().active == 1 and played(posted(later)) == [1]
}

# While the mixer does not run, cues are forgotten and loops wait. A new epoch sends the loops,
# the music, the buses and the ear again.
expect {
	lib = library(2000000000)
	locked = { ..clock0, running: False, epoch: 0 }
	frame = |s, clock| s.begin(clock).hear2({ x: 0, y: 0, height: 1 }).take(lib, cues_of(60, [Boom(Here)])).hold(lib, 1, wind, Here).music(lib, 0, Track(second_sound, { fade_ns: 0, start: Now })).bus(Ui, { gain: 1, lowpass_hz: 0, paused: False })
	quiet = frame(fresh(8), locked)
	open = frame(next_frame(quiet), clock0)
	steady = next_frame(open).begin(clock0).hold(lib, 1, wind, Here).music(lib, 0, Track(second_sound, { fade_ns: 0, start: Now }))
	resent = next_frame(steady).begin({ ..clock0, epoch: 2 }).hold(lib, 1, wind, Here).music(lib, 0, Track(second_sound, { fade_ns: 0, start: Now }))
	posted(quiet) == [] and ops(posted(open)) == [1, 1, 1, 5, 4] and posted(steady) == [] and ops(posted(resent)) == [1, 1, 5, 4]
}

# Full of cues: the newest of equals takes the place of the oldest.
expect {
	full = fresh(2).begin(clock0).take(library(2000000000), cues_of(60, [Boom(Here), Boom(Here), Boom(Here)]))
	data = posted(full)
	played(data) == [1, 2, 3] and stopped(data) == [1] and ops(data) == [1, 1, 3, 1] and full.stats() == { active: 2, dropped: 0, late: 0 }
}

# Full of cues: the quietest gives way, a quieter newcomer is dropped, and priority comes first.
expect {
	lib = library(2000000000)
	at = |x| Boom(At2({ x, y: 0 }))
	two = next_frame(fresh(2).begin(clock0).take(lib, cues_of(60, [at(10), at(20)])))
	louder = two.begin(clock0).take(lib, cues_of(60, [at(15)]))
	quieter = two.begin(clock0).take(lib, cues_of(60, [at(30)]))
	low = two.begin(clock0).hold(lib, 1, first_sound.priority(1).loop(), Here)
	high = two.begin(clock0).hold(lib, 1, first_sound.priority(200).loop().gain(0.01), Here)
	stopped(posted(louder)) == [2] and posted(quieter) == [] and quieter.stats().dropped == 1 and posted(low) == [] and stopped(posted(high)) == [2]
}

# A voice that is named in each frame must be a quarter louder to take a place.
expect {
	lib = library(2000000000)
	loud = |g| wind.gain(g).priority(128)
	one = next_frame(fresh(1).begin(clock0).hold(lib, 1, loud(1), Here))
	try_with = |g| posted(one.begin(clock0).hold(lib, 2, loud(g), Here).hold(lib, 1, loud(1), Here))
	try_with(1.2) == [] and played(try_with(1.3)) == [2] and stopped(try_with(1.3)) == [1]
}

# A cue within `gap` of another voice of its clip is dropped.
expect {
	lib = library(2000000000)
	gapped = Sound.of({ id: 0x1_0000 }).gap(40000000)
	two_at = |a, b| {
		one = start_cue(fresh(4).begin(clock0), lib, 1, gapped, Here, a)
		played(posted(start_cue(one, lib, 2, gapped, Here, b))).len()
	}
	two_at(57, 60) == 2 and two_at(58, 60) == 1
}

Mob := { x : F32, noise : [Quiet, Loop(F32), Once] }.{
	pose : Mob -> Store.Pose
	pose = |m| { x: m.x, y: 0, angle: 0 }

	pose3 : Mob -> Store.Pose3
	pose3 = |m| { x: m.x, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }

	alive : Mob -> Bool
	alive = |_| True

	voice : Mob -> Speakers.Voice
	voice = |m| match m.noise {
		Quiet => Silent
		Loop(gain) => Voice(Sound.of({ id: 0x1_0000 }).loop(), { gain, pitch: 1 })
		Once => Voice(Sound.of({ id: 0x1_0001 }), { gain: 1, pitch: 1 })
	}
}

mobs : List(Mob) -> Store(Mob)
mobs = |list| list.fold(Store.with_capacity(8), |s, m| s.spawn(m).0)

mobs3 : List(Mob) -> Store(Mob)
mobs3 = |list| list.fold(Store.with_capacity3(8), |s, m| s.spawn3(m).0)

batched : Speakers, U64, List(Mob) -> Speakers
batched = |s, audio_ns, list| s.begin(at_time(audio_ns)).batch(library(2000000000), 0, mobs(list), 1)

# An entity that stops to name its loop, or that leaves the range, stops it. It starts again.
expect {
	on = batched(fresh(4), clock0.audio_ns, [Mob.({ x: 1, noise: Loop(1) })])
	away = batched(next_frame(on), clock0.audio_ns, [Mob.({ x: 51, noise: Loop(1) })])
	back = batched(next_frame(away), clock0.audio_ns, [Mob.({ x: 50, noise: Loop(1) })])
	quiet = batched(next_frame(back), clock0.audio_ns, [Mob.({ x: 50, noise: Quiet })])
	played(posted(on)) == [1] and stopped(posted(away)) == [1] and played(posted(back)) == [2] and stopped(posted(quiet)) == [2]
}

# Two entities have two voices, and two stores are two tags.
expect {
	two = [Mob.({ x: 1, noise: Loop(1) }), Mob.({ x: 2, noise: Loop(0.5) })]
	one = fresh(8).begin(clock0).batch(library(2000000000), 0, mobs(two), 1).batch3(library(2000000000), 1, mobs3(two), 1)
	played(posted(one)) == [1, 2, 3, 4] and gains(posted(one)).map(F32.to_bits) == [1.F32, 0.5, 1, 0.5].map(F32.to_bits)
}

# A sound that does not loop plays once while the entity names it, and again after `Silent`.
# A position that changes goes out while it sounds, and not after.
expect {
	mob = |x, noise| [Mob.({ x, noise })]
	one = batched(fresh(4), 5000000000, mob(1, Once))
	moving = batched(next_frame(one), 5500000000, mob(2, Once))
	over = batched(next_frame(moving), 6000000000, mob(3, Once))
	after_end = batched(next_frame(over), 6100000000, mob(4, Once))
	spent = after_end.stats().active
	silent_now = batched(next_frame(after_end), 6200000000, mob(4, Quiet))
	again = batched(next_frame(silent_now), 6300000000, mob(4, Once))
	played(posted(one)) == [1] and ops(posted(moving)) == [2] and posted(over) == [] and posted(after_end) == [] and spent == 0 and posted(silent_now) == [] and played(posted(again)) == [2]
}

# A new epoch does not repeat a sound that plays once.
expect {
	one = next_frame(batched(fresh(4), 5000000000, [Mob.({ x: 1, noise: Once })]))
	lost = |s| s.begin({ ..at_time(5100000000), epoch: 2 }).batch(library(2000000000), 0, mobs([Mob.({ x: 1, noise: Once })]), 1)
	first = lost(one)
	second = lost(next_frame(first))
	posted(first) == [] and posted(second) == []
}

# A voice that changes its sound stops the old one.
expect {
	one = next_frame(fresh(4).begin(clock0).hold(library(2000000000), 1, wind, Here))
	other = one.begin(clock0).hold(library(2000000000), 1, second_sound.loop(), Here)
	data = posted(other)
	ops(data) == [3, 1] and stopped(data) == [1] and played(data) == [2] and other.stats().active == 1
}

# The voices that stay keep their places when one in the middle stops.
expect {
	lib = library(2000000000)
	name = |s, keys| keys.fold(s.begin(clock0), |acc, k| acc.hold(lib, k, wind, Here))
	three = next_frame(name(fresh(4), [1, 2, 3]))
	two = name(three, [1, 3])
	stopped(posted(two)) == [2] and posted(name(next_frame(two), [1, 3])) == [] and stopped(posted(name(next_frame(two), []))) == [1, 3]
}

# The three words of the ear record from word `at`.
ear_axis : List(U8), U64 -> { x : F32, y : F32, z : F32 }
ear_axis = |data, at| {
	part = |i| F32.from_bits(words_of(data, 5, i).first() ?? 0)
	{ x: part(at), y: part(at + 1), z: part(at + 2) }
}

# How far to the right of the ear and ahead of it a source sits, by the ear record that a camera
# gives. The mixer pans by the first.
sides : Camera.Camera, { x : F32, y : F32, z : F32 } -> (F32, F32)
sides = |camera, source| {
	data = posted(fresh(1).begin(clock0).hear3(camera))
	ear = ear_axis(data, 0)
	away = { x: source.x - ear.x, y: source.y - ear.y, z: source.z - ear.z }
	dot = |a| a.x * away.x + a.y * away.y + a.z * away.z
	(dot(ear_axis(data, 3)), dot(ear_axis(data, 6)))
}

# A source 3 to the right of a camera and 4 ahead of it is so for the ear, at each yaw, and the
# picture shows it in its right half.
expect [0.F32, 0.7, 1.5707964, 3.1415927, -2.2].map(|yaw| {
	eye = { x: 1, y: 2, z: 3 }
	camera = Camera.fly(eye, yaw, 0)
	ahead = Camera.forward(yaw, 0)
	side = Camera.right(yaw)
	source = { x: eye.x + 4 * ahead.x + 3 * side.x, y: eye.y, z: eye.z + 4 * ahead.z + 3 * side.z }
	(right, front) = sides(camera, source)
	shown = match Camera.project(camera, source, { width: 800, height: 600 }) {
		Screen(at) => at.x > 400
		Behind => False
	}
	shown and (right - 3).abs() < 0.001 and (front - 4).abs() < 0.001
}) == [True, True, True, True, True]

# A camera that looks down keeps its right level, and its forward points down.
expect {
	camera = Camera.fly({ x: 0, y: 10, z: 0 }, 0, -1)
	(right, front) = sides(camera, { x: -3, y: 10, z: 0 })
	(below_right, below_front) = sides(camera, { x: 0, y: 0, z: 0 })
	(right - 3).abs() < 0.001 and front.abs() < 0.001 and below_right.abs() < 0.001 and below_front > 8
}

# The ear and a bus go out when they change, and the distance is from the ear.
expect {
	ear = |s, x| s.begin(clock0).hear2({ x, y: 0, height: 0 }).bus(Music, { gain: 0.5, lowpass_hz: 0, paused: False })
	one = ear(fresh(4), 0)
	same = ear(next_frame(one), 0)
	moved = ear(next_frame(same), 100)
	near_ear = moved.hold(library(2000000000), 1, wind, At2({ x: 90, y: 0 }))
	ops(posted(one)) == [5, 4] and posted(same) == [] and ops(posted(moved)) == [5] and ops(posted(near_ear)) == [1, 5]
}

# The picture of a 2D game is 40 units wide for the sounds, in pixels and in metres. So a sound
# with no `far` is heard at the edge, which it is not with the ear at the height of the pixels.
expect {
	boom_at = |s, x| posted(s.take(library(2000000000), cues_of(60, [Boom(At2({ x, y: 0 }))])))
	pixels = boom_at(fresh(4).begin(clock0).hear_picture({ x: 480, y: 0, width: 960 }), 960)
	metres = boom_at(fresh(4).begin(clock0).hear_picture({ x: 5, y: 0, width: 10 }), 10)
	same = boom_at(fresh(4).begin(clock0).hear2({ x: 20, y: 0, height: 20 }), 40)
	loud = |s| (s.take(library(2000000000), cues_of(60, [Boom(At2({ x: 960, y: 0 }))])).voices.first().map_ok(|v| v.loudness) ?? -1) > 0
	heard = loud(fresh(4).begin(clock0).hear_picture({ x: 480, y: 0, width: 960 }))
	lost = loud(fresh(4).begin(clock0).hear2({ x: 480, y: 0, height: 960 }))
	pixels == metres and pixels == same and heard and !lost
}

# Gain and pitch vary by the identity of the cue, up to the part, and repeat.
expect {
	spread = second_sound.vary(0.5)
	run = |{}| posted(fresh(8).begin(clock0).take(library(2000000000), cues_of(60, [Boom(Here)])).hold(library(2000000000), 1, spread, Here).hold(library(2000000000), 2, spread, Here))
	data = run({})
	got = gains(data).drop_first(1)
	pitches = words_of(data, 1, 8).map(F32.from_bits).drop_first(1)
	inside = |x| x >= 0.5 and x <= 1.5
	first = got.get(0) ?? 0
	other = got.get(1) ?? 0
	data == run({}) and got.concat(pitches).keep_if(inside).len() == 4 and (first < other or first > other) and (first < (pitches.get(0) ?? 0) or first > (pitches.get(0) ?? 0))
}

# Music: the same track goes on, a new gain goes out, a deck with the play position of
# another starts there, and silence fades out.
expect {
	lib = library(2000000000)
	track = |sound| Track(sound, { fade_ns: 200000000, start: Now })
	one = next_frame(fresh(4).begin(clock0).music(lib, 0, track(first_sound.loop())))
	same = one.begin(clock0).music(lib, 0, track(first_sound.loop()))
	softer = one.begin(clock0).music(lib, 0, track(first_sound.loop().gain(0.5)))
	layer = one.begin(at_time(5000000000 + 2500000000)).music(lib, 1, Track(second_sound, { fade_ns: 0, start: With(0) }))
	quiet = one.begin(clock0).music(lib, 0, Silence({ fade_ns: 300000000 }))
	none = one.begin(clock0).music(lib, 1, Silence({ fade_ns: 1 })).music(lib, 4, track(first_sound))
	unloaded = one.begin(clock0).music(Library.new(Library.defaults), 0, track(second_sound))
	posted(same) == []
		and ops(posted(softer)) == [2]
		and words_of(posted(layer), 1, 6) == [500000]
		and stopped(posted(quiet)) == [1] and words_of(posted(quiet), 3, 3) == [300]
		and posted(none) == [] and posted(unloaded) == []
}

# `OnBeat` with no track that plays starts now.
expect {
	data = posted(fresh(4).begin(clock0).music(library(2000000000), 0, Track(first_sound, { fade_ns: 0, start: OnBeat({ every_ns: 700000000 }) })))
	starts(data) == [5000000000]
}

# `silence` forgets all voices and decks, and they can start again.
expect {
	lib = library(2000000000)
	name = |s| s.hold(lib, 1, wind, Here).music(lib, 0, Track(second_sound, { fade_ns: 0, start: Now }))
	one = next_frame(name(fresh(4).begin(clock0)))
	cleared = one.begin(clock0).silence(0)
	cleared.stats().active == 0 and ops(posted(name(next_frame(cleared).begin(clock0)))) == [1, 1]
}

# More than 1,024 voices are not tracked.
expect Speakers.new({ voices: 5000 }).mixer.room == 1024
