## Which devices a mapper reads: one player has them all, a split screen gives each player a
## gamepad.
Seat := { keyboard : Bool, touch : Bool, pads : U64 }.{
	## One player: every device. `pads` holds a bit for each of the gamepads 0 to 3.
	all : Seat
	all = { keyboard: True, touch: True, pads: 15 }

	## The gamepad `n` alone.
	pad : U64 -> Seat
	pad = |n| { keyboard: False, touch: False, pads: 1.U64.shl_wrap(n.to_u8_wrap()).bitwise_and(15) }

	## A gamepad outside the mask `taken` that pressed Start or South: the next player.
	joining : c, U64 -> Try(U64, [NoOne]) where [c.more_word : c, U64 -> U32]
	joining = |c, taken| {
		var $found = Err(NoOne)
		var $i = 0.U64
		while $i < 4 {
			# Start is bit 9 of the pressed buttons, South bit 0.
			if taken.shr_zf_wrap($i.to_u8_wrap()).bitwise_and(1) == 0 and c.more_word(42 + 8 * $i).bitwise_and(0x201) != 0 {
				$found = Ok($i)
				break
			}
			$i = $i + 1
		}
		$found
	}
}
