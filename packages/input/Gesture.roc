import math.Math

## What the mouse or the fingers do on the surface: taps, a box, a pan and a pinch. A game
## steps a `Gesture` with the input block of each vsync turn and gets one event at most. The
## value has numbers only and a turn makes no allocation.
##
## ```roc
## { gesture, event } = Gesture.step(v.gesture, i.controls, i.gap_ns)
## ```
##
## | Event | Mouse | Fingers |
## | --- | --- | --- |
## | `Tap` | a click | a short touch |
## | `DoubleTap` | a double click | two taps in a short time |
## | `LongPress` | | one finger that stays |
## | `Box` | a drag with the primary button | a long press, then a drag |
## | `Pan` | a drag with the middle button | a drag with one finger |
## | `Pinch` | the wheel, the pinch of a trackpad | two fingers |
##
## `Pan` and `Pinch` say that the point of the picture at `from` is now at `to`, so a camera can
## hold that point of the world under the finger (`Overhead.follow` of the package `game`).
##
## A gesture ends without an event when the app loses the focus or the system takes a finger
## away. A second button drops a box.
Gesture :: { tune : Gesture.Tuning, mode : Mode, tap : Point, tap_by : Gesture.By, since_ms : F32 }.{

	## A place of the surface in device pixels from its top left corner.
	Point : { x : F32, y : F32 }

	By : [Mouse, Finger]

	## `from` is the corner where the drag started. A game draws the box when it gets it: while it
	## goes on it comes in each turn, and with `done` once, when the player lets it go.
	Area : { from : { x : F32, y : F32 }, to : { x : F32, y : F32 }, done : Bool }

	## `factor` is the change of the distance of the fingers: above 1 they spread. `turn` is the
	## angle in radians that the line between them turned, positive clockwise in the picture.
	Grip : { from : { x : F32, y : F32 }, to : { x : F32, y : F32 }, factor : F32, turn : F32 }

	Event : [
		None,
		Tap({ at : { x : F32, y : F32 }, by : Gesture.By }),
		DoubleTap({ at : { x : F32, y : F32 }, by : Gesture.By }),
		LongPress({ x : F32, y : F32 }),
		Box(Gesture.Area),
		Pan({ from : { x : F32, y : F32 }, to : { x : F32, y : F32 } }),
		Pinch(Gesture.Grip),
	]

	## Lengths are CSS pixels, times milliseconds. `slop` and `finger_slop` are how far a press
	## can move and stay a tap. `hold_ms` is the time of a long press. Two taps that are at most
	## `double_ms` and `double_slop` apart are a double tap. The fingers turn the picture only
	## after they turned by `turn_slop` radians, so that a pinch does not turn it.
	Tuning : { slop : F32, finger_slop : F32, hold_ms : F32, double_ms : F32, double_slop : F32, turn_slop : F32 }

	tuning : Gesture.Tuning
	tuning = { slop: 6, finger_slop: 10, hold_ms: 500, double_ms: 350, double_slop: 30, turn_slop: 0.17 }

	new : Gesture.Tuning -> Gesture
	new = |tune| { tune, mode: Idle, tap: { x: 0, y: 0 }, tap_by: Mouse, since_ms: never }

	## Whether a box is being dragged. A camera does not scroll at the edge then.
	boxing : Gesture -> Bool
	boxing = |g|
		match g.mode {
			Drag(_, Box) => True
			One({ phase: Boxing, .. }) => True
			_ => False
		}

	## Where the pointer of a mouse is over the surface. `Out` when it left the window or the
	## surface, and on a touch screen.
	pointer : c -> [At({ x : F32, y : F32 }), Out] where [c.more_word : c, U64 -> U32]
	pointer = |c| {
		at = place(c)
		inside = at.x >= 0 and at.y >= 0 and at.x < c.more_word(width_word).to_f32() and at.y < c.more_word(height_word).to_f32()
		if (flag(c, flags_word, over_bit) and inside and !touched(c)) At(at) else Out
	}

	## Call it in each vsync turn with the input block and the time since the last one.
	step : Gesture, c, U64 -> { gesture : Gesture, event : Gesture.Event } where [c.more_word : c, U64 -> U32]
	step = |g, c, gap_ns| {
		later = { ..g, since_ms: g.since_ms + gap_ns.to_f32() / 1000000 }
		scale = F32.from_bits(c.more_word(scale_word))
		unit = if (scale > 0) scale else 1
		# A host that sends the devices says in bit 1 whether the app has the focus.
		if c.more_word(width_word) != 0 and !flag(c, flags_word, focus_bit) {
			{ gesture: { ..later, mode: Idle }, event: None }
		} else if touched(c) or fingers_in(later.mode) {
			fingers(later, c, unit)
		} else {
			mouse(later, c, unit)
		}
	}
}

