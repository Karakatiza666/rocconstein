import Actions
import Binding
import Bindings
import Codes
import Context
import Seat
import Source
import Touch

## The input block of a frame to the actions of the game. `eval` runs once a frame and reads any
## value `c` with `more_word : c, U64 -> U32`, the words of the input block (`Frame.Input.controls`
## of roc-boink core). A word that the host does not send reads 0. It gives the view of the first
## fixed step and the view of the later ones, for `Game.step`:
##
## ```roc
## { mapper, first, later } = Mapper.eval(play.mapper, keys, i.controls, i.gap_ns)
## game = Game.step(spec, play.game, { now_ns: i.now_ns, first, later })
## ```
##
## The spec of the game has `merge: Actions.merge`. On an arrival turn do not call `eval`: give
## `kept` for both views.
##
## Rules: a higher context takes its sources from the lower ones, and inside a context the binding
## with the most held sources wins. A source that was held when a context that binds it came on or
## went off counts again after its release. A press of a source always gives `pressed`. The values
## of buttons add up to no more than the longest of them. The longest of this sum and each stick is
## the level. Motion adds up.
Mapper(a) :: {
	on : U64,
	on_before : U64,
	clock : U64,
	held : Codes,
	muted : Codes,
	down : U64,
	since : List(U64),
	before : List(U64),
	sum : List(F32),
	sens : List(F32),
	latched : U64,
	toggles : U64,
	raw : U64,
	seat : Seat,
	device : [KeyboardMouse, Gamepad(U64, Source.Family), Touch],
	pads : U64,
	lost : Bool,
	listening : [Off, AnyDevice, Keyboard, Pads],
	heard : Source.Source,
	later : Actions(a),
	fresh : Bool,
}.{

	## The device that the player used last. Before any input it is `Touch` on a phone or a tablet
	## (`Controls.touch_first`) and `KeyboardMouse` elsewhere.
	Device : [KeyboardMouse, Gamepad(U64, Source.Family), Touch]

	## Call it at run time (`init!` or a load task). It reads every device.
	new : {} -> Mapper(a)
	new = |{}| {
		on: 1,
		on_before: 1,
		clock: clock_start,
		held: Codes.none,
		muted: Codes.none,
		down: 0,
		since: List.repeat(0, 64),
		before: List.repeat(0, 64),
		sum: List.repeat(0, 8 * 10),
		sens: List.repeat(1, 16),
		latched: 0,
		toggles: 0,
		raw: 0,
		seat: Seat.all,
		device: KeyboardMouse,
		pads: 0,
		lost: False,
		listening: Off,
		heard: Unbound,
		later: Actions.none,
		fresh: True,
	}

	seat : Mapper(a), Seat -> Mapper(a)
	seat = |m, s| { ..m, seat: s }

	## Turn a context on or off. The first context is always on.
	turn_on : Mapper(a), Bindings.Layer, Bool -> Mapper(a)
	turn_on = |m, layer, yes| {
		bit = layer.layer_bit()
		{ ..m, on: if (yes) m.on.bitwise_or(bit) else m.on.bitwise_and(bit.bitwise_not()).bitwise_or(1) }
	}

	## For accessibility: a press turns the action on, the next press off.
	toggle : Mapper(a), a, Bool -> Mapper(a) where [a.index : a -> U64]
	toggle = |m, action, yes| {
		bit = bit_of(action.index())
		others = bit.bitwise_not()
		{ ..m, toggles: if (yes) m.toggles.bitwise_or(bit) else m.toggles.bitwise_and(others), latched: m.latched.bitwise_and(others) }
	}

	## A factor on each axis of an action with an index below 8. A negative one inverts.
	sensitivity : Mapper(a), a, { x : F32, y : F32 } -> Mapper(a) where [a.index : a -> U64]
	sensitivity = |m, action, factor| {
		i = action.index()
		if i > 7 {
			m
		} else {
			{ ..m, sens: put(put(m.sens, 2 * i, factor.x), 2 * i + 1, factor.y) }
		}
	}

	## Record the next press of a source of this kind instead of actions (a rebinding form).
	listen : Mapper(a), [AnyDevice, Keyboard, Pads] -> Mapper(a)
	listen = |m, kind| {
		..m,
		listening: match kind {
			AnyDevice => AnyDevice
			Keyboard => Keyboard
			Pads => Pads
		},
		heard: Unbound,
	}

	listening : Mapper(a) -> Bool
	listening = |m| m.listening != Off

	## The source that the listen heard. `Unbound` until then.
	heard : Mapper(a) -> Source.Source
	heard = |m| m.heard

	device : Mapper(a) -> Mapper.Device
	device = |m| m.device

	## A gamepad of the seat went away in the last frame: a time to pause.
	pads_lost : Mapper(a) -> Bool
	pads_lost = |m| m.lost

	## How long the sources of the action have been held. 0 when they are up.
	held_ns : Mapper(a), a -> U64 where [a.index : a -> U64]
	held_ns = |m, action| {
		i = action.index()
		if (m.raw.bitwise_and(bit_of(i)) != 0) m.clock - (m.since.get(i) ?? m.clock) else 0
	}

	## The age of the last press of the action at the last frame, for rhythm games. The largest
	## number when it was never pressed.
	ago_ns : Mapper(a), a -> U64 where [a.index : a -> U64]
	ago_ns = |m, action| {
		at = m.since.get(action.index()) ?? 0
		if (at == 0) 0xFFFF_FFFF_FFFF_FFFF else m.clock - at
	}

	## For an arrival turn: the levels of the last frame, no edge and no motion.
	kept : Mapper(a) -> Actions(a)
	kept = |m| m.later

	## One frame. `gap_ns` is the time since the last one.
	eval : Mapper(a), Bindings(a), c, U64 -> { mapper : Mapper(a), first : Actions(a), later : Actions(a) }
		where [c.more_word : c, U64 -> U32]
	eval = |m, bindings, c, gap_ns| if (m.listening == Off) frame(m, bindings, c, gap_ns) else hear(m, c, gap_ns)
}

# The clock of the mapper starts high, so that the age of a change can be taken from it.
clock_start : U64
clock_start = 0x100_0000_0000

# What a source does in a frame. `kind`: 0 a button, 1 a level on two axes, 2 motion, 3 an analog
# trigger (a level with the edges of a button).
Sample : { level : Bool, edge : Bool, up : Bool, x : F32, y : F32, kind : U8 }

nothing : Sample
nothing = { level: False, edge: False, up: False, x: 0, y: 0, kind: 0 }

frame : Mapper(a), Bindings(a), c, U64 -> { mapper : Mapper(a), first : Actions(a), later : Actions(a) }
	where [c.more_word : c, U64 -> U32]
