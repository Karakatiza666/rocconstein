## What a fixed step reads: the state of each action of the game, as scalars (no list, so a
## value costs no allocation). `a` is the game's action union. `a.index : a -> U64` gives each
## action its place, below 64. An action with an index below 8 can also hold a value on two
## axes, with y up.
##
## `down` is a level and is the same in every step of a frame. `pressed`, `released` and
## motion are there in the first step only. `merge` keeps them over a frame that runs no step
## (it is the `merge` of the game spec).
##
## The field `of` is always `Any`. It uses `a`, because `--opt=speed` can crash on a type
## parameter that its type does not use (roc-lang/roc#14731).
##
## ```roc
## step = |e, c| if (c.input.pressed(Jump)) jump(e) else move(e, c.input.axis2(Move))
## ```
Actions(a) :: { of : [Any, One(a)], down_bits : U64, pressed_bits : U64, released_bits : U64, axes : Axes }.{

	## The value of an action: the sum of its bindings, and the part of it that is motion.
	Value : { x : F32, y : F32, mx : F32, my : F32 }

	## No action down.
	none : Actions(a)
	none = { of: Any, down_bits: 0, pressed_bits: 0, released_bits: 0, axes: no_axes }

	## Whether the action is down.
	down : Actions(a), a -> Bool where [a.index : a -> U64]
	down = |s, action| has_bit(s.down_bits, action.index())

	## Whether the action went down since the last frame.
	pressed : Actions(a), a -> Bool where [a.index : a -> U64]
	pressed = |s, action| has_bit(s.pressed_bits, action.index())

	## Whether the action went up since the last frame.
	released : Actions(a), a -> Bool where [a.index : a -> U64]
	released = |s, action| has_bit(s.released_bits, action.index())

	## The x value of an action with an index below 8. 0 for the others.
	axis1 : Actions(a), a -> F32 where [a.index : a -> U64]
	axis1 = |s, action| slot(s.axes, action.index()).x

	## The two axes of an action with an index below 8.
	axis2 : Actions(a), a -> { x : F32, y : F32 } where [a.index : a -> U64]
	axis2 = |s, action| {
		v = slot(s.axes, action.index())
		{ x: v.x, y: v.y }
	}

	## The part of the value that does not repeat in a later step of the frame: a mouse, a wheel, a
	## stick with a rate. Read a look action with it.
	motion2 : Actions(a), a -> { x : F32, y : F32 } where [a.index : a -> U64]
	motion2 = |s, action| {
		v = slot(s.axes, action.index())
		{ x: v.mx, y: v.my }
	}

	## The value by index, with its motion part.
	value_at : Actions(a), U64 -> Actions.Value
	value_at = |s, i| slot(s.axes, i)

	## Set the value of index `i`. An index of 8 or above has none.
	set_value : Actions(a), U64, Actions.Value -> Actions(a)
	set_value = |s, i, v| { ..s, axes: set_slot(s.axes, i, v) }

	## Make from the three masks (bit i is the action of index i). The values start at 0.
	of_masks : { down : U64, pressed : U64, released : U64 } -> Actions(a)
	of_masks = |m| { of: Any, down_bits: m.down, pressed_bits: m.pressed, released_bits: m.released, axes: no_axes }

	down_mask : Actions(a) -> U64
	down_mask = |s| s.down_bits

	pressed_mask : Actions(a) -> U64
	pressed_mask = |s| s.pressed_bits

	## The view of the later steps of a frame: the levels, no edges and no motion. `held` is the
	## mask of the actions that stay down.
	later : Actions(a), U64 -> Actions(a)
	later = |s, held| { of: Any, down_bits: held, pressed_bits: 0, released_bits: 0, axes: map_slots(s.axes, |v| { x: v.x - v.mx, y: v.y - v.my, mx: 0, my: 0 }) }

	## Append `next` as a change from `prev`, for a replay or a packet: 1 byte for an unchanged
	## step. No bit of a value is lost. A multiple of 1/1024 up to 31.99 takes 2 bytes, others 4.
	##
	## The record: flags (1: the down mask differs, 2: a pressed mask follows, 4: a released mask,
	## 8: values differ), the masks as LEB128, then a byte with a bit per value that differs, and
	## for each a byte with 2 bits per part (x, y, mx, my: 0 as `prev`, 1 zero, 2 as I16 of
	## 1/1024, 3 the F32 bits), then the parts.
	write : List(U8), Actions(a), Actions(a) -> List(U8)
	write = |out, prev, next| {
		var $slots = 0.U8
		var $i = 0.U64
		while $i < 8 {
			if !same(slot(prev.axes, $i), slot(next.axes, $i)) {
				$slots = $slots.bitwise_or(1.U8.shl_wrap($i.to_u8_wrap()))
			}
			$i = $i + 1
		}
		flags = (if (next.down_bits != prev.down_bits) 1.U8 else 0)
			+ (if (next.pressed_bits != 0) 2 else 0)
			+ (if (next.released_bits != 0) 4 else 0)
			+ (if ($slots != 0) 8 else 0)
		var $out = out.append(flags)
		if flags.bitwise_and(1) != 0 {
			$out = write_mask($out, next.down_bits)
		}
		if next.pressed_bits != 0 {
			$out = write_mask($out, next.pressed_bits)
		}
		if next.released_bits != 0 {
			$out = write_mask($out, next.released_bits)
		}
		if $slots != 0 {
			$out = $out.append($slots)
			var $s = 0.U64
			while $s < 8 {
				if $slots.shr_zf_wrap($s.to_u8_wrap()).bitwise_and(1) == 1 {
					old = slot(prev.axes, $s)
					new = slot(next.axes, $s)
					x = tag_of(old.x, new.x)
					y = tag_of(old.y, new.y)
					mx = tag_of(old.mx, new.mx)
					my = tag_of(old.my, new.my)
					$out = $out.append(x + 4 * y + 16 * mx + 64 * my)
					$out = write_part($out, x, new.x)
					$out = write_part($out, y, new.y)
					$out = write_part($out, mx, new.mx)
					$out = write_part($out, my, new.my)
				}
				$s = $s + 1
			}
		}
		$out
	}

	## Read the record at byte `at`, as a change from `prev`.
	read : List(U8), U64, Actions(a) -> Try({ actions : Actions(a), at : U64 }, [BadRecord])
	read = |bytes, at, prev| {
		flags = byte(bytes, at)?
		if flags > 15 {
			return Err(BadRecord)
		}
		var $at = at + 1
		var $down = prev.down_bits
		var $pressed = 0.U64
		var $released = 0.U64
		var $axes = prev.axes
		if flags.bitwise_and(1) != 0 {
			(mask, next) = read_mask(bytes, $at)?
			$down = mask
			$at = next
		}
		if flags.bitwise_and(2) != 0 {
			(mask, next) = read_mask(bytes, $at)?
			$pressed = mask
			$at = next
		}
		if flags.bitwise_and(4) != 0 {
			(mask, next) = read_mask(bytes, $at)?
			$released = mask
			$at = next
		}
		if flags.bitwise_and(8) != 0 {
			slots = byte(bytes, $at)?
			$at = $at + 1
			var $s = 0.U64
			while $s < 8 {
				if slots.shr_zf_wrap($s.to_u8_wrap()).bitwise_and(1) == 1 {
					tags = byte(bytes, $at)?
					old = slot($axes, $s)
					(x, after_x) = read_part(bytes, $at + 1, tags.bitwise_and(3), old.x)?
					(y, after_y) = read_part(bytes, after_x, tags.shr_zf_wrap(2).bitwise_and(3), old.y)?
					(mx, after_mx) = read_part(bytes, after_y, tags.shr_zf_wrap(4).bitwise_and(3), old.mx)?
					(my, after_my) = read_part(bytes, after_mx, tags.shr_zf_wrap(6), old.my)?
					$axes = set_slot($axes, $s, { x, y, mx, my })
					$at = after_my
				}
				$s = $s + 1
			}
		}
		Ok({ actions: { of: Any, down_bits: $down, pressed_bits: $pressed, released_bits: $released, axes: $axes }, at: $at })
	}

	## Join the view of a frame that ran no step (`kept`) with the next one, so that no press, no
	## release and no motion is lost.
	merge : Actions(a), Actions(a) -> Actions(a)
	merge = |kept, next| {
		var $axes = next.axes
		var $i = 0.U64
		while $i < 8 {
			old = slot(kept.axes, $i)
			new = slot(next.axes, $i)
			# The level of the next frame. A tap of the kept frame shows if the next has none.
			tap = has_bit(kept.pressed_bits, $i) and !has_bit(next.down_bits, $i)
			level_x = if (tap) old.x - old.mx else new.x - new.mx
			level_y = if (tap) old.y - old.my else new.y - new.my
			mx = old.mx + new.mx
			my = old.my + new.my
			$axes = set_slot($axes, $i, { x: level_x + mx, y: level_y + my, mx, my })
			$i = $i + 1
		}
		{
			of: Any,
			down_bits: next.down_bits.bitwise_or(kept.pressed_bits),
			pressed_bits: kept.pressed_bits.bitwise_or(next.pressed_bits),
			released_bits: kept.released_bits.bitwise_or(next.released_bits),
			axes: $axes,
		}
	}
}

