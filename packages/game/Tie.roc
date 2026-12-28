import phys.Phys

## For `Body` and `Bodies` only: how a `Body` is tied to a body of the physics world. `New` and
## `Loaded` wait for one. Their number counts the drives that nothing took. `stage`: the last phase
## that saw the body.
Tie := [New(U32), Loaded(U32), Has({ id : Phys.Body, stage : Tie.Stage })].{

	## `Fresh`: no phase yet. `Dead`: `Bodies.drive` removed the body.
	Stage : [Fresh, Followed, Driven, Dead]

	## A handle means nothing in another world, so a save does not hold it.
	encoder_for : encoding -> (Tie, state -> Try(state, err))
		where [encoding.encode_str : Str, state -> Try(state, err)]
	encoder_for = |_encoding| {
		Encoding : encoding

		|_, state| Encoding.encode_str("", state)
	}

	parser_for : encoding -> (state -> Try({ value : Tie, rest : state }, err))
		where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err)]
	parser_for = |encoding| {
		Encoding : encoding

		|state| {
			parsed = Encoding.parse_str(encoding, state)?
			Ok({ value: Loaded(0), rest: parsed.rest })
		}
	}

	## One more drive. The phases take the drives of a body in each step, so many of them on a tie
	## that waits mean that no phase serves the store of the entity.
	asked : Tie -> Tie
	asked = |tie| match tie {
		New(n) => New(counted(n))
		Loaded(n) => Loaded(counted(n))
		Has(h) => Has(h)
	}
}

most_asks : U32
most_asks = 64

counted : U32 -> U32
counted = |n|
	if n >= most_asks {
		crash "Body: an entity asked its body to move ${most_asks.to_str()} times, and it has no body. Put `Bodies.follow` and `Bodies.drive` for its store into the `phases` of the spec. If they are there, the physics world is full: raise its `capacity`"
	} else {
		n + 1
	}