frame = |m, bindings, c, gap_ns| {
	{ on, on_before, clock: before_clock, held, muted, down: was, since, before, sum, sens, latched, toggles, raw: _, seat, device, pads, lost: _, listening, heard, later: _, fresh } = m
	clock = before_clock + gap_ns
	dt = gap_ns.min(100_000_000).to_f32() / 1_000_000_000
	rows = bindings.row_list()
	areas = bindings.area_list()
	live = live_layers(on, bindings.modal_bits())
	seen = see_devices(c, seat, first_device(c, fresh, device))
	nintendo = seen.family == Nintendo

	# A held source of a context that came on or went off waits for its release.
	var $muted = muted
	if on != on_before {
		toggled = on.bitwise_xor(on_before)
		for r in rows {
			if toggled.shr_zf_wrap(r.layer.to_u8_wrap()).bitwise_and(1) == 1 {
				code = resolve(r.code, nintendo)
				if held.holds(code) {
					$muted = $muted.add(code)
				}
				for extra in r.also {
					if held.holds(resolve(extra, nintendo)) {
						$muted = $muted.add(resolve(extra, nintendo))
					}
				}
			}
		}
	}

	var $since = since
	var $before = before
	var $sum = sum
	var $k = 0.U64
	while $k < 80 {
		$sum = put($sum, $k, 0)
		$k = $k + 1
	}
	var $held = Codes.none
	var $still_muted = Codes.none
	var $first = 0.U64
	var $stays = 0.U64
	var $pressed = 0.U64
	var $repress = 0.U64
	var $analog = 0.U64
	var $raw = 0.U64

	# The bindings that wait for another action run in a second pass, when the actions are known.
	passes = if (bindings.has_needs()) 2.U64 else 1
	var $pass = 0.U64
	while $pass < passes {
		var $above = Codes.none
		var $group = Codes.none
		var $pending = Codes.none
		var $layer = 64.U64
		var $chord = 0.U64
		others = $first
		for r in rows {
			if r.layer != $layer {
				$above = $above.union($group).union($pending)
				$group = Codes.none
				$pending = Codes.none
				$layer = r.layer
				$chord = r.also.len()
			} else if r.also.len() != $chord {
				$group = $group.union($pending)
				$pending = Codes.none
				$chord = r.also.len()
			}
			if live.shr_zf_wrap(r.layer.to_u8_wrap()).bitwise_and(1) == 1 {
				code = resolve(r.code, nintendo)
				prior = held.holds(code)
				read = sample(c, code, seat, areas, prior)
				if read.level and read.kind == 0 {
					$held = $held.add(code)
					if $muted.holds(code) and !read.edge {
						$still_muted = $still_muted.add(code)
					}
				}
				waiting = read.kind == 0 and $muted.holds(code) and !read.edge
				var $chord_on = True
				var $chord_edge = False
				for extra in r.also {
					other = resolve(extra, nintendo)
					part = sample(c, other, seat, areas, held.holds(other))
					if part.level {
						$held = $held.add(other)
					}
					if $muted.holds(other) and part.level and !part.edge {
						$still_muted = $still_muted.add(other)
						$chord_on = False
					} else if !part.level and !part.edge {
						$chord_on = False
					}
					$chord_edge = $chord_edge or part.edge
				}
				needs = r.needs.first()
				taken = $above.holds(code) or (needs.is_err() and $group.holds(code))
				active = $chord_on and !taken and !waiting
				if $chord_on and needs.is_err() {
					$pending = $pending.add(code)
				}
				runs = match needs {
					Ok(other) => $pass == 1 and others.bitwise_or(was).bitwise_and(bit_of(other)) != 0
					Err(_) => $pass == 0
				}
				if active and runs {
					i = r.index
					bit = bit_of(i)
					level = read.level
					edge = read.edge or ($chord_edge and read.level)
					if level {
						$raw = $raw.bitwise_or(bit)
					}
					if edge or (level and !prior) {
						at = if (edge) clock - age_ns(c, code, True, seat) else clock
						old = $since.get(i) ?? 0
						if at != old {
							$before = put_u64($before, i, old)
							$since = put_u64($since, i, at)
						}
					}
					analog = read.kind == 1 or read.kind == 2 or (read.kind == 3 and i < 8)
					if analog {
						if read.kind == 3 and read.edge and r.when == Down {
							$pressed = $pressed.bitwise_or(bit)
						}
						# A trigger gives its value along the direction of the row.
						v = shaped(r, if (read.kind == 3) { x: r.x * read.x, y: r.y * read.x } else { x: read.x, y: read.y })
						moving = read.kind == 2 or r.rate > 0
						k = if (r.rate > 0) r.rate * (if (read.kind == 2) 1 else dt) else 1
						if v.x != 0 or v.y != 0 {
							$first = $first.bitwise_or(bit)
							if !moving {
								$stays = $stays.bitwise_or(bit)
								if read.kind == 1 {
									$analog = $analog.bitwise_or(bit)
								}
							}
						}
						if i < 8 {
							base = 10 * i
							if moving {
								$sum = bump($sum, base + 8, v.x * k)
								$sum = bump($sum, base + 9, v.y * k)
							} else if v.x * v.x + v.y * v.y > square($sum, base + 6) {
								$sum = put(put($sum, base + 6, v.x), base + 7, v.y)
							}
						}
					} else {
						started = $since.get(i) ?? clock
						gone = (read.up and (prior or edge)) or (prior and !level) or (edge and !level)
						if read.up and edge and level and prior {
							$repress = $repress.bitwise_or(bit)
						}
						(now, later, press) = match r.when {
							Down => (level or edge, level, edge)
							Pressed => (edge, False, edge)
							Released => (gone, False, gone)
							Hold(ns) => {
								long = level and clock - started >= ns
								(long, long, long and was.bitwise_and(bit) == 0)
							}
							Tap(ns) => {
								quick = gone and !level and (clock - age_ns(c, code, False, seat)) - started.min(clock - age_ns(c, code, False, seat)) <= ns
								(quick, False, quick)
							}
							DoubleTap(ns) => {
								last = $before.get(i) ?? 0
								# The clock starts high, so a first press is far from the 0 of no press.
								twice = edge and started - last <= ns
								(twice, False, twice)
							}
							Repeat(delay, every) => {
								age = clock - started
								again = level and repeats(age, delay, every) > repeats(age - gap_ns.min(age), delay, every)
								(level or edge, level, edge or again)
							}
						}
						if press {
							$pressed = $pressed.bitwise_or(bit)
						}
						if later {
							$stays = $stays.bitwise_or(bit)
						}
						if now {
							$first = $first.bitwise_or(bit)
							if i < 8 {
								v = shaped(r, { x: r.x, y: r.y })
								base = 10 * i
								if r.rate > 0 {
									$sum = bump($sum, base + 8, v.x * r.rate * dt)
									$sum = bump($sum, base + 9, v.y * r.rate * dt)
								} else {
									len = (v.x * v.x + v.y * v.y).sqrt()
									$sum = bump($sum, base, v.x)
									$sum = bump($sum, base + 1, v.y)
									$sum = put($sum, base + 2, len.max($sum.get(base + 2) ?? 0))
									if later {
										$sum = bump($sum, base + 3, v.x)
										$sum = bump($sum, base + 4, v.y)
										$sum = put($sum, base + 5, len.max($sum.get(base + 5) ?? 0))
									}
								}
							}
						}
					}
				}
			}
		}
		$pass = $pass + 1
	}

	# The two-axis actions: the value, and whether it is down.
	var $values : Actions(a)
	var $values = Actions.none
	var $levels : Actions(a)
	var $levels = Actions.none
	var $i = 0.U64
	while $i < 8 {
		base = 10 * $i
		sx = sens.get(2 * $i) ?? 1
		sy = sens.get(2 * $i + 1) ?? 1
		mx = ($sum.get(base + 8) ?? 0) * sx
		my = ($sum.get(base + 9) ?? 0) * sy
		now = level_of($sum, base, base + 6)
		later = level_of($sum, base + 3, base + 6)
		v = { x: now.x * sx + mx, y: now.y * sy + my, mx, my }
		w = { x: later.x * sx, y: later.y * sy, mx: 0, my: 0 }
		$values = $values.set_value($i, v)
		$levels = $levels.set_value($i, w)
		others = bit_of($i).bitwise_not()
		if v.x == 0 and v.y == 0 {
			$first = $first.bitwise_and(others)
		}
		if w.x == 0 and w.y == 0 {
			$stays = $stays.bitwise_and(others)
		}
		$i = $i + 1
	}

	# A level that starts is a press.
	pressed = $pressed.bitwise_or($analog.bitwise_and(was.bitwise_not())).bitwise_and($first)
	released = was.bitwise_or(pressed).bitwise_and($stays.bitwise_not()).bitwise_or($repress.bitwise_and(was))

	# A toggled action is down from one press to the next.
	flipped = latched.bitwise_xor(pressed.bitwise_and(toggles))
	plain = toggles.bitwise_not()
	on_bits = flipped.bitwise_and(toggles)
	down = $first.bitwise_and(plain).bitwise_or(on_bits)
	stays = $stays.bitwise_and(plain).bitwise_or(on_bits)
	first = with_values(
		Actions.of_masks({
			down,
			pressed: pressed.bitwise_and(plain).bitwise_or(flipped.bitwise_and(latched.bitwise_not())),
			released: released.bitwise_and(plain).bitwise_or(latched.bitwise_and(flipped.bitwise_not())),
		}),
		$values,
	)
	later = with_values(Actions.of_masks({ down: stays, pressed: 0, released: 0 }), $levels)
	mapper = {
		on,
		on_before: on,
		clock,
		held: $held,
		muted: $still_muted,
		down: stays,
		since: $since,
		before: $before,
		sum: $sum,
		sens,
		latched: flipped,
		toggles,
		raw: $raw,
		seat,
		device: seen.device,
		pads: seen.pads,
		lost: pads.bitwise_and(seen.pads.bitwise_not()) != 0,
		listening,
		heard,
		later,
		fresh: False,
	}
	{ mapper, first, later }
}

# A frame of a listening mapper: no actions, and the first press of the kind it listens for. The
# source it hears counts again after its release.
hear : Mapper(a), c, U64 -> { mapper : Mapper(a), first : Actions(a), later : Actions(a) }
	where [c.more_word : c, U64 -> U32]
