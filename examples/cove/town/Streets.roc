import assets.Look
import scene.Level
import scene.Ref
import scene.Thing

## The town: twelve houses in three rows, with streets between them. A house is one prefab, and
## the posts of the guard are named things with no body.
Streets :: [].{
	names : { post_a : Ref, post_b : Ref, post_c : Ref, post_d : Ref }
	names = { post_a: Ref.of("post_a"), post_b: Ref.of("post_b"), post_c: Ref.of("post_c"), post_d: Ref.of("post_d") }

	streets : Level.Built({})
	streets = Level.new({}).things([
		Thing.wall(40, 0.25, 40).paint(0xFF70_8878).at(0, -0.25, 0),
		row.at(0, 0, -10),
		row.at(0, 0, 0),
		row.at(0, 0, 10),
		Thing.new({}).named(Streets.names.post_a).at(-10, 0, -5),
		Thing.new({}).named(Streets.names.post_b).at(10, 0, -5),
		Thing.new({}).named(Streets.names.post_c).at(10, 0, 5),
		Thing.new({}).named(Streets.names.post_d).at(-10, 0, 5),
	]).build()
}

# Four houses side by side.
row : Thing({})
row = house.at(-15, 0, 0).copies(4, (10, 0, 0))

# Walls as high as two people, with a door and a roof. Its front looks to -z.
house : Thing({})
house = Thing.new({}).things([
	wall(2.5, 1.4, 0.15).at(0, 1.4, 1.85),
	wall(0.15, 1.4, 1.7).at(-2.35, 1.4, 0),
	wall(0.15, 1.4, 1.7).at(2.35, 1.4, 0),
	wall(0.95, 1.4, 0.15).at(-1.55, 1.4, -1.85),
	wall(0.95, 1.4, 0.15).at(1.55, 1.4, -1.85),
	wall(0.6, 0.4, 0.15).at(0, 2.4, -1.85),
	Thing.wall(2.8, 0.15, 2.3).paint(0xFF30_40A0).at(0, 2.95, 0),
])

wall : F32, F32, F32 -> Thing({})
wall = |hx, hy, hz| Thing.wall(hx, hy, hz).paint(0xFFB0_C8D8)
