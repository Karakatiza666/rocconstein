## scene: levels, things and scripted actions as data. `Level` holds the things of a level, and
## `Level.build` makes one flat list of rows from them, in a constant. `Thing` is a wall, a prop, a
## spawn or a prefab. `Ref` is the name of a thing. `Do` is what an entity does over time, such as
## a patrol. `Rig` is a group of parts that joints move, such as a crane or a door. `Part` is one of
## its parts and `Rope` a rope between two of them. A `.rocl` file lowers to these types, and Roc code can write them by hand.
## The package imports no host.
package
	[Do, Level, Part, Ref, Rig, Rope, Table, Thing]
	{
		assets: "../assets/main.roc",
		math: "../math/main.roc",
		phys: "../phys/main.roc",
		rb: "../core/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