hear = |m, c, gap_ns| {
	var $code = 255.U64
	if m.listening != Pads and m.seat.keyboard {
		$code = first_bit(c, 8, 4)
		if $code == 255 {
			mouse = first_bit(c, 21, 1)
			$code = if (mouse == 255) 255 else 128 + mouse
		}
	}
	if m.listening != Keyboard {
		var $p = 0.U64
		while $p < 4 and $code == 255 {
			if m.seat.pads.shr_zf_wrap($p.to_u8_wrap()).bitwise_and(1) == 1 {
				button = first_bit(c, 42 + 8 * $p, 1)
				$code = if (button == 255) 255 else 160 + button
			}
			$p = $p + 1
		}
	}
	found = Source.of_code($code)
	seen = see_devices(c, m.seat, first_device(c, m.fresh, m.device))
	mapper = {
		..m,
		clock: m.clock + gap_ns,
		held: if (found == Unbound) Codes.none else Codes.none.add($code),
		muted: if (found == Unbound) Codes.none else Codes.none.add($code),
		down: 0,
		raw: 0,
		device: seen.device,
		pads: seen.pads,
		lost: m.pads.bitwise_and(seen.pads.bitwise_not()) != 0,
		listening: if (found == Unbound) m.listening else Off,
		heard: found,
		later: Actions.none,
		fresh: False,
	}
	{ mapper, first: Actions.none, later: Actions.none }
}

# The number of the first set bit of `count` words from `at`. 255 when none is set.
first_bit : c, U64, U64 -> U64 where [c.more_word : c, U64 -> U32]
first_bit = |c, at, count| {
	var $found = 255.U64
	var $i = 0.U64
	while $i < count and $found == 255 {
		word = c.more_word(at + $i)
		if word != 0 {
			$found = 32 * $i + word.count_trailing_zero_bits().to_u64()
		}
		$i = $i + 1
	}
	$found
}

# In the first frame the machine says which device a player has (bit 2 of word 22,
# `Controls.touch_first`). It is a word of the input block, so a tape keeps it.
first_device : c, Bool, Mapper.Device -> Mapper.Device where [c.more_word : c, U64 -> U32]
first_device = |c, fresh, device| if (fresh and c.more_word(22).bitwise_and(4) != 0) Touch else device

# The connected gamepads of the seat, the family of the first of them, and the device used last.
see_devices : c, Seat, Mapper.Device -> { pads : U64, family : Source.Family, device : Mapper.Device }
	where [c.more_word : c, U64 -> U32]
see_devices = |c, seat, before| {
	var $pads = 0.U64
	var $family : Source.Family
	var $family = Other
	var $used : Mapper.Device
	var $used = before
	var $by_pad = False
	var $p = 0.U64
	while $p < 4 {
		info = c.more_word(40 + 8 * $p)
		if seat.pads.shr_zf_wrap($p.to_u8_wrap()).bitwise_and(1) == 1 and info.bitwise_and(1) == 1 {
			family = family_of(info)
			if $pads == 0 {
				$family = family
			}
			$pads = $pads.bitwise_or(bit_of($p))
			left = stick_of(c, $p, 0)
			right = stick_of(c, $p, 1)
			if !$by_pad and (c.more_word(42 + 8 * $p) != 0 or left.x * left.x + left.y * left.y > 0.25 or right.x * right.x + right.y * right.y > 0.25) {
				$used = Gamepad($p, family)
				$by_pad = True
				$family = family
			}
		}
		$p = $p + 1
	}
	if !$by_pad {
		typed = c.more_word(8) != 0 or c.more_word(9) != 0 or c.more_word(10) != 0 or c.more_word(11) != 0 or c.more_word(21) != 0 or c.more_word(18) != 0 or c.more_word(19) != 0
		# The first finger is also the pointer and the primary button, so a touch comes first.
		if seat.touch and touching(c) {
			$used = Touch
		} else if seat.keyboard and typed {
			$used = KeyboardMouse
		}
	}
	match $used {
		# The family of the pad in use decides Confirm and Cancel.
		Gamepad(p, family) => if ($pads.shr_zf_wrap(p.to_u8_wrap()).bitwise_and(1) == 1) { $family = family }
		_ => {}
	}
	{ pads: $pads, family: $family, device: $used }
}

# Whether a finger is on the surface, or left it in this frame.
touching : c -> Bool where [c.more_word : c, U64 -> U32]
touching = |c| {
	var $found = False
	var $i = 0.U64
	while $i < 10 and !$found {
		$found = c.more_word(72 + 8 * $i) != 0
		$i = $i + 1
	}
	$found
}

family_of : U32 -> Source.Family
family_of = |info|
	match info.shr_zf_wrap(1).bitwise_and(7) {
		0 => Xbox
		1 => PlayStation
		2 => Nintendo
		3 => Steam
		_ => Other
	}

# Confirm and Cancel as the button of the family.
resolve : U64, Bool -> U64
resolve = |code, nintendo|
	if code == 190 {
		if (nintendo) 161 else 160
	} else if code == 191 {
		if (nintendo) 160 else 161
	} else {
		code
	}

bit_at : c, U64, U64 -> Bool where [c.more_word : c, U64 -> U32]
bit_at = |c, word, i| c.more_word(word).shr_zf_wrap(i.to_u8_wrap()).bitwise_and(1) == 1

real : c, U64 -> F32 where [c.more_word : c, U64 -> U32]
real = |c, i| F32.from_bits(c.more_word(i))

signed : U32 -> F32
signed = |half| {
	v = half.bitwise_and(0xFFFF)
	(if (v > 32767) 0 - (65536 - v).to_f32() else v.to_f32()) / 32767
}

# A stick with y up. The host gives y down, as the browsers do.
stick_of : c, U64, U64 -> { x : F32, y : F32 } where [c.more_word : c, U64 -> U32]
stick_of = |c, pad, side| {
	word = c.more_word(44 + 8 * pad + side)
	{ x: signed(word), y: 0 - signed(word.shr_zf_wrap(16)) }
}

# The longest of the sticks of the gamepads of the seat.
stick : c, Seat, U64 -> { x : F32, y : F32 } where [c.more_word : c, U64 -> U32]
stick = |c, seat, side| {
	var $best = { x: 0.F32, y: 0.F32 }
	var $p = 0.U64
	while $p < 4 {
		if seat.pads.shr_zf_wrap($p.to_u8_wrap()).bitwise_and(1) == 1 {
			v = stick_of(c, $p, side)
			if v.x * v.x + v.y * v.y > $best.x * $best.x + $best.y * $best.y {
				$best = v
			}
		}
		$p = $p + 1
	}
	$best
}

# Whether the mouse counts. The first finger moves the pointer and holds the primary button, and with
# areas it does what its area says instead.
by_mouse : c, List(Touch.Area) -> Bool where [c.more_word : c, U64 -> U32]
by_mouse = |c, areas| areas.is_empty() or !touching(c)

# `prior`: the source was held in the last frame.
sample : c, U64, Seat, List(Touch.Area), Bool -> Sample where [c.more_word : c, U64 -> U32]
sample = |c, code, seat, areas, prior|
	if code < 133 {
		if !seat.keyboard {
			nothing
		} else if code < 128 {
			word = code // 32
			i = code % 32
			{ ..nothing, level: bit_at(c, word, i), edge: bit_at(c, 8 + word, i), up: bit_at(c, 23 + word, i), x: 1 }
		} else if by_mouse(c, areas) {
			i = code - 128
			{ ..nothing, level: bit_at(c, 20, i), edge: bit_at(c, 21, i), up: bit_at(c, 27, i), x: 1 }
		} else {
			nothing
		}
	} else if code >= 160 and code < 182 {
		pad_button(c, seat, code - 160)
	} else if code >= 192 and code < 224 {
		i = code - 192
		if (seat.touch) { ..nothing, level: bit_at(c, 35, i), edge: bit_at(c, 36, i), up: bit_at(c, 37, i), x: 1 } else nothing
	} else if code >= 224 and code < 232 {
		n = code - 224
		v = stick(c, seat, n / 4)
		along = match n % 4 {
			0 => v.y
			1 => 0 - v.y
			2 => 0 - v.x
			_ => v.x
		}
		level = along > (if (prior) 0.4 else 0.5)
		{ ..nothing, level, edge: level and !prior, up: prior and !level, x: 1 }
	} else if code == 240 {
		if (seat.keyboard and by_mouse(c, areas)) { ..nothing, x: real(c, 18), y: 0 - real(c, 19), kind: 2 } else nothing
	} else if code == 241 {
		if (seat.keyboard) { ..nothing, x: real(c, 28), y: 0 - real(c, 29), kind: 2 } else nothing
	} else if code == 242 {
		if (seat.keyboard) { ..nothing, x: real(c, 30), kind: 2 } else nothing
	} else if code == 243 {
		if (seat.touch) { ..nothing, x: real(c, 38), y: real(c, 39), kind: 2 } else nothing
	} else if code >= 244 and code < 248 {
		word = c.more_word(31)
		x = signed(word)
		y = signed(word.shr_zf_wrap(16))
		turned = match code - 244 {
			0 => y < 0
			1 => y > 0
			2 => x < 0
			_ => x > 0
		}
		{ ..nothing, edge: seat.keyboard and turned, x: 1 }
	} else if code == 248 or code == 249 {
		v = stick(c, seat, code - 248)
		{ ..nothing, level: v.x != 0 or v.y != 0, x: v.x, y: v.y, kind: 1 }
	} else if code == 250 or code == 251 {
		side = code - 250
		var $value = 0.F32
		var $p = 0.U64
		while $p < 4 {
			if seat.pads.shr_zf_wrap($p.to_u8_wrap()).bitwise_and(1) == 1 {
				$value = $value.max(c.more_word(46 + 8 * $p).shr_zf_wrap((16 * side).to_u8_wrap()).bitwise_and(0xFFFF).to_f32() / 65535)
			}
			$p = $p + 1
		}
		# L2 and R2 are the buttons 6 and 7.
		{ ..pad_button(c, seat, 6 + side), x: $value, kind: 3 }
	} else if code >= 256 and code < 320 {
		if (seat.touch) area_sample(c, areas, code - 256) else nothing
	} else {
		nothing
	}

