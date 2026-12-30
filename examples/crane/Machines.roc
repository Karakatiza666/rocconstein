import rb.Game
import scene.Part
import scene.Ref
import scene.Rig
import scene.Rope

## The machines of the yard: a crane with a platform, a windmill and a door with two leaves.
Machines :: [].{
	Crane : { slew : F32, luff : F32, hoist : F32 }

	platform : Ref
	platform = Ref.of("platform")

	## `slew` turns the mast, `luff` tips the boom, and `hoist` lets the platform down.
	crane : Rig.Built(Machines.Crane)
	crane = Rig.new({}).parts([
		Part.box(1.2, 0.3, 1.2).on(0, 0.3, 0).paint(iron).parts([
			Part.box(0.35, 3.5, 0.35).on(0, 0.3, 0).hinge(Y, slew).speed(0.5).centre(0, 3.5, 0).paint(yellow).parts([
				Part.box(0.5, 0.5, 0.6).on(0.85, 1.5, 0).paint(iron),
				Part.box(0.6, 0.5, 0.5).on(0, 3.2, -0.9).paint(iron),
				Part.box(0.2, 0.2, 3.5).on(0, 3.2, 0.3).hinge(X, luff).limits(-0.7, 0.1).speed(0.25).centre(0, 0, 3.5).paint(yellow).parts([hook]),
			]),
		]),
	]).ropes([Ref.of("west"), Ref.of("east")].map(|end| Rope.between(tip, end, 1).radius(0.03))).build()

	Mill : { angle : F32 }

	mill : Rig.Built(Machines.Mill)
	mill = {
		sail = |i| Part.box(0.35, 1.6, 0.05).turn(Z, i * 1.5707964).centre(0, 1.9, 0).paint(0xFFE8_EEF0)
		Rig.new({}).parts([
			Part.box(0.8, 2.5, 0.8).on(0, 2.5, 0).paint(0xFF70_90B0).parts([
				Part.ball(0.3).on(0, 1.7, 1.1).hinge(Z, angle).paint(iron).parts([sail(0), sail(1), sail(2), sail(3)]),
			]),
		]).build()
	}

	Door : { open : F32 }

	## The turn of the second leaf gives its hinge the other direction.
	door : Rig.Built(Machines.Door)
	door = {
		leaf = Part.box(0.75, 1.2, 0.08).hinge(Y, open).limits(0, 1.9).speed(1.5).centre(0.75, 1.2, 0).paint(0xFF30_60A0)
		Rig.new({}).parts([
			Part.new({}).on(-1.5, 0, 0).parts([leaf]),
			Part.new({}).on(1.5, 0, 0).turn(Z, 3.1415927).parts([leaf.on(0, -2.4, 0)]),
		]).build()
	}
}

tip : Ref
tip = Ref.of("tip")

# The ropes hang from the end of the boom. The turns around the second hinge give it the other
# direction, so the platform stays level when the boom tips.
hook : Part(Machines.Crane)
hook = {
	half_turn = 3.1415927
	level = Part.ball(0.25).on(0, -0.3, 3.2).turn(Y, half_turn).hinge(X, luff).limits(-0.7, 0.1).speed(0.25).turn(Y, half_turn).paint(iron).named(tip)
	level.parts([
		Part.box(1.1, 0.12, 1.1).slide(Y, hoist).limits(-9, -1.5).speed(1.2).paint(0xFF40_A0F0).named(Machines.platform).parts([
			Part.ball(0.1).on(-1, 0.1, 0).paint(iron).named(Ref.of("west")),
			Part.ball(0.1).on(1, 0.1, 0).paint(iron).named(Ref.of("east")),
		]),
	])
}

iron : U32
iron = 0xFF48_4038

yellow : U32
yellow = 0xFF20_B0F0

slew : Game.Lens(Machines.Crane, F32, b, c)
slew = |s, b, f| {
	(a, c) = f(s.slew, b)
	({ ..s, slew: a }, c)
}

luff : Game.Lens(Machines.Crane, F32, b, c)
luff = |s, b, f| {
	(a, c) = f(s.luff, b)
	({ ..s, luff: a }, c)
}

hoist : Game.Lens(Machines.Crane, F32, b, c)
hoist = |s, b, f| {
	(a, c) = f(s.hoist, b)
	({ ..s, hoist: a }, c)
}

angle : Game.Lens(Machines.Mill, F32, b, c)
angle = |s, b, f| {
	(a, c) = f(s.angle, b)
	({ angle: a }, c)
}

open : Game.Lens(Machines.Door, F32, b, c)
open = |s, b, f| {
	(a, c) = f(s.open, b)
	({ open: a }, c)
}
