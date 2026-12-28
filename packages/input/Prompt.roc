import Binding
import Bindings
import Labels
import Mapper
import Source

## The glyph and the text of an action for the device that the player used last. `text` builds a
## `Str`: call it when the device, the map or the labels change, not each frame.
Prompt :: [].{
	Glyph : { family : [Keyboard, Mouse, Touch, Pad(Source.Family)], source : Source.Source }

	## The first source of the action in the context that the device has. `Unbound` when it has
	## none. `Confirm` and `Cancel` become the button of the family.
	of : Bindings(a), Str, a, Mapper.Device -> Prompt.Glyph where [a.index : a -> U64]
	of = |bindings, context, action, device| {
		var $glyph : Prompt.Glyph
		var $glyph = { family: family_of(device), source: Unbound }
		for source in bindings.slots(context, action) {
			match (device, group(source)) {
				(Gamepad(_, family), OfPad) => {
					$glyph = { family: Pad(family), source: resolve(source, family) }
					break
				}
				(KeyboardMouse, OfKeyboard) => {
					$glyph = { family: Keyboard, source }
					break
				}
				(KeyboardMouse, OfMouse) => {
					$glyph = { family: Mouse, source }
					break
				}
				(Touch, OfTouch) => {
					$glyph = { family: Touch, source }
					break
				}
				_ => {}
			}
		}
		$glyph
	}

	## The cell of the glyph in an atlas: the code of the source (`Source.code`), and for a gamepad
	## 320 plus 128 per family (Xbox, PlayStation, Nintendo, Steam, Other) plus the code.
	cell : Prompt.Glyph -> U32
	cell = |g| {
		code = Source.code(g.source).to_u32_wrap()
		match g.family {
			Pad(family) =>
				320 + 128 * (match family {
					Xbox => 0
					PlayStation => 1
					Nintendo => 2
					Steam => 3
					Other => 4
				}) + code - 160
			_ => code
		}
	}

	## "Z", "RT", "Cross".
	text : Prompt.Glyph, Labels -> Str
	text = |g, labels|
		match g.source {
			Key(key) => labels.of(key)
			Pad(button) =>
				match g.family {
					Pad(family) => pad_text(button, family)
					_ => Source.label(g.source)
				}
			Trigger(side) =>
				match g.family {
					Pad(family) => pad_text(if (side == Left) L2 else R2, family)
					_ => Source.label(g.source)
				}
			_ => Source.label(g.source)
		}
}

family_of : Mapper.Device -> [Keyboard, Mouse, Touch, Pad(Source.Family)]
family_of = |device|
	match device {
		KeyboardMouse => Keyboard
		Touch => Touch
		Gamepad(_, family) => Pad(family)
	}

group : Source.Source -> [OfKeyboard, OfMouse, OfPad, OfTouch, OfNone]
group = |source|
	match source {
		Key(_) => OfKeyboard
		Button(_) | MouseDelta | Wheel | Zoom | Notch(_) => OfMouse
		Pad(_) | Stick(_) | StickTo(_, _) | Trigger(_) => OfPad
		Area(_) | Virtual(_) | Gyro => OfTouch
		Unbound => OfNone
	}

resolve : Source.Source, Source.Family -> Source.Source
resolve = |source, family|
	match source {
		Pad(Confirm) => if (family == Nintendo) Pad(East) else Pad(South)
		Pad(Cancel) => if (family == Nintendo) Pad(South) else Pad(East)
		_ => source
	}

pad_text : Source.Pad, Source.Family -> Str
pad_text = |button, family|
	match (family, button) {
		(PlayStation, South) => "Cross"
		(PlayStation, East) => "Circle"
		(PlayStation, West) => "Square"
		(PlayStation, North) => "Triangle"
		(PlayStation, L2) => "L2"
		(PlayStation, R2) => "R2"
		(Nintendo, South) => "B"
		(Nintendo, East) => "A"
		(Nintendo, West) => "Y"
		(Nintendo, North) => "X"
		(Nintendo, L2) => "ZL"
		(Nintendo, R2) => "ZR"
		(_, South) => "A"
		(_, East) => "B"
		(_, West) => "X"
		(_, North) => "Y"
		(_, L1) => "LB"
		(_, R1) => "RB"
		(_, L2) => "LT"
		(_, R2) => "RT"
		_ => Source.label(Pad(button))
	}

# ------------------------------------------------------------ tests

Act := [Jump, Fire].{
	index : Act -> U64
	index = |a|
		match a {
			Jump => 8
			Fire => 9
		}
}

map : Bindings(Act)
map = Bindings.new(
	[("Jump", Act.Jump), ("Fire", Act.Fire)],
	[{ name: "play", modal: False, bindings: [Binding.on(Jump, Key(Space)), Binding.on(Jump, Pad(Confirm)), Binding.on(Fire, Trigger(Right))] }],
)

expect Prompt.of(map, "play", Jump, KeyboardMouse) == { family: Keyboard, source: Key(Space) }

expect Prompt.of(map, "play", Jump, Gamepad(0, Nintendo)) == { family: Pad(Nintendo), source: Pad(East) }

expect Prompt.of(map, "play", Fire, KeyboardMouse).source == Unbound and Prompt.of(map, "play", Jump, Touch).source == Unbound

expect Prompt.text(Prompt.of(map, "play", Jump, Gamepad(1, PlayStation)), Labels.us) == "Cross" and Prompt.text(Prompt.of(map, "play", Fire, Gamepad(0, Xbox)), Labels.us) == "RT"

expect Prompt.text({ family: Keyboard, source: Key(KeyQ) }, Labels.parse("KeyQ\tA")) == "A"

expect Prompt.cell({ family: Keyboard, source: Key(KeyA) }) == 0 and Prompt.cell({ family: Pad(Xbox), source: Pad(South) }) == 320 and Prompt.cell({ family: Pad(Other), source: Pad(Paddle4) }) == 320 + 4 * 128 + 21
