## The things a player presses and moves. A source is plain data. `Binding.on` ties one to an action.
##
## Each source has a code, its place in the input block of the host: a key is its bit in the key
## words (0 to 115), a mouse button 128 to 132, a gamepad button 160 to 181 (the order of the
## W3C gamepad). The other codes are of this package. A saved binding holds the name, not the code.
Source :: [].{

	## The physical key by its W3C `code` name (`KeyA`, `Space`), the same on every layout.
	Key : [
		KeyA, KeyB, KeyC, KeyD, KeyE, KeyF, KeyG, KeyH, KeyI, KeyJ, KeyK, KeyL, KeyM, KeyN, KeyO, KeyP, KeyQ, KeyR,
		KeyS, KeyT, KeyU, KeyV, KeyW, KeyX, KeyY, KeyZ, Digit0, Digit1, Digit2, Digit3, Digit4, Digit5, Digit6,
		Digit7, Digit8, Digit9, Numpad0, Numpad1, Numpad2, Numpad3, Numpad4, Numpad5, Numpad6, Numpad7, Numpad8,
		Numpad9, F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12, Space, Enter, Escape, Tab, Backspace, ArrowUp,
		ArrowDown, ArrowLeft, ArrowRight, ShiftLeft, ShiftRight, ControlLeft, ControlRight, AltLeft, AltRight,
		MetaLeft, MetaRight, Minus, Equal, BracketLeft, BracketRight, Backslash, Semicolon, Quote, Backquote,
		Comma, Period, Slash, CapsLock, Insert, Delete, Home, End, PageUp, PageDown, NumpadAdd, NumpadSubtract,
		NumpadMultiply, NumpadDivide, NumpadDecimal, NumpadEnter, F13, F14, F15, F16, F17, F18, F19, F20, F21, F22,
		F23, F24, IntlBackslash, IntlRo, IntlYen, ContextMenu, NumLock,
	]

	## The buttons of the pointer.
	Button : [Primary, Secondary, Middle, Back, Forward]

	## The gamepad buttons, by position. `Confirm` is `South`, and `East` on a Nintendo pad.
	## `Cancel` is the other one.
	Pad : [
		South, East, West, North, L1, R1, L2, R2, Select, Start, L3, R3, DpadUp, DpadDown, DpadLeft, DpadRight,
		Guide, Touchpad, Paddle1, Paddle2, Paddle3, Paddle4, Confirm, Cancel,
	]

	Side : [Left, Right]

	## A direction. Up is away from the player on a stick and toward the top on a screen.
	Way : [Up, Down, ToLeft, ToRight]

	## `MouseDelta`, `Wheel`, `Gyro`: motion of the frame on two axes, y up. `Zoom`: the pinch of a
	## trackpad. `Notch`: a step of the wheel, a press with no hold. `Stick`: a level on two axes.
	## `StickTo`: a stick pushed one way, as a button (on at 0.5, off below 0.4). `Trigger`: an
	## analog trigger, down as the host reports `L2` or `R2`. `Area(n)`: the touch area `n` of
	## `Bindings.with_areas`. `Virtual(n)`: a page element with `data-control="n"`. `Unbound`:
	## never fires.
	Source : [
		Key(Source.Key), Button(Source.Button), Pad(Source.Pad), StickTo(Source.Side, Source.Way),
		MouseDelta, Wheel, Zoom, Gyro, Notch(Source.Way), Stick(Source.Side), Trigger(Source.Side),
		Area(U8), Virtual(U8), Unbound,
	]

	## The families of gamepads, for the glyphs and for `Confirm`.
	Family : [Xbox, PlayStation, Nintendo, Steam, Other]

	## The code of a source.
	code : Source.Source -> U64
	code = |source|
		match source {
			Virtual(n) => 192 + n.to_u64().min(31)
			Area(n) => 256 + n.to_u64().min(63)
			_ => Source.table.fold(255, |found, (_, c, s)| if (s == source) c else found)
		}

	## The source of a code. `Unbound` when there is none.
	of_code : U64 -> Source.Source
	of_code = |wanted|
		if wanted >= 256 and wanted < 320 {
			Area((wanted - 256).to_u8_wrap())
		} else if wanted >= 192 and wanted < 224 and wanted != 0 {
			Virtual((wanted - 192).to_u8_wrap())
		} else {
			Source.table.fold(Unbound, |found, (_, c, s)| if (c == wanted) s else found)
		}

	## The stable name of a source, as saved text holds it.
	name : Source.Source -> Str
	name = |source|
		match source {
			Virtual(n) => "Virtual${n.to_str()}"
			Area(n) => "Area${n.to_str()}"
			_ => Source.table.fold("", |found, (n, _, s)| if (s == source) n else found)
		}

	## The source of a saved name.
	parse : Str -> Try(Source.Source, [NotFound])
	parse = |text| {
		found = Source.table.fold(Err(NotFound), |acc, (n, _, s)| if (n == text) Ok(s) else acc)
		match found {
			Ok(s) => Ok(s)
			Err(NotFound) =>
				if text.starts_with("Virtual") {
					numbered(text.drop_prefix("Virtual"), 32).map_ok(|n| Virtual(n))
				} else if text.starts_with("Area") {
					numbered(text.drop_prefix("Area"), 64).map_ok(|n| Area(n))
				} else {
					Err(NotFound)
				}
		}
	}

	## The US text of a source, for a form with no `Labels` (`KeyQ` shows `Q`).
	label : Source.Source -> Str
	label = |source|
		match source {
			Key(_) => Source.name(source).drop_prefix("Key").drop_prefix("Digit")
			Button(Primary) => "Left click"
			Button(Secondary) => "Right click"
			Button(Middle) => "Middle click"
			MouseDelta => "Mouse"
			Unbound => "-"
			_ => Source.name(source).drop_prefix("Pad")
		}

	## Every source without a number, with its name and code.
	table : List((Str, U64, Source.Source))
	table = [
		("KeyA", 0, Key(KeyA)),
		("KeyB", 1, Key(KeyB)),
		("KeyC", 2, Key(KeyC)),
		("KeyD", 3, Key(KeyD)),
		("KeyE", 4, Key(KeyE)),
		("KeyF", 5, Key(KeyF)),
		("KeyG", 6, Key(KeyG)),
		("KeyH", 7, Key(KeyH)),
		("KeyI", 8, Key(KeyI)),
		("KeyJ", 9, Key(KeyJ)),
		("KeyK", 10, Key(KeyK)),
		("KeyL", 11, Key(KeyL)),
		("KeyM", 12, Key(KeyM)),
		("KeyN", 13, Key(KeyN)),
		("KeyO", 14, Key(KeyO)),
		("KeyP", 15, Key(KeyP)),
		("KeyQ", 16, Key(KeyQ)),
		("KeyR", 17, Key(KeyR)),
		("KeyS", 18, Key(KeyS)),
		("KeyT", 19, Key(KeyT)),
		("KeyU", 20, Key(KeyU)),
		("KeyV", 21, Key(KeyV)),
		("KeyW", 22, Key(KeyW)),
		("KeyX", 23, Key(KeyX)),
		("KeyY", 24, Key(KeyY)),
		("KeyZ", 25, Key(KeyZ)),
		("Digit0", 26, Key(Digit0)),
		("Digit1", 27, Key(Digit1)),
		("Digit2", 28, Key(Digit2)),
		("Digit3", 29, Key(Digit3)),
		("Digit4", 30, Key(Digit4)),
		("Digit5", 31, Key(Digit5)),
		("Digit6", 32, Key(Digit6)),
		("Digit7", 33, Key(Digit7)),
		("Digit8", 34, Key(Digit8)),
		("Digit9", 35, Key(Digit9)),
		("Numpad0", 36, Key(Numpad0)),
		("Numpad1", 37, Key(Numpad1)),
		("Numpad2", 38, Key(Numpad2)),
		("Numpad3", 39, Key(Numpad3)),
		("Numpad4", 40, Key(Numpad4)),
		("Numpad5", 41, Key(Numpad5)),
		("Numpad6", 42, Key(Numpad6)),
		("Numpad7", 43, Key(Numpad7)),
		("Numpad8", 44, Key(Numpad8)),
		("Numpad9", 45, Key(Numpad9)),
		("F1", 46, Key(F1)),
		("F2", 47, Key(F2)),
		("F3", 48, Key(F3)),
		("F4", 49, Key(F4)),
		("F5", 50, Key(F5)),
		("F6", 51, Key(F6)),
		("F7", 52, Key(F7)),
		("F8", 53, Key(F8)),
		("F9", 54, Key(F9)),
		("F10", 55, Key(F10)),
		("F11", 56, Key(F11)),
		("F12", 57, Key(F12)),
		("Space", 58, Key(Space)),
		("Enter", 59, Key(Enter)),
		("Escape", 60, Key(Escape)),
		("Tab", 61, Key(Tab)),
		("Backspace", 62, Key(Backspace)),
		("ArrowUp", 63, Key(ArrowUp)),
		("ArrowDown", 64, Key(ArrowDown)),
		("ArrowLeft", 65, Key(ArrowLeft)),
		("ArrowRight", 66, Key(ArrowRight)),
		("ShiftLeft", 67, Key(ShiftLeft)),
		("ShiftRight", 68, Key(ShiftRight)),
		("ControlLeft", 69, Key(ControlLeft)),
		("ControlRight", 70, Key(ControlRight)),
		("AltLeft", 71, Key(AltLeft)),
		("AltRight", 72, Key(AltRight)),
		("MetaLeft", 73, Key(MetaLeft)),
		("MetaRight", 74, Key(MetaRight)),
		("Minus", 75, Key(Minus)),
		("Equal", 76, Key(Equal)),
		("BracketLeft", 77, Key(BracketLeft)),
		("BracketRight", 78, Key(BracketRight)),
		("Backslash", 79, Key(Backslash)),
		("Semicolon", 80, Key(Semicolon)),
		("Quote", 81, Key(Quote)),
		("Backquote", 82, Key(Backquote)),
		("Comma", 83, Key(Comma)),
		("Period", 84, Key(Period)),
		("Slash", 85, Key(Slash)),
		("CapsLock", 86, Key(CapsLock)),
		("Insert", 87, Key(Insert)),
		("Delete", 88, Key(Delete)),
		("Home", 89, Key(Home)),
		("End", 90, Key(End)),
		("PageUp", 91, Key(PageUp)),
		("PageDown", 92, Key(PageDown)),
		("NumpadAdd", 93, Key(NumpadAdd)),
		("NumpadSubtract", 94, Key(NumpadSubtract)),
		("NumpadMultiply", 95, Key(NumpadMultiply)),
		("NumpadDivide", 96, Key(NumpadDivide)),
		("NumpadDecimal", 97, Key(NumpadDecimal)),
		("NumpadEnter", 98, Key(NumpadEnter)),
		("F13", 99, Key(F13)),
		("F14", 100, Key(F14)),
		("F15", 101, Key(F15)),
		("F16", 102, Key(F16)),
		("F17", 103, Key(F17)),
		("F18", 104, Key(F18)),
		("F19", 105, Key(F19)),
		("F20", 106, Key(F20)),
		("F21", 107, Key(F21)),
		("F22", 108, Key(F22)),
		("F23", 109, Key(F23)),
		("F24", 110, Key(F24)),
		("IntlBackslash", 111, Key(IntlBackslash)),
		("IntlRo", 112, Key(IntlRo)),
		("IntlYen", 113, Key(IntlYen)),
		("ContextMenu", 114, Key(ContextMenu)),
		("NumLock", 115, Key(NumLock)),
		("ButtonPrimary", 128, Button(Primary)),
		("ButtonSecondary", 129, Button(Secondary)),
		("ButtonMiddle", 130, Button(Middle)),
		("ButtonBack", 131, Button(Back)),
		("ButtonForward", 132, Button(Forward)),
		("PadSouth", 160, Pad(South)),
		("PadEast", 161, Pad(East)),
		("PadWest", 162, Pad(West)),
		("PadNorth", 163, Pad(North)),
		("PadL1", 164, Pad(L1)),
		("PadR1", 165, Pad(R1)),
		("PadL2", 166, Pad(L2)),
		("PadR2", 167, Pad(R2)),
		("PadSelect", 168, Pad(Select)),
		("PadStart", 169, Pad(Start)),
		("PadL3", 170, Pad(L3)),
		("PadR3", 171, Pad(R3)),
		("PadDpadUp", 172, Pad(DpadUp)),
		("PadDpadDown", 173, Pad(DpadDown)),
		("PadDpadLeft", 174, Pad(DpadLeft)),
		("PadDpadRight", 175, Pad(DpadRight)),
		("PadGuide", 176, Pad(Guide)),
		("PadTouchpad", 177, Pad(Touchpad)),
		("PadPaddle1", 178, Pad(Paddle1)),
		("PadPaddle2", 179, Pad(Paddle2)),
		("PadPaddle3", 180, Pad(Paddle3)),
		("PadPaddle4", 181, Pad(Paddle4)),
		("PadConfirm", 190, Pad(Confirm)),
		("PadCancel", 191, Pad(Cancel)),
		("StickLeftUp", 224, StickTo(Left, Up)),
		("StickLeftDown", 225, StickTo(Left, Down)),
		("StickLeftToLeft", 226, StickTo(Left, ToLeft)),
		("StickLeftToRight", 227, StickTo(Left, ToRight)),
		("StickRightUp", 228, StickTo(Right, Up)),
		("StickRightDown", 229, StickTo(Right, Down)),
		("StickRightToLeft", 230, StickTo(Right, ToLeft)),
		("StickRightToRight", 231, StickTo(Right, ToRight)),
		("MouseDelta", 240, MouseDelta),
		("Wheel", 241, Wheel),
		("Zoom", 242, Zoom),
		("Gyro", 243, Gyro),
		("NotchUp", 244, Notch(Up)),
		("NotchDown", 245, Notch(Down)),
		("NotchToLeft", 246, Notch(ToLeft)),
		("NotchToRight", 247, Notch(ToRight)),
		("StickLeft", 248, Stick(Left)),
		("StickRight", 249, Stick(Right)),
		("TriggerLeft", 250, Trigger(Left)),
		("TriggerRight", 251, Trigger(Right)),
		("Unbound", 255, Unbound),
	]
}

