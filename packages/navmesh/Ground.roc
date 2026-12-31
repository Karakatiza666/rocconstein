import Cut
import Exact
import Mesh
import Net
import Tris

## The ground on which units walk: the mesh of the map, layers of percents above it, houses, and
## amounts such as snow. It answers how fast a unit is at a point and whether a line is open, and
## `Ways` finds the ways on it.
##
## A unit keeps its spot, the number of its triangle. `spot` finds the next one from the last
## one, in a few steps when the unit has moved a little. A spot stays good when houses come and go.
Ground :: {
	cut : Cut,
	width : F32,
	classes : U64,
	radii : List(F32),
	# The percents of each class for each triangle of the mesh, from all layers of kinds.
	soil : List(U32),
	layers : List(Layer),
	# The percents of each class for each kind of house.
	houses : List(List(U32)),
	heaps : List(Heap),
	cell : F32,
	across : U64,
	# What the amounts leave of the pace of each class in each cell, in percent.
	left : List(U8),
	# How much longer the amounts make a metre in each triangle for each class, 256 for no change. They are
	# those of the last `renew`.
	mean : List(U16),
	dirty : List(Mesh.Area),
	nets : List(Net),
	changes : List(List(List(I32))),
	version : U64,
}.{
	Point : { x : F32, z : F32 }
	Area : { x0 : F32, z0 : F32, x1 : F32, z1 : F32 }
	Spot : I32

	## The houses and the layers that change, for a save. It is plain data.
	Saved : {
		houses : List({ number : U64, corners : List({ x : I64, z : I64 }), rank : I32 }),
		free : List(U64),
		layers : List({ name : Str, kinds : List(U8) }),
		amounts : List({ name : Str, held : List(U16), kinds : List(U8) }),
	}

	## For a percent of a layer: this pace, whatever the areas and the layers before say, such as ice on
	## water. The layers after it still count.
	only : U32 -> U32
	only = |p| p.min(0xFFFF) + only_bit

	## A spot for a new unit. The first `spot` from it takes longer.
	nowhere : Ground.Spot
	nowhere = 0

	## The ground of a map. Each kind of area, and each kind of house, has a row with one percent for
	## each class of unit: 100 is the full pace, 0 is no way. `radii` has one radius in metres for
	## each class: a unit does not go through a gap that is narrower than twice its radius.
	##
	##     ground = Ground.new(mesh, { radii: [0.3, 1.5], paces: |kind| kind.paces(), houses: [[0, 0]] })
	new : Mesh(k), { radii : List(F32), paces : (k -> List(U32)), houses : List(List(U32)) } -> Ground
	new = |mesh, { radii, paces, houses }| {
		classes = radii.len()
		rows = mesh.all_kinds().map(paces)
		soil = mesh.kind_under().fold(
			[],
			|list, kind| {
				row = if (kind < 0) [] else rows.get(kind.to_u64_wrap()) ?? []
				radii.fold_with_index(list, |l, _, c| l.append(row.get(c) ?? 0))
			},
		)
		width = mesh.side_units().to_f32() / 16
		{
			cut: Cut.new(mesh, 2 * radii.fold(0, |m, r| m.max(r))),
			width,
			classes,
			radii,
			soil,
			layers: [],
			houses,
			heaps: [],
			cell: 2,
			across: 0,
			left: [],
			mean: [],
			dirty: [],
			nets: [],
			changes: [],
			version: 0,
		}
			|> rebuilt
	}

	## One more layer of kinds, such as slopes: `source` gives the kind at the middle of each triangle
	## of the mesh, a row of `table` with a percent for each class. The percents of all layers
	## multiply. A layer with a name that is there replaces it. All fields start again.
	layer : Ground, Str, List(List(U32)), (Ground.Point -> U32) -> Ground
	layer = |ground, name, table, source| {
		base = ground.cut.base()
		kinds = List.repeat(0.U8, base.len().to_u64_wrap()).map_with_index(
			|_, i| {
				(a, b, c) = base.corners(i.to_i32_wrap())
				source({ x: (a.x + b.x + c.x).to_f32() / 48, z: (a.z + b.z + c.z).to_f32() / 48 }).to_u8_wrap()
			},
		)
		new_layer = { name, table, kinds }
		layers = match ground.layers.find_first_index(|l| l.name == name) {
			Ok(i) => ground.layers.set(i, new_layer) ?? []
			Err(_) => ground.layers.append(new_layer)
		}
		{ ..ground, layers } |> rebuilt
	}

	## Give the triangles of the mesh whose middle lies in `area` another kind of a layer, for a road
	## that is built. The fields follow at once.
	lay_on : Ground, Str, Ground.Area, U32 -> Ground
	lay_on = |ground, name, area, kind| {
		base = ground.cut.base()
		layers = ground.layers.map(
			|l| if (l.name != name) l else {
				..l,
				kinds: l.kinds.map_with_index(
					|old, i| {
						(a, b, c) = base.corners(i.to_i32_wrap())
						(x, z) = ((a.x + b.x + c.x).to_f32() / 48, (a.z + b.z + c.z).to_f32() / 48)
						if (x >= area.x0 and x < area.x1 and z >= area.z0 and z < area.z1) kind.to_u8_wrap() else old
					},
				),
			},
		)
		{ ..ground, layers } |> recosted(area)
	}

	## A layer of amounts that change while the game runs, such as snow, mud or fallen bodies, in cells of
	## 2 m. A cell gets the kind of level `n`, row `n + 1` of the table, when its amount reaches `from`,
	## and leaves it when the amount is below `until`. Row 0 is for a cell with less.
	amounts : Ground, Str, List(List(U32)), List({ from : U32, until : U32 }) -> Ground
	amounts = |ground, name, table, levels| {
		across = (ground.width / ground.cell).ceiling_to_u64_try() ?? 1
		cells = across * across
		heap = { name, table, levels, held: List.repeat(0.U16, cells), kinds: List.repeat(0.U8, cells) }
		heaps = match ground.heaps.find_first_index(|h| h.name == name) {
			Ok(i) => ground.heaps.set(i, heap) ?? []
			Err(_) => ground.heaps.append(heap)
		}
		left = List.repeat(100.U8, cells * ground.classes)
		all = { x0: 0, z0: 0, x1: ground.width, z1: ground.width }
		{ ..ground, heaps, across, left } |> melted(all)
	}

	## Add to the amount of each cell whose middle lies in `area`, or of the cell around the middle of an
	## area without one. The pace changes at once, the ways at the next `renew`.
	add : Ground, Str, Ground.Area, I32 -> Ground
	add = |{ cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets, changes, version }, name, area, delta| {
		match heaps.find_first_index(|h| h.name == name) {
			Err(_) => {
				crash "navmesh: no layer of amounts has the name ${name}"
			}
			Ok(n) => {
				(heap, rest) = taken(heaps, n)
				r = cells_in(area, cell, across)
				(heap2, changed) = heaped(heap, r, across, delta)
				ground = { cut, width, classes, radii, soil, layers, houses, heaps: rest.set(n, heap2) ?? [], cell, across, left, mean, dirty, nets, changes, version }
				if (changed) melted(ground, area) else ground
			}
		}
	}

	## Let the ways follow the amounts. The fields of units mend, so call it once in some seconds and not in
	## each step.
	renew : Ground -> Ground
	renew = |ground| if ground.dirty.is_empty() {
		ground
	} else {
		{ cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets, changes, version } = ground
		tris = cut.tris()
		var $mean = mean
		var $list = []
		var $t = 0.I32
		while $t < tris.len() {
			if tris.lives($t) and near_any(tris, $t, dirty) {
				(next, same) = meaned($mean, tris, $t, left, classes, cell, across)
				$mean = next
				$list = if (same) $list else $list.append($t)
			}
			$t = $t + 1
		}
		renewed = { cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean: $mean, dirty: [], nets, changes, version }
		if ($list.is_empty()) renewed else changed_in(renewed, $list)
	}

	## Put a house on the ground. `corners`: a simple polygon in metres, taken to 1/16 m and into the map.
	## `kind`: the row of `houses`. Houses can touch and overlap, and then the higher kind counts.
	## The answer has the number for `clear`.
	build : Ground, { corners : List(Ground.Point), kind : U32 } -> (Ground, U32)
	build = |ground, { corners, kind }| {
		{ cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets, changes, version } = ground
		side = (width * 16).round_to_i64_try() ?? 0
		unit = |v| ((v * 16).round_to_i64_try() ?? 0).max(0).min(side)
		(cut2, number) = cut.build(corners.map(|p| { x: unit(p.x), z: unit(p.z) }), kind.to_i32_wrap())
		(followed({ cut: cut2, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets, changes, version }), number.to_u32_wrap())
	}

	## Take a house away.
	clear : Ground, U32 -> Ground
	clear = |ground, number| {
		{ cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets, changes, version } = ground
		followed({ cut: cut.clear(number.to_u64()), width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets, changes, version })
	}

	## The spot of a point, from the last spot of the unit.
	spot : Ground, Ground.Spot, Ground.Point -> Ground.Spot
	spot = |ground, last, at| ground.cut.tris().spot(last, fine(ground, at))

	## The part of its full speed that a unit of `class` has here. 1 in a wall, so that a unit that a house
	## was built upon gets out.
	pace : Ground, Ground.Spot, Ground.Point, U32 -> F32
	pace = |ground, spot, at, class| {
		c = class.to_u64()
		percent = ground.percent(spot, class)
		if percent == 0 {
			1
		} else {
			amount = if (ground.heaps.is_empty()) 100 else ground.left.get(cell_of(at, ground.cell, ground.across) * ground.classes + c) ?? 100
			percent.to_f32() * amount.max(1).to_f32() / 10000
		}
	}

	## The percent of the layers of kinds, or of the house, at a spot.
	percent : Ground, Ground.Spot, U32 -> U32
	percent = |ground, spot, class| percent_of(ground, spot, class.to_u64())

	## The number of the house at a spot.
	house : Ground, Ground.Spot -> Try(U32, [None])
	house = |ground, spot| {
		h = ground.cut.house_at().get(ground.cut.tris().living(spot).to_u64_wrap()) ?? -1
		if (h < 0) Err(None) else Ok(h.to_u32_wrap())
	}

	## The factor for the pace of a step on a slope. `rise`: the metres that the ground rises over one metre
	## along the step. `Grid.slope_pace` of `navgrid` gives the same values.
	slope_pace : F32 -> F32
	slope_pace = |rise| if (rise > 0) (1 - 2 * rise).max(0.4) else (1 - (0 - rise - 0.15).max(0)).max(0.7)

	## Walk from a point straight to another one. `Open` has the spot there and the time of the way in metres
	## of full pace. `Shut` has the point at which the line meets a wall, its spot, the ends
	## `a` and `b` of that side of the wall, with the open ground on the left from a to b, and the
	## spot behind it.
	line : Ground, Ground.Spot, Ground.Point, Ground.Point, U32 -> [Open({ spot : Ground.Spot, time : F32 }), Shut({ spot : Ground.Spot, at : Ground.Point, a : Ground.Point, b : Ground.Point, wall : Ground.Spot })]
	line = |ground, spot, from, to, class| match ground.nets.get(class.to_u64()) {
		Ok(net) => straight(ground.cut.tris(), net.words(), ground.spot(spot, from), from, to)
		Err(_) => Shut({ spot, at: from, a: from, b: from, wall: spot })
	}

	## Whether a unit can walk straight from one point to another.
	open : Ground, Ground.Spot, Ground.Point, Ground.Point, U32 -> Bool
	open = |ground, spot, from, to, class| match ground.nets.get(class.to_u64()) {
		Ok(net) if within(ground.cut.tris(), net.words(), spot, from, to, 0.1) => True
		_ => match ground.line(spot, from, to, class) {
			Open(_) => True
			Shut(_) => False
		}
	}

	## Move a unit from one point toward another. It slides along walls and keeps its radius away from them, as
	## far as there is room. A unit that a house was built upon moves out freely.
	step : Ground, Ground.Spot, Ground.Point, Ground.Point, U32 -> { spot : Ground.Spot, at : Ground.Point }
	step = |ground, spot, from, to, class| match ground.nets.get(class.to_u64()) {
		Ok(net) if within(ground.cut.tris(), net.words(), spot, from, to, ground.radius(class).max(0.1)) => { spot, at: to }
		Ok(net) => {
			tris = ground.cut.tris()
			words = net.words()
			slid = slide(tris, words, ground.spot(spot, from), from, to, 3)
			space = ground.radius(class)
			var $now = slid
			# Out of the nearest wall, which can bring the unit to another one.
			var $n = 0.U64
			while $n < 4 {
				now = $now
				wall = wall_near(tris, words, now.spot, now.at, space)
				if wall.far >= space - 0.001 {
					$n = 4
				} else {
					f = (wall.far - space) / wall.far
					$now = slide(tris, words, now.spot, now.at, { x: now.at.x + wall.x * f, z: now.at.z + wall.z * f }, 1)
					$n = $n + 1
				}
			}
			{ spot: ground.spot($now.spot, $now.at), at: $now.at }
		}
		Err(_) => { spot, at: from }
	}

	## Whether walls push a unit away that stands at a point.
	crowded : Ground, Ground.Spot, Ground.Point, U32 -> Bool
	crowded = |ground, spot, at, class| {
		space = ground.radius(class)
		ground.net(class).map_ok(|net| wall_near(ground.cut.tris(), net.words(), spot, at, space).far < 0.9 * space) ?? False
	}

	## Whether a unit can get from one spot to another at all. It visits all triangles that the unit can reach,
	## so ask once for an order and not in each step.
	reaches : Ground, Ground.Spot, Ground.Spot, U32 -> Bool
	reaches = |ground, from, to, class| match ground.nets.get(class.to_u64()) {
		Ok(net) => {
			tris = ground.cut.tris()
			end = tris.living(to)
			from == to or (reached(tris, net, tris.living(from)).get(end.to_u64_wrap()) ?? 0) == 1
		}
		Err(_) => False
	}

	## Where to stand at a house, for a unit that comes from `from`: a point beside its outline that the unit can
	## reach, one of the five nearest to `from`. `n` says which one, such as the number of the unit, so
	## that not all stand in one place. It visits all triangles that the unit can reach, so ask once
	## for an order.
	beside : Ground, U32, { spot : Ground.Spot, at : Ground.Point }, U32, U32 -> Try(Ground.Point, [NoRoom])
	beside = |ground, number, from, n, class| match ground.nets.get(class.to_u64()) {
		Ok(net) => {
			tris = ground.cut.tris()
			seen = reached(tris, net, tris.living(from.spot))
			corners = ground.cut.corners(number.to_u64()).map(|p| { x: p.x.to_f32() / 16, z: p.z.to_f32() / 16 })
			away = ground.radius(class) + 0.2
			turn = corners.map_with_index(
				|p, i| {
					q = corners.get((i + 1) % corners.len()) ?? p
					p.x * q.z - p.z * q.x
				},
			).fold(0, |sum, v| sum + v)
			places = corners.map_with_index(
				|p, i| {
					q = corners.get((i + 1) % corners.len()) ?? p
					(dx, dz) = (q.x - p.x, q.z - p.z)
					long = (dx * dx + dz * dz).sqrt().max(0.01)
					# To the outside, which is on the right when the corners turn left.
					side = if (turn > 0) away / long else 0 - away / long
					count = (long / (2 * away)).ceiling_to_u64_try() ?? 1
					List.repeat(p, count.max(1)).map_with_index(
						|_, k| {
							f = (k.to_f32() + 0.5) / count.max(1).to_f32()
							{ x: p.x + f * dx + dz * side, z: p.z + f * dz - dx * side }
						},
					)
				},
			).join()
			near = places
				.keep_if(|p| p.x > 0 and p.z > 0 and p.x < ground.width and p.z < ground.width and (seen.get(ground.spot(from.spot, p).to_u64_wrap()) ?? 0) == 1)
				.map(|p| { p, far: (p.x - from.at.x) * (p.x - from.at.x) + (p.z - from.at.z) * (p.z - from.at.z) })
				.sort_with(|a, b| if (a.far < b.far) Before else if (a.far > b.far) After else Same)
			near.get(n.to_u64() % near.len().min(5).max(1)).map_ok(|x| x.p).map_err(|_| NoRoom)
		}
		Err(_) => Err(NoRoom)
	}

	## Where to go ashore. `ship` and `land`: a unit of the class that goes on water, and one of the class that
	## walks, or a place for it such as the goal of the order. The answer is the place at a common border of
	## what both can reach that is nearest to `land`: `ship` with room for the ship, `land` on the other
	## side. It works for each two classes. It visits all triangles, so ask once for an order.
	landing : Ground, { spot : Ground.Spot, at : Ground.Point, class : U32 }, { spot : Ground.Spot, at : Ground.Point, class : U32 } -> Try({ ship : Ground.Point, land : Ground.Point }, [NoRoom])
	landing = |ground, ship, land| match (ground.net(ship.class), ground.net(land.class)) {
		(Ok(water), Ok(shore)) => {
			tris = ground.cut.tris()
			by_ship = reached(tris, water, ground.spot(ship.spot, ship.at))
			on_foot = reached(tris, shore, ground.spot(land.spot, land.at))
			(room, step) = (ground.radius(ship.class) + 0.1, ground.radius(land.class) + 0.1)
			is_on = |list, t| (list.get(t.to_u64_wrap()) ?? 0) == 1
			var $best = Err(NoRoom)
			var $far = 0.F32
			var $t = 0.I32
			while $t < tris.len() {
				t = $t
				$t = $t + 1
				if tris.lives(t) and tris.inside(t, ground.width) and shore.cost(t) > 0 and is_on(on_foot, t) {
					(a, b, c) = tris.corners(t)
					for (k, p, q) in [(0.I32, b, c), (1, c, a), (2, a, b)] {
						next = tris.next(t, k)
						if next >= 0 and shore.cost(next) == 0 and water.cost(next) > 0 {
							# From the end that comes first by place: the triangles have other numbers after a load.
							turned = q.x < p.x or (q.x == p.x and q.z < p.z)
							(e, f) = if (turned) (q, p) else (p, q)
							(x, z) = (e.x.to_f32() / 16, e.z.to_f32() / 16)
							(dx, dz) = (f.x.to_f32() / 16 - x, f.z.to_f32() / 16 - z)
							size = (dx * dx + dz * dz).sqrt()
							side = if (turned) -1 / size else 1 / size
							count = ((size / 2).ceiling_to_u64_try() ?? 1).max(1)
							var $i = 0.U64
							while $i < count {
								m = ($i.to_f32() + 0.5) / count.to_f32()
								$i = $i + 1
								(px, pz) = (x + m * dx, z + m * dz)
								stand = { x: px - dz * side * step, z: pz + dx * side * step }
								lie = { x: px + dz * side * room, z: pz - dx * side * room }
								far = (stand.x - land.at.x) * (stand.x - land.at.x) + (stand.z - land.at.z) * (stand.z - land.at.z)
								better = match $best {
									Ok(old) => far < $far or (far == $far and (stand.x < old.land.x or (stand.x == old.land.x and stand.z < old.land.z)))
									Err(_) => True
								}
								if better {
									(s, l) = (ground.spot(next, lie), ground.spot(t, stand))
									if is_on(by_ship, s) and water.cost(s) > 0 and is_on(on_foot, l) and shore.cost(l) > 0 and !ground.crowded(s, lie, ship.class) and !ground.crowded(l, stand, land.class) {
										$best = Ok({ ship: lie, land: stand })
										$far = far
									}
								}
							}
						}
					}
				}
			}
			$best
		}
		_ => Err(NoRoom)
	}

	## The state for a save, and the ground with which the game goes on: it has the last amounts, as after
	## `renew`. A game in lockstep does this in the same step on every machine. The mesh and the tables come from
	## the program again.
	saved : Ground -> (Ground, Ground.Saved)
	saved = |old| {
		ground = old.renew()
		{ houses, free } = ground.cut.saved()
		state = {
			houses,
			free,
			layers: ground.layers.map(|l| { name: l.name, kinds: l.kinds }),
			amounts: ground.heaps.map(|h| { name: h.name, held: h.held, kinds: h.kinds }),
		}
		(ground, state)
	}

	## The ground of a save. `ground`: a new one of the same mesh with the same layers, and no house.
	## `BadSave`: the save does not fit it. Spots of the saved game do not count here: give each unit a new one
	## from `Ground.nowhere`.
	restored : Ground, Ground.Saved -> Try(Ground, [BadSave])
	restored = |ground, { houses, free, layers, amounts }| {
		same_layers = ground.layers.map(|l| l.name) == layers.map(|l| l.name) and ground.layers.map(|l| l.kinds.len()) == layers.map(|l| l.kinds.len())
		same_heaps = ground.heaps.map(|h| h.name) == amounts.map(|h| h.name) and ground.heaps.map(|h| h.held.len()) == amounts.map(|h| h.held.len()) and ground.heaps.map(|h| h.kinds.len()) == amounts.map(|h| h.kinds.len())
		numbers = houses.map(|h| h.number).concat(free)
		if !same_layers or !same_heaps or numbers.any(|n| n >= numbers.len() or numbers.count_if(|o| o == n) != 1) {
			Err(BadSave)
		} else {
			layers2 = ground.layers.map_with_index(|l, i| { ..l, kinds: layers.get(i).map_ok(|x| x.kinds) ?? [] })
			heaps2 = ground.heaps.map_with_index(
				|h, i| {
					a = amounts.get(i) ?? { name: "", held: [], kinds: [] }
					{ ..h, held: a.held, kinds: a.kinds }
				},
			)
			bare = { ..ground, layers: layers2, heaps: heaps2, cut: ground.cut.restored({ houses, free }) }
			if heaps2.is_empty() {
				Ok(rebuilt(bare))
			} else {
				all = { x0: 0, z0: 0, x1: ground.width, z1: ground.width }
				melt = melted(bare, all)
				tris = melt.cut.tris()
				var $mean = []
				var $t = 0.I32
				while $t < tris.len() {
					$mean = if (tris.lives($t)) meaned($mean, tris, $t, melt.left, melt.classes, melt.cell, melt.across).0 else $mean
					$t = $t + 1
				}
				Ok(rebuilt({ ..melt, mean: $mean, dirty: [] }))
			}
		}
	}

	## A fresh ground for a changed map, with the houses and the amounts of the old one: when the
	## author changes the map of a game that runs. The houses keep their numbers. Changes by
	## `lay_on` are lost, so lay them again. As after a load, `Ways.saved` and `Ways.restored` keep the
	## routes, and each unit takes a new spot and no aim.
	taking : Ground, Ground -> Ground
	taking = |fresh, old| {
		(_, { houses, free, amounts, .. }) = old.saved()
		(_, { layers, amounts: none, .. }) = fresh.saved()
		match fresh.restored({ houses, free, layers, amounts }) {
			Ok(next) => next
			# The map has another size or other layers of amounts: these begin again.
			Err(_) => fresh.restored({ houses, free, layers, amounts: none }) ?? fresh
		}
	}

	## The percent of each layer at a point, for a panel that explains the pace. The layer `areas` has the
	## kind 0.
	explain : Ground, Ground.Spot, Ground.Point, U32 -> List({ layer : Str, kind : U32, percent : U32, only : Bool })
	explain = |ground, spot, at, class| {
		c = class.to_u64()
		under = (ground.cut.under().get(ground.cut.tris().living(spot).to_u64_wrap()) ?? 0).to_u64_wrap()
		row = |table, kind| table.get(kind.to_u64()).map_ok(|r| r.get(c) ?? 0) ?? 0
		first = match ground.house(spot) {
			Ok(h) => {
				rank = ground.cut.rank(h.to_u64()).to_u32_wrap()
				[{ layer: "house", kind: rank, percent: row(ground.houses, rank), only: False }]
			}
			Err(_) => [{ layer: "areas", kind: 0, percent: ground.soil.get(under * ground.classes + c) ?? 0, only: False }]
		}
		kinds = ground.layers.map(
			|l| {
				kind = (l.kinds.get(under) ?? 0).to_u32()
				said = row(l.table, kind)
				{ layer: l.name, kind, percent: said.bitwise_and(0xFFFF), only: said >= only_bit }
			},
		)
		heaps = ground.heaps.map(
			|h| {
				kind = (h.kinds.get(cell_of(at, ground.cell, ground.across)) ?? 0).to_u32()
				{ layer: h.name, kind, percent: row(h.table, kind), only: False }
			},
		)
		first.concat(kinds).concat(heaps)
	}

	## All triangles in the map, for a debug picture. `percent`: what the kinds and the houses leave of the
	## pace of the class. `time`: what a metre costs the ways, 256 at full pace and 0 where the class
	## does not go.
	triangles : Ground, U32 -> List({ a : Ground.Point, b : Ground.Point, c : Ground.Point, percent : U32, time : U32 })
	triangles = |ground, class| {
		tris = ground.cut.tris()
		cost = |t| ground.nets.get(class.to_u64()).map_ok(|n| n.cost(t)) ?? 0
		List.repeat(0.I32, tris.len().to_u64_wrap())
			.map_with_index(|_, i| i.to_i32_wrap())
			.keep_if(|t| tris.lives(t) and tris.inside(t, ground.width))
			.map(
				|t| {
					(a, b, c) = tris.corners(t)
					metres = |p| { x: p.x.to_f32() / 16, z: p.z.to_f32() / 16 }
					{ a: metres(a), b: metres(b), c: metres(c), percent: percent_of(ground, t, class.to_u64()), time: cost(t).to_u32_wrap() }
				},
			)
	}

	cut : Ground -> Cut
	cut = |g| g.cut

	net : Ground, U32 -> Try(Net, [OutOfBounds])
	net = |g, class| g.nets.get(class.to_u64())

	radius : Ground, U32 -> F32
	radius = |g, class| g.radii.get(class.to_u64()) ?? 0

	width : Ground -> F32
	width = |g| g.width

	## The number of changes that the fields have to follow.
	version : Ground -> U64
	version = |g| g.version

	## The corners that change number `n` made or took away for a class. `Old`: it is no longer kept.
	change : Ground, U64, U32 -> Try(List(I32), [Old])
	change = |g, n, class| {
		first = g.version - g.changes.len()
		if (n < first) Err(Old) else g.changes.get(n - first).map_ok(|c| c.get(class.to_u64()) ?? []).map_err(|_| Old)
	}
}

