import Actions

## Presses of the actions 0 to 31, kept for some fixed steps, so that a jump pressed just before
## the landing still counts. It is plain scalars: it lies in the world, so a rollback restores it.
##
## ```roc
## buffer = w.buffer.step(c.input)
## jumps = w.grounded and buffer.within(Act.Jump, 8)
## { ..w, buffer: if (jumps) buffer.consume(Act.Jump) else buffer }
## ```
##
## The field `of` is always `Any`, for the reason given at `Actions`.
Buffer(a) :: { of : [Any, One(a)], a : U64, b : U64, c : U64, d : U64 }.{

	## No press.
	none : Buffer(a)
	none = { of: Any, a: empty, b: empty, c: empty, d: empty }

	## Once per fixed step: the ages grow by one, and a press of this step has age 0.
	step : Buffer(a), Actions(a) -> Buffer(a)
	step = |s, input| {
		mask = input.pressed_mask()
		{ of: Any, a: older(s.a, mask, 0), b: older(s.b, mask, 8), c: older(s.c, mask, 16), d: older(s.d, mask, 24) }
	}

	## Whether the action was pressed in the last `steps` steps, this one included (up to 254).
	within : Buffer(a), a, U64 -> Bool where [a.index : a -> U64]
	within = |s, action, steps| age(s, action.index()) < steps.min(255)

	## Use the press up.
	consume : Buffer(a), a -> Buffer(a) where [a.index : a -> U64]
	consume = |s, action| {
		i = action.index()
		set = 255.U64.shl_wrap((8 * (i % 8)).to_u8_wrap())
		match i // 8 {
			0 => { ..s, a: s.a.bitwise_or(set) }
			1 => { ..s, b: s.b.bitwise_or(set) }
			2 => { ..s, c: s.c.bitwise_or(set) }
			3 => { ..s, d: s.d.bitwise_or(set) }
			_ => s
		}
	}
}

# One byte per action: the steps since its press, 255 when there is none.
empty : U64
empty = 0xFFFF_FFFF_FFFF_FFFF

older : U64, U64, U64 -> U64
older = |ages, pressed, first| {
	var $out = 0.U64
	var $i = 0.U64
	while $i < 8 {
		shift = (8 * $i).to_u8_wrap()
		old = ages.shr_zf_wrap(shift).bitwise_and(255)
		now = if (pressed.shr_zf_wrap((first + $i).to_u8_wrap()).bitwise_and(1) == 1) 0 else if (old >= 254) 255 else old + 1
		$out = $out.bitwise_or(now.shl_wrap(shift))
		$i = $i + 1
	}
	$out
}

age : Buffer(a), U64 -> U64
age = |s, i| {
	ages = match i // 8 {
		0 => s.a
		1 => s.b
		2 => s.c
		3 => s.d
		_ => empty
	}
	ages.shr_zf_wrap((8 * (i % 8)).to_u8_wrap()).bitwise_and(255)
}

# ------------------------------------------------------------ tests

Act := [Jump, Low, Far, Over].{
	index : Act -> U64
	index = |a|
		match a {
			Jump => 8
			Low => 1
			Far => 31
			Over => 32
		}
}

press : U64 -> Actions(Act)
press = |mask| Actions.of_masks({ down: mask, pressed: mask, released: 0 })

after : Buffer(Act), U64 -> Buffer(Act)
after = |b, n| {
	var $b = b
	var $i = 0.U64
	while $i < n {
		$b = $b.step(press(0))
		$i = $i + 1
	}
	$b
}

expect !Buffer.none.within(Act.Jump, 255)

# A press counts for the steps asked, then not.
expect {
	b = Buffer.none.step(press(0x8000_0100))
	b.within(Act.Jump, 1) and b.within(Act.Far, 1) and after(b, 7).within(Act.Jump, 8) and !after(b, 8).within(Act.Jump, 8)
}

# A used press is gone. An index of 32 or above is never kept.
expect {
	b = Buffer.none.step(press(0x1_8000_0100)).consume(Act.Jump).consume(Act.Over)
	!b.within(Act.Jump, 254) and b.within(Act.Far, 254) and !b.within(Act.Over, 254)
}

expect {
	b = Buffer.none.step(press(0x102)).consume(Act.Low)
	!b.within(Act.Low, 254) and b.within(Act.Jump, 254)
}

# An old press does not come back.
expect !after(Buffer.none.step(press(0x100)), 600).within(Act.Jump, 254)