Spot : { x : F32, y : F32 }

Mode : [
	Idle,
	# A button of the mouse is down since `from`.
	Drag(Spot, [Press, Box, Middle(Spot)]),
	One({ id : U32, start : Spot, at : Spot, phase : [Down, Moving, Held, Boxing] }),
	Two({ a : U32, b : U32, at_a : Spot, at_b : Spot, twist : F32, turning : Bool }),
	# Nothing counts until all fingers and buttons are up.
	Wait,
]

Tip : { id : U32, at : Spot, start : Spot, age_ms : F32, began : Bool, ended : Bool, canceled : Bool }

never : F32
never = 1000000000

flags_word : U64
flags_word = 22

width_word : U64
width_word = 32

height_word : U64
height_word = 33

scale_word : U64
scale_word = 34

touch_slots : U64
touch_slots = 10

touch_word : U64
touch_word = 72

focus_bit : U8
focus_bit = 1

over_bit : U8
over_bit = 3

# The bits of the buttons of the mouse.
primary : U8
primary = 0

secondary : U8
secondary = 1

middle : U8
middle = 2

flag : c, U64, U8 -> Bool where [c.more_word : c, U64 -> U32]
flag = |c, word, bit| c.more_word(word).shr_zf_wrap(bit).bitwise_and(1) == 1

real : c, U64 -> F32 where [c.more_word : c, U64 -> U32]
real = |c, word| F32.from_bits(c.more_word(word))

place : c -> Spot where [c.more_word : c, U64 -> U32]
place = |c| { x: real(c, 16), y: real(c, 17) }

apart : Spot, Spot -> F32
apart = |a, b| {
	(x, y) = (a.x - b.x, a.y - b.y)
	(x * x + y * y).sqrt()
}

touched : c -> Bool where [c.more_word : c, U64 -> U32]
touched = |c| {
	var $found = False
	var $i = 0.U64
	while $i < touch_slots and !$found {
		$found = c.more_word(touch_word + 8 * $i) != 0
		$i = $i + 1
	}
	$found
}

fingers_in : Mode -> Bool
fingers_in = |mode|
	match mode {
		One(_) | Two(_) => True
		_ => False
	}

touch : c, U64 -> Tip where [c.more_word : c, U64 -> U32]
touch = |c, slot| {
	at = touch_word + 8 * slot
	info = c.more_word(at)
	{
		id: info.shr_zf_wrap(8),
		at: { x: real(c, at + 1), y: real(c, at + 2) },
		start: { x: real(c, at + 5), y: real(c, at + 6) },
		age_ms: c.more_word(at + 7).to_f32(),
		began: flag(c, at, 1),
		ended: flag(c, at, 2),
		canceled: flag(c, at, 3),
	}
}

# The finger with the id `id`, also one that ended or was canceled in this turn.
finger : c, U32 -> [Found(Tip), Gone] where [c.more_word : c, U64 -> U32]
finger = |c, id| {
	var $found : [Found(Tip), Gone]
	var $found = Gone
	var $i = 0.U64
	while $i < touch_slots {
		if c.more_word(touch_word + 8 * $i) != 0 {
			t = touch(c, $i)
			if t.id == id {
				$found = Found(t)
				break
			}
		}
		$i = $i + 1
	}
	$found
}

# The first finger that went down in this turn and is not `skip`.
new_finger : c, [Some(U32), No] -> [Found(Tip), Gone] where [c.more_word : c, U64 -> U32]
new_finger = |c, skip| {
	var $found : [Found(Tip), Gone]
	var $found = Gone
	var $i = 0.U64
	while $i < touch_slots {
		if c.more_word(touch_word + 8 * $i) != 0 {
			t = touch(c, $i)
			if t.began and !t.canceled and skip != Some(t.id) {
				$found = Found(t)
				break
			}
		}
		$i = $i + 1
	}
	$found
}

