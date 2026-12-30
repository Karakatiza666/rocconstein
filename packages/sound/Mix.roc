import Sound

## The buses of the mixer, as constant data for `Audio.open!`: a master bus, and each bus owns
## the buses that feed it. The buses have the numbers 0, 1, 2 and so on in the order of the
## tree, where a bus comes before the buses that feed it.
##
##     mix : Mix
##     mix = Mix.of(
##         Mix.Bus.new
##             .feed(Mix.Bus.new)                                  # 1 Effects
##             .feed(Mix.Bus.new.gain(0.6).duck(Voice, ducking))   # 2 Music
##     )
##
## `Mix.standard` has the buses that the tags of `Sound.Bus` name.
Mix := { master : Mix.Bus }.{

	Effect : [
		LowPass({ hz : F32 }),
		HighPass({ hz : F32 }),
		Compress({ threshold_db : F32, ratio : F32, attack_ms : F32, release_ms : F32 }),
		Reverb({ seconds : F32, damp : F32 }),
	]

	## How much another bus lowers this one while it sounds.
	Duck : { db : F32, attack_ms : F32, release_ms : F32 }

	Bus := {
		name : Str,
		volume : F32,
		effects : List(Mix.Effect),
		ducked : [NoDuck, By(Sound.Bus, Mix.Duck)],
		when_hidden : [Pause, PlayOn],
		feeds : List(Mix.Bus),
	}.{

		## Gain 1, no effects, and paused while the page is hidden.
		new : Mix.Bus
		new = { name: "", volume: 1, effects: [], ducked: NoDuck, when_hidden: Pause, feeds: [] }

		## The name for `Mix.bus`.
		called : Mix.Bus, Str -> Mix.Bus
		called = |b, name| { ..b, name }

		gain : Mix.Bus, F32 -> Mix.Bus
		gain = |b, volume| { ..b, volume }

		## One more effect. The effects run in the order in which they were added.
		effect : Mix.Bus, Mix.Effect -> Mix.Bus
		effect = |b, e| { ..b, effects: b.effects.append(e) }

		duck : Mix.Bus, Sound.Bus, Mix.Duck -> Mix.Bus
		duck = |b, by, how| { ..b, ducked: By(by, how) }

		## The bus goes on while the page is hidden.
		play_on : Mix.Bus -> Mix.Bus
		play_on = |b| { ..b, when_hidden: PlayOn }

		## `child` feeds this bus.
		feed : Mix.Bus, Mix.Bus -> Mix.Bus
		feed = |b, child| { ..b, feeds: b.feeds.append(child) }

		## For a `.rocl` file: add an item of the source line `line`. An item is a bus that feeds
		## this one, so `own` gives the same bus as `feed`.
		##
		##     Mix.Bus.new.gain(0.6).own(12, Mix.Bus.new.effect(LowPass({ hz: 8000 })))
		own : Mix.Bus, U32, item -> Mix.Bus where [item.to_bus_part : item -> Mix.Bus]
		own = |b, _line, item| b.feed(item.to_bus_part())

		## The item of `Mix.Bus.own`.
		to_bus_part : Mix.Bus -> Mix.Bus
		to_bus_part = |b| b
	}

	of : Mix.Bus -> Mix
	of = |master| { master: master }

	## The master bus with `Effects`, `Music` (at gain 0.6), `Voice` and `Ui`.
	standard : Mix
	standard = Mix.of(
		Mix.Bus.new.feed(Mix.Bus.new).feed(Mix.Bus.new.gain(0.6)).feed(Mix.Bus.new).feed(Mix.Bus.new),
	)

	## The bus with the name that `called` gave it, for `Sound.on`. In a constant, a wrong name is a
	## compile error.
	##
	##     wind = Sound.of(Props.wind).on(mix.bus("weather")).loop()
	bus : Mix, Str -> Sound.Bus
	bus = |m, name| {
		names = names_of(m.master, [])
		match names.count_if(|n| n == name) {
			1 => Bus((names.find_first_index(|n| n == name) ?? 0).to_u32_wrap())
			0 => crash "sound: no bus of the mix has the name ${name}. The names are ${Str.join_with(names.keep_if(|n| n != ""), ", ")}. A bus is in the mix when it feeds a bus of the mix"
			_ => crash "sound: two buses of the mix have the name ${name}"
		}
	}

	## The body of `Audio.open!`: the contract word, then the records of each bus and its effects.
	bytes : Mix -> List(U8)
	bytes = |m| bus_bytes(word([], 1), m.master, 0, 0).out
}