pad_button : c, Seat, U64 -> Sample where [c.more_word : c, U64 -> U32]
pad_button = |c, seat, i| {
	var $level = False
	var $edge = False
	var $up = False
	var $p = 0.U64
	while $p < 4 {
		if seat.pads.shr_zf_wrap($p.to_u8_wrap()).bitwise_and(1) == 1 {
			$level = $level or bit_at(c, 41 + 8 * $p, i)
			$edge = $edge or bit_at(c, 42 + 8 * $p, i)
			$up = $up or bit_at(c, 43 + 8 * $p, i)
		}
		$p = $p + 1
	}
	{ ..nothing, level: $level, edge: $edge, up: $up, x: 1 }
}

# The touches that started in the area `n`, as its kind reads them.
area_sample : c, List(Touch.Area), U64 -> Sample where [c.more_word : c, U64 -> U32]
area_sample = |c, areas, n|
	match areas.get(n) {
		Err(_) => nothing
		Ok(area) => {
			width = c.more_word(32).to_f32()
			height = c.more_word(33).to_f32()
			scale = real(c, 34)
			per_css = if (scale > 0) scale else 1
			var $out = nothing
			var $count = 0.U64
			var $ax = 0.F32
			var $ay = 0.F32
			var $adx = 0.F32
			var $ady = 0.F32
			var $i = 0.U64
			while $i < 10 {
				at = 72 + 8 * $i
				info = c.more_word(at)
				$i = $i + 1
				mine = info != 0 and Touch.at(areas, real(c, at + 5) / width, real(c, at + 6) / height) == n
				began = info.bitwise_and(2) != 0
				ended = info.bitwise_and(12) != 0
				x = real(c, at + 1)
				y = real(c, at + 2)
				dx = real(c, at + 3)
				dy = real(c, at + 4)
				match if (mine) Kind(area.kind) else NotMine {
					NotMine => {}
					Kind(Press) => {
						$out = { ..$out, level: $out.level or !ended, edge: $out.edge or began, up: $out.up or ended, x: 1 }
					}
					Kind(Swipe(way)) => {
						went_x = x - real(c, at + 5)
						went_y = y - real(c, at + 6)
						far = 40 * per_css
						flat = went_x.abs() > went_y.abs()
						swiped = match way {
							Up => !flat and went_y <= 0 - far
							Down => !flat and went_y >= far
							ToLeft => flat and went_x <= 0 - far
							ToRight => flat and went_x >= far
						}
						# Bit 2 is a touch that ended, bit 3 one that was canceled.
						if info.bitwise_and(12) == 4 and c.more_word(at + 7) <= 500 and swiped {
							$out = { ..$out, edge: True, x: 1 }
						}
					}
					Kind(Look) => {
						$out = { ..$out, x: $out.x + dx / per_css, y: $out.y - dy / per_css, kind: 2 }
					}
					Kind(Pinch) => {
						if !ended {
							if $count == 0 {
								$ax = x
								$ay = y
								$adx = dx
								$ady = dy
							} else if $count == 1 {
								now = length(x - $ax, y - $ay)
								last = length(x - dx - ($ax - $adx), y - dy - ($ay - $ady))
								$out = { ..$out, x: (now - last) / per_css, kind: 2 }
							}
							$count = $count + 1
						}
					}
					Kind(Joystick({ radius, floating })) => {
						if !ended and $count == 0 {
							base_x = if (floating) real(c, at + 5) else (area.x + area.width / 2) * width
							base_y = if (floating) real(c, at + 6) else (area.y + area.height / 2) * height
							reach = (radius * per_css).max(1)
							vx = (x - base_x) / reach
							vy = (base_y - y) / reach
							len = length(vx, vy)
							k = if (len > 1) 1 / len else 1
							$out = { ..$out, level: True, x: vx * k, y: vy * k, kind: 1 }
							$count = 1
						}
					}
				}
			}
			$out
		}
	}

length : F32, F32 -> F32
length = |x, y| (x * x + y * y).sqrt()

# The age of the newest change of a source in the list of the last changes (words 152 to 168:
# a count, then code in bits 0 to 9, down in bit 10, pad in bits 11 and 12, age above in 0.1 ms).
# 0 when it is not there.
age_ns : c, U64, Bool, Seat -> U64 where [c.more_word : c, U64 -> U32]
age_ns = |c, code, down, seat| {
	var $age = 0.U64
	var $i = c.more_word(152).to_u64().min(16)
	while $i > 0 {
		word = c.more_word(152 + $i)
		$i = $i - 1
		if word.bitwise_and(0x3FF).to_u64() == code and (word.bitwise_and(0x400) != 0) == down and (code < 160 or code >= 182 or seat.pads.shr_zf_wrap(word.shr_zf_wrap(11).bitwise_and(3).to_u8_wrap()).bitwise_and(1) == 1) {
			$age = word.shr_zf_wrap(13).to_u64() * 100_000
			break
		}
	}
	$age
}

# The times a repeat has fired after `age`.
repeats : U64, U64, U64 -> U64
repeats = |age, delay, every| if (age < delay) 0 else (age - delay) // every + 1

# The value of a row: `value` after the dead zone of a stick and the modifiers.
shaped : Bindings.Row, { x : F32, y : F32 } -> { x : F32, y : F32 }
shaped = |r, value| {
	var $v = value
	# A stick (codes 248, 249) has a dead zone when the binding sets none.
	if (r.code == 248 or r.code == 249) and !r.mods.any(is_dead_zone) {
		$v = dead_zone($v, 0.15, 0.95)
	}
	for mod in r.mods {
		$v = match mod {
			DeadZone(inner, outer) => dead_zone($v, inner, outer)
			Curve(e) => {
				len = length($v.x, $v.y)
				if (len > 0) {
					k = len.pow(e) / len
					{ x: $v.x * k, y: $v.y * k }
				} else {
					$v
				}
			}
			Scale(kx, ky) => { x: $v.x * kx, y: $v.y * ky }
			Swap => { x: $v.y, y: $v.x }
		}
	}
	$v
}

is_dead_zone : Binding.Mod -> Bool
is_dead_zone = |mod|
	match mod {
		DeadZone(_, _) => True
		_ => False
	}

dead_zone : { x : F32, y : F32 }, F32, F32 -> { x : F32, y : F32 }
dead_zone = |v, inner, outer| {
	len = length(v.x, v.y)
	if len <= inner or len == 0 {
		{ x: 0, y: 0 }
	} else {
		k = (if (outer > inner) ((len - inner) / (outer - inner)).min(1) else 1) / len
		{ x: v.x * k, y: v.y * k }
	}
}

# The level of a two-axis action: the sum of the buttons, no longer than the longest of them, or
# the longest stick when that is longer. `buttons` is the place of x, y and the longest length.
level_of : List(F32), U64, U64 -> { x : F32, y : F32 }
level_of = |sum, buttons, sticks| {
	x = sum.get(buttons) ?? 0
	y = sum.get(buttons + 1) ?? 0
	longest = sum.get(buttons + 2) ?? 0
	len = length(x, y)
	k = if (len > longest and len > 0) longest / len else 1
	sx = sum.get(sticks) ?? 0
	sy = sum.get(sticks + 1) ?? 0
	if (sx * sx + sy * sy > (x * x + y * y) * k * k) { x: sx, y: sy } else { x: x * k, y: y * k }
}

square : List(F32), U64 -> F32
square = |sum, at| {
	x = sum.get(at) ?? 0
	y = sum.get(at + 1) ?? 0
	x * x + y * y
}

put : List(F32), U64, F32 -> List(F32)
put = |list, i, v| list.set(i, v) ?? []

bump : List(F32), U64, F32 -> List(F32)
bump = |list, i, v| list.update(i, |old| old + v) ?? []

put_u64 : List(U64), U64, U64 -> List(U64)
put_u64 = |list, i, v| list.set(i, v) ?? []