# A tap at `at`, or a double tap when it follows one.
tapped : Gesture, Spot, Gesture.By, F32 -> { gesture : Gesture, event : Gesture.Event }
tapped = |g, at, by, unit|
	if g.since_ms <= g.tune.double_ms and g.tap_by == by and apart(g.tap, at) <= g.tune.double_slop * unit {
		{ gesture: { ..g, mode: Idle, since_ms: never }, event: DoubleTap({ at, by }) }
	} else {
		{ gesture: { ..g, mode: Idle, tap: at, tap_by: by, since_ms: 0 }, event: Tap({ at, by }) }
	}

only : Gesture, Mode -> { gesture : Gesture, event : Gesture.Event }
only = |g, mode| { gesture: { ..g, mode }, event: None }

mouse : Gesture, c, F32 -> { gesture : Gesture, event : Gesture.Event } where [c.more_word : c, U64 -> U32]
mouse = |g, c, unit| {
	at = place(c)
	held = |b| flag(c, 20, b)
	pressed = |b| flag(c, 21, b)
	match g.mode {
		Drag(from, Middle(last)) =>
			if held(middle) {
				if (at == last) only(g, g.mode) else { gesture: { ..g, mode: Drag(from, Middle(at)) }, event: Pan({ from: last, to: at }) }
			} else {
				only(g, Idle)
			}
		Drag(from, kind) =>
			if pressed(secondary) {
				only(g, Wait)
			} else {
				boxed = kind == Box or apart(from, at) > g.tune.slop * unit
				if held(primary) {
					if (boxed) { gesture: { ..g, mode: Drag(from, Box) }, event: Box({ from, to: at, done: False }) } else only(g, g.mode)
				} else if boxed {
					{ gesture: { ..g, mode: Idle }, event: Box({ from, to: at, done: True }) }
				} else {
					tapped(g, at, Mouse, unit)
				}
			}
		Wait => only(g, if (held(primary) or held(middle)) Wait else Idle)
		_ =>
			if pressed(primary) {
				# A click that went down and up between two frames.
				if (held(primary)) only(g, Drag(at, Press)) else tapped(g, at, Mouse, unit)
			} else if pressed(middle) and held(middle) {
				only(g, Drag(at, Middle(at)))
			} else {
				wheel(g, c, at)
			}
	}
}

# The wheel and the pinch of a trackpad, as a pinch about the pointer.
wheel : Gesture, c, Spot -> { gesture : Gesture, event : Gesture.Event } where [c.more_word : c, U64 -> U32]
wheel = |g, c, at| {
	# 500 CSS pixels of the wheel, which are 5 notches, halve or double. `zoom` is in the same unit.
	doublings = real(c, 30) - real(c, 29) / 500
	if doublings == 0 or Gesture.pointer(c) == Out {
		only(g, Idle)
	} else {
		{ gesture: { ..g, mode: Idle }, event: Pinch({ from: at, to: at, factor: two_to(doublings.max(-1).min(1)), turn: 0 }) }
	}
}

# 2 to the power of `x`, for `x` from -1 to 1.
two_to : F32 -> F32
two_to = |x| {
	t = x * 0.6931472
	1 + t * (1 + t / 2 * (1 + t / 3 * (1 + t / 4 * (1 + t / 5))))
}

fingers : Gesture, c, F32 -> { gesture : Gesture, event : Gesture.Event } where [c.more_word : c, U64 -> U32]
fingers = |g, c, unit|
	match g.mode {
		One(one) => one_finger(g, c, unit, one)
		Two(two) => two_fingers(g, c, two)
		Wait => only(g, settled(c))
		_ =>
			match new_finger(c, No) {
				Gone => only(g, Idle)
				Found(t) =>
					match new_finger(c, Some(t.id)) {
						Found(other) => only(g, pair(t, other))
						Gone =>
							if t.ended {
								tapped(g, t.at, Finger, unit)
							} else {
								only(g, One({ id: t.id, start: t.start, at: t.at, phase: Down }))
							}
					}
			}
	}

# After a gesture that ends early: nothing counts while a finger is down.
settled : c -> Mode where [c.more_word : c, U64 -> U32]
settled = |c| if (any_down(c)) Wait else Idle