Axes : { s0 : Actions.Value, s1 : Actions.Value, s2 : Actions.Value, s3 : Actions.Value, s4 : Actions.Value, s5 : Actions.Value, s6 : Actions.Value, s7 : Actions.Value }

zero : Actions.Value
zero = { x: 0, y: 0, mx: 0, my: 0 }

no_axes : Axes
no_axes = { s0: zero, s1: zero, s2: zero, s3: zero, s4: zero, s5: zero, s6: zero, s7: zero }

has_bit : U64, U64 -> Bool
has_bit = |mask, i| i < 64 and mask.shr_zf_wrap(i.to_u8_wrap()).bitwise_and(1) == 1

slot : Axes, U64 -> Actions.Value
slot = |a, i|
	match i {
		0 => a.s0
		1 => a.s1
		2 => a.s2
		3 => a.s3
		4 => a.s4
		5 => a.s5
		6 => a.s6
		7 => a.s7
		_ => zero
	}

set_slot : Axes, U64, Actions.Value -> Axes
set_slot = |a, i, v|
	match i {
		0 => { ..a, s0: v }
		1 => { ..a, s1: v }
		2 => { ..a, s2: v }
		3 => { ..a, s3: v }
		4 => { ..a, s4: v }
		5 => { ..a, s5: v }
		6 => { ..a, s6: v }
		7 => { ..a, s7: v }
		_ => a
	}

