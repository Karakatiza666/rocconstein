import phys.Phys

## For `Body` and `Bodies` only: how a `Body` is tied to a body of the physics world. `New`,
## `Loaded` and `Saved` wait for one. Their number counts the drives that nothing took. `Saved`
## has the handle that a save held, which counts only in a `Sim` that resumed from that save.
## `stage`: the last phase that saw the body.
Tie := [New(U32), Loaded(U32), Saved({ id : Phys.Body, stage : Tie.Stage, asks : U32 }), Has({ id : Phys.Body, stage : Tie.Stage })].{

	## `Fresh`: no phase yet. `Dead`: `Bodies.drive` removed the body.
	Stage : [Fresh, Followed, Driven, Dead]

	## A save holds `new`, or the handle and the stage, or nothing for a body that waits.
	encoder_for : encoding -> (Tie, state -> Try(state, err))
		where [encoding.encode_str : Str, state -> Try(state, err)]
	encoder_for = |_encoding| {
		Encoding : encoding

		|tie, state| Encoding.encode_str(text_of(tie), state)
	}

	parser_for : encoding -> (state -> Try({ value : Tie, rest : state }, err))
		where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err)]
	parser_for = |encoding| {
		Encoding : encoding

		|state| {
			parsed = Encoding.parse_str(encoding, state)?
			Ok({ value: tie_of(parsed.value), rest: parsed.rest })
		}
	}

	## One more drive. The phases take the drives of a body in each step, so many of them on a tie
	## that waits mean that no phase serves the store of the entity.
	asked : Tie -> Tie
	asked = |tie| match tie {
		New(n) => New(counted(n))
		Loaded(n) => Loaded(counted(n))
		Saved(h) => Saved({ ..h, asks: counted(h.asks) })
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

text_of : Tie -> Str
text_of = |tie| match tie {
	New(_) => "new"
	Loaded(_) => ""
	Saved(h) => handle_text(h.id, h.stage)
	Has(h) => handle_text(h.id, h.stage)
}

handle_text : Phys.Body, Tie.Stage -> Str
handle_text = |id, stage| {
	n = match stage {
		Fresh => "0"
		Followed => "1"
		Driven => "2"
		Dead => "3"
	}
	"${id.slot().to_str()}:${id.gen().to_str()}:${n}"
}

# Text that is not of this form is a body that waits.
tie_of : Str -> Tie
tie_of = |text| {
	if text == "new" {
		return New(0)
	}
	match text.split_on(":") {
		[slot, gen, stage] =>
			match (U32.from_str(slot), U32.from_str(gen), stage_of(stage)) {
				(Ok(s), Ok(g), Ok(at)) => Saved({ id: Phys.Body.make(s, g), stage: at, asks: 0 })
				_ => Loaded(0)
			}
		_ => Loaded(0)
	}
}

stage_of : Str -> Try(Tie.Stage, [Bad])
stage_of = |text|
	if text == "0" {
		Ok(Fresh)
	} else if text == "1" {
		Ok(Followed)
	} else if text == "2" {
		Ok(Driven)
	} else if text == "3" {
		Ok(Dead)
	} else {
		Err(Bad)
	}

# Tests.

# What a tie reads back as: the kind, its count and its text.
back : Tie -> (Str, U32, Str)
back = |tie| {
	got = tie_of(text_of(tie))
	(kind, n) = match got {
		New(count) => ("new", count)
		Loaded(count) => ("loaded", count)
		Saved(h) => ("saved", h.asks)
		Has(_) => ("has", 0)
	}
	(kind, n, text_of(got))
}

# What a save holds of each tie: a new one stays new, a loaded one loaded, and a handle and its
# stage come back as a saved one.
expect {
	id = Phys.Body.make(12, 3)
	stages : List(Tie.Stage)
	stages = [Fresh, Followed, Driven, Dead]
	texts = ["12:3:0", "12:3:1", "12:3:2", "12:3:3"]
	back(New(4)) == ("new", 0, "new") and back(Loaded(4)) == ("loaded", 0, "")
		and stages.map(|stage| back(Has({ id, stage }))) == texts.map(|text| ("saved", 0, text))
		and stages.map(|stage| back(Saved({ id, stage, asks: 5 }))) == texts.map(|text| ("saved", 0, text))
}

# Text of no such form is a body that waits.
expect ["x", "1:2", "1:2:4", "a:2:1", "1:b:1", "1:2:1:0", "4294967296:0:0"].all(
	|text| match tie_of(text) {
		Loaded(0) => True
		_ => False
	},
)