any_down : c -> Bool where [c.more_word : c, U64 -> U32]
any_down = |c| {
	var $down = False
	var $i = 0.U64
	while $i < touch_slots {
		if c.more_word(touch_word + 8 * $i) != 0 {
			t = touch(c, $i)
			$down = $down or !(t.ended or t.canceled)
		}
		$i = $i + 1
	}
	$down
}

pair : Tip, Tip -> Mode
pair = |a, b| if (a.ended or b.ended) Wait else Two({ a: a.id, b: b.id, at_a: a.at, at_b: b.at, twist: 0, turning: False })

one_finger : Gesture, c, F32, { id : U32, start : Spot, at : Spot, phase : [Down, Moving, Held, Boxing] } -> { gesture : Gesture, event : Gesture.Event } where [c.more_word : c, U64 -> U32]
one_finger = |g, c, unit, one|
	match finger(c, one.id) {
		# A finger that is gone with no end was taken away.
		Gone => only(g, Idle)
		Found(t) =>
			if t.canceled {
				only(g, settled(c))
			} else {
				# A box keeps to its finger.
				second = if (one.phase == Boxing) Gone else new_finger(c, Some(one.id))
				match second {
					Found(other) if !t.ended => only(g, pair(t, other))
					_ => moved(g, unit, one, t)
				}
			}
	}

moved : Gesture, F32, { id : U32, start : Spot, at : Spot, phase : [Down, Moving, Held, Boxing] }, Tip -> { gesture : Gesture, event : Gesture.Event }
moved = |g, unit, one, t| {
	far = apart(one.start, t.at) > g.tune.finger_slop * unit
	match one.phase {
		Down =>
			if far {
				# The point where the finger went down stays under it.
				{ gesture: { ..g, mode: if (t.ended) Idle else One({ ..one, at: t.at, phase: Moving }) }, event: Pan({ from: one.start, to: t.at }) }
			} else if t.age_ms >= g.tune.hold_ms {
				{ gesture: { ..g, mode: if (t.ended) Idle else One({ ..one, at: t.at, phase: Held }) }, event: LongPress(one.start) }
			} else if t.ended {
				tapped(g, t.at, Finger, unit)
			} else {
				only(g, One({ ..one, at: t.at }))
			}
		Moving => {
			mode = if (t.ended) Idle else One({ ..one, at: t.at })
			if (t.at == one.at) only(g, mode) else { gesture: { ..g, mode }, event: Pan({ from: one.at, to: t.at }) }
		}
		Held =>
			if far {
				{ gesture: { ..g, mode: if (t.ended) Idle else One({ ..one, at: t.at, phase: Boxing }) }, event: Box({ from: one.start, to: t.at, done: t.ended }) }
			} else {
				only(g, if (t.ended) Idle else g.mode)
			}
		Boxing => { gesture: { ..g, mode: if (t.ended) Idle else One({ ..one, at: t.at }) }, event: Box({ from: one.start, to: t.at, done: t.ended }) }
	}
}

two_fingers : Gesture, c, { a : U32, b : U32, at_a : Spot, at_b : Spot, twist : F32, turning : Bool } -> { gesture : Gesture, event : Gesture.Event } where [c.more_word : c, U64 -> U32]
two_fingers = |g, c, two| {
	(a, b) = (finger(c, two.a), finger(c, two.b))
	match (a, b) {
		(Found(ta), Found(tb)) =>
			if ta.canceled or tb.canceled {
				only(g, settled(c))
			} else if ta.ended or tb.ended {
				# The finger that stays goes on to pan, and can no longer be a tap.
				rest = if (ta.ended) tb else ta
				only(g, if (rest.ended) Idle else One({ id: rest.id, start: rest.at, at: rest.at, phase: Moving }))
			} else {
				pinched(g, two, ta.at, tb.at)
			}
		_ => only(g, settled(c))
	}
}