# The names of a bus and of the buses that feed it, in the order of their numbers.
names_of : Mix.Bus, List(Str) -> List(Str)
names_of = |b, names| b.feeds.fold(names.append(b.name), |all, child| names_of(child, all))

word : List(U8), U32 -> List(U8)
word = |b, x| x.to_u64().append_le_bytes_to(b, 4) ?? []

float : List(U8), F32 -> List(U8)
float = |b, x| word(b, x.to_bits())

# The records of bus `number`, which feeds bus `into`, and of the buses that feed it. `next` is
# the number of the bus after them.
bus_bytes : List(U8), Mix.Bus, U32, U32 -> { out : List(U8), next : U32 }
bus_bytes = |out, b, number, into| {
	hidden = match b.when_hidden {
		Pause => 0
		PlayOn => 1
	}
	(by, how) = match b.ducked {
		NoDuck => (0xFFFF_FFFF, { db: 0, attack_ms: 0, release_ms: 0 })
		By(from, with_these) => (Sound.number(from), with_these)
	}
	head = word(word(out, 0x0008_0010), into)
	level = word(float(head, b.volume), hidden)
	ducked = float(float(float(word(level, by), how.db), how.attack_ms), how.release_ms)
	with_effects = b.effects.fold(ducked, effect_bytes)
	b.feeds.fold(
		{ out: with_effects, next: number + 1 },
		|acc, child| bus_bytes(acc.out, child, acc.next, number),
	)
}

effect_bytes : List(U8), Mix.Effect -> List(U8)
effect_bytes = |out, e|
	match e {
		LowPass({ hz }) => float(word(out, 0x0002_0011), hz)
		HighPass({ hz }) => float(word(out, 0x0002_0012), hz)
		Compress(c) => float(float(float(float(word(out, 0x0005_0013), c.threshold_db), c.ratio), c.attack_ms), c.release_ms)
		Reverb(r) => float(float(word(out, 0x0003_0014), r.seconds), r.damp)
	}

# ------------------------------------------------------------ tests

# The golden lists of all records (golden.txt), also for the tests of the hosts.
import "golden.txt" as golden : Str

# The words of the line of golden.txt that starts with `name`, as bytes.
line : Str -> List(U8)
line = |name| {
	found = golden.split_on("\n").keep_if(|l| l.starts_with("${name} "))
	text = found.first() ?? ""
	text.split_on(" ").drop_first(1).fold(
		[],
		|out, hex| out.concat(pairs(hex.to_utf8(), 0, [])),
	)
}

pairs : List(U8), U64, List(U8) -> List(U8)
pairs = |text, at, out|
	match (text.get(at), text.get(at + 1)) {
		(Ok(high), Ok(low)) => pairs(text, at + 2, out.append(digit(high) * 16 + digit(low)))
		_ => out
	}

digit : U8 -> U8
digit = |c| if c >= 'a' c - 'a' + 10 else c - '0'

mixed : Mix
mixed = Mix.of(
	Mix.Bus.new
		.effect(Compress({ threshold_db: -6, ratio: 4, attack_ms: 5, release_ms: 50 }))
		.feed(Mix.Bus.new.effect(LowPass({ hz: 8000 })).effect(HighPass({ hz: 100 })).feed(Mix.Bus.new))
		.feed(Mix.Bus.new.gain(0.5).play_on().duck(Effects, { db: -9, attack_ms: 30, release_ms: 400 }).effect(Reverb({ seconds: 2, damp: 0.5 }))),
)

expect Mix.standard.bytes() == line("mix-standard")

expect mixed.bytes() == line("mix-effects")

expect Mix.of(Mix.Bus.new).bytes() == line("mix-master")

# The items of a `.rocl` file: the buses that feed a bus, in their order and at any depth.
expect {
	owned = Mix.Bus.new
		.own(2, Mix.Bus.new.gain(0.6).own(3, Mix.Bus.new.effect(LowPass({ hz: 8000 }))))
		.own(4, Mix.Bus.new)
	fed = Mix.Bus.new
		.feed(Mix.Bus.new.gain(0.6).feed(Mix.Bus.new.effect(LowPass({ hz: 8000 }))))
		.feed(Mix.Bus.new)
	Mix.of(owned).bytes() == Mix.of(fed).bytes()
}

# A name gives the number that the bus has in the bytes.
expect {
	mix = Mix.of(Mix.Bus.new.called("all")
		.feed(Mix.Bus.new.called("world").feed(Mix.Bus.new.called("rain")))
		.feed(Mix.Bus.new.called("music")))
	["all", "world", "rain", "music"].map(|name| Sound.number(mix.bus(name))) == [0, 1, 2, 3]
}
