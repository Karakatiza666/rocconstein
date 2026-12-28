## What an entity looks like: a model, a colour (0xAABBGGRR, r in the low byte) and three scales. `model` is a
## `Handle.Model` id. Ids 0 to 4 are the built-in models of pack 0.
import Handle

Look := { model : U32, colour : U32, sx : F32, sy : F32, sz : F32 }.{
	encoder_for : _
	parser_for : _

	## A box with the half sizes `sx`, `sy` and `sz`.
	box : F32, F32, F32, U32 -> Look
	box = |sx, sy, sz, colour| { model: 0, colour, sx, sy, sz }

	## A ball with radius `r`.
	ball : F32, U32 -> Look
	ball = |r, colour| { model: 1, colour, sx: r, sy: r, sz: r }

	## A capsule along y with radius `r`. `half` is half the length of its straight part.
	capsule : F32, F32, U32 -> Look
	capsule = |r, half, colour| { model: 2, colour, sx: r, sy: half, sz: r }

	## A model of a pack, at its own size and colours.
	model : Handle.Model -> Look
	model = |m| { model: m.id, colour: 0xFFFF_FFFF, sx: 1, sy: 1, sz: 1 }

	## `colour` multiplies the colours of the model.
	tint : Look, U32 -> Look
	tint = |l, colour| { ..l, colour }

	scale : Look, F32 -> Look
	scale = |l, k| { ..l, sx: l.sx * k, sy: l.sy * k, sz: l.sz * k }

	## Engine: a `Thing` of `scene` can own a look.
	to_thing_part : Look -> [LookPart(Look)]
	to_thing_part = |l| LookPart(l)
}

# The built-in shapes are the models 0 to 2, and `scale` and `tint` keep the model.
expect {
	crate : Handle.Model
	crate = { id: 65539 }
	look = Look.model(crate).scale(2).tint(0xFF00_00FF)
	Look.box(1, 2, 3, 0).model == 0 and Look.ball(2, 0).sz == 2 and Look.capsule(1, 3, 0).sy == 3 and look.model == 65539 and look.colour == 0xFF00_00FF and look.sx == 2 and look.sz == 2
}

# A save of an entity can hold its look, and `scene` can own one.
expect {
	look = Look.box(1, 2, 3, 0xFF00_00FF)
	back : Try(Look, [InvalidJson(Str)])
	back = Json.parse(Json.to_str_try(look) ?? crash "the look cannot be saved")
	LookPart(owned) = look.to_thing_part()
	back.map_ok(|l| (l.model, l.colour, l.sx, l.sy, l.sz)) == Ok((0, 0xFF00_00FF, 1, 2, 3)) and owned.sy == 2
}
