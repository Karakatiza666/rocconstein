import areas.Areas
import navmesh.Ground
import navmesh.Mesh
import navmesh.Ways

# A strait between two lands, with an island in it, on one `navmesh` for three classes of unit.
#
# | Class | Goes on | Radius |
# | --- | --- | --- |
# | `man` | land | 0.3 m |
# | `ship` | water | 8 m |
# | `hover` | both, slower on land | 1.2 m |
Coast :: [].{
	Kind := [Sea, Land].{
		is_eq : _
	}

	man : U32
	man = 0
	ship : U32
	ship = 1
	hover : U32
	hover = 2

	side : F32
	side = 320

	## The kinds of `Ground.build`: a house, a pier for men, and a bridge under which a hovercraft goes.
	house : U32
	house = 0
	pier : U32
	pier = 1
	bridge : U32
	bridge = 2

	## The west shore has bays, headlands and the mouth of a river. Between it and the island the strait is
	## 12 m wide, too narrow for a ship. Between the island and the east shore it is 30 m wide.
	lands : List(List((F32, F32)))
	lands = [
		[(0, 0), (110, 0), (100, 40), (130, 60), (95, 90), (70, 110), (95, 130), (120, 150), (90, 180), (40, 195), (0, 198)],
		[(0, 208), (40, 205), (90, 215), (110, 240), (80, 280), (100, 320), (0, 320)],
		[(230, 0), (320, 0), (320, 320), (240, 320), (215, 260), (235, 200), (210, 150), (240, 100), (220, 50)],
		Coast.island,
	]

	island : List((F32, F32))
	island = [(132, 150), (150, 120), (175, 130), (180, 155), (160, 185), (140, 175)]

	mesh : Mesh(Coast.Kind)
	mesh = Areas.new({ side: Coast.side, below: Coast.Kind.Sea })
		.add(Coast.lands.map(|points| Areas.outline(Coast.Kind.Land, points)))
		.build()
		.outlines(0.1)
		|> Mesh.new({ side: 20, least: 2.5 })

	ground_of : Mesh(Coast.Kind) -> Ground
	ground_of = |map| Ground.new(
		map,
		{
			radii: [0.3, 8, 1.2],
			paces: |kind| match kind {
				Sea => [0, 100, 100]
				Land => [100, 0, 60]
			},
			houses: [[0, 0, 0], [100, 0, 0], [100, 0, 100]],
		},
	)
		# Ice carries men and stops ships.
		.layer("ice", [[100, 100, 100], [Ground.only(60), Ground.only(0), Ground.only(90)]], |_| 0)

	Unit : { at : Ground.Point, spot : Ground.Spot, class : U32, aim : Ways.Aim, goal : Ground.Point, state : [Going, There, NoWay] }

	unit : Ground, U32, Ground.Point, Ground.Point -> Coast.Unit
	unit = |ground, class, at, goal| { at, spot: ground.spot(Ground.nowhere, at), class, aim: Ways.no_aim, goal, state: Going }

	## The room that a unit takes among others. Ships lie closer here than their radius from the shore.
	room : U32 -> F32
	room = |class| if (class == Coast.ship) 6 else if (class == Coast.hover) 1.5 else 0.4

	## One step of 0.1 s: each unit asks for its way, walks, and pushes the others away. `Ground.step` keeps it
	## on its own ground also when it is pushed.
	step : Ways, Ground, List(Coast.Unit) -> (Ways, List(Coast.Unit))
	step = |ways, ground, units| {
		var $ways = ways
		var $routes = []
		for u in units {
			(next, route) = $ways.want(ground, { goal: u.goal, reach: 0, class: u.class })
			$ways = next
			$routes = $routes.append(route)
		}
		worked = $ways.work(ground, Ways.step_limit)
		routes = $routes
		moved = units.map_with_index(
			|u, i| {
				pace = 0.3 * ground.pace(u.spot, u.at, u.class)
				(x, z) = (u.goal.x - u.at.x, u.goal.z - u.at.z)
				far = (x * x + z * z).sqrt()
				(ahead, aim) = worked.follow(ground, routes.get(i) ?? Ways.no_route, u.aim, u.spot, u.at)
				(dir, state) = match ahead {
					Go(d) => (d, Going)
					Near => (if (far > 0) { x: x / far, z: z / far } else { x: 0, z: 0 }, There)
					Blocked => ({ x: 0, z: 0 }, NoWay)
					_ => ({ x: 0, z: 0 }, Going)
				}
				push = units.fold(
					{ x: 0, z: 0 },
					|p, o| {
						(dx, dz) = (u.at.x - o.at.x, u.at.z - o.at.z)
						apart = (dx * dx + dz * dz).sqrt()
						both = Coast.room(u.class) + Coast.room(o.class)
						if (apart > 0 and apart < both) { x: p.x + dx / apart * (both - apart) / 2, z: p.z + dz / apart * (both - apart) / 2 } else p
					},
				)
				walked = pace.min(if (state == There) far else pace)
				next = ground.step(u.spot, u.at, { x: u.at.x + dir.x * walked + push.x, z: u.at.z + dir.z * walked + push.z }, u.class)
				{ ..u, at: next.at, spot: next.spot, aim, state }
			},
		)
		(worked, moved)
	}
}