map_slots : Axes, (Actions.Value -> Actions.Value) -> Axes
map_slots = |a, f| { s0: f(a.s0), s1: f(a.s1), s2: f(a.s2), s3: f(a.s3), s4: f(a.s4), s5: f(a.s5), s6: f(a.s6), s7: f(a.s7) }

same : Actions.Value, Actions.Value -> Bool
same = |a, b| a.x.to_bits() == b.x.to_bits() and a.y.to_bits() == b.y.to_bits() and a.mx.to_bits() == b.mx.to_bits() and a.my.to_bits() == b.my.to_bits()

tag_of : F32, F32 -> U8
tag_of = |old, new| {
	k = new * 1024
	if new.to_bits() == old.to_bits() {
		0
	} else if new.to_bits() == 0 {
		1
	} else if k >= -32768 and k <= 32767 and new != 0 and k.to_i32_wrap().to_f32() / 1024 == new {
		2
	} else {
		3
	}
}

write_part : List(U8), U8, F32 -> List(U8)
write_part = |out, tag, v|
	match tag {
		2 => {
			u = (v * 1024).to_i32_wrap().to_u32_wrap()
			out.append(u.to_u8_wrap()).append(u.shr_zf_wrap(8).to_u8_wrap())
		}
		3 => {
			u = v.to_bits()
			out.append(u.to_u8_wrap()).append(u.shr_zf_wrap(8).to_u8_wrap()).append(u.shr_zf_wrap(16).to_u8_wrap()).append(u.shr_zf_wrap(24).to_u8_wrap())
		}
		_ => out
	}