pinched : Gesture, { a : U32, b : U32, at_a : Spot, at_b : Spot, twist : F32, turning : Bool }, Spot, Spot -> { gesture : Gesture, event : Gesture.Event }
pinched = |g, two, at_a, at_b|
	if at_a == two.at_a and at_b == two.at_b {
		only(g, g.mode)
	} else {
		(before, now) = (apart(two.at_a, two.at_b), apart(at_a, at_b))
		# Two fingers in one place have no line.
		lined = before > 1 and now > 1
		angle = if lined {
			(wx, wy) = (two.at_b.x - two.at_a.x, two.at_b.y - two.at_a.y)
			(x, y) = (at_b.x - at_a.x, at_b.y - at_a.y)
			Math.atan2({ x: wx * x + wy * y, y: wx * y - wy * x })
		} else {
			0
		}
		twist = two.twist + angle
		turning = two.turning or twist.abs() > g.tune.turn_slop
		mid = |p, q| { x: (p.x + q.x) / 2, y: (p.y + q.y) / 2 }
		{
			gesture: { ..g, mode: Two({ ..two, at_a, at_b, twist, turning }) },
			event: Pinch({ from: mid(two.at_a, two.at_b), to: mid(at_a, at_b), factor: if (lined) now / before else 1, turn: if (two.turning) angle else 0 }),
		}
	}

# ------------------------------------------------------------ tests

# An input block as a host writes it, on a surface of 800 by 600 device pixels.
Block := { words : List(U32) }.{
	more_word : Block, U64 -> U32
	more_word = |b, i| b.words.get(i) ?? 0
}

put : Block, U64, U32 -> Block
put = |b, i, v| { words: b.words.set(i, v) ?? b.words }

num : Block, U64, F32 -> Block
num = |b, i, v| put(b, i, v.to_bits())

mark : Block, U64, U8 -> Block
mark = |b, i, bit| put(b, i, b.more_word(i).bitwise_or((1.U32).shl_wrap(bit)))

# Focused, with the pointer over the window, at a scale of `scale`.
screen : F32 -> Block
screen = |scale| num(put(put(put({ words: List.repeat(0, 186) }, 22, 2 + 8), 32, 800), 33, 600), 34, scale)

blank : Block
blank = screen(1)

# The mouse at (x, y) with these buttons held, pressed and released.
cursor : Block, F32, F32, U32, U32, U32 -> Block
cursor = |b, x, y, held, pressed, released| put(put(put(num(num(b, 16, x), 17, y), 20, held), 21, pressed), 27, released)

# Finger `id` in slot `slot`. `phase`: 2 began, 4 ended, 8 canceled.
tip : Block, U64, U32, U32, F32, F32, F32, F32, U32 -> Block
tip = |b, slot, id, phase, x, y, sx, sy, age| {
	at = touch_word + 8 * slot
	placed = num(num(num(num(put(b, at, 1 + phase + 256 * id), at + 1, x), at + 2, y), at + 5, sx), at + 6, sy)
	put(placed, at + 7, age)
}

down : U32, F32, F32 -> Block
down = |id, x, y| tip(blank, id.to_u64(), id, 2, x, y, x, y, 0)

frame : U64
frame = 16000000

# The events of these blocks, one for each turn.
events : List(Block) -> List(Gesture.Event)
events = |blocks|
	blocks.fold(
		(Gesture.new(Gesture.tuning), []),
		|(g, out), b| {
			{ gesture, event } = Gesture.step(g, b, frame)
			(gesture, out.append(event))
		},
	).1

some : List(Gesture.Event) -> List(Gesture.Event)
some = |list| list.keep_if(|e| e != None)

pt : F32, F32 -> Spot
pt = |x, y| { x, y }

# A click is a tap, also when it goes down and up within one turn, and two are a double tap.
expect some(events([cursor(blank, 100, 100, 1, 1, 0), cursor(blank, 104, 100, 0, 0, 1)])) == [Tap({ at: pt(104, 100), by: Mouse })]
expect some(events([cursor(blank, 100, 100, 0, 1, 1)])) == [Tap({ at: pt(100, 100), by: Mouse })]
expect {
	click = cursor(blank, 100, 100, 0, 1, 1)
	some(events([click, blank, click])) == [Tap({ at: pt(100, 100), by: Mouse }), DoubleTap({ at: pt(100, 100), by: Mouse })]
		# A third click starts again.
		and some(events([click, click, click])).len() == 3 and some(events([click, click, click])).get(2) == Ok(Tap({ at: pt(100, 100), by: Mouse }))
}

