import navmesh.Ground
import navmesh.Ways
import Town

# Random changes of a `navmesh`: houses come and go, also houses that touch, share a side, cross
# each other or themselves, snow falls and melts, water freezes and thaws, and mends of four fields
# overlap. After each
# tenth change the ground and its fields must equal those that are made anew with the same houses in
# another order, bit for bit. Another order gives other numbers of triangles and corners.
Changes :: [].{
	Answer : { triangles : U64, other_triangles : U64, other_fields : U64 }

	## The hash of the triangles after `count` changes, and the checks that failed.
	run : U64, U64 -> Changes.Answer
	run = |seed, count| {
		mesh = Town.mesh(side, seed)
		bare = with_snow(Town.ground(mesh))
		var $ground = bare
		var $ways = want_all(Ways.new({ slots: 4 }), bare).work(bare, Ways.all)
		var $stand = []
		var $snow = []
		var $other_triangles = 0.U64
		var $other_fields = 0.U64
		var $n = 0.U64
		while $n < count {
			$n = $n + 1
			dice = Town.mix(seed * 100_000 + $n)
			if dice % 9 == 0 {
				(x, z) = (Town.dice(dice + 1) * side, Town.dice(dice + 2) * side)
				fall = { area: { x0: x, z0: z, x1: x + 20, z1: z + 12 }, amount: if (dice % 2 == 0) 3 else -2 }
				$snow = $snow.append(fall)
				$ground = $ground.add("snow", fall.area, fall.amount).renew().lay_on("ice", fall.area, if (fall.amount > 0) 1 else 0)
			} else if $stand.is_empty() or ($stand.len() < most and dice % 100 < 55) {
				house = Town.house(dice, side, $stand.map(|s| s.house))
				(next, number) = $ground.build(house)
				$ground = next
				$stand = $stand.append({ house, number })
			} else {
				i = dice.shr_zf_wrap(20) % $stand.len()
				$ground = $ground.clear($stand.get(i).map_ok(|s| s.number) ?? 0)
				$stand = $stand.drop_at(i)
			}
			# A small share, so the next change comes into a mend that has not ended.
			$ways = want_all($ways, $ground).work($ground, 30)
			if $n % 10 == 0 {
				$ways = $ways.work($ground, Ways.all)
				fallen = $snow.fold(bare, |g, f| g.add("snow", f.area, f.amount).lay_on("ice", f.area, if (f.amount > 0) 1 else 0)).renew()
				anew = $stand.fold_rev(fallen, |s, g| g.build(s.house).0)
				ways = want_all(Ways.new({ slots: 4 }), anew).work(anew, Ways.all)
				now = $ground
				if [0.U32, 1, 2].any(|c| Town.triangles(now, c) != Town.triangles(anew, c)) {
					$other_triangles = $other_triangles + 1
				}
				if fields($ways, $ground) != fields(ways, anew) {
					$other_fields = $other_fields + 1
				}
			}
		}
		{ triangles: Town.triangles($ground, 0), other_triangles: $other_triangles, other_fields: $other_fields }
	}
}

side : F32
side = 120

most : U64
most = 40

Stand : { house : Town.House, number : U32 }

asked : List({ goal : Ground.Point, reach : F32, class : U32 })
asked = [
	{ goal: { x: 100, z: 90 }, reach: 0, class: 0 },
	{ goal: { x: 20, z: 100 }, reach: 0, class: 1 },
	{ goal: { x: 60, z: 30 }, reach: 0, class: 0 },
	# A boat, to land.
	{ goal: { x: 40, z: 40 }, reach: 0, class: 2 },
]

with_snow : Ground -> Ground
with_snow = |ground| ground.amounts("snow", [[100, 100, 100], [70, 45, 90], [30, 30, 80]], [{ from: 3, until: 2 }, { from: 6, until: 5 }]).layer("ice", [[100, 100, 100], [Ground.only(70), Ground.only(30), Ground.only(0)]], |_| 0)

# A sum over the corners, because their order is another one.
fields : Ways, Ground -> U64
fields = |ways, ground| asked.fold(
	0,
	|sum, goal| {
		(_, route) = ways.want(ground, goal)
		arrows = ways.arrows(ground, route)
		arrows.fold(Town.mix(sum), |s, a| s.plus_wrap(Town.hash(7, [a.at.x, a.at.z, a.dir.x, a.dir.z, a.time])))
	},
)

want_all : Ways, Ground -> Ways
want_all = |ways, ground| asked.fold(ways, |w, goal| w.want(ground, goal).0)
