import phys.Phys
import Tie

## The body of an entity in a physics world. An entity holds one and has the methods `body`,
## `with_body` and `spec`. The phases `Bodies.follow` and `Bodies.drive` do the rest: they put the
## body into the world, write `at`, `v`, `spin` and `grounded`, and hand over what the entity asks:
##
##     Crate := { body : Body, hp : U32 }.{
##         spec = |c| Phys.solid(Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), c.body.at)
##         ..
##     }
##     g.spawn3(crates, { body: Body.new(at), hp: 3 })
##
## | Field | Meaning |
## | --- | --- |
## | `at` | the pose in the view of the step, or the first pose |
## | `v`, `spin` | linear and angular velocity, for a world with `out.velocities`. Else they stay as they are |
## | `grounded` | a character that stands on the ground |
## | `ask` | what the body should do in this step (`do`) |
## | `tie` | of the engine |
##
## A save keeps all of it. After a load the entity waits for a new body, unless its `Sim` resumed
## from the save (`Sim.resumed`): then it keeps the body that it had.
Body := { tie : Tie, at : Phys.Pose, v : Body.Vec, spin : Body.Vec, grounded : Bool, ask : [Rest, Do(Phys.Drive)] }.{
	# Written out, and not derived: with a derived codec here, nightly-2026-12-28 crashes on the
	# derived codec of an entity that has a body and also a field of a type from here, such as
	# `home : Phys.Pose`.
	encoder_for = |encoding| {
		Shape : Kept
		encode = Shape.encoder_for(encoding)
		|{ tie, at, v, spin, grounded, ask }, state| encode({ tie, at, v, spin, grounded, ask }, state)
	}

	parser_for = |encoding| {
		Shape : Kept
		parse = Shape.parser_for(encoding)
		|state|
			match parse(state) {
				Ok({ value: { tie, at, v, spin, grounded, ask }, rest }) => Ok({ value: Body.{ tie, at, v, spin, grounded, ask }, rest })
				Err(e) => Err(e)
			}
	}

	Vec : { x : F32, y : F32, z : F32 }

	## For a new entity. It gets its body from its `spec` in the next `Bodies` phase.
	new : Phys.Pose -> Body
	new = |at| { tie: New(0), at, v: zero, spin: zero, grounded: False, ask: Rest }

	## For a body that the game added to the world itself, such as one with joints.
	of : Phys.Body, Phys.Pose -> Body
	of = |handle, at| Body.new(at).linked(handle, Fresh)

	## The handle, for joints, asks and drives. `Waits`: the entity has no body yet.
	id : Body -> Try(Phys.Body, [Waits])
	id = |b| match b.tie {
		Has({ id: handle, .. }) => Ok(handle)
		_ => Err(Waits)
	}

	## True for the body of a contact.
	is : Body, Phys.Body -> Bool
	is = |b, other| b.id() == Ok(other)

	## What the body should do in this step. The last call of a step counts.
	do : Body, Phys.Drive -> Body
	do = |b, drive| { ..b, tie: b.tie.asked(), ask: Do(drive) }

	## Walk with a speed in m/s, for a character. `jump`: the speed of a jump, 0 for none.
	walk : Body, { x : F32, z : F32 }, F32 -> Body
	walk = |b, to, jump| b.do(Move({ dx: to.x, dy: jump, dz: to.z, jump: jump > 0 }))

	## Wait for a body again: for entities that move to a new `Sim`. It does not remove the old body.
	unlink : Body -> Body
	unlink = |b| match b.tie {
		Has(_) => { ..b, tie: Loaded(0) }
		Saved(_) => { ..b, tie: Loaded(0) }
		_ => b
	}

	## Engine: the body with this handle.
	linked : Body, Phys.Body, Tie.Stage -> Body
	linked = |b, handle, stage| { ..b, tie: Has({ id: handle, stage }) }
}

zero : Body.Vec
zero = { x: 0, y: 0, z: 0 }

# What a save holds of a body.
Kept := { tie : Tie, at : Phys.Pose, v : Body.Vec, spin : Body.Vec, grounded : Bool, ask : [Rest, Do(Phys.Drive)] }.{
	encoder_for : _
	parser_for : _
}
