app [Model, main] {
	core: "../../../../packages/core/main.roc",
	input: "../../../../packages/input/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import core.Cues
import input.Actions
import input.Binding
import input.Bindings
import input.Buffer
import input.Mapper
import input.Menu
import input.Rumble
import pf.App

# The cases of `input`, in the order of bounds.txt. The entity count is not used: the input of a
# player does not grow with the world.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | eval | `Mapper.eval` with 64 bindings (keys, chords, `while_down`, every trigger, pads, sticks, a trigger, areas) over a full block that changes each turn |
# | 1 | contexts | eval, with a modal context turned on and off |
# | 2 | replay | eval, `Actions.write` into a kept list, `Actions.read` of it and `Buffer.step` |
# | 3 | devices | eval, `Menu.write` and `Rumble` with cues into a kept list |

Act := [A(U64)].{
	index : Act -> U64
	index = |a|
		match a {
			A(n) => n
		}
}

Cue := [Shot].{
	index : Cue -> U64
	index = |_| 0

	rumble : Cue -> Rumble.Say
	rumble = |_| Shake({ pad: 0, low: 1, high: 0.5, ms: 40 })
}

Block := { words : List(U32) }.{
	more_word : Block, U64 -> U32
	more_word = |b, i| b.words.get(i) ?? 0
}

Model : {
	map : Bindings(Act),
	mapper : Mapper(Act),
	on : Block,
	off : Block,
	turn : U64,
	record : List(U8),
	stream : List(U8),
	buffer : Buffer(Act),
	rumble : Rumble,
	cues : Cues(Cue),
	seen : U64,
}

main : App(Model)
main = App.{ cases: 4, init, turn }

# 64 bindings. Actions 0 to 7 have two axes.
bindings : List(Binding(Act))
bindings = {
	var $all = [
		Binding.cross(A(0), { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
		Binding.on(A(0), Stick(Left)),
		Binding.on(A(1), MouseDelta).scale(0.002),
		Binding.on(A(1), Stick(Right)).curve(1.6).rate(3),
		Binding.on(A(1), Area(1)),
		Binding.on(A(0), Area(0)),
		Binding.on(A(2), Trigger(Right)),
		Binding.on(A(8), Key(KeyS)).and_held(Key(ShiftLeft)),
		Binding.on(A(9), Key(KeyE)).hold(100),
		Binding.on(A(10), Key(KeyR)).tap(200),
		Binding.on(A(11), Key(KeyF)).double_tap(200),
		Binding.on(A(12), Pad(DpadUp)).repeat(30, 20),
		Binding.on(A(13), Key(KeyG)).while_down(A(9)),
		Binding.on(A(14), Pad(Confirm)).pressed(),
		Binding.on(A(15), Key(KeyQ)).released(),
		Binding.on(A(16), StickTo(Left, Up)),
	]
	var $i = 0.U64
	keys = [Space, Enter, Escape, Tab, Digit1, Digit2, Digit3, Digit4]
	while $i < 48 {
		source = if ($i % 2 == 0) Key(keys.get($i / 2 % 8) ?? Space) else Pad(South)
		$all = $all.append(Binding.on(A(16 + $i), source))
		$i = $i + 1
	}
	$all
}

map : {} -> Bindings(Act)
map = |{}| {
	var $names = []
	var $i = 0.U64
	while $i < 64 {
		# No binding has an action from 3 to 7.
		if $i < 3 or $i > 7 {
			$names = $names.append(("a${$i.to_str()}", Act.A($i)))
		}
		$i = $i + 1
	}
	Bindings.new(
		$names,
		[
			{ name: "play", modal: False, bindings },
			{ name: "menu", modal: True, bindings: [Binding.on(A(20), Key(Escape)).pressed()] },
		],
	).with_areas([
		{ x: 0, y: 0, width: 0.5, height: 1, kind: Joystick({ radius: 50, floating: True }) },
		{ x: 0.5, y: 0, width: 0.5, height: 1, kind: Look },
	])
}

# A full block: keys W, Shift, S, E and G down and pressed, mouse motion, a gamepad with a tilted
# stick and buttons, two touches, and changes with ages.
block : Bool -> Block
block = |active| {
	var $words = List.repeat(0, 186)
	if active {
		keys = [(0, 0x0044_0000), (1, 0), (2, 0)]
		for (at, bits) in keys {
			$words = put($words, at, bits)
		}
		for (at, value) in [(0, 0x0044_0050), (2, 8), (8, 0x0044_0050), (10, 8), (18, 0x40000000), (19, 0x3F800000), (32, 1000), (33, 500), (34, 0x3F800000), (40, 1), (41, 0x1001), (42, 0x1001), (44, 0x8001_4000), (45, 0x2000_2000), (46, 0xFFFF_0000), (72, 256), (73, 0x43000000), (74, 0x43000000), (77, 0x42C80000), (78, 0x42C80000), (80, 512), (81, 0x44480000), (83, 0x40A00000), (85, 0x44480000), (152, 1), (153, 58 + 1024 + 8192)] {
			$words = put($words, at, value)
		}
	} else {
		for (at, value) in [(23, 0x0044_0050), (32, 1000), (33, 500), (34, 0x3F800000), (40, 1), (43, 0x1001)] {
			$words = put($words, at, value)
		}
	}
	{ words: $words }
}

put : List(U32), U64, U32 -> List(U32)
put = |words, at, value| words.set(at, value) ?? []

init : U64, U64 -> Model
init = |_, _| {
	map: map({}),
	mapper: Mapper.new({}),
	on: block(True),
	off: block(False),
	turn: 0,
	record: List.with_capacity(4096),
	stream: List.with_capacity(4096),
	buffer: Buffer.none,
	rumble: Rumble.none,
	cues: Cues.new({ room: 64, window: 0 }),
	seen: 0,
}

turn : Model, U64 -> Model
turn = |m, case|
	if case == 2 {
		replay(m)
	} else if case == 3 {
		devices(m)
	} else if case == 1 and m.turn % 5 < 2 {
		evaluate(switch(m))
	} else {
		evaluate(m)
	}

# The menu comes on and goes off.
switch : Model -> Model
switch = |{ map: keys, mapper, on, off, turn: n, record, stream, buffer, rumble, cues, seen }| {
	map: keys,
	mapper: mapper.turn_on(keys.layer("menu"), n % 5 == 0),
	on,
	off,
	turn: n,
	record,
	stream,
	buffer,
	rumble,
	cues,
	seen,
}

# A turn reads one block and the next turn the other: the sources go down and up. The blocks
# change places in the model. An `if` that picks one makes this compiler copy the mapper's lists.
evaluate : Model -> Model
evaluate = |{ map: keys, mapper, on, off, turn: n, record, stream, buffer, rumble, cues, seen }| {
	r = Mapper.eval(mapper, keys, on, 16_000_000)
	count = seen + r.first.down_mask().count_one_bits().to_u64() + r.later.down_mask().count_one_bits().to_u64()
	{ map: keys, mapper: r.mapper, on: off, off: on, turn: n + 1, record, stream, buffer, rumble, cues, seen: count }
}

replay : Model -> Model
replay = |{ map: keys, mapper, on, off, turn: n, record, stream, buffer, rumble, cues, seen }| {
	r = Mapper.eval(mapper, keys, on, 16_000_000)
	written = Actions.write(record.clear(), r.later, r.first)
	at = match Actions.read(written, 0, r.later) {
		Ok(back) => back.at
		Err(BadRecord) => 0
	}
	{ map: keys, mapper: r.mapper, on: off, off: on, turn: n + 1, record: written, stream, buffer: buffer.step(r.first), rumble, cues, seen: seen + at }
}

devices : Model -> Model
devices = |{ map: keys, mapper, on, off, turn: n, record, stream, buffer, rumble, cues, seen }| {
	r = Mapper.eval(mapper, keys, on, 16_000_000)
	shot = cues.begin(n).put(0, Cue.Shot)
	stepped = rumble.take(shot).step(16_000_000)
	bytes = stepped.write(Menu.write(stream.clear(), r.first, [(Act.A(12), Up), (Act.A(14), Press)]))
	{ map: keys, mapper: r.mapper, on: off, off: on, turn: n + 1, record, stream: bytes, buffer, rumble: stepped, cues: shot.sent(), seen: seen + bytes.len() }
}