read_part : List(U8), U64, U8, F32 -> Try((F32, U64), [BadRecord])
read_part = |bytes, at, tag, old|
	match tag {
		0 => Ok((old, at))
		1 => Ok((0, at))
		2 => {
			u = byte(bytes, at)?.to_u32() + byte(bytes, at + 1)?.to_u32() * 256
			v = if (u >= 32768) 0 - (65536 - u).to_f32() else u.to_f32()
			Ok((v / 1024, at + 2))
		}
		_ => {
			u = byte(bytes, at)?.to_u32() + byte(bytes, at + 1)?.to_u32() * 256 + byte(bytes, at + 2)?.to_u32() * 65536 + byte(bytes, at + 3)?.to_u32() * 16777216
			Ok((F32.from_bits(u), at + 4))
		}
	}

byte : List(U8), U64 -> Try(U8, [BadRecord])
byte = |bytes, at|
	match bytes.get(at) {
		Ok(b) => Ok(b)
		Err(_) => Err(BadRecord)
	}

write_mask : List(U8), U64 -> List(U8)
write_mask = |out, mask| {
	var $out = out
	var $rest = mask
	while $rest > 127 {
		$out = $out.append($rest.to_u8_wrap().bitwise_or(128))
		$rest = $rest.shr_zf_wrap(7)
	}
	$out.append($rest.to_u8_wrap())
}

read_mask : List(U8), U64 -> Try((U64, U64), [BadRecord])
read_mask = |bytes, at| {
	var $mask = 0.U64
	var $at = at
	var $shift = 0.U8
	while True {
		b = byte(bytes, $at)?
		if $shift > 63 or ($shift == 63 and b > 1) {
			return Err(BadRecord)
		}
		$mask = $mask.bitwise_or(b.bitwise_and(127).to_u64().shl_wrap($shift))
		$at = $at + 1
		if b < 128 {
			break
		}
		$shift = $shift + 7
	}
	Ok(($mask, $at))
}

# ------------------------------------------------------------ tests

Act := [Move, Look, Jump, Far].{
	index : Act -> U64
	index = |a|
		match a {
			Move => 0
			Look => 7
			Jump => 8
			Far => 63
		}
}

acts : U64, U64, U64 -> Actions(Act)
acts = |d, p, r| Actions.of_masks({ down: d, pressed: p, released: r })

# Bits by index, the last one is 63.
expect {
	a = acts(0x8000_0000_0000_0100, 0x100, 0x8000_0000_0000_0000)
	a.down(Jump) and a.down(Far) and !a.down(Move) and a.pressed(Jump) and !a.pressed(Far) and a.released(Far) and !a.released(Jump)
}

# Indices 0 and 7 hold values, 8 does not.
expect {
	a = acts(0, 0, 0).set_value(0, { x: 1, y: 2, mx: 0, my: 0 }).set_value(7, { x: 3, y: 4, mx: 0, my: 0 }).set_value(8, { x: 9, y: 9, mx: 0, my: 0 })
	a.axis1(Move) == 1 and a.axis2(Move) == { x: 1, y: 2 } and a.axis2(Look) == { x: 3, y: 4 } and a.axis1(Jump) == 0
}