Layer : { name : Str, table : List(List(U32)), kinds : List(U8) }

Heap : { name : Str, table : List(List(U32)), levels : List({ from : U32, until : U32 }), held : List(U16), kinds : List(U8) }

Cells : { x0 : U64, z0 : U64, x1 : U64, z1 : U64 }

# A 1 for each triangle that a unit can reach from `start`: from corner to corner, as the fields go.
reached : Tris, Net, I32 -> List(U8)
reached = |tris, net, start| {
	tri_words = tris.all_words()
	words = net.words()
	number = |i| words.get(i.to_u64_wrap()) ?? -1
	var $seen = List.repeat(0.U8, tris.len().to_u64_wrap()).set(start.to_u64_wrap(), 1) ?? []
	# A unit in a wall gets out on all sides. One between walls that leave too little room does not go through them.
	in_wall = Net.wall_at(words, start)
	var $list = [start]
	var $i = 0.U64
	while $i < $list.len() {
		t = $list.get($i) ?? 0
		$i = $i + 1
		for k in [0.I32, 1, 2] {
			next = tris.next(t, k)
			if net.cost(t) == 0 and next >= 0 and (in_wall or !Net.wall_at(words, next)) and ($seen.get(next.to_u64_wrap()) ?? 1) == 0 {
				$seen = $seen.set(next.to_u64_wrap(), 1) ?? []
				$list = $list.append(next)
			}
		}
	}
	var $known = List.repeat(0.U8, net.first().len())
	var $corners = []
	for t in $list {
		for k in [0.I32, 1, 2] {
			v = number(t * 4 + k)
			if net.cost(t) > 0 and v >= 0 and ($known.get(v.to_u64_wrap()) ?? 1) == 0 {
				$known = $known.set(v.to_u64_wrap(), 1) ?? []
				$corners = $corners.append(v)
			}
		}
	}
	$i = 0
	while $i < $corners.len() {
		begin = net.first().get(($corners.get($i) ?? 0).to_u64_wrap()) ?? -1
		$i = $i + 1
		var $at = begin
		while $at >= 0 {
			(t, k) = ($at // 4, $at.bitwise_and(3))
			$seen = $seen.set(t.to_u64_wrap(), 1) ?? []
			# The side to a corner lies across from the other one.
			for (one, other) in [((k + 1) % 3, (k + 2) % 3), ((k + 2) % 3, (k + 1) % 3)] {
				v = number(t * 4 + one)
				if v >= 0 and ($known.get(v.to_u64_wrap()) ?? 1) == 0 and !Net.barred(words, t, other) {
					$known = $known.set(v.to_u64_wrap(), 1) ?? []
					$corners = $corners.append(v)
				}
			}
			next = Net.left_of(words, tri_words, $at)
			$at = if (next == begin) -1 else next
		}
	}
	$seen
}

# How many changes the ground keeps for the fields.
kept : U64
kept = 64

no_heap : Heap
no_heap = { name: "", table: [], levels: [], held: [], kinds: [] }

taken : List(Heap), U64 -> (Heap, List(Heap))
taken = |heaps, n| {
	heap = heaps.get(n) ?? no_heap
	(heap, heaps.set(n, no_heap) ?? [])
}

# A point in 1/256 m, inside of the map.
fine : Ground, Mesh.Point -> Exact.Point
fine = |ground, at| {
	# The far border counts as inside.
	end = (ground.width * 256).to_i64_wrap() - 1
	unit = |v| ((v * 256).round_to_i64_try() ?? 0).max(0).min(end)
	{ x: unit(at.x), z: unit(at.z) }
}

cell_of : Mesh.Point, F32, U64 -> U64
cell_of = |at, cell, across| {
	number = |v| ((v / cell).max(0).floor_to_u64_try() ?? 0).min(across - 1)
	number(at.z) * across + number(at.x)
}

# The cells whose middle lies in an area, or the one around its middle.
cells_in : Mesh.Area, F32, U64 -> Cells
cells_in = |a, cell, across| {
	number = |v| ((v / cell + 0.5).max(0).floor_to_u64_try() ?? 0).min(across)
	r = { x0: number(a.x0), z0: number(a.z0), x1: number(a.x1), z1: number(a.z1) }
	if r.x0 < r.x1 and r.z0 < r.z1 {
		r
	} else {
		c = cell_of({ x: (a.x0 + a.x1) / 2, z: (a.z0 + a.z1) / 2 }, cell, across)
		{ x0: c % across, z0: c // across, x1: c % across + 1, z1: c // across + 1 }
	}
}

heaped : Heap, Cells, U64, I32 -> (Heap, Bool)
heaped = |{ name, table, levels, held, kinds }, r, across, delta| {
	var $held = held
	var $kinds = kinds
	var $changed = False
	var $z = r.z0
	while $z < r.z1 {
		var $x = r.x0
		while $x < r.x1 {
			i = $z * across + $x
			amount = (($held.get(i) ?? 0).to_i32() + delta).max(0).min(65535)
			$held = $held.set(i, amount.to_u16_wrap()) ?? []
			old = $kinds.get(i) ?? 0
			kind = level(levels, amount.to_u32_wrap(), old.to_u64()).to_u8_wrap()
			if kind != old {
				$kinds = $kinds.set(i, kind) ?? []
				$changed = True
			}
			$x = $x + 1
		}
		$z = $z + 1
	}
	({ name, table, levels, held: $held, kinds: $kinds }, $changed)
}

level : List({ from : U32, until : U32 }), U32, U64 -> U64
level = |levels, amount, old| {
	var $kind = old
	while $kind > 0 and amount < (levels.get($kind - 1).map_ok(|l| l.until) ?? 0) {
		$kind = $kind - 1
	}
	while $kind < levels.len() and amount >= (levels.get($kind).map_ok(|l| l.from) ?? 0) {
		$kind = $kind + 1
	}
	$kind
}

# What the amounts leave in the cells of an area, after a change of kinds.
melted : Ground, Mesh.Area -> Ground
melted = |{ cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets, changes, version }, area| {
	r = cells_in(area, cell, across)
	var $left = left
	var $z = r.z0
	while $z < r.z1 {
		var $x = r.x0
		while $x < r.x1 {
			i = $z * across + $x
			var $c = 0.U64
			while $c < classes {
				c = $c
				percent = heaps.fold(100.U32, |p, h| p * (h.table.get((h.kinds.get(i) ?? 0).to_u64()).map_ok(|row| row.get(c) ?? 100) ?? 100) // 100)
				$left = $left.set(i * classes + c, percent.min(255).to_u8_wrap()) ?? []
				$c = $c + 1
			}
			$x = $x + 1
		}
		$z = $z + 1
	}
	# Many small changes become one area.
	dirty2 = if dirty.len() < 32 {
		dirty.append(area)
	} else {
		[dirty.fold(area, |a, b| { x0: a.x0.min(b.x0), z0: a.z0.min(b.z0), x1: a.x1.max(b.x1), z1: a.z1.max(b.z1) })]
	}
	{ cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left: $left, mean, dirty: dirty2, nets, changes, version }
}

near_any : Tris, I32, List(Mesh.Area) -> Bool
near_any = |tris, t, areas| {
	(a, b, c) = tris.corners(t)
	(x0, z0) = (a.x.min(b.x).min(c.x).to_f32() / 16 - 2, a.z.min(b.z).min(c.z).to_f32() / 16 - 2)
	(x1, z1) = (a.x.max(b.x).max(c.x).to_f32() / 16 + 2, a.z.max(b.z).max(c.z).to_f32() / 16 + 2)
	areas.any(|r| r.x0 <= x1 and x0 <= r.x1 and r.z0 <= z1 and z0 <= r.z1)
}

# The mean time of a metre over the cells in a triangle, and whether it is as before.
meaned : List(U16), Tris, I32, List(U8), U64, F32, U64 -> (List(U16), Bool)
meaned = |mean, tris, t, left, classes, cell, across| {
	(a, b, c) = tris.corners(t)
	side = (cell * 16).to_i64_wrap()
	place = |v| (v // side).max(0).min(across.to_i64_wrap() - 1)
	var $mean = mean
	while $mean.len() < (t.to_u64_wrap() + 1) * classes {
		$mean = $mean.append(256)
	}
	var $same = True
	var $class = 0.U64
	while $class < classes {
		var $sum = 0.U64
		var $count = 0.U64
		var $z = place(a.z.min(b.z).min(c.z))
		z1 = place(a.z.max(b.z).max(c.z))
		x0 = place(a.x.min(b.x).min(c.x))
		x1 = place(a.x.max(b.x).max(c.x))
		class = $class
		time = |x, z| 25600 // (left.get((z * across.to_i64_wrap() + x).to_u64_wrap() * classes + class) ?? 100).max(1).to_u64()
		while $z <= z1 {
			var $x = x0
			while $x <= x1 {
				p = { x: $x * side + side // 2, z: $z * side + side // 2 }
				if Exact.cross(a, b, p) >= 0 and Exact.cross(b, c, p) >= 0 and Exact.cross(c, a, p) >= 0 {
					$sum = $sum + time($x, $z)
					$count = $count + 1
				}
				$x = $x + 1
			}
			$z = $z + 1
		}
		value = if ($count > 0) $sum // $count else time(place((a.x + b.x + c.x) // 3), place((a.z + b.z + c.z) // 3))
		i = t.to_u64_wrap() * classes + $class
		if ($mean.get(i) ?? 0).to_u64() != value {
			$same = False
			$mean = $mean.set(i, value.to_u16_wrap()) ?? []
		}
		$class = $class + 1
	}
	($mean, $same)
}

only_bit : U32
only_bit = 0x8000_0000

percent_of : Ground, I32, U64 -> U32
percent_of = |ground, spot, c| {
	t = ground.cut.tris().living(spot)
	h = ground.cut.house_at().get(t.to_u64_wrap()) ?? -1
	if h >= 0 {
		ground.houses.get(ground.cut.rank(h.to_u64_wrap()).to_u64_wrap()).map_ok(|row| row.get(c) ?? 0) ?? 0
	} else {
		under = (ground.cut.under().get(t.to_u64_wrap()) ?? 0).to_u64_wrap()
		ground.layers.fold(
			ground.soil.get(under * ground.classes + c) ?? 0,
			|p, l| {
				said = l.table.get((l.kinds.get(under) ?? 0).to_u64()).map_ok(|row| row.get(c) ?? 100) ?? 100
				if (said >= only_bit) said - only_bit else p * said // 100
			},
		)
	}
}

# The cost of a triangle for a class: the time of a metre, 256 at full pace, 0 for a wall.
cost_of : Ground, U64 -> (I32 -> I32)
cost_of = |ground, c| {
	with_amounts = !ground.heaps.is_empty()
	|t| {
		percent = percent_of(ground, t, c)
		if percent == 0 {
			0
		} else {
			mean = if (with_amounts) (ground.mean.get(t.to_u64_wrap() * ground.classes + c) ?? 256).to_u64() else 256
			((100 * mean + percent.to_u64() // 2) // percent.to_u64()).max(1).min(65535).to_i32_wrap()
		}
	}
}

# All nets anew.
rebuilt : Ground -> Ground
rebuilt = |ground| {
	nets = ground.radii.map_with_index(|radius, c| Net.new(ground.cut, radius, cost_of(ground, c)))
	{ ..ground, nets, changes: [], version: ground.version + 1 }
}

recosted : Ground, Mesh.Area -> Ground
recosted = |ground, area| {
	tris = ground.cut.tris()
	# A kind can be a wall, and that counts as far as the widest unit needs.
	wide = 2 * ground.radii.fold(0, |m, r| m.max(r))
	near = { x0: area.x0 - wide, z0: area.z0 - wide, x1: area.x1 + wide, z1: area.z1 + wide }
	list = List.repeat(0.I32, tris.len().to_u64_wrap()).map_with_index(|_, i| i.to_i32_wrap()).keep_if(|t| tris.lives(t) and near_any(tris, t, [near]))
	changed_in(ground, list)
}

# After a house came or went.
followed : Ground -> Ground
followed = |{ cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets, changes, version }| {
	tris = cut.tris()
	list = cut.fresh()
	mean2 = if heaps.is_empty() {
		mean
	} else {
		list.fold(mean, |m, t| if (tris.lives(t)) meaned(m, tris, t, left, classes, cell, across).0 else m)
	}
	changed_in({ cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean: mean2, dirty, nets, changes, version }, list)
}

changed_in : Ground, List(I32) -> Ground
changed_in = |ground, list| {
	{ cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets, changes, version } = ground
	bare = { cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets: [], changes: [], version }
	var $nets = nets
	var $touched = List.with_capacity(classes)
	var $c = 0.U64
	while $c < classes {
		match $nets.get($c) {
			Ok(net) => {
				$nets = $nets.set($c, Net.none) ?? []
				net2 = net.update(cut, list, cost_of(bare, $c))
				$touched = $touched.append(net2.touched())
				$nets = $nets.set($c, net2) ?? []
			}
			Err(_) => {}
		}
		$c = $c + 1
	}
	more = if (changes.len() < kept) changes else changes.drop_first(1)
	{ cut, width, classes, radii, soil, layers, houses, heaps, cell, across, left, mean, dirty, nets: $nets, changes: more.append($touched), version: version + 1 }
}

# From triangle to triangle along a line.
straight : Tris, List(I32), I32, Mesh.Point, Mesh.Point -> [Open({ spot : I32, time : F32 }), Shut({ spot : I32, at : Mesh.Point, a : Mesh.Point, b : Mesh.Point, wall : I32 })]
straight = |tris, words, start, from, to| {
	tri_words = tris.all_words()
	(dx, dz) = (to.x - from.x, to.z - from.z)
	long = (dx * dx + dz * dz).sqrt()
	var $t = start
	var $s = 0.F32
	var $time = 0.F32
	var $answer = Open({ spot: start, time: 0 })
	var $go = True
	while $go {
		t = $t
		cost = Net.cost_at(words, t).to_f32() / 256
		(pa, pb, pc) = tris.corners(t)
		place = |p| { x: p.x.to_f32() / 16 - from.x, z: p.z.to_f32() / 16 - from.z }
		(a, b, c) = (place(pa), place(pb), place(pc))
		# On which side of the line each corner lies.
		(sa, sb, sc) = (dx * a.z - dz * a.x, dx * b.z - dz * b.x, dx * c.z - dz * c.x)
		out = |p, q, sp, sq, k| {
			next = tri_words.get((t * 10 + 3 + k).to_u64_wrap()) ?? -1
			if sp <= 0 and sq > 0 {
				# Where the line leaves through this side, as a part of the line.
				f = sp / (sp - sq)
				(x, z) = (p.x + (q.x - p.x) * f, p.z + (q.z - p.z) * f)
				Leaves({ next, k, s: if (long > 0) (x * dx + z * dz) / (long * long) else 1, a: p, b: q })
			} else {
				Stays
			}
		}
		way = match out(a, b, sa, sb, 2.I32) {
			Stays => match out(b, c, sb, sc, 0) {
				Stays => out(c, a, sc, sa, 1)
				other => other
			}
			other => other
		}
		match way {
			Leaves(e) if e.s < 1 => {
				s = e.s.max($s)
				$time = $time + (s - $s) * long * cost
				$s = s
				if e.next < 0 or Net.shut(words, t, e.k) and cost > 0 or Net.cost_at(words, e.next) == 0 and cost > 0 {
					$answer = Shut({ spot: t, at: { x: from.x + dx * s, z: from.z + dz * s }, a: { x: e.a.x + from.x, z: e.a.z + from.z }, b: { x: e.b.x + from.x, z: e.b.z + from.z }, wall: e.next })
					$go = False
				} else {
					$t = e.next
				}
			}
			_ => {
				$answer = Open({ spot: t, time: $time + (1 - $s) * long * cost })
				$go = False
			}
		}
	}
	$answer
}

# Along a line, and along each wall that it meets.
# The common case of a step: both points lie in one open triangle, and the second one at least `space` from its
# sides, so no wall is as near as that.
within : Tris, List(I32), I32, Mesh.Point, Mesh.Point, F32 -> Bool
within = |tris, words, t, from, to, space| if tris.lives(t) and Net.cost_at(words, t) > 0 {
	(pa, pb, pc) = tris.corners(t)
	place = |p| { x: p.x.to_f32() / 16, z: p.z.to_f32() / 16 }
	(a, b, c) = (place(pa), place(pb), place(pc))
	in_side = |p, q| {
		(dx, dz) = (q.x - p.x, q.z - p.z)
		far = dx * (to.z - p.z) - dz * (to.x - p.x)
		far > 0 and far * far >= space * space * (dx * dx + dz * dz) and dx * (from.z - p.z) - dz * (from.x - p.x) >= 0
	}
	in_side(a, b) and in_side(b, c) and in_side(c, a)
} else {
	False
}

slide : Tris, List(I32), I32, Mesh.Point, Mesh.Point, U64 -> { spot : I32, at : Mesh.Point }
slide = |tris, words, spot, from, to, turns| match straight(tris, words, spot, from, to) {
	Open(o) => { spot: o.spot, at: to }
	Shut(s) => {
		(dx, dz) = (s.b.x - s.a.x, s.b.z - s.a.z)
		long = (dx * dx + dz * dz).sqrt()
		(ux, uz) = (dx / long, dz / long)
		# A little inside, so that the next test does not begin on the wall.
		(x, z) = (s.at.x - uz * 0.01, s.at.z + ux * 0.01)
		at = match straight(tris, words, s.spot, s.at, { x, z }) {
			Open(o) => { spot: o.spot, at: { x, z } }
			Shut(_) => { spot: s.spot, at: s.at }
		}
		rest = (to.x - s.at.x) * ux + (to.z - s.at.z) * uz
		if (turns == 0 or rest.abs() < 0.0001) at else slide(tris, words, at.spot, at.at, { x: at.at.x + ux * rest, z: at.at.z + uz * rest }, turns - 1)
	}
}

# The nearest place of a wall from a unit, and how far it is: at most `space`, else x and z are 0.
wall_near : Tris, List(I32), I32, Mesh.Point, F32 -> Wall
wall_near = |tris, words, t, at, space| if space <= 0 or Net.wall_at(words, t) {
	{ x: 0, z: 0, far: space }
} else {
	nearer(tris, words, t, -1, at, { x: 0, z: 0, far: space }, 16)
}

Wall : { x : F32, z : F32, far : F32 }

# The look goes on through open sides that are nearer than the best wall and lead away from the unit. `came`: the
# triangle from which it came.
nearer : Tris, List(I32), I32, I32, Mesh.Point, Wall, U64 -> Wall
nearer = |tris, words, t, came, at, best, depth| {
	(pa, pb, pc) = tris.corners(t)
	place = |p| { x: p.x.to_f32() / 16 - at.x, z: p.z.to_f32() / 16 - at.z }
	(a, b, c) = (place(pa), place(pb), place(pc))
	side = |old, k, p, q| {
		next = tris.next(t, k)
		(dx, dz) = (q.x - p.x, q.z - p.z)
		f = ((0 - p.x * dx - p.z * dz) / (dx * dx + dz * dz)).max(0).min(1)
		(x, z) = (p.x + f * dx, p.z + f * dz)
		far = (x * x + z * z).sqrt()
		if next == came or next < 0 or far > old.far or (came >= 0 and p.x * q.z - p.z * q.x < 0) {
			old
		} else if Net.wall_at(words, next) {
			# Of two walls as near as each other the one that comes first by place. For a unit on a wall the way
			# to it is the way out of the triangle.
			l = (dx * dx + dz * dz).sqrt()
			wall = if (far < 0.01) { x: dz / l * 0.01, z: 0 - dx / l * 0.01, far: 0.01 } else { x, z, far }
			if (wall.far < old.far or (wall.far == old.far and (wall.x < old.x or (wall.x == old.x and wall.z < old.z)))) wall else old
		} else if depth == 0 {
			old
		} else {
			nearer(tris, words, next, t, at, old, depth - 1)
		}
	}
	best |> side(0, b, c) |> side(1, c, a) |> side(2, a, b)
}
