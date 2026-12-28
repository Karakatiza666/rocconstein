import core.Cues

## The rumble of the gamepads and the phone: effects mixed into records of the devices port
## (0x8000_0002) of roc-boink.
##
## ```roc
## rumble = rumble.take(game.cues).step(i.gap_ns)
## bytes = rumble.write([])
## if !bytes.is_empty() enc.post(0x8000_0002, tick, bytes)
## ```
##
## The motors of a pad take the strongest of its effects. A pad is 0 to 3. Pad 4 is the phone.
Rumble :: { effects : List(Rumble.Effect), sent : Rumble.Pads, strength : F32 }.{

	## What a cue says for the rumble. The cue type of a game has `rumble : c -> Rumble.Say`.
	Say : [Quiet, Shake({ pad : U64, low : F32, high : F32, ms : U32 })]

	## Engine: an effect that runs. `id`: its cue, 0 for `play`.
	Effect : { id : U32, pad : U64, low : F32, high : F32, left_ns : U64 }

	## Engine: what the host last got for a pad, and for how long it still runs it.
	Sent : { low : F32, high : F32, left_ns : U64, dirty : Bool }

	## Engine: one `Sent` for each pad and the phone, as fields, so that a step costs no list.
	Pads : { p0 : Rumble.Sent, p1 : Rumble.Sent, p2 : Rumble.Sent, p3 : Rumble.Sent, p4 : Rumble.Sent }

	none : Rumble
	none = { effects: [], sent: { p0: idle, p1: idle, p2: idle, p3: idle, p4: idle }, strength: 1 }

	## `low`, `high`: the strength of the two motors, 0 to 1.
	play : Rumble, { pad : U64, low : F32, high : F32, ms : U32 } -> Rumble
	play = |r, e| add(r, 0, e)

	## The cues of the frame: `Start` plays what the cue says, `Stop` ends it.
	take : Rumble, Cues(c) -> Rumble where [c.rumble : c -> Rumble.Say]
	take = |r, cues| cues.fold(r, heard)

	## The setting of the player, 0 to 1. 0 turns rumble off.
	strength : Rumble, F32 -> Rumble
	strength = |r, k| { ..r, strength: k.max(0).min(1) }

	## One frame of `frame_ns`: mix the effects, then age them.
	step : Rumble, U64 -> Rumble
	step = |{ effects, sent, strength: k }, frame_ns| {
		mixed = {
			p0: mix(effects, 0, k, sent.p0, frame_ns),
			p1: mix(effects, 1, k, sent.p1, frame_ns),
			p2: mix(effects, 2, k, sent.p2, frame_ns),
			p3: mix(effects, 3, k, sent.p3, frame_ns),
			p4: mix(effects, 4, k, sent.p4, frame_ns),
		}
		var $effects = effects
		var $to = 0.U64
		var $i = 0.U64
		n = $effects.len()
		while $i < n {
			match $effects.get($i) {
				Ok(e) =>
					if e.left_ns > frame_ns {
						$effects = $effects.set($to, { ..e, left_ns: e.left_ns - frame_ns }) ?? []
						$to = $to + 1
					}
				Err(_) => {}
			}
			$i = $i + 1
		}
		{ effects: truncate($effects, $to), sent: mixed, strength: k }
	}

	## Append the records of the last `step` to the devices stream (empty, or written by `Menu`
	## and `Rumble` only). Nothing changed appends nothing.
	write : Rumble, List(U8) -> List(U8)
	write = |r, out| {
		var $out = put_record(out, 0, r.sent.p0)
		$out = put_record($out, 1, r.sent.p1)
		$out = put_record($out, 2, r.sent.p2)
		$out = put_record($out, 3, r.sent.p3)
		put_record($out, 4, r.sent.p4)
	}
}

# What the host gets for a pad after a frame of `frame_ns`.
mix : List(Rumble.Effect), U64, F32, Rumble.Sent, U64 -> Rumble.Sent
mix = |effects, pad, strength, old, frame_ns| {
	var $low = 0.F32
	var $high = 0.F32
	var $left = 0.U64
	for e in effects {
		if e.pad == pad and e.left_ns > 0 {
			$low = $low.max(e.low * strength)
			$high = $high.max(e.high * strength)
			$left = $left.max(e.left_ns)
		}
	}
	on = $low > 0 or $high > 0
	passed = old.left_ns - frame_ns.min(old.left_ns)
	# A new record when the mix changes, or when the last one runs out too early.
	dirty = $low != old.low or $high != old.high or (on and passed == 0)
	left_ns = if (dirty) (if (on) $left.min(longest_ns) else 0) else passed
	{ low: $low, high: $high, left_ns, dirty }
}

put_record : List(U8), U32, Rumble.Sent -> List(U8)
put_record = |out, pad, s|
	if s.dirty {
		var $out = out
		if $out.is_empty() {
			$out = put_word($out, 1)
		}
		ms = ((s.left_ns + 999_999) / 1_000_000).to_u32_wrap()
		# Header: the length in words, then op 1.
		put_word(put_word(put_word(put_word(put_word($out, 0x0005_0001), pad), s.low.to_bits()), s.high.to_bits()), ms)
	} else {
		out
	}

idle : Rumble.Sent
idle = { low: 0, high: 0, left_ns: 0, dirty: False }

