import core.Game
import scene.Part
import scene.Ref
import scene.Rig
import scene.Rope

## The rigs of the checks: a crane with a platform, a sliding door, a lift, a press and a comb with
## many parts.
Machines :: [].{
	names : { platform : Ref, boom : Ref, leaf : Ref }
	names = { platform: Ref.of("platform"), boom: Ref.of("boom"), leaf: Ref.of("leaf") }

	State : { slew : F32, luff : F32, reach : F32, open : F32 }

	home : Machines.State
	home = { slew: 0, luff: 0, reach: 0, open: 0 }

	slew : Game.Lens(Machines.State, F32, b, c)
	slew = |s, b, f| {
		(a, c) = f(s.slew, b)
		({ ..s, slew: a }, c)
	}

	luff : Game.Lens(Machines.State, F32, b, c)
	luff = |s, b, f| {
		(a, c) = f(s.luff, b)
		({ ..s, luff: a }, c)
	}

	reach : Game.Lens(Machines.State, F32, b, c)
	reach = |s, b, f| {
		(a, c) = f(s.reach, b)
		({ ..s, reach: a }, c)
	}

	open : Game.Lens(Machines.State, F32, b, c)
	open = |s, b, f| {
		(a, c) = f(s.open, b)
		({ ..s, open: a }, c)
	}

	## The platform is 2 m above the ground and 5 m from the mast. It goes down by `reach`.
	crane : Rig.Built(Machines.State)
	crane = Rig.new({}).parts([
		Part.box(1, 0.3, 1).on(0, 0.3, 0).parts([
			Part.box(0.3, 3, 0.3).on(0, 0.3, 0).hinge(Y, slew).speed(0.6).centre(0, 3, 0).parts([
				Part.box(0.2, 0.2, 3).on(0, 3, 0).hinge(X, luff).limits(-0.6, 0.1).speed(0.3).centre(0, 0, 3).named(names.boom).parts([
					# The turns around it give the second hinge the other direction, so the platform stays level.
					Part.box(1, 0.1, 1).on(0, 0, 2).turn(Y, 3.1415927).hinge(X, luff).limits(-0.6, 0.1).speed(0.3).turn(Y, 3.1415927).slide(Y, reach).limits(-3.9, 0).speed(1).centre(0, -4.6, 0).named(names.platform),
				]),
			]),
		]),
	]).ropes([Rope.between(names.boom, names.platform, 6)]).build()

	## A leaf of 2 by 2 m that closes along +x: its edge is at `open` + 1.
	door : Rig.Built(Machines.State)
	door = Rig.new({}).parts([
		Part.new({}).parts([Part.box(1, 1, 0.1).on(0, 1, 0).slide(X, open).limits(-2, 0.4).speed(1).named(names.leaf)]),
	]).build()

	## The same door that stops for nothing.
	press : Rig.Built(Machines.State)
	press = Rig.new({}).parts([Part.box(1, 1, 0.1).on(0, 1, 0).slide(X, open).limits(-2, 0).speed(1).crushes().named(names.leaf)]).build()

	## A door with a second leaf, for a save of `door`.
	wide_door : Rig.Built(Machines.State)
	wide_door = Rig.new({}).parts([
		Part.box(1, 1, 0.1).on(0, 1, 4).slide(X, reach).limits(-3, 3).speed(0.5).named(Ref.of("new")),
		Part.box(1, 1.5, 0.1).on(0, 1.5, 0).slide(X, open).limits(-1, 0).speed(1).named(names.leaf),
	]).build()

	lift : Rig.Built(Machines.State)
	lift = Rig.new({}).parts([Part.box(1, 0.1, 1).slide(Y, open).limits(0, 4).speed(1.5).named(names.leaf)]).build()

	## `n` parts in arms of 8 that turn, `bodies` of them with a shape.
	comb : U64, U64 -> Rig.Built(Machines.State)
	comb = |n, bodies| {
		part = |i| if (i < bodies) Part.box(0.1, 0.5, 0.1) else Part.new({})
		arm = |first, count| {
			link = |k| part(first + k).on(0, 0.5, 0).hinge(X, luff).speed(0.2).centre(0, 0.5, 0)
			whole = List.repeat({}, count - 2).map_with_index(|_, k| link(k + 1)).fold_rev(link(count - 1), |outer, inner| outer.parts([inner]))
			part(first).on((first // 8).to_f32() - (n // 16).to_f32(), 0, 20).hinge(Y, slew).speed(0.6).centre(0, 0.5, 0).parts([whole])
		}
		Rig.new({}).parts(List.repeat({}, n // 8).map_with_index(|_, i| arm(i * 8, 8))).build()
	}
}
