# input

Actions from keys, mouse, gamepads, touch and page elements: contexts, chords, triggers, modifiers, rebinding, prompts, rumble and menu focus.

```roc
keys : Bindings(Act)
keys = Bindings.new(
	[("Move", Move), ("Look", Look), ("Jump", Jump)],
	[
		{
			name: "play",
			modal: False,
			bindings: [
				Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
				Binding.on(Move, Stick(Left)),
				Binding.on(Look, MouseDelta).scale(0.002),
				Binding.on(Look, Stick(Right)).curve(1.6).rate(3),
				Binding.on(Jump, Key(Space)),
				Binding.on(Jump, Pad(Confirm)),
			],
		},
	],
)

# Each vsync turn. On an arrival turn give mapper.kept() for both views.
{ mapper, first, later } = Mapper.eval(mapper, keys, i.controls, i.gap_ns)
```

## Gestures

`Gesture` reads the input block and tells what the mouse or the fingers did, for a view with a camera and a selection. Call `step` in each vsync turn and keep its `gesture`.

```roc
{ gesture, event } = Gesture.step(w.gesture, i.controls, i.gap_ns)
```

| What the player does | Event |
| --- | --- |
| a click, a tap | `Tap({ at, by })`, `by` is `Mouse` or `Finger` |
| the second of two | `DoubleTap` |
| a drag of the primary button, or a long press and then a drag | `Box({ from, to, done })` |
| a drag of one finger or of the middle button | `Pan({ from, to })` |
| two fingers, the wheel, a pinch of a trackpad | `Pinch({ from, to, factor, turn })` |
| a finger held still for `hold_ms` | `LongPress(at)` |

The places are in device pixels. `Gesture.tuning` has the tolerances in CSS pixels, milliseconds and radians. A box drag never gives a pan. A gesture ends with no event when the app loses the focus or the system takes a finger away. `pointer` gives the place of a mouse over the surface, or `Out`, for a pan at the edge. `game.Overhead.follow` takes the pans and pinches.

## Limits

| Limit | Value |
| --- | --- |
| Actions | `index` is 0 to 63 |
| An action with no binding | a compile error, unless the map has no binding at all. `Unbound` is for an action whose key the player chooses |
| Two-axis values | actions with an index below 8 only. y is up, for keys, mouse, wheel, sticks and touch |
| Pressed, released, motion | in the first fixed step of a frame only. Two presses of an action in one frame count once |
| Contexts | 64. A later one is higher, and the first is always on |
| Devices | 4 gamepads, 10 touches, 32 page elements, 64 touch areas |
| `Buffer` | actions 0 to 31, up to 254 steps |
| Rumble | 16 effects at once |
| `Trigger` on a two-axis action | down from any value above 0; on the other actions from the host's limit of 0.5 |

## The input block

`Mapper.eval` reads any value with `more_word : c, U64 -> U32`: word `i` of the block that the host fills each turn, 0 past its end.

| Words | Content |
| --- | --- |
| 0 to 15 | keys down, keys pressed: a bit per key, in the order of `Source.Key` |
| 16 to 21 | pointer x, y, mouse motion dx, dy (F32), buttons held, pressed (a bit per `Source.Button`) |
| 22 | flags |
| 23 to 27 | keys released (4 words), buttons released |
| 28 to 31 | wheel dx, dy, zoom (F32), notches (x in the low I16, y in the high one) |
| 32 to 34 | surface width, height (U32), scale (F32) |
| 35 to 37 | page elements down, pressed, released |
| 38, 39 | rotation: yaw, pitch (F32) |
| 40 to 71 | 4 gamepads of 8 words: info (bit 0 connected, bits 1 to 3 family), buttons down, pressed, released (a bit per `Source.Pad`, W3C order), left stick, right stick (x low I16, y high I16, down positive), triggers (left low U16, right high U16), spare |
| 72 to 151 | 10 touches of 8 words: id from bit 8 with bit 1 began, bit 2 ended, bit 3 canceled; x, y, dx, dy, start x, start y (F32, device px); age in ms |
| 152 to 168 | a count, then up to 16 changes of buttons, oldest first: source code (bits 0 to 9), down (bit 10), gamepad (bits 11, 12), age from bit 13 in 0.1 ms |

## Saved bindings

`Rebind.to_text` writes a line per changed key: context, action, slot, the key of the game, the new key. The choice stays when a new release changes the key of the game or adds one. `from_text` skips a line whose context, action or slot is gone, and the lines of version 0.1.0. It drops the changes from before, so the empty text gives the keys of the game back.

## Determinism

`Mapper.eval` is a pure function of the mapper, the map, the words of the block and the frame time. A replay of the same facts gives the same actions. A simulation reads `Actions` only; `Actions.write` keeps every bit of them.