# The later view keeps the levels and drops edges and motion.
expect {
	a = acts(0x100, 0x100, 0x100).set_value(7, { x: 5, y: 6, mx: 4, my: 6 }).later(0x100)
	a.down(Jump) and !a.pressed(Jump) and !a.released(Jump) and a.axis2(Look) == { x: 1, y: 0 }
}

# A tap in a frame with no step: pressed, down and released reach the next step.
expect {
	m = Actions.merge(acts(0x100, 0x100, 0x100), acts(0, 0, 0))
	m.down(Jump) and m.pressed(Jump) and m.released(Jump)
}

# A press held into the next frame stays pressed, once.
expect {
	m = Actions.merge(acts(0x100, 0x100, 0), acts(0x100, 0, 0))
	m.down(Jump) and m.pressed(Jump) and !m.released(Jump)
}

# A release in the frame with no step is kept. The action is up.
expect {
	m = Actions.merge(acts(0, 0, 0x100), acts(0, 0, 0))
	!m.down(Jump) and m.released(Jump) and !m.pressed(Jump)
}

# A level of the kept frame alone does not stay down.
expect !Actions.merge(acts(0x100, 0, 0), acts(0, 0, 0)).down(Jump)

# Motion adds up. The level is the next frame's.
expect {
	kept = acts(1, 0, 0).set_value(0, { x: 3, y: 1, mx: 2, my: 1 })
	next = acts(1, 0, 0).set_value(0, { x: 5, y: 2, mx: 4, my: 2 })
	m = Actions.merge(kept, next)
	m.axis2(Move) == { x: 7, y: 3 } and m.later(1).axis2(Move) == { x: 1, y: 0 }
}

# The value of a tap of the kept frame shows. A held next value wins over it.
expect {
	tap = acts(1, 1, 1).set_value(0, { x: 1, y: 0, mx: 0, my: 0 })
	held = acts(1, 0, 0).set_value(0, { x: -1, y: 0, mx: 0, my: 0 })
	Actions.merge(tap, acts(0, 0, 0)).axis1(Move) == 1 and Actions.merge(tap, held).axis1(Move) == -1
}

# An unchanged step is 1 byte.
expect {
	a = acts(0x100, 0, 0).set_value(0, { x: 1, y: 0, mx: 0, my: 0 })
	Actions.write([], a, a) == [0]
}

# Every bit of a record reads back, and the next record starts where it ends.
expect {
	prev = acts(1, 1, 0).set_value(1, { x: 3, y: 0.1, mx: 0, my: 0 })
	next = acts(0x8000_0000_0000_0100, 0x100, 1)
		.set_value(0, { x: 1, y: -31.5, mx: 0.1, my: -0.0 })
		.set_value(1, { x: 3, y: 0, mx: 1000.25, my: 0.0009765625 })
		.set_value(7, { x: -1, y: 0.5, mx: 0, my: 0 })
	bytes = Actions.write(Actions.write([9], prev, next), next, next)
	match Actions.read(bytes, 1, prev) {
		Ok(one) =>
			match Actions.read(bytes, one.at, one.actions) {
				Ok(two) => Actions.write([], prev, one.actions) == Actions.write([], prev, next) and one.actions.value_at(0).my.to_bits() == 0x8000_0000 and two.at == bytes.len() and two.actions.down_mask() == next.down_mask() and two.actions.pressed(Jump)
				Err(_) => False
			}
		Err(_) => False
	}
}

# A cut record is refused at each length.
expect {
	full = Actions.write([], acts(0, 0, 0), acts(0x300, 0x100, 0x200).set_value(3, { x: 0.1, y: 1, mx: 0, my: 0 }))
	var $all = True
	var $n = 0.U64
	while $n < full.len() {
		$all = $all and Actions.read(full.take_first($n), 0, acts(0, 0, 0)).is_err()
		$n = $n + 1
	}
	$all
}
