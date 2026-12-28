import phys.Phys

## A joint that an entity keeps, so that a save holds it:
##
##     Lamp := { body : Body, rope : [Free, Hangs(Joint)] }
##
## The handle counts in the world that made it, and after a load in a world that resumed from the
## save (`Sim.resumed`). After any other load, the function of `Reload.joints` makes the joint
## again and gives the entity the new handle.
Joint := { handle : Phys.Joint }.{
	of : Phys.Joint -> Joint
	of = |joint| { handle: joint }

	handle : Joint -> Phys.Joint
	handle = |j| j.handle

	is_eq : Joint, Joint -> Bool
	is_eq = |a, b| a.handle == b.handle

	## A save holds the two numbers of the handle.
	encoder_for : encoding -> (Joint, state -> Try(state, err))
		where [encoding.encode_str : Str, state -> Try(state, err)]
	encoder_for = |_encoding| {
		Encoding : encoding

		|joint, state| Encoding.encode_str(text_of(joint.handle), state)
	}

	parser_for : encoding -> (state -> Try({ value : Joint, rest : state }, err))
		where [encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err)]
	parser_for = |encoding| {
		Encoding : encoding

		|state| {
			parsed = Encoding.parse_str(encoding, state)?
			Ok({ value: { handle: handle_of(parsed.value) }, rest: parsed.rest })
		}
	}
}

text_of : Phys.Joint -> Str
text_of = |j| "${j.slot().to_str()}:${j.gen().to_str()}"

# Text that is not of this form names a joint that no world gives out.
handle_of : Str -> Phys.Joint
handle_of = |text|
	match text.split_on(":") {
		[slot, gen] =>
			match (U32.from_str(slot), U32.from_str(gen)) {
				(Ok(s), Ok(g)) => Phys.Joint.make(s, g)
				_ => no_joint
			}
		_ => no_joint
	}

no_joint : Phys.Joint
no_joint = Phys.Joint.make(0xFFFF_FFFF, 0xFFFF_FFFF)

# Tests.

expect {
	joint = Phys.Joint.make(12, 3)
	handle_of(text_of(joint)) == joint and text_of(joint) == "12:3"
}

expect ["", "1", "1:2:3", "a:1", "1:b", "4294967296:0"].all(|text| handle_of(text) == no_joint)