numbered : Str, U64 -> Try(U8, [NotFound])
numbered = |text, limit|
	match U8.from_str(text) {
		Ok(n) => if (n.to_u64() < limit) Ok(n) else Err(NotFound)
		Err(_) => Err(NotFound)
	}

# ------------------------------------------------------------ tests

# 116 keys, each on its own bit, in the order of the hosts.
expect Source.code(Key(KeyA)) == 0 and Source.code(Key(NumpadEnter)) == 98 and Source.code(Key(F13)) == 99 and Source.code(Key(NumLock)) == 115

expect Source.table.fold(True, |all, (n, c, s)| all and Source.code(s) == c and Source.of_code(c) == s and Source.name(s) == n and Source.parse(n) == Ok(s))

expect [Virtual(0), Virtual(31), Area(0), Area(63)].fold(True, |all, s| all and Source.of_code(Source.code(s)) == s and Source.parse(Source.name(s)) == Ok(s))

expect Source.parse("KeyAA") == Err(NotFound) and Source.parse("Virtual32") == Err(NotFound) and Source.parse("Area") == Err(NotFound)

expect Source.label(Key(KeyQ)) == "Q" and Source.label(Key(Digit4)) == "4" and Source.label(Pad(South)) == "South" and Source.label(Button(Secondary)) == "Right click"