# The contexts that are on, from the highest modal one up.
live_layers : U64, U64 -> U64
live_layers = |on, modal| {
	m = on.bitwise_and(modal)
	if (m == 0) on else on.bitwise_and(0xFFFF_FFFF_FFFF_FFFF.U64.shl_wrap((63 - m.count_leading_zero_bits().to_u64()).to_u8_wrap()))
}

bit_of : U64 -> U64
bit_of = |i| if (i > 63) 0 else 1.U64.shl_wrap(i.to_u8_wrap())

with_values : Actions(a), Actions(a) -> Actions(a)
with_values = |masks, values| {
	var $out = masks
	var $i = 0.U64
	while $i < 8 {
		$out = $out.set_value($i, values.value_at($i))
		$i = $i + 1
	}
	$out
}

# ------------------------------------------------------------ tests

Act := [Move, Look, Zoom, Jump, Fire, Use, Off, Long, Quick, Combo, Twice, Nav].{
	index : Act -> U64
	index = |a|
		match a {
			Move => 0
			Look => 1
			Zoom => 2
			Jump => 8
			Fire => 9
			Use => 10
			Off => 11
			Long => 12
			Quick => 13
			Combo => 14
			Twice => 15
			Nav => 3
		}
}

# An input block as a test writes it: the words from 0. A word past the end reads 0.
Block := { words : List(U32) }.{
	more_word : Block, U64 -> U32
	more_word = |b, i| b.words.get(i) ?? 0
}

# A host that sends 37 words of `fixed` has 23 words of input, one with 200 has all.
short : U64
short = 23

full : U64
full = 186

zeros : U64 -> Block
zeros = |n| { words: List.repeat(0, n) }

# A word past the end of the host's block is not sent.
put_word : Block, U64, U32 -> Block
put_word = |b, i, v| { words: b.words.set(i, v) ?? b.words }

flag : Block, U64, U64 -> Block
flag = |b, i, bit| put_word(b, i, b.more_word(i).bitwise_or(1.U32.shl_wrap(bit.to_u8_wrap())))

real_word : Block, U64, F32 -> Block
real_word = |b, i, v| put_word(b, i, v.to_bits())

code_of : Source.Source -> U64
code_of = |s| Source.code(s)

# A key held.
held_key : Block, Source.Key -> Block
held_key = |b, k| flag(b, code_of(Key(k)) / 32, code_of(Key(k)) % 32)

# A key that went down since the last frame and is held.
press_key : Block, Source.Key -> Block
press_key = |b, k| flag(held_key(b, k), 8 + code_of(Key(k)) / 32, code_of(Key(k)) % 32)

# A key that went down and up within the frame.
tap_key : Block, Source.Key -> Block
tap_key = |b, k| {
	code = code_of(Key(k))
	flag(flag(b, 8 + code / 32, code % 32), 23 + code / 32, code % 32)
}

up_key : Block, Source.Key -> Block
up_key = |b, k| flag(b, 23 + code_of(Key(k)) / 32, code_of(Key(k)) % 32)

# A key released and pressed again within the frame.
again_key : Block, Source.Key -> Block
again_key = |b, k| up_key(press_key(b, k), k)

# A change of the list of changes.
change : Block, Source.Source, Bool, U64 -> Block
change = |b, source, down, age_ms| {
	n = b.more_word(152).to_u64()
	v = code_of(source).to_u32_wrap() + (if (down) 0x400 else 0) + (age_ms * 10).to_u32_wrap() * 8192
	put_word(put_word(b, 153 + n, v), 152, (n + 1).to_u32_wrap())
}

pad_on : Block, U64, U32 -> Block
pad_on = |b, p, family| put_word(b, 40 + 8 * p, 1 + family * 2)

pad_held : Block, U64, U64 -> Block
pad_held = |b, p, button| flag(b, 41 + 8 * p, button)

pad_press : Block, U64, U64 -> Block
pad_press = |b, p, button| flag(flag(b, 41 + 8 * p, button), 42 + 8 * p, button)

# A stick at (x, y) with y up, as the game reads it.
tilt : Block, U64, U64, F32, F32 -> Block
tilt = |b, p, side, x, y| {
	half = |v| (v * 32767).to_i32_wrap().to_u32_wrap().bitwise_and(0xFFFF)
	put_word(b, 44 + 8 * p + side, half(x) + half(0 - y) * 65536)
}

touch : Block, U64, U32, F32, F32, F32, F32 -> Block
touch = |b, i, bits, x, y, start_x, start_y| {
	at = 72 + 8 * i
	real_word(real_word(real_word(real_word(put_word(b, at, 256 + bits), at + 1, x), at + 2, y), at + 5, start_x), at + 6, start_y)
}

surface : Block -> Block
surface = |b| real_word(put_word(put_word(b, 32, 1000), 33, 500), 34, 2)

play : List(Binding(Act)) -> Context(Act)
play = |bindings| { name: "play", modal: False, bindings }

all_names : List((Str, Act))
all_names = [("Move", Move), ("Look", Look), ("Zoom", Zoom), ("Jump", Jump), ("Fire", Fire), ("Use", Use), ("Off", Off), ("Long", Long), ("Quick", Quick), ("Combo", Combo), ("Twice", Twice), ("Nav", Nav)]

keys_of : List(Binding(Act)) -> Bindings(Act)
keys_of = |bindings| map_of([play(bindings)])

# A map with the actions that these contexts bind.
map_of : List(Context(Act)) -> Bindings(Act)
map_of = |contexts| Bindings.new(all_names.keep_if(|(_, action)| contexts.any(|c| c.bindings.any(|b| b.parts().action.index() == action.index()))), contexts)

Frame : { mapper : Mapper(Act), first : Actions(Act), later : Actions(Act) }

start : Frame
start = { mapper: Mapper.new({}), first: Actions.none, later: Actions.none }

# Frames of 10 ms, each with its block.
step_on : Frame, Bindings(Act), Block -> Frame
step_on = |f, map, b| Mapper.eval(f.mapper, map, b, 10_000_000)

run : Bindings(Act), List(Block) -> Frame
run = |map, blocks| blocks.fold(start, |f, b| step_on(f, map, b))

idle : Block
idle = zeros(full)

simple : Bindings(Act)
simple = keys_of([
	Binding.on(Jump, Key(Space)),
	Binding.on(Jump, Pad(South)),
	Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
	Binding.on(Move, Stick(Left)),
	Binding.on(Look, MouseDelta),
])

# Press, hold, release.
expect {
	a = run(simple, [press_key(idle, Space)])
	a.first.pressed(Act.Jump) and a.first.down(Act.Jump) and a.later.down(Act.Jump) and !a.later.pressed(Act.Jump)
}

expect {
	a = run(simple, [press_key(idle, Space), held_key(idle, Space)])
	a.first.down(Act.Jump) and !a.first.pressed(Act.Jump) and !a.first.released(Act.Jump)
}

expect {
	a = run(simple, [press_key(idle, Space), up_key(idle, Space)])
	!a.first.down(Act.Jump) and a.first.released(Act.Jump) and !a.later.released(Act.Jump)
}

# A tap inside one frame: down, pressed and released in the first step only.
expect {
	a = run(simple, [tap_key(idle, Space)])
	a.first.down(Act.Jump) and a.first.pressed(Act.Jump) and a.first.released(Act.Jump) and !a.later.down(Act.Jump)
}

expect !run(simple, [tap_key(idle, Space), idle]).first.released(Act.Jump)

# A release and a new press between two frames is a release and a press.
expect {
	a = run(simple, [press_key(idle, Space), again_key(idle, Space)])
	a.first.pressed(Act.Jump) and a.first.released(Act.Jump) and a.first.down(Act.Jump) and a.later.down(Act.Jump)
}

# An arrival turn shows a level without its press edge. The press counts once, in the
# frame that has the edge, and a release once.
expect {
	arrival = run(simple, [held_key(idle, Space)])
	vsync = step_on(arrival, simple, press_key(idle, Space))
	up = step_on(vsync, simple, idle)
	after = step_on(up, simple, up_key(idle, Space))
	!arrival.first.pressed(Act.Jump) and vsync.first.pressed(Act.Jump) and !vsync.first.released(Act.Jump) and up.first.released(Act.Jump) and !after.first.released(Act.Jump)
}

# For an arrival turn: the levels, no edge and no motion.
expect {
	a = run(simple, [real_word(press_key(idle, Space), 18, 4)])
	k = a.mapper.kept()
	k.down(Act.Jump) and !k.pressed(Act.Jump) and k.axis2(Act.Look) == { x: 0, y: 0 }
}

# Two keys make a diagonal of length 1.
expect {
	v = run(simple, [held_key(held_key(idle, KeyW), KeyD)]).first.axis2(Act.Move)
	len = v.x * v.x + v.y * v.y
	len > 0.999 and len < 1.001 and v.x > 0.7 and v.y > 0.7
}

