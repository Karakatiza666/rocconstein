import phys.Phys
import rb.Game
import rb.Store
import Body

## Which entity a body belongs to, for contacts and rays. `k` is a tag of the game:
##
##     Who : [Crate(Store.Id), Player(Store.Id)]
##
##     Owners.fill("own crates", owners, |w| w.crates, |id, _| Crate(id)),   # after `Bodies.drive`
##
##     match g.read(|w| w.owners.of(hit.b)) {
##         Ok(Crate(id)) => g.update(crates, id, Crate.crack)
##         _ => g
##     }
Owners(k) :: { slots : List([Nobody, Own({ gen : U32, who : k })]), filled : Bool }.{

	## `capacity`: that of the physics world.
	new : U32 -> Owners(k)
	new = |capacity| { slots: List.repeat(Nobody, capacity.to_u64()), filled: False }

	## In `phases`, after `Bodies.drive`: the owner of each body of a store. `who` runs once for each
	## body, so its answer must not depend on what changes later.
	fill : Str, Game.Lens(w, Owners(k), Store.Both(Store(e), {}), {}), (w -> Store(e)), (Store.Id, e -> k) -> Game.Phase(w, i, ev, c, x) where [e.body : e -> Body]
	fill = |name, owners, all, who| Game.run(
		name,
		# With the store alone in place of `Both`, nightly-2026-12-16 copied the slots.
		|g, _| g.through(owners, { r: g.read(all), q: {}, pad: [] }, |{ slots, filled: _ }, { r: store, .. }| (store.fold({ slots, filled: True }, |acc, id, e| own(acc, id, e, who)), {})).0,
	)

	## For a body with no entity, such as a wall.
	set : Owners(k), Phys.Body, k -> Owners(k)
	set = |{ slots, filled: _ }, body, who| { slots: slots.set(body.slot().to_u64(), Own({ gen: body.gen(), who })) ?? [], filled: True }

	drop : Owners(k), Phys.Body -> Owners(k)
	drop = |{ slots, filled }, body| {
		i = body.slot().to_u64()
		mine = match slots.get(i) {
			Ok(Own(o)) => o.gen == body.gen()
			_ => False
		}
		{ slots: if (mine) slots.set(i, Nobody) ?? [] else slots, filled }
	}

	## `Nobody`: the body has no owner. An owner stays after its entity died, until the slot of the
	## body has a new one, so the last contacts of an entity still name it. The call stops the game
	## when nothing ever gave an owner, because then `fill` is missing.
	of : Owners(k), Phys.Body -> Try(k, [Nobody])
	of = |owners, body| {
		if !owners.filled {
			crash "Owners.of: no body ever got an owner. Put `Owners.fill` for each store with bodies into the `phases` of the spec"
		}
		match owners.slots.get(body.slot().to_u64()) {
			Ok(Own(o)) => if (o.gen == body.gen()) Ok(o.who) else Err(Nobody)
			_ => Err(Nobody)
		}
	}
}

own : Owners(k), Store.Id, e, (Store.Id, e -> k) -> Owners(k) where [e.body : e -> Body]
own = |{ slots, filled }, id, e, who|
	match e.body().id() {
		Ok(body) => {
			i = body.slot().to_u64()
			known = match slots.get(i) {
				Ok(Own(o)) => o.gen == body.gen()
				_ => False
			}
			{ slots: if (known) slots else slots.set(i, Own({ gen: body.gen(), who: who(id, e) })) ?? [], filled }
		}
		Err(_) => { slots, filled }
	}

# ------------------------------------------------------------ tests

Who : [Crate(U32), Wall]

Prop := { body : Body }.{
	body : Prop -> Body
	body = |b| b.body

	pose3 : Prop -> Store.Pose3
	pose3 = |b| b.body.at
}

W : { owners : Owners(Who), boxes : Store(Prop) }

owners_of : Game.Lens(W, Owners(Who), b, c)
owners_of = |w, b, f| {
	(a, c) = f(w.owners, b)
	({ ..w, owners: a }, c)
}

body_at : U32, U32 -> Phys.Body
body_at = |slot, gen| Phys.Body.make(slot, gen)

boxes_with : List(Body) -> Store(Prop)
boxes_with = |list| {
	empty : Store(Prop)
	empty = Store.with_capacity3(4)
	list.fold(empty, |s, body| s.spawn3({ body: body }).0)
}

tied : U32, U32 -> Body
tied = |slot, gen| Body.of(body_at(slot, gen), Phys.identity)

# One run of `fill` over these boxes.
refilled : Owners(Who), List(Body) -> Owners(Who)
refilled = |owners, list| {
	spec : Game.Spec(W, {}, {}, [Nothing], {})
	spec = { step_ns: 1000, max_steps: 1, events: 1, cues: { room: 1, window: 0 }, stores: [], phases: [Owners.fill("own", owners_of, |w| w.boxes, |id, _| Crate(id.parts().slot))], huds: [], merge: |a, _| a }
	Game.one(spec, Game.start(spec, { owners, boxes: boxes_with(list) }), {}, {}).0.user.owners
}

expect {
	owners = refilled(Owners.new(4), [tied(2, 0), Body.new(Phys.identity), tied(1, 5)])
	owners.of(body_at(2, 0)) == Ok(Crate(0)) and owners.of(body_at(1, 5)) == Ok(Crate(2)) and owners.of(body_at(0, 0)) == Err(Nobody)
}

# An owner stays after its entity, until the slot has a new body. Another generation is another body.
expect {
	owners = refilled(refilled(Owners.new(4), [tied(2, 0)]), [])
	reused = refilled(owners, [Body.new(Phys.identity), tied(2, 1)])
	owners.of(body_at(2, 0)) == Ok(Crate(0)) and owners.of(body_at(2, 1)) == Err(Nobody)
		and reused.of(body_at(2, 1)) == Ok(Crate(1)) and reused.of(body_at(2, 0)) == Err(Nobody)
}

# The owner of a body is asked for once.
expect refilled(Owners.new(4).set(body_at(2, 0), Wall), [tied(2, 0)]).of(body_at(2, 0)) == Ok(Wall)

# A phase with no entity counts as refilled. A slot past the capacity has no owner.
expect refilled(Owners.new(4), []).of(body_at(9, 0)) == Err(Nobody)

expect {
	owners = Owners.new(4).set(body_at(3, 1), Wall)
	stale = owners.drop(body_at(3, 0)).drop(body_at(9, 0))
	stale.of(body_at(3, 1)) == Ok(Wall) and stale.drop(body_at(3, 1)).of(body_at(3, 1)) == Err(Nobody)
}
