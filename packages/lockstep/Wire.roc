import net.Reader

## What a seat says in a match in lockstep: the payloads of `Relay` from 16 on. `n` is the number of
## `Reader.number`.
##
## | First byte | Bytes |
## | --- | --- |
## | 16 turn | n turn, ahead, flags (1 pause after the turn, 2 a hash, 4 the times), n number and U32 of the hash, 8 times (`Clock`), then the orders in MessagePack |
## | 17 go on | n the turn of the pause |
## | 18 drop | seat, n the last turn heard from it |
Wire :: [].{
	Said : [Turn(Wire.Turn), GoOn(U64), Drop({ seat : U64, heard : U64 }), Nothing]

	## `print`: the number of a hash and the hash. `times`: 8 bytes, or none.
	Turn : { turn : U64, ahead : U64, pause : Bool, print : [No, Print({ number : U64, hash : U32 })], times : List(U8), orders : List(U8) }

	## `Nothing` for bytes that are no message of a match.
	said : List(U8) -> Wire.Said
	said = |payload| {
		(kind, r0) = Reader.of(payload).u8()
		match kind {
			16 => turn_of(r0)
			17 => {
				(after, r1) = r0.number()
				if (r1.bad) Nothing else GoOn(after)
			}
			18 => {
				(seat, r1) = r0.u8()
				(last, r2) = r1.number()
				if (r2.bad or seat >= 8) Nothing else Drop({ seat: seat.to_u64(), heard: last })
			}
			_ => Nothing
		}
	}

	## A turn without its orders, which the caller adds at the end.
	turn : { turn : U64, ahead : U64, pause : Bool, print : [No, Print({ number : U64, hash : U32 })], times : List(U8) } -> List(U8)
	turn = |t| {
		has_times = t.times.len() == 8
		flags = (if (t.pause) 1.U8 else 0) + (if (t.print == No) 0.U8 else 2) + (if (has_times) 4.U8 else 0)
		head = Reader.put_number([16], t.turn).append(t.ahead.to_u8_wrap()).append(flags)
		with_print = match t.print {
			Print({ number, hash }) => Reader.put_u32(Reader.put_number(head, number), hash)
			No => head
		}
		if (has_times) with_print.concat(t.times) else with_print
	}

	go_on : U64 -> List(U8)
	go_on = |after| Reader.put_number([17], after)

	drop : { seat : U64, heard : U64 } -> List(U8)
	drop = |d| Reader.put_number([18, d.seat.to_u8_wrap()], d.heard)
}

turn_of : Reader -> Wire.Said
turn_of = |r0| {
	(turn, r1) = r0.number()
	(ahead, r2) = r1.u8()
	(flags, r3) = r2.u8()
	(print, r4) = if flags.bitwise_and(2) != 0 {
		(number, a) = r3.number()
		(hash, b) = a.u32()
		(Print({ number, hash }), b)
	} else {
		(No, r3)
	}
	(times, r5) = if (flags.bitwise_and(4) != 0) r4.take(8) else ([], r4)
	if r5.bad or flags >= 8 {
		Nothing
	} else {
		Turn({ turn, ahead: ahead.to_u64(), pause: flags.bitwise_and(1) != 0, print, times, orders: r5.bytes.drop_first(r5.at) })
	}
}

# ------------------------------------------------------------ tests

expect {
	t = { turn: 300, ahead: 2, pause: True, print: Print({ number: 30, hash: 0xAABB_CCDD }), times: [1, 2, 3, 4, 5, 6, 7, 8] }
	quiet = { turn: 1, ahead: 3, pause: False, print: No, times: [] }
	Wire.said(Wire.turn(t).concat([9, 9])) == Turn({ turn: 300, ahead: 2, pause: True, print: t.print, times: t.times, orders: [9, 9] })
		and Wire.said(Wire.turn(quiet)) == Turn({ turn: 1, ahead: 3, pause: False, print: No, times: [], orders: [] }) and Wire.turn(quiet).len() == 4
}

expect Wire.said(Wire.go_on(200)) == GoOn(200) and Wire.said(Wire.drop({ seat: 3, heard: 900 })) == Drop({ seat: 3, heard: 900 }) and Wire.said([18, 8, 1]) == Nothing and Wire.said([]) == Nothing

# Every cut of a message is nothing, and never a crash.
expect {
	full = Wire.turn({ turn: 300, ahead: 2, pause: True, print: Print({ number: 30, hash: 1 }), times: List.repeat(1, 8) })
	List.repeat({}, full.len()).map_with_index(|_, i| full.take_first(i)).all(|b| Wire.said(b) == Nothing)
}