# The first `n` effects. `clear` keeps the memory, and `drop_last` of all of them frees it.
truncate : List(Rumble.Effect), U64 -> List(Rumble.Effect)
truncate = |effects, n| {
	have = effects.len()
	if (n == 0) effects.clear() else if (n < have) effects.drop_last(have - n) else effects
}

# The longest run of one record, so that a lost frame cannot leave a motor on for long.
longest_ns : U64
longest_ns = 200_000_000

# The most effects at once. A further one takes the place of the one that ends first.
most : U64
most = 16

heard : Rumble, Cues.News(c) -> Rumble where [c.rumble : c -> Rumble.Say]
heard = |r, news|
	match news {
		Start(cue) =>
			match cue.what.rumble() {
				Quiet => r
				Shake(e) => add(r, cue.id, e)
			}
		Stop(id) => { ..r, effects: r.effects.map(|e| if (e.id == id) { ..e, left_ns: 0 } else e) }
	}

add : Rumble, U32, { pad : U64, low : F32, high : F32, ms : U32 } -> Rumble
add = |{ effects, sent, strength }, id, e| {
	effect = { id, pad: e.pad, low: e.low.max(0).min(1), high: e.high.max(0).min(1), left_ns: e.ms.to_u64() * 1_000_000 }
	if effects.len() < most {
		{ effects: effects.append(effect), sent, strength }
	} else {
		var $first = 0.U64
		var $left = 0xFFFF_FFFF_FFFF_FFFF.U64
		var $i = 0.U64
		for running in effects {
			if running.left_ns < $left {
				$left = running.left_ns
				$first = $i
			}
			$i = $i + 1
		}
		{ effects: effects.set($first, effect) ?? [], sent, strength }
	}
}

put_word : List(U8), U32 -> List(U8)
put_word = |out, w| out.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap())

# ------------------------------------------------------------ tests

tick_ns : U64
tick_ns = 16_000_000

record : U32, F32, F32, U32 -> List(U8)
record = |pad, low, high, ms| put_word(put_word(put_word(put_word(put_word([], 0x0005_0001), pad), low.to_bits()), high.to_bits()), ms)

stream : List(List(U8)) -> List(U8)
stream = |records| records.fold([1, 0, 0, 0], |out, r| out.concat(r))

written : Rumble -> List(U8)
written = |r| r.write([])

expect written(Rumble.none.step(tick_ns)) == []

# With 16 effects running, a further one takes the place of the one that ends first.
expect {
	var $r = Rumble.none.play({ pad: 1, low: 1, high: 0, ms: 5 })
	var $i = 0.U64
	while $i < 16 {
		$r = $r.play({ pad: 0, low: 0.5, high: 0, ms: 100 })
		$i = $i + 1
	}
	written($r.step(tick_ns)) == stream([record(0, 0.5, 0, 100)])
}

# The strongest of the effects of a pad. One record until the mix changes, then a stop.
expect {
	a = Rumble.none.play({ pad: 0, low: 0.5, high: 0.25, ms: 40 }).play({ pad: 0, low: 0.25, high: 1, ms: 20 }).step(tick_ns)
	b = a.step(tick_ns)
	c = b.step(tick_ns)
	d = c.step(tick_ns)
	e = d.step(tick_ns)
	written(a) == stream([record(0, 0.5, 1, 40)]) and written(b) == [] and written(c) == stream([record(0, 0.5, 0.25, 8)]) and written(d) == stream([record(0, 0, 0, 0)]) and written(e) == []
}

# A long effect is sent again before the host's run ends.
expect {
	var $r = Rumble.none.play({ pad: 4, low: 1, high: 0, ms: 1000 }).step(100_000_000)
	var $count = 0.U64
	var $i = 0.U64
	while $i < 12 {
		if !written($r).is_empty() {
			$count = $count + 1
		}
		$r = $r.step(100_000_000)
		$i = $i + 1
	}
	$count >= 5 and written($r) == []
}

# The player's setting scales, and 0 sends nothing.
expect written(Rumble.none.strength(0.5).play({ pad: 1, low: 1, high: 0, ms: 10 }).step(tick_ns)) == stream([record(1, 0.5, 0, 10)])

expect written(Rumble.none.strength(0).play({ pad: 1, low: 1, high: 1, ms: 10 }).step(tick_ns)) == []

Cue := [Boom, Click].{
	index : Cue -> U64
	index = |c|
		match c {
			Boom => 0
			Click => 1
		}

	rumble : Cue -> Rumble.Say
	rumble = |c|
		match c {
			Boom => Shake({ pad: 2, low: 1, high: 1, ms: 300 })
			Click => Quiet
		}
}

# A cue starts its effect once, and its `Stop` ends it.
expect {
	cues = Cues.new({ room: 8, window: 4 }).begin(1).put(0, Cue.Boom).put(0, Cue.Click)
	a = Rumble.none.take(cues).step(tick_ns)
	sent = cues.sent()
	b = a.take(sent).step(tick_ns)
	c = b.take(sent.rewind(0).begin(2)).step(tick_ns)
	written(a) == stream([record(2, 1, 1, 200)]) and written(b) == [] and written(c) == stream([record(2, 0, 0, 0)])
}
