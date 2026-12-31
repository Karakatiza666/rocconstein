## input: the input actions of rocconstein. `Binding` and `Context`: the input map of a game.
## `Bindings`: the map as a table. `Mapper`: the input block of a frame to actions. `Actions`:
## what a fixed step reads. `Source`: the keys, buttons, sticks and areas. `Seat`: the devices of a
## player. `Touch`: areas of the canvas. `Buffer`: a press that waits. `Menu`: focus moves in a
## page. `Rumble`: the rumble of pads and phone. `Prompt` and `Labels`: the glyph and text of an
## action. `Rebind`: a rebinding form's edits and saved text. `Gesture`: taps, a box, a pan and a
## pinch of the mouse or the fingers. It imports no host: `Mapper.eval`
## reads any value with `more_word : c, U64 -> U32`, such as `Controls` of roc-boink core.
package
	[Actions, Binding, Bindings, Buffer, Context, Gesture, Labels, Mapper, Menu, Prompt, Rebind, Rumble, Seat, Source, Touch]
	{
		core: "../core/main.roc",
		math: "../math/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
description = "Input actions with bindings, contexts, gamepads, touch and rebinding, for any engine"
tags = ["game", "input", "keyboard", "mouse", "gamepad", "touch"]
license = "UPL-1.0"
docs = "https://github.com/Karakatiza666/rocconstein/tree/main/packages/input"
