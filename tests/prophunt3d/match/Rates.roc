import Party

## How many bytes a match of prop hunt needs, when all players walk, turn and shoot the whole time.
Rates := [].{

	## Bytes for each second, with the headers. `down`, `up`: of the player who gets or sends the most.
	## `owner_up`: of the owner, for all the others together.
	of : U64 -> { down : U64, up : U64, owner_up : U64 }
	of = |n| {
		picks = List.repeat({}, n).map_with_index(|_, i| if (i % 3 == 1) 1.U32 else 2)
		begun = picks.fold_with_index(Party.new(picks, Party.clean, 0), |p, _, i| p.does(i, Roams(i))).run(2000)
		seconds = 6
		ran = begun.run(seconds * 1000)
		rate = |i| {
			(a, b) = (begun.machine(i), ran.machine(i))
			{ down: (b.bytes - a.bytes) // seconds, up: (b.sent - a.sent) // seconds }
		}
		others = List.repeat({}, n - 1).map_with_index(|_, i| rate(i + 1))
		{ down: others.fold(0, |m, r| m.max(r.down)), up: others.fold(0, |m, r| m.max(r.up)), owner_up: rate(0).up }
	}
}

# The design has 13 kB/s down for a player and 2 kB/s up.
expect {
	r = Rates.of(2)
	r.down <= 5000 and r.up <= 2600 and r.owner_up <= 5000
}

expect {
	r = Rates.of(8)
	r.down <= 8000 and r.up <= 2600 and r.owner_up <= 7 * 8000
}

expect {
	r = Rates.of(16)
	r.down <= 13000 and r.up <= 2600 and r.owner_up <= 15 * 13000
}
