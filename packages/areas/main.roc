## areas: a map as areas of free shape in layers, with a kind of the game: the outline of a wood,
## a road as a line with a width, a circle. `Areas` is what an author writes, in Roc or in a
## `.rocl` file. `Areas.Built` answers which kind is at a point and where the next edge is, and
## gives the outlines as polygons. The package knows nothing about the kinds.
package
	[Area, Areas, Heights]
	{
		math: "../math/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
		scene: "../scene/main.roc",
	}