# Two clicks too far apart in time or in place are two taps.
expect {
	click = |x| cursor(blank, x, 100, 0, 1, 1)
	late = [click(100)].concat(List.repeat(blank, 30)).append(click(100))
	some(events(late)).count_if(|e| e == Tap({ at: pt(100, 100), by: Mouse })) == 2 and some(events([click(100), click(140)])).count_if(|e| e != DoubleTap({ at: pt(140, 100), by: Mouse })) == 2
}

# A drag of the primary button is a box from where it was pressed, and never a pan. It stays a box
# when the pointer comes back.
expect {
	list = some(
		events([
			cursor(blank, 100, 100, 1, 1, 0),
			cursor(blank, 105, 100, 1, 0, 0),
			cursor(blank, 200, 150, 1, 0, 0),
			cursor(blank, 101, 101, 1, 0, 0),
			cursor(blank, 300, 200, 0, 0, 1),
		]),
	)
	list == [
		Box({ from: pt(100, 100), to: pt(200, 150), done: False }),
		Box({ from: pt(100, 100), to: pt(101, 101), done: False }),
		Box({ from: pt(100, 100), to: pt(300, 200), done: True }),
	]
}

# The slop is in CSS pixels: at a scale of 3, 15 device pixels are still a tap.
expect {
	b = screen(3)
	some(events([cursor(b, 100, 100, 1, 1, 0), cursor(b, 115, 100, 0, 0, 1)])) == [Tap({ at: pt(115, 100), by: Mouse })]
}

# The secondary button drops a box, and the release after it is no tap.
expect some(
	events([
		cursor(blank, 100, 100, 1, 1, 0),
		cursor(blank, 200, 100, 1, 0, 0),
		cursor(blank, 200, 100, 3, 2, 0),
		cursor(blank, 250, 100, 1, 0, 2),
		cursor(blank, 250, 100, 0, 0, 1),
	]),
) == [Box({ from: pt(100, 100), to: pt(200, 100), done: False })]

# A lost focus ends a drag with no event, also the release that the host reports with it.
expect {
	lost = put(cursor(blank, 200, 100, 0, 0, 1), 22, 0)
	some(events([cursor(blank, 100, 100, 1, 1, 0), lost, cursor(blank, 200, 100, 0, 0, 0)])) == []
}

# The middle button pans.
expect some(events([cursor(blank, 100, 100, 4, 4, 0), cursor(blank, 110, 90, 4, 0, 0), cursor(blank, 110, 90, 0, 0, 4)])) == [Pan({ from: pt(100, 100), to: pt(110, 90) })]

# A wheel turned down moves away from the point under the pointer: 500 CSS pixels halve. Outside
# of the surface it does nothing.
expect {
	turned = num(cursor(blank, 300, 200, 0, 0, 0), 29, 500)
	match some(events([turned])) {
		[Pinch({ from, to, factor, turn })] => from == pt(300, 200) and to == from and (factor - 0.5).abs() < 0.001 and turn == 0
		_ => False
	}
}
expect some(events([num(cursor(blank, 900, 200, 0, 0, 0), 29, 500), put(num(cursor(blank, 300, 200, 0, 0, 0), 29, 500), 22, 2)])) == []

# A short touch is a tap, also when it starts and ends in one turn, and also with the mouse that
# the host makes of the first finger.
expect some(events([down(0, 100, 100), tip(blank, 0, 0, 4, 103, 100, 100, 100, 80)])) == [Tap({ at: pt(103, 100), by: Finger })]
expect some(events([cursor(tip(blank, 0, 0, 6, 100, 100, 100, 100, 0), 100, 100, 0, 1, 1)])) == [Tap({ at: pt(100, 100), by: Finger })]

# A drag of one finger pans, from where it went down, and is no tap at its end.
expect some(
	events([
		down(0, 100, 100),
		tip(blank, 0, 0, 0, 108, 100, 100, 100, 16),
		tip(blank, 0, 0, 0, 130, 100, 100, 100, 32),
		tip(blank, 0, 0, 0, 140, 110, 100, 100, 48),
		tip(blank, 0, 0, 4, 140, 110, 100, 100, 64),
	]),
) == [Pan({ from: pt(100, 100), to: pt(130, 100) }), Pan({ from: pt(130, 100), to: pt(140, 110) })]

