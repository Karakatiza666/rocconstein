import Source

## Touch controls drawn by the game: regions of the canvas. A touch belongs to the first area
## that holds the place where it started, and keeps it when it leaves, so areas have no state.
## `Bindings.with_areas` numbers them for `Area(n)` bindings.
Touch :: [].{

	## The rect is in parts of the surface, 0 to 1, from the top left.
	##
	## `Press`: a button. `Look`: the motion of its touches, in CSS px. `Pinch`: the change of the
	## distance of two touches, in CSS px. `Swipe`: a press when a touch ends 40 px or more from its
	## start, that way, within 500 ms. `Joystick`: a stick of `radius` CSS px. A floating one has its
	## centre where the touch started, else in the middle of the area.
	Area : {
		x : F32,
		y : F32,
		width : F32,
		height : F32,
		kind : [Press, Look, Pinch, Swipe(Source.Way), Joystick({ radius : F32, floating : Bool })],
	}

	## The joystick of an area, to draw it: the centre and the knob in device px.
	View : [Idle, Held({ base_x : F32, base_y : F32, knob_x : F32, knob_y : F32 })]

	## The first area that holds the point (in parts of the surface). The count of areas when none does.
	at : List(Touch.Area), F32, F32 -> U64
	at = |areas, x, y| {
		var $i = 0.U64
		for a in areas {
			if x >= a.x and x < a.x + a.width and y >= a.y and y < a.y + a.height {
				break
			}
			$i = $i + 1
		}
		$i
	}

	## What the area `n` shows, from the input block `c`. `Idle` when it is no joystick or no touch
	## holds it.
	view : List(Touch.Area), U64, c -> Touch.View where [c.more_word : c, U64 -> U32]
	view = |areas, n, c|
		match areas.get(n) {
			Err(_) => Idle
			Ok(area) =>
				match area.kind {
					Joystick({ radius, floating }) => {
						width = c.more_word(32).to_f32()
						height = c.more_word(33).to_f32()
						reach = radius * F32.from_bits(c.more_word(34))
						var $view : Touch.View
						var $view = Idle
						var $i = 0.U64
						while $i < 10 {
							first = 72 + 8 * $i
							info = c.more_word(first)
							start_x = F32.from_bits(c.more_word(first + 5))
							start_y = F32.from_bits(c.more_word(first + 6))
							if info != 0 and info.bitwise_and(12) == 0 and Touch.at(areas, start_x / width, start_y / height) == n {
								base_x = if (floating) start_x else (area.x + area.width / 2) * width
								base_y = if (floating) start_y else (area.y + area.height / 2) * height
								dx = F32.from_bits(c.more_word(first + 1)) - base_x
								dy = F32.from_bits(c.more_word(first + 2)) - base_y
								len = (dx * dx + dy * dy).sqrt()
								k = if (len > reach and len > 0) reach / len else 1
								$view = Held({ base_x, base_y, knob_x: base_x + dx * k, knob_y: base_y + dy * k })
								break
							}
							$i = $i + 1
						}
						$view
					}
					_ => Idle
				}
		}
}