# Opposite keys cancel.
expect {
	a = run(simple, [press_key(press_key(idle, KeyA), KeyD)])
	a.first.axis2(Act.Move) == { x: 0, y: 0 } and !a.first.down(Act.Move) and !a.first.pressed(Act.Move)
}

# The longest of the keys and the stick wins.
expect {
	a = run(simple, [tilt(pad_on(held_key(idle, KeyD), 0, 0), 0, 0, 0, 0.4)])
	b = run(simple, [tilt(pad_on(idle, 0, 0), 0, 0, -1, 0)])
	a.first.axis2(Act.Move) == { x: 1, y: 0 } and b.first.axis2(Act.Move) == { x: -1, y: 0 } and b.later.axis2(Act.Move) == { x: -1, y: 0 }
}

# A stick wins over a shorter key.
expect {
	map2 = keys_of([Binding.on(Move, Key(KeyD)).scale(0.3), Binding.on(Move, Stick(Left))])
	run(map2, [tilt(pad_on(held_key(idle, KeyD), 0, 0), 0, 0, 0, 0.9)]).first.axis2(Act.Move).y > 0.8
}

# A stick pushed one way is on from 0.5 and off below 0.4.
expect {
	map2 = keys_of([Binding.on(Jump, StickTo(Left, Up))])
	at = |y| tilt(pad_on(idle, 0, 0), 0, 0, 0, y)
	on = run(map2, [at(0.6)])
	kept = step_on(on, map2, at(0.45))
	off = step_on(kept, map2, at(0.35))
	on.first.pressed(Act.Jump) and kept.first.down(Act.Jump) and !kept.first.pressed(Act.Jump) and off.first.released(Act.Jump) and !run(map2, [at(0.45)]).first.down(Act.Jump)
}

# A stick has a dead zone. A stick pushed up gives y up.
expect !run(simple, [tilt(idle, 0, 0, 0.1, 0.1)]).first.down(Act.Move)

expect run(simple, [tilt(idle, 0, 0, 0, 0.6)]).first.axis2(Act.Move).y > 0.5

# Mouse motion is motion, y up, in the first step only.
expect {
	a = run(simple, [real_word(real_word(idle, 18, 3), 19, 2)])
	a.first.axis2(Act.Look) == { x: 3, y: -2 } and a.first.motion2(Act.Look) == { x: 3, y: -2 } and a.later.axis2(Act.Look) == { x: 0, y: 0 } and !a.later.down(Act.Look)
}

# Each source type, over both block lengths.
sources : Bindings(Act)
sources = keys_of([
	Binding.on(Jump, Key(Space)),
	Binding.on(Fire, Button(Primary)),
	Binding.on(Look, MouseDelta),
	Binding.on(Use, Pad(North)),
	Binding.on(Off, Virtual(3)),
	Binding.on(Long, StickTo(Right, ToLeft)),
	Binding.on(Quick, Trigger(Right)),
	Binding.on(Combo, Notch(Down)),
	Binding.on(Move, Stick(Right)),
	Binding.on(Zoom, Wheel),
	Binding.on(Twice, Zoom),
	Binding.on(Nav, Gyro),
])

everything : U64 -> Block
everything = |n| {
	a = real_word(flag(flag(press_key(zeros(n), Space), 20, 0), 21, 0), 18, 1)
	b = flag(flag(pad_press(pad_on(a, 0, 0), 0, 3), 35, 3), 36, 3)
	c = put_word(tilt(b, 0, 1, -1, 0), 46, 0xFFFF0000)
	d = pad_press(c, 0, 7)
	e = put_word(d, 31, 1.U32 * 65536)
	f = real_word(e, 29, 100)
	real_word(real_word(f, 30, 0.5), 38, 0.25)
}

downs : U64 -> List(Bool)
downs = |n| {
	a = run(sources, [everything(n)]).first
	[a.down(Act.Jump), a.down(Act.Fire), a.down(Act.Look), a.down(Act.Use), a.down(Act.Off), a.down(Act.Long), a.down(Act.Quick), a.down(Act.Combo), a.down(Act.Move), a.down(Act.Zoom), a.down(Act.Twice), a.down(Act.Nav)]
}

expect downs(full) == List.repeat(Bool.True, 12)

expect downs(short) == [True, True, True, False, False, False, False, False, False, False, False, False]

expect {
	a = run(sources, [everything(full)]).first
	a.axis2(Act.Zoom) == { x: 0, y: -100 } and a.axis1(Act.Nav) == 0.25 and a.axis1(Act.Move) == -1
}

# A trigger on an axis action gives its analog value.
expect {
	half = put_word(pad_on(idle, 0, 0), 46, 0x7FFF)
	v = run(keys_of([Binding.on(Move, Trigger(Left))]), [half]).first.axis1(Act.Move)
	v > 0.49 and v < 0.51
}

# Areas: a press, a joystick, a look area and a swipe.
pads_map : Bindings(Act)
pads_map = keys_of([
	Binding.on(Fire, Area(0)),
	Binding.on(Move, Area(1)),
	Binding.on(Look, Area(2)),
	Binding.on(Use, Area(3)),
]).with_areas([
	{ x: 0.5, y: 0, width: 0.5, height: 0.5, kind: Press },
	{ x: 0, y: 0.5, width: 0.5, height: 0.5, kind: Joystick({ radius: 50, floating: True }) },
	{ x: 0.5, y: 0.5, width: 0.5, height: 0.5, kind: Look },
	{ x: 0, y: 0, width: 0.5, height: 0.5, kind: Swipe(Up) },
])

# The surface is 1000 by 500 device px with a scale of 2.
expect {
	a = run(pads_map, [touch(surface(idle), 0, 2, 600, 100, 600, 100)]).first
	a.pressed(Act.Fire) and a.down(Act.Fire) and !a.down(Act.Move)
}

# A joystick: the radius is 100 device px. It keeps its touch outside its area.
expect {
	a = run(pads_map, [touch(surface(idle), 0, 2, 100, 400, 100, 400), touch(surface(idle), 0, 0, 100, 0, 100, 400)]).first
	a.axis2(Act.Move) == { x: 0, y: 1 } and !a.down(Act.Look)
}

expect {
	b = real_word(touch(surface(idle), 3, 2, 700, 400, 700, 400), 72 + 8 * 3 + 3, 20)
	run(pads_map, [b]).first.axis2(Act.Look) == { x: 10, y: 0 }
}

expect {
	up = touch(surface(idle), 0, 4, 100, 10, 100, 200)
	canceled = touch(surface(idle), 0, 12, 100, 10, 100, 200)
	run(pads_map, [up]).first.pressed(Act.Use) and !run(pads_map, [canceled]).first.pressed(Act.Use)
}

expect {
	b = touch(surface(idle), 0, 2, 100, 450, 100, 400)
	Touch.view(pads_map.area_list(), 1, b) == Held({ base_x: 100, base_y: 400, knob_x: 100, knob_y: 450 }) and Touch.view(pads_map.area_list(), 0, b) == Idle
}

# The first finger also moves the pointer and holds the primary button. With areas only the area counts,
# and the device is the touch screen.
expect {
	finger = |b| real_word(flag(flag(touch(b, 0, 2, 600, 100, 600, 100), 20, 0), 21, 0), 18, 30)
	mouse = [Binding.on(Fire, Button(Primary)), Binding.on(Look, MouseDelta)]
	plain = run(keys_of(mouse), [finger(surface(idle))])
	with_areas = run(keys_of(mouse).with_areas([{ x: 0, y: 0, width: 1, height: 1, kind: Press }]), [finger(surface(idle))])
	plain.first.down(Act.Fire) and plain.first.axis2(Act.Look) == { x: 30, y: 0 } and plain.mapper.device() == Touch and !with_areas.first.down(Act.Fire) and with_areas.first.axis2(Act.Look) == { x: 0, y: 0 }
}

# A mouse counts when no finger is there.
expect {
	click = flag(flag(surface(idle), 20, 0), 21, 0)
	a = run(keys_of([Binding.on(Fire, Button(Primary))]).with_areas([{ x: 0, y: 0, width: 1, height: 1, kind: Press }]), [touch(surface(idle), 0, 4, 600, 100, 600, 100), click])
	a.first.pressed(Act.Fire) and a.mapper.device() == KeyboardMouse
}

# Triggers.
triggers : Bindings(Act)
triggers = keys_of([
	Binding.on(Fire, Key(KeyF)).pressed(),
	Binding.on(Use, Key(KeyE)).released(),
	Binding.on(Long, Key(KeyH)).hold(30),
	Binding.on(Quick, Key(KeyT)).tap(30),
	Binding.on(Twice, Key(KeyR)).double_tap(30),
	Binding.on(Nav, Key(ArrowDown)).repeat(30, 20),
])