# A long press, then a drag, is a box. A finger that joins does not change it.
expect {
	list = some(
		events([
			down(0, 100, 100),
			tip(blank, 0, 0, 0, 102, 100, 100, 100, 499),
			tip(blank, 0, 0, 0, 102, 100, 100, 100, 500),
			tip(blank, 0, 0, 0, 102, 100, 100, 100, 600),
			tip(blank, 0, 0, 0, 160, 140, 100, 100, 700),
			tip(tip(blank, 0, 0, 0, 170, 140, 100, 100, 720), 1, 1, 2, 400, 400, 400, 400, 0),
			tip(blank, 0, 0, 4, 180, 140, 100, 100, 740),
		]),
	)
	list == [
		LongPress(pt(100, 100)),
		Box({ from: pt(100, 100), to: pt(160, 140), done: False }),
		Box({ from: pt(100, 100), to: pt(170, 140), done: False }),
		Box({ from: pt(100, 100), to: pt(180, 140), done: True }),
	]
}

# A long press that lifts with no drag does nothing more.
expect some(events([down(0, 100, 100), tip(blank, 0, 0, 0, 100, 100, 100, 100, 500), tip(blank, 0, 0, 4, 100, 100, 100, 100, 900)])) == [LongPress(pt(100, 100))]

# Two fingers that spread: the middle between them is what stays in place.
expect {
	list = some(
		events([
			tip(down(0, 300, 300), 1, 1, 2, 500, 300, 500, 300, 0),
			tip(tip(blank, 0, 0, 0, 200, 300, 300, 300, 16), 1, 1, 0, 600, 300, 500, 300, 16),
			tip(tip(blank, 0, 0, 0, 200, 320, 300, 300, 32), 1, 1, 0, 600, 320, 500, 300, 32),
		]),
	)
	list == [
		Pinch({ from: pt(400, 300), to: pt(400, 300), factor: 2, turn: 0 }),
		Pinch({ from: pt(400, 300), to: pt(400, 320), factor: 1, turn: 0 }),
	]
}

# A small twist does not turn. After `turn_slop` it turns, positive clockwise in the picture.
expect {
	at = |dy| tip(tip(blank, 0, 0, 0, 300, 300 - dy, 300, 300, 16), 1, 1, 0, 500, 300 + dy, 500, 300, 16)
	turns = some(events([tip(down(0, 300, 300), 1, 1, 2, 500, 300, 500, 300, 0), at(10), at(30), at(50)])).map(
		|e| match e {
			Pinch(p) => p.turn
			_ => 9
		},
	)
	match turns {
		[first, second, third] => first == 0 and second == 0 and third > 0.15 and third < 0.2
		_ => False
	}
}

# One finger lifts: the other pans from where it is, and lifts without a tap.
expect some(
	events([
		tip(down(0, 300, 300), 1, 1, 2, 500, 300, 500, 300, 0),
		tip(tip(blank, 0, 0, 4, 300, 300, 300, 300, 16), 1, 1, 0, 500, 300, 500, 300, 16),
		tip(blank, 1, 1, 0, 520, 300, 500, 300, 32),
		tip(blank, 1, 1, 4, 520, 300, 500, 300, 48),
	]),
) == [Pan({ from: pt(500, 300), to: pt(520, 300) })]

# A finger that the system takes away ends the gesture: the other one does nothing until it is up.
expect some(
	events([
		tip(down(0, 300, 300), 1, 1, 2, 500, 300, 500, 300, 0),
		tip(tip(blank, 0, 0, 8, 300, 300, 300, 300, 16), 1, 1, 0, 500, 300, 500, 300, 16),
		tip(blank, 1, 1, 0, 700, 300, 500, 300, 32),
		tip(blank, 1, 1, 4, 700, 300, 500, 300, 48),
	]),
) == []
expect some(events([down(0, 100, 100), tip(blank, 0, 0, 8, 100, 100, 100, 100, 16), tip(blank, 0, 0, 2, 100, 100, 100, 100, 0), tip(blank, 0, 0, 4, 100, 100, 100, 100, 16)])) == [Tap({ at: pt(100, 100), by: Finger })]

# A finger that is gone without an end pans no more.
expect some(events([down(0, 100, 100), tip(blank, 0, 0, 0, 200, 100, 100, 100, 16), blank, tip(blank, 0, 0, 0, 300, 100, 100, 100, 32)])) == [Pan({ from: pt(100, 100), to: pt(200, 100) })]

