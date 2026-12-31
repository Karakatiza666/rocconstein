## A random number of a key. The same key gives the same number on every target and in every
## order of the calls, so a simulation keeps no state for it:
##
##     dice = |salt| Random.at({ seed: tick, key: soldier, salt })
##     hits = dice(1).unit() < 0.3
##     harm = 5 + dice(2).below(6)
##
## `seed`: what differs between games or steps. `key`: which one of many. `salt`: which of the
## numbers that one thing needs. The numbers of near keys, seeds and salts look independent. Do
## not use it for secrets.
Random :: { bits : U32 }.{

	at : { seed : U32, key : U32, salt : U32 } -> Random
	at = |{ seed, key, salt }| {
		a = key.times_wrap(2654435761).bitwise_xor(seed.times_wrap(40503)).bitwise_xor(salt.times_wrap(0x9E37_79B9))
		b = a.bitwise_xor(a.shr_zf_wrap(15)).times_wrap(2246822519)
		c = b.bitwise_xor(b.shr_zf_wrap(13)).times_wrap(3266489917)
		{ bits: c.bitwise_xor(c.shr_zf_wrap(16)) }
	}

	## All 32 bits. The key with `seed`, `key` and `salt` 0 gives 0.
	bits : Random -> U32
	bits = |r| r.bits

	## From 0, below 1, in steps of 2^-24.
	unit : Random -> F32
	unit = |r| r.bits.shr_zf_wrap(8).to_f32() / 16777216

	## From `low` to `high`. Rounding can give `high`.
	between : Random, F32, F32 -> F32
	between = |r, low, high| low + (high - low) * r.unit()

	## A whole number from 0 to `n - 1`, and 0 for `n` 0. The chance of each differs by at most
	## 1 in 2^32.
	below : Random, U32 -> U32
	below = |r, n| (r.bits.to_u64() * n.to_u64()).shr_zf_wrap(32).to_u32_wrap()
}

# ------------------------------------------------------------ tests

# Computed apart from this code, with JavaScript.
expect Random.at({ seed: 1, key: 2, salt: 3 }).bits() == 0x857D_03C3
expect Random.at({ seed: 7, key: 100000, salt: 4 }).bits() == 0xA223_C2B3
expect Random.at({ seed: 0, key: 0, salt: 0 }).bits() == 0

of : U32 -> Random
of = |word| { bits: word }

expect of(0).unit() == 0 and of(0x8000_0000).unit() == 0.5 and of(0xFFFF_FFFF).unit() < 1
expect of(0).between(-2, 6) == -2 and of(0x8000_0000).between(-2, 6) == 2
expect of(0).below(6) == 0 and of(0x7FFF_FFFF).below(6) == 2 and of(0xFFFF_FFFF).below(6) == 5
expect of(0xFFFF_FFFF).below(0) == 0 and of(0xFFFF_FFFF).below(0xFFFF_FFFF) == 0xFFFF_FFFE

# Each face of a die comes up in 4,000 throws as often as by chance (667, standard deviation 24).
expect {
	throws = List.repeat({}, 4000).map_with_index(|_, i| Random.at({ seed: 9, key: i.to_u32_wrap(), salt: 1 }).below(6))
	[0, 1, 2, 3, 4, 5].all(
		|face| {
			n = throws.count_if(|t| t == face)
			n > 570 and n < 764
		},
	)
}