expect {
	a = run(triggers, [press_key(idle, KeyF)])
	a.first.pressed(Act.Fire) and !a.later.down(Act.Fire) and !step_on(a, triggers, held_key(idle, KeyF)).first.down(Act.Fire)
}

expect !run(triggers, [press_key(idle, KeyE)]).first.down(Act.Use) and run(triggers, [press_key(idle, KeyE), up_key(idle, KeyE)]).first.pressed(Act.Use)

expect run(triggers, [tap_key(idle, KeyE)]).first.pressed(Act.Use)

# A `released` binding fires once, also when the edge comes a frame after the level went.
expect {
	gone = run(triggers, [press_key(idle, KeyE), idle])
	late = step_on(gone, triggers, up_key(idle, KeyE))
	gone.first.pressed(Act.Use) and !late.first.down(Act.Use)
}

# Hold: from 30 ms on, three frames after the press.
expect {
	two = run(triggers, [press_key(idle, KeyH), held_key(idle, KeyH), held_key(idle, KeyH)])
	three = step_on(two, triggers, held_key(idle, KeyH))
	four = step_on(three, triggers, held_key(idle, KeyH))
	!two.first.down(Act.Long) and three.first.pressed(Act.Long) and three.later.down(Act.Long) and four.first.down(Act.Long) and !four.first.pressed(Act.Long) and four.mapper.held_ns(Act.Long) == 40_000_000
}

# The age of a press counts from its change, not from the frame.
expect {
	late = change(press_key(idle, KeyH), Key(KeyH), True, 25)
	run(triggers, [late, held_key(idle, KeyH)]).first.down(Act.Long)
}

expect run(triggers, [press_key(idle, KeyT), up_key(idle, KeyT)]).first.pressed(Act.Quick)

expect !run(triggers, [press_key(idle, KeyT), held_key(idle, KeyT), held_key(idle, KeyT), held_key(idle, KeyT), up_key(idle, KeyT)]).first.down(Act.Quick)

# A press and a release 40 ms apart in one slow frame are no tap. 20 ms apart they are.
expect {
	long = change(change(tap_key(idle, KeyT), Key(KeyT), True, 45), Key(KeyT), False, 5)
	brief = change(change(tap_key(idle, KeyT), Key(KeyT), True, 25), Key(KeyT), False, 5)
	!run(triggers, [long]).first.down(Act.Quick) and run(triggers, [brief]).first.down(Act.Quick)
}

expect {
	once = run(triggers, [tap_key(idle, KeyR)])
	twice = step_on(once, triggers, tap_key(idle, KeyR))
	slow = run(triggers, [tap_key(idle, KeyR), idle, idle, idle, tap_key(idle, KeyR)])
	!once.first.down(Act.Twice) and twice.first.pressed(Act.Twice) and !slow.first.down(Act.Twice)
}

# Repeat: at the press, after 30 ms, then each 20 ms.
repeated : (Frame, List(Bool)), U64 -> (Frame, List(Bool))
repeated = |(f, seen), _| {
	next = step_on(f, triggers, held_key(idle, ArrowDown))
	(next, seen.append(next.first.pressed(Act.Nav)))
}

expect {
	(last, seen) = [1, 2, 3, 4, 5, 6, 7, 8].fold((run(triggers, [press_key(idle, ArrowDown)]), [True]), repeated)
	seen == [True, False, False, True, False, True, False, True, False] and last.first.down(Act.Nav)
}

# A chord takes its source from the single key. A `while_down` takes none.
chords : Bindings(Act)
chords = keys_of([
	Binding.on(Use, Key(KeyS)),
	Binding.on(Off, Key(KeyS)).and_held(Key(ShiftLeft)),
	Binding.on(Combo, Key(KeyK)).while_down(Act.Jump),
	Binding.on(Jump, Key(Space)),
	Binding.on(Fire, Key(KeyK)),
])

expect {
	a = run(chords, [press_key(held_key(idle, ShiftLeft), KeyS)]).first
	b = run(chords, [press_key(idle, KeyS)]).first
	a.down(Act.Off) and a.pressed(Act.Off) and !a.down(Act.Use) and b.down(Act.Use) and !b.down(Act.Off)
}

expect {
	alone = run(chords, [press_key(idle, KeyK)]).first
	both = run(chords, [press_key(press_key(idle, Space), KeyK)]).first
	!alone.down(Act.Combo) and alone.down(Act.Fire) and both.down(Act.Combo) and both.down(Act.Fire) and both.down(Act.Jump)
}

# Contexts: the higher takes the source, a modal one hides the rest.
layered : Bindings(Act)
layered = map_of([
	play([Binding.on(Jump, Key(Space)), Binding.on(Fire, Key(KeyF)), Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) })]),
	{ name: "over", modal: False, bindings: [Binding.on(Use, Key(Space))] },
	{ name: "menu", modal: True, bindings: [Binding.on(Off, Key(Space)).pressed()] },
])

switched : Frame, Str, Bool -> Frame
switched = |f, name, yes| { ..f, mapper: f.mapper.turn_on(layered.layer(name), yes) }

expect {
	a = step_on(switched(start, "over", True), layered, press_key(press_key(idle, Space), KeyF)).first
	a.down(Act.Use) and !a.down(Act.Jump) and a.down(Act.Fire)
}

expect {
	a = step_on(switched(start, "menu", True), layered, press_key(press_key(idle, Space), KeyF)).first
	a.pressed(Act.Off) and !a.down(Act.Jump) and !a.down(Act.Fire)
}

# The key that closes a menu does not make the player jump until it was released.
expect {
	menu = step_on(switched(start, "menu", True), layered, press_key(idle, Space))
	closed = step_on(switched(menu, "menu", False), layered, held_key(idle, Space))
	still = step_on(closed, layered, held_key(idle, Space))
	released = step_on(still, layered, up_key(idle, Space))
	anew = step_on(released, layered, press_key(idle, Space))
	!closed.first.down(Act.Jump) and !still.first.down(Act.Jump) and !released.first.down(Act.Jump) and anew.first.pressed(Act.Jump)
}

# A held key that the menu does not bind goes on after it.
expect {
	a = step_on(start, layered, press_key(idle, KeyW))
	b = step_on(switched(a, "menu", True), layered, held_key(idle, KeyW))
	c = step_on(switched(b, "menu", False), layered, held_key(idle, KeyW))
	!b.first.down(Act.Move) and b.first.released(Act.Move) and c.first.down(Act.Move)
}

# Confirm is South, and East on a Nintendo pad.
expect {
	map = keys_of([Binding.on(Jump, Pad(Confirm)), Binding.on(Use, Pad(Cancel))])
	xbox = run(map, [pad_press(pad_on(idle, 0, 0), 0, 0)]).first
	nintendo = run(map, [pad_press(pad_on(idle, 0, 2), 0, 0)]).first
	xbox.down(Act.Jump) and !xbox.down(Act.Use) and nintendo.down(Act.Use) and !nintendo.down(Act.Jump)
}

# A seat reads its own gamepad alone.
expect {
	second = { ..start, mapper: start.mapper.seat(Seat.pad(1)) }
	a = step_on(second, simple, press_key(pad_press(pad_on(idle, 0, 0), 0, 0), Space))
	b = step_on(second, simple, pad_press(pad_on(idle, 1, 0), 1, 0))
	!a.first.down(Act.Jump) and b.first.pressed(Act.Jump) and b.mapper.device() == Gamepad(1, Xbox)
}

expect Seat.joining(pad_press(idle, 1, 9), 1) == Ok(1) and Seat.joining(pad_press(idle, 1, 9), 2) == Err(NoOne)

# A phone starts with touch. A connected gamepad takes over at its first press, not before, and
# after a key the phone does not take the device back. A machine without the fact starts with keys.
expect {
	phone = put_word(idle, 22, 4)
	a = run(simple, [phone])
	b = step_on(a, simple, pad_on(phone, 0, 1))
	c = step_on(b, simple, pad_press(pad_on(phone, 0, 1), 0, 0))
	d = step_on(c, simple, press_key(phone, KeyW))
	e = step_on(d, simple, phone)
	a.mapper.device() == Touch and b.mapper.device() == Touch and c.mapper.device() == Gamepad(0, PlayStation) and d.mapper.device() == KeyboardMouse and e.mapper.device() == KeyboardMouse
}

# A key in the first frame of a phone wins, and a frame of no time does not start again.
expect {
	a = run(simple, [press_key(put_word(idle, 22, 4), KeyW)])
	b = step_on(a, simple, put_word(idle, 22, 4))
	a.mapper.device() == KeyboardMouse and b.mapper.device() == KeyboardMouse and run(simple, [idle]).mapper.device() == KeyboardMouse
}