# The pointer of the mouse: on the surface and over the window, and no finger.
expect Gesture.pointer(cursor(blank, 0, 599, 0, 0, 0)) == At(pt(0, 599))
expect Gesture.pointer(cursor(blank, 800, 10, 0, 0, 0)) == Out and Gesture.pointer(cursor(blank, 10, -1, 0, 0, 0)) == Out
expect Gesture.pointer(put(cursor(blank, 10, 10, 0, 0, 0), 22, 2)) == Out
expect Gesture.pointer(cursor(down(0, 10, 10), 10, 10, 1, 1, 0)) == Out

# A box is under way only while it is dragged.
expect {
	g = Gesture.step(Gesture.new(Gesture.tuning), cursor(blank, 100, 100, 1, 1, 0), frame).gesture
	!g.boxing() and Gesture.step(g, cursor(blank, 200, 100, 1, 0, 0), frame).gesture.boxing()
}

# A tap of a finger after a click of the mouse is no double tap.
expect some(events([cursor(blank, 100, 100, 0, 1, 1), down(0, 100, 100), tip(blank, 0, 0, 4, 100, 100, 100, 100, 50)])) == [Tap({ at: pt(100, 100), by: Mouse }), Tap({ at: pt(100, 100), by: Finger })]

# One frame of the wheel at most doubles or halves.
expect {
	match some(events([num(cursor(blank, 300, 200, 0, 0, 0), 29, 5000)])) {
		[Pinch(p)] => (p.factor - 0.5).abs() < 0.001
		_ => False
	}
}

# After a canceled finger of two, a third one starts nothing while the other is still down.
expect {
	two = tip(down(0, 300, 300), 1, 1, 2, 500, 300, 500, 300, 0)
	cancel = tip(tip(blank, 0, 0, 8, 300, 300, 300, 300, 16), 1, 1, 0, 500, 300, 500, 300, 16)
	third = tip(tip(blank, 1, 1, 0, 500, 300, 500, 300, 32), 2, 2, 2, 100, 100, 100, 100, 0)
	drag = tip(tip(blank, 1, 1, 0, 500, 300, 500, 300, 48), 2, 2, 0, 200, 100, 100, 100, 16)
	some(events([two, cancel, third, drag])) == []
}

# The slop of a finger is in CSS pixels: at a scale of 2, 15 device pixels do not pan.
expect {
	b = screen(2)
	some(events([tip(b, 0, 0, 2, 100, 100, 100, 100, 0), tip(b, 0, 0, 4, 115, 100, 100, 100, 50)])) == [Tap({ at: pt(115, 100), by: Finger })]
}

# The finger that stays after a pinch is no tap when it lifts.
expect {
	two = tip(down(0, 300, 300), 1, 1, 2, 500, 300, 500, 300, 0)
	one_up = tip(tip(blank, 0, 0, 0, 300, 300, 300, 300, 16), 1, 1, 4, 500, 300, 500, 300, 16)
	some(events([two, one_up, tip(blank, 0, 0, 4, 300, 300, 300, 300, 32)])) == []
}

# A twist the other way turns too.
expect {
	at = |dy| tip(tip(blank, 0, 0, 0, 300, 300 + dy, 300, 300, 16), 1, 1, 0, 500, 300 - dy, 500, 300, 16)
	match some(events([tip(down(0, 300, 300), 1, 1, 2, 500, 300, 500, 300, 0), at(30), at(50)])).map(
		|e| match e {
			Pinch(p) => p.turn
			_ => 9
		},
	) {
		[first, second] => first == 0 and second < -0.15
		_ => False
	}
}

# Two fingers in one place have no line: they neither zoom nor turn.
expect {
	two = tip(down(0, 300, 300), 1, 1, 2, 300, 300, 300, 300, 0)
	apart_now = tip(tip(blank, 0, 0, 0, 250, 300, 300, 300, 16), 1, 1, 0, 350, 300, 300, 300, 16)
	some(events([two, apart_now])) == [Pinch({ from: pt(300, 300), to: pt(300, 300), factor: 1, turn: 0 })]
}

# The hold counts from `hold_ms` on.
expect some(events([down(0, 100, 100), tip(blank, 0, 0, 0, 100, 100, 100, 100, 500)])) == [LongPress(pt(100, 100))]
