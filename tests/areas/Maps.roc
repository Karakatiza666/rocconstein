import areas.Area
import areas.Areas
import math.Random

# Made-up maps for the checks of `areas`: woods as rounded outlines, roads and walls as lines,
# clearings that a wood owns, and ponds as circles.
Maps :: [].{

	## A map of `side` metres with `count` areas. The kinds are numbers from 1.
	make : U32, F32, U32 -> Areas.Built(U32)
	make = |seed, side, count| {
		var $items = List.with_capacity(count.to_u64())
		for i in 0.U32..<count {
			$items = $items.append(area(seed, side, i))
		}
		Areas.new({ side, below: 0 }).add($items).build()
	}

	area : U32, F32, U32 -> Area(U32)
	area = |seed, side, i| {
		dice = |salt| Random.at({ seed, key: i, salt }).unit()
		x = dice(1) * side
		z = dice(2) * side
		size = 4 + dice(3) * 20
		near = |salt| (x + (dice(salt) - 0.5) * size * 3, z + (dice(salt + 1) - 0.5) * size * 3)
		match i % 4 {
			0 => Areas.outline(i + 1, [(x - size, z - size), (x + size, z - size * 0.5), (x + size * 0.7, z + size), (x - size * 0.8, z + size * 0.6)])
				.round(3)
				.add([Areas.circle(i + 1001, x, z, size / 3)])
			1 => Areas.line(i + 1, 1 + dice(4) * 6, [near(5), (x, z), near(7)]).round(8)
			2 => Areas.line(i + 1, 0.4 + dice(4), [near(5), near(7), near(9), near(5)])
			_ => Areas.circle(i + 1, x, z, size / 2)
		}
	}

	## Point `i` of the checks of a seed.
	point : U32, F32, U32 -> { x : F32, z : F32 }
	point = |seed, side, i| {
		x: Random.at({ seed, key: i, salt: 100 }).unit() * side,
		z: Random.at({ seed, key: i, salt: 101 }).unit() * side,
	}
}