# The device used last, and a gamepad that goes away.
expect {
	a = run(simple, [pad_press(pad_on(idle, 0, 1), 0, 0)])
	b = step_on(a, simple, press_key(pad_on(idle, 0, 1), KeyW))
	c = step_on(b, simple, idle)
	a.mapper.device() == Gamepad(0, PlayStation) and b.mapper.device() == KeyboardMouse and !b.mapper.pads_lost() and c.mapper.pads_lost()
}

# Listening: no actions, the first press is heard, and it counts again after its release.
expect {
	a = step_on({ ..start, mapper: start.mapper.listen(AnyDevice) }, simple, idle)
	b = step_on(a, simple, press_key(idle, Space))
	c = step_on(b, simple, held_key(idle, Space))
	d = step_on(c, simple, press_key(idle, Space))
	a.mapper.listening() and b.mapper.heard() == Key(Space) and !b.mapper.listening() and !b.first.down(Act.Jump) and !c.first.down(Act.Jump) and d.first.pressed(Act.Jump)
}

expect step_on({ ..start, mapper: start.mapper.listen(Pads) }, simple, pad_press(press_key(idle, Space), 2, 3)).mapper.heard() == Pad(North)

expect step_on({ ..start, mapper: start.mapper.listen(Keyboard) }, simple, pad_press(flag(idle, 21, 2), 2, 3)).mapper.heard() == Button(Middle)

# A toggled action is down from one press to the next.
expect {
	a = step_on({ ..start, mapper: start.mapper.toggle(Act.Jump, True) }, simple, press_key(idle, Space))
	b = step_on(a, simple, up_key(idle, Space))
	c = step_on(b, simple, press_key(idle, Space))
	a.first.pressed(Act.Jump) and b.first.down(Act.Jump) and !b.first.released(Act.Jump) and !c.first.down(Act.Jump) and c.first.released(Act.Jump)
}

# Sensitivity scales and inverts.
expect {
	m = start.mapper.sensitivity(Act.Look, { x: 2, y: -1 })
	step_on({ ..start, mapper: m }, simple, real_word(real_word(idle, 18, 3), 19, 2)).first.axis2(Act.Look) == { x: 6, y: 2 }
}

# A rate turns a level into motion: the same turn at 30 and at 144 frames per second.
expect {
	map = keys_of([Binding.on(Look, Key(KeyD)).rate(3)])
	turn = |frames, gap| {
		var $f = start
		var $sum = 0.F32
		var $i = 0.U64
		while $i < frames {
			$f = Mapper.eval($f.mapper, map, held_key(idle, KeyD), gap)
			$sum = $sum + $f.first.motion2(Act.Look).x
			$i = $i + 1
		}
		$sum
	}
	slow = turn(30, 33_333_333)
	fast = turn(144, 6_944_444)
	slow > 2.99 and slow < 3.01 and fast > 2.99 and fast < 3.01
}

# A stick with a rate gives motion, by the time of the frame.
expect {
	map = keys_of([Binding.on(Look, Stick(Right)).rate(3)])
	a = run(map, [tilt(pad_on(idle, 0, 0), 0, 1, 1, 0)]).first.motion2(Act.Look)
	a.x > 0.0299 and a.x < 0.0301
}

# Modifiers run in call order.
expect {
	row = keys_of([Binding.on(Move, Key(KeyA)).scale(3).swap().scale2(1, -1)]).row_list()
	row.map(|r| shaped(r, { x: r.x, y: r.y })) == [{ x: 0, y: -3 }]
}

expect dead_zone({ x: 0.15, y: 0.15 }, 0.2, 1).x > 0 and dead_zone({ x: 0.6, y: 0 }, 0.2, 1).x > 0.49 and dead_zone({ x: 0.96, y: 0 }, 0.2, 0.95) == { x: 1, y: 0 }

# A frame with no step: the merge of two frames keeps the press and the motion.
expect {
	k = run(simple, [real_word(tap_key(idle, Space), 18, 1)])
	n = step_on(k, simple, real_word(idle, 18, 2))
	m = Actions.merge(k.first, n.first)
	m.pressed(Act.Jump) and m.released(Act.Jump) and m.down(Act.Jump) and m.axis2(Act.Look) == { x: 3, y: 0 }
}

# ------------------------------------------------------------ the shared input block

# `input_block.txt` is a copy of tests/unit/input_block.txt of roc-boink, where core reads the
# same block. Its `word` lines are the input block, its `source` lines what `input` gives.
import "input_block.txt" as shared_block : Str

Shared := [A(U64)].{
	index : Shared -> U64
	index = |A(n)| n
}

shared_rows : List(List(Str))
shared_rows = shared_block.split_on("\n").map(|line| line.split_on("\t"))

# The input block is words 14 to 199 of the words that the file gives.
shared_words : Block
shared_words = shared_rows.fold(
	zeros(full),
	|b, row|
		match row {
			["word", i, value, _] => {
				n = U64.from_str(i) ?? 0
				if (n < 14) b else put_word(b, n - 14, shared_hex(value))
			}
			_ => b
		},
)

shared_hex : Str -> U32
shared_hex = |s| s.to_utf8().drop_first(2).fold(0.U32, |n, d| n * 16 + (if (d >= 65) d - 55 else d - 48).to_u32())

# The frame before: KeyW, Primary, Secondary, virtual 5, East and R2 of gamepad 0, North of
# gamepad 2.
shared_before : Block
shared_before = [(0, 0x400000), (20, 3), (35, 32), (40, 0x70013), (41, 0x82), (56, 0x10005), (57, 8)].fold(zeros(full), |b, (i, w)| put_word(b, i, w))

shared_digital : List((Str, Source.Source))
shared_digital = [
	("Key KeyW", Key(KeyW)),
	("Key KeyE", Key(KeyE)),
	("Key F13", Key(F13)),
	("Button Primary", Button(Primary)),
	("Button Forward", Button(Forward)),
	("Button Secondary", Button(Secondary)),
	("Virtual 3", Virtual(3)),
	("Virtual 5", Virtual(5)),
	("Pad South", Pad(South)),
	("Pad East", Pad(East)),
	("Pad R2", Pad(R2)),
	("Pad North", Pad(North)),
	("StickTo Left Up", StickTo(Left, Up)),
	("StickTo Left ToRight", StickTo(Left, ToRight)),
	("StickTo Right Down", StickTo(Right, Down)),
	("Notch Up", Notch(Up)),
	("Notch ToRight", Notch(ToRight)),
	("Notch Down", Notch(Down)),
]

# The action of each `source` line. The first four hold two axes.
shared_names : List((Str, Shared))
shared_names = shared_digital
	.map_with_index(|(name, _), i| (name, Shared.A(20 + i)))
	.concat([("Tap KeyE 4 ms", A(50)), ("Tap KeyE 6 ms", A(51)), ("MouseDelta", A(0)), ("Wheel", A(1)), ("Stick Left without dead zone", A(2)), ("Stick Right without dead zone", A(3))])

shared_map : Bindings(Shared)
shared_map = Bindings.new(
	shared_names,
	[
		{
			name: "play",
			modal: False,
			bindings: shared_digital.map_with_index(|(_, source), i| Binding.on(Shared.A(20 + i), source)).concat([
				Binding.on(A(50), Key(KeyE)).tap(4),
				Binding.on(A(51), Key(KeyE)).tap(6),
				Binding.on(A(0), MouseDelta),
				Binding.on(A(1), Wheel),
				Binding.on(A(2), Stick(Left)).dead_zone(0, 1),
				Binding.on(A(3), Stick(Right)).dead_zone(0, 1),
			]),
		},
	],
)

hundredths : F32 -> Str
hundredths = |x| Str.inspect((x * 100 + (if (x < 0) -0.5 else 0.5)).to_i32_wrap().to_f32() / 100)

# The `source` lines that one frame of 16 ms with the block gives.
shared_read : {} -> List(List(Str))
shared_read = |{}| {
	one = Mapper.eval(Mapper.new({}), shared_map, shared_before, 16_000_000)
	out = Mapper.eval(one.mapper, shared_map, shared_words, 16_000_000)
	lines = shared_names.map(
		|(name, action)| {
			value = if action.index() < 4 {
				v = out.first.axis2(action)
				"${hundredths(v.x)} ${hundredths(v.y)}"
			} else {
				set = [(out.later.down(action), "down"), (out.first.pressed(action), "pressed"), (out.first.released(action), "released")].keep_if(|(on, _)| on).map(|(_, s)| s)
				if (set == []) "-" else Str.join_with(set, " ")
			}
			[name, value]
		},
	)
	lines.append(["device", device_line(out.mapper.device())])
}

device_line : Mapper.Device -> Str
device_line = |device|
	match device {
		Gamepad(pad, family) => "gamepad ${pad.to_str()} ${Str.inspect(family)}"
		_ => "other"
	}

expect shared_read({}) == shared_rows.keep_oks(
	|row|
		match row {
			["source", name, value] => Ok([name, value])
			_ => Err(NoRow)
		},
)
