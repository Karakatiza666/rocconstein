import assets.Handle

## A sound of a pack with its manner of play. Make it once, as a top-level constant:
##
##     boom : Sound
##     boom = Sound.of(Props.boom).vary(0.1).near(4).far(200).priority(200)
##
##     wind : Sound
##     wind = Sound.of(Props.wind).on(Music).loop()
Sound := {
	clip : Handle.Sound,
	to : Sound.Bus,
	volume : F32,
	rate : F32,
	spread : F32,
	inner : F32,
	outer : F32,
	rank : U8,
	most : U16,
	gap_ns : U64,
	late_ns : U64,
	release_ns : U64,
	shift : F32,
	wet : F32,
	cut_hz : F32,
	looped : Bool,
}.{


	## A bus of the mixer. `Effects`, `Music`, `Voice` and `Ui` are the buses 1 to 4 of
	## `Mix.standard`. `Bus(n)` is bus `n` of a mix of the game, and `Mix.bus` finds it by its
	## name.
	Bus : [Master, Effects, Music, Voice, Ui, Bus(U32)]

	## The number of a bus in the commands.
	number : Sound.Bus -> U32
	number = |bus|
		match bus {
			Master => 0
			Effects => 1
			Music => 2
			Voice => 3
			Ui => 4
			Bus(n) => n
		}

	## The sound once, on the bus `Effects`, at full gain up to 1 unit from the ear and silent
	## past 50. Priority 128, at most 8 voices of the clip at once.
	of : Handle.Sound -> Sound
	of = |clip| {
		clip,
		to: Effects,
		volume: 1,
		rate: 1,
		spread: 0,
		inner: 1,
		outer: 50,
		rank: 128,
		most: 8,
		gap_ns: 0,
		late_ns: 100000000,
		release_ns: 30000000,
		shift: 0,
		wet: 0,
		cut_hz: 0,
		looped: False,
	}

	on : Sound, Sound.Bus -> Sound
	on = |s, to| { ..s, to }

	gain : Sound, F32 -> Sound
	gain = |s, volume| { ..s, volume }

	## The playback rate: 2 is one octave up and half as long.
	pitch : Sound, F32 -> Sound
	pitch = |s, rate| { ..s, rate }

	## A random change of gain and pitch, each up to the part `spread`. A cue has the same
	## change after a rollback.
	vary : Sound, F32 -> Sound
	vary = |s, spread| { ..s, spread }

	## The distance from the ear up to which the gain is full.
	near : Sound, F32 -> Sound
	near = |s, inner| { ..s, inner }

	## The distance from the ear past which the sound is silent.
	far : Sound, F32 -> Sound
	far = |s, outer| { ..s, outer }

	## Higher is more important. A full table of voices keeps the more important ones.
	priority : Sound, U8 -> Sound
	priority = |s, rank| { ..s, rank }

	## The most voices of the clip that the mixer lets sound at once, 0 for no limit.
	limit : Sound, U16 -> Sound
	limit = |s, most| { ..s, most }

	## A cue that would start less than this time from another voice of the clip is dropped.
	gap : Sound, U64 -> Sound
	gap = |s, gap_ns| { ..s, gap_ns }

	## A cue that is later than this is dropped.
	late : Sound, U64 -> Sound
	late = |s, late_ns| { ..s, late_ns }

	## The fade of a voice that stops.
	release : Sound, U64 -> Sound
	release = |s, release_ns| { ..s, release_ns }

	doppler : Sound, F32 -> Sound
	doppler = |s, shift| { ..s, shift }

	## The part that also goes to the reverb, 0 to 1.
	send : Sound, F32 -> Sound
	send = |s, wet| { ..s, wet }

	## A low-pass filter at `hz`, 0 for none.
	lowpass : Sound, F32 -> Sound
	lowpass = |s, cut_hz| { ..s, cut_hz }

	## The sound repeats while an entity or `Speakers.hold` names it. A cue plays it once.
	loop : Sound -> Sound
	loop = |s| { ..s, looped: True }
}

expect {
	s = Sound.of({ id: 7 }).on(Bus(9)).gain(0.5).pitch(2).vary(0.1).near(3).far(40).priority(2).limit(4)
	t = s.gap(5).late(6).release(7).doppler(1).send(0.25).lowpass(800).loop()
	whole = (t.clip.id, t.to, t.rank, t.most) == (7, Bus(9), 2, 4)
	times = (t.gap_ns, t.late_ns, t.release_ns, t.looped) == (5, 6, 7, True)
	levels = [t.volume, t.rate, t.spread, t.inner, t.outer, t.shift, t.wet, t.cut_hz]
	whole and times and levels.map(F32.to_bits) == [0.5, 2, 0.1, 3, 40, 1, 0.25, 800].map(F32.to_bits)
}

expect [Master, Effects, Music, Voice, Ui, Bus(9)].map(Sound.number) == [0, 1, 2, 3, 4, 9]
