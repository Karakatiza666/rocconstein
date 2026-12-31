import Props
import assets.Look
import phys.Phys
import scene.Level
import scene.Thing

## The yard by the sea: a terrace with steps, a pier with a raft, and an islet.
Arena :: [].{
	## The layer of what the camera cannot look through. These things are on layer 1 too.
	blocks_view : U32
	blocks_view = 4

	Kind := [Start, Crate, Coin, Lamp, Raft({ to : F32 })]

	arena : Level.Built(Arena.Kind)
	arena = Level.new({}).things([
		tiles(5, 5).at(-8, 0, -8),
		tiles(5, 1).at(-8, 0.9, 12),
		tiles(2, 2).at(22.4, 0, -2),
		rims(5, 5).at(-8, -0.25, -8),
		rims(5, 1).at(-8, 0.65, 12),
		rims(2, 2).at(22.4, -0.25, -2),
		# The foot of the terrace, and the steps up to it.
		Thing.wall(10, 0.35, 0.1).at(0, 0.3, 10.1).paint(0xFF60_6A74),
		step.at(0, 0.15, 8.5),
		step.at(0, 0.45, 9.0).things([step.at(0, -0.3, 0.5)]),
		step.at(0, 0.75, 9.5),
		wall.at(-8, 1.24, -10.2).copies(5, (4, 0, 0)),
		wall.turn(Y, 1.5707964).at(-10.2, 1.24, -8).copies(5, (0, 0, 4)),
		wall.at(-8, 2.14, 14.2).copies(5, (4, 0, 0)),
		pillar.at(-6, 1.5, 6).things([lantern]),
		pillar.at(6, 1.5, 6).things([lantern]),
		pillar.at(-6, 1.5, -6).things([lantern]),
		pillar.at(20.9, 1.5, 3.4),
		Thing.prop(Box({ hx: 1.5, hy: 0.15, hz: 1.5 })).tune(|s| { ..s, kind: Kinematic }).is(Raft({ to: 18.7 })).at(11.7, -0.15, 0),
		crate.at(-5, 0.5, 1).copies(3, (1.05, 0, 0)),
		crate.at(-4.5, 1.5, 1).copies(2, (1.05, 0, 0)),
		crate.at(-4, 2.5, 1),
		crate.at(4, 0.5, -5).turn(Y, 0.4),
		coin.at(-6, 1.6, 12).copies(4, (4, 0, 0)),
		coin.at(22.4, 0.7, -2).copies(2, (4, 0, 0)),
		coin.at(22.4, 0.7, 2).copies(2, (4, 0, 0)),
		coin.at(3, 0.7, -2).copies(3, (2, 0, 0)),
		Thing.new({}).look(Look.box(200, 0.1, 200, 0xFF8A_5A1E)).at(0, -1.3, 0),
		Thing.spawn(Arena.Kind.Start).at(0, 1, -2),
	]).build()
}

tiles : U64, U64 -> Thing(Arena.Kind)
tiles = |wide, deep| Thing.wall(2, 0.25, 2).look(Look.model(Props.floor)).tune(opaque).at(0, -0.25, 0).copies(wide, (4, 0, 0)).copies(deep, (0, 0, 4))

# The four sides of the floors of `tiles(wide, deep)`, from the middle of the first floor.
rims : U64, U64 -> Thing(Arena.Kind)
rims = |wide, deep| {
	rim = Thing.new({}).look(Look.model(Props.rim))
	far_x = wide.to_f32() * 4 - 2
	far_z = deep.to_f32() * 4 - 2
	Thing.new({}).things([
		rim.at(0, 0, far_z).copies(wide, (4, 0, 0)),
		rim.turn(Y, 3.1415927).at(0, 0, -2).copies(wide, (4, 0, 0)),
		rim.turn(Y, 1.5707964).at(far_x, 0, 0).copies(deep, (0, 0, 4)),
		rim.turn(Y, -1.5707964).at(-2, 0, 0).copies(deep, (0, 0, 4)),
	])
}

opaque : Phys.Spec -> Phys.Spec
opaque = |s| { ..s, layer: 1 + Arena.blocks_view }

wall : Thing(Arena.Kind)
wall = Thing.wall(2, 1.25, 0.3).look(Look.model(Props.wall)).tune(opaque)

step : Thing(Arena.Kind)
step = Thing.wall(2, 0.15, 0.5).look(Look.model(Props.step))

pillar : Thing(Arena.Kind)
pillar = Thing.wall(0.35, 1.5, 0.35).look(Look.model(Props.pillar)).tune(opaque)

# The place of a lantern is the hook of its rope.
lantern : Thing(Arena.Kind)
lantern = Thing.spawn(Arena.Kind.Lamp).at(0, 1.4, -1).things([Thing.new({}).look(Look.box(0.04, 0.04, 0.6, 0xFF20_2020)).at(0, 0.04, 0.4)])

crate : Thing(Arena.Kind)
crate = Thing.prop(Box({ hx: 0.5, hy: 0.5, hz: 0.5 })).tune(|s| { ..s, report: True }).is(Arena.Kind.Crate)

coin : Thing(Arena.Kind)
coin = Thing.spawn(Arena.Kind.Coin)
