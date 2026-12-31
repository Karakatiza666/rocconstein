## A grid of cells on the ground (x and z, in metres) with the cost of a step from each cell:
## 1 to 254, and 255 is a wall. The values are those of `crowd.Field`. Cell `(x, z)` is number
## `z * width + x`; its corner is at `origin + (x, z) * cell`.
##
##     grid = Grid.square({ width: 256, height: 256, cell: 2, x: 0, z: 0 }).costs(|x, z| cost_of(land, x, z))
##     grid2 = grid.stamp({ x: 40, z: 61, width: 5, height: 5 }, Wall)   # a building
##
## `Flows` computes the paths. It reads the stamps of the grid by their `version`.
Grid :: {
	width : U64,
	height : U64,
	cell : F32,
	x : F32,
	z : F32,
	now : List(U8),
	land : List(U8),
	labels : List(U32),
	stack : List(U32),
	changes : List(Grid.Rect),
	count : U64,
	whole : U64,
	layers : List(Grid.Layer),
	kinds : List(U8),
	held : List(U16),
	speeds : List(U16),
	classes : U64,
	laid : Grid.Rect,
	# Whether a step may go over a corner.
	corners : Bool,
}.{
	## One cell, for a game that thinks in cells: a unit's place on a board. What it holds
	## depends on the shape of the grid, so a game gets it from the grid and asks the grid about
	## it.
	Cell :: { i : U64 }.{
		is_eq : _
	}
	## A point of the ground.
	Point : { x : F32, z : F32 }

	## Cells: the first one and how many in each direction.
	Rect : { x : U32, z : U32, width : U32, height : U32 }

	## A rectangle of the ground in metres, from (x0, z0) to (x1, z1).
	Area : { x0 : F32, z0 : F32, x1 : F32, z1 : F32 }

	## One layer of the ground. `first`: where its cells start in the kinds of all layers.
	## `heap`: the same for the amounts of a layer of amounts, `no_heap` else.
	Layer : { name : Str, rows : List(U32), first : U64, heap : U64, levels : List({ from : U32, until : U32 }) }

	## For a row of a table: this pace whatever the layers below say, such as a bridge over
	## water. The layers above still count.
	only : U32 -> U32
	only = |p| p.min(0xFFFF) + only_bit

	## What a stamp writes: a wall, a cost, or the cost that `costs` gave.
	Stamp : [Wall, Cost(U32), Land]

	wall : U32
	wall = 255

	## The longest side of a grid.
	max_side : U32
	max_side = 512

	## The island of a wall cell.
	no_island : U32
	no_island = 0xFFFF_FFFF

	## A grid with cost 1 everywhere. `cell`: the side of a cell in metres. `x`, `z`: the corner
	## of cell (0, 0).
	square : { width : U32, height : U32, cell : F32, x : F32, z : F32 } -> Grid
	square = |{ width, height, cell, x, z }| {
		if width == 0 or height == 0 or width > Grid.max_side or height > Grid.max_side {
			crash "Grid.square: the sides must be 1 to 512 cells"
		}
		if !(cell > 0) {
			crash "Grid.square: `cell` must be above 0"
		}
		n = width.to_u64() * height.to_u64()
		{
			width: width.to_u64(),
			height: height.to_u64(),
			cell,
			x,
			z,
			now: List.repeat(1, n),
			land: List.repeat(1, n),
			labels: List.repeat(0, n),
			stack: List.repeat(0, n),
			changes: List.repeat({ x: 0, z: 0, width: 0, height: 0 }, kept_changes),
			count: 0,
			whole: 0,
			layers: [],
			kinds: [],
			held: [],
			speeds: [],
			classes: 0,
			laid: no_cells,
			corners: Bool.True,
		}
	}

	## What a save keeps: all that changes while a game runs. The lists are in pieces of at most
	## 65,536, which a save can hold.
	Saved : {
		width : U64,
		height : U64,
		now : List(List(U8)),
		land : List(List(U8)),
		kinds : List(List(U8)),
		held : List(List(U16)),
		changes : List(Grid.Rect),
		count : U64,
		whole : U64,
		laid : Grid.Rect,
	}

	saved : Grid -> Grid.Saved
	saved = |nav| {
		{ width, height, now, land, kinds, held, changes, count, whole, laid, .. } = nav
		{ width, height, now: now.chunks_of(piece), land: land.chunks_of(piece), kinds: kinds.chunks_of(piece), held: held.chunks_of(piece), changes, count, whole, laid }
	}

	## The grid of a save, from `fresh`: a grid of the same size with the same layers, such as
	## the one that the game builds at its start. `Flows.restored` takes the result.
	## `BadSave`: the data does not fit `fresh`.
	restored : Grid, Grid.Saved -> Try(Grid, [BadSave])
	restored = |fresh, data| {
		{ width, height, cell, x, z, now, land, labels, stack, changes, count: _, whole: _, layers, kinds, held, speeds, classes, laid: _, corners } = fresh
		(now1, land1, kinds1, held1) = (joined(data.now), joined(data.land), joined(data.kinds), joined(data.held))
		fits = data.width == width and data.height == height and now1.len() == now.len() and land1.len() == land.len() and kinds1.len() == kinds.len() and held1.len() == held.len() and data.changes.len() == changes.len()
		if !fits {
			return Err(BadSave)
		}
		var $speeds = speeds
		var $i = 0.U64
		while classes > 0 and $i < width * height {
			$speeds = baked($speeds, layers, kinds1, classes, $i)
			$i = $i + 1
		}
		numbered = label(width, height, now1, labels, stack)
		Ok({ width, height, cell, x, z, now: now1, land: land1, labels: numbered.labels, stack: numbered.stack, changes: data.changes, count: data.count, whole: data.whole, layers, kinds: kinds1, held: held1, speeds: $speeds, classes, laid: data.laid, corners })
	}

	## The cost of each cell from `f(x, z)`: 0 counts as 1, above 254 is a wall. It replaces the
	## stamps, and every field of a `Flows` starts again.
	costs : Grid, (U32, U32 -> U32) -> Grid
	costs = |nav, f| {
		{ width, height, cell, x, z, now, land, labels, stack, changes, count, whole: _, layers, kinds, held, speeds, classes, laid, corners } = nav
		var $now = now
		var $land = land
		var $i = 0.U64
		n = width * height
		while $i < n {
			c = byte_of(f(($i % width).to_u32_wrap(), ($i // width).to_u32_wrap()))
			$now = $now.set($i, c) ?? []
			$land = $land.set($i, c) ?? []
			$i = $i + 1
		}
		numbered = label(width, height, $now, labels, stack)
		{ width, height, cell, x, z, now: $now, land: $land, labels: numbered.labels, stack: numbered.stack, changes, count: count + 1, whole: count + 1, layers, kinds, held, speeds, classes, laid, corners }
	}

	## Write `what` to the cells of `rect` that are in the grid. A stamp that makes or removes a
	## wall numbers the islands again, which reads every cell.
	stamp : Grid, Grid.Rect, Grid.Stamp -> Grid
	stamp = |nav, rect, what| {
		{ width, height, cell, x, z, now, land, labels, stack, changes, count, whole, layers, kinds, held, speeds, classes, laid, corners } = nav
		x0 = rect.x.to_u64().min(width)
		z0 = rect.z.to_u64().min(height)
		x1 = (rect.x.to_u64() + rect.width.to_u64()).min(width)
		z1 = (rect.z.to_u64() + rect.height.to_u64()).min(height)
		var $now = now
		var $changed = Bool.False
		var $walls = Bool.False
		var $cz = z0
		while $cz < z1 {
			var $cx = x0
			while $cx < x1 {
				i = $cz * width + $cx
				old = $now.get(i) ?? 0
				byte = match what {
					Wall => 255
					Cost(c) => byte_of(c)
					Land => land.get(i) ?? 1
				}
				if byte != old {
					$now = $now.set(i, byte) ?? []
					$changed = Bool.True
					$walls = $walls or byte == 255 or old == 255
				}
				$cx = $cx + 1
			}
			$cz = $cz + 1
		}
		if !$changed {
			return { width, height, cell, x, z, now: $now, land, labels, stack, changes, count, whole, layers, kinds, held, speeds, classes, laid, corners }
		}
		next = count + 1
		clipped = { x: x0.to_u32_wrap(), z: z0.to_u32_wrap(), width: (x1 - x0).to_u32_wrap(), height: (z1 - z0).to_u32_wrap() }
		log = changes.set(next % kept_changes, clipped) ?? []
		numbered = if $walls label(width, height, $now, labels, stack) else { labels, stack }
		{ width, height, cell, x, z, now: $now, land, labels: numbered.labels, stack: numbered.stack, changes: log, count: next, whole, layers, kinds, held, speeds, classes, laid, corners }
	}

	## The factor of a slope on the pace of a step, from the metres that the ground rises over
	## one metre along the step: uphill loses twice the slope, down to 0.4, and downhill loses
	## only what is steeper than 0.15, down to 0.7. The path costs know no direction, so the
	## slope of a step is a factor of the speed only:
	##
	##     far = walk * grid.pace(at, class) * Grid.slope_pace(height(ahead) - height(at))     # `ahead`: 1 m on
	slope_pace : F32 -> F32
	slope_pace = |rise|
		if rise > 0 {
			(1 - 2 * rise).max(0.4)
		} else {
			(1.15 + rise).min(1).max(0.7)
		}

	## Where to stand at a building or another walled `area`, for a unit that comes from `from`:
	## the middle of an open cell next to the area that the unit can reach, the nearest to
	## `from`. `n` spreads those who come from the same side over up to five such cells, such
	## as the number of the unit. Where all cells around are walls, the next ring is taken, up
	## to three. `NoRoom` when there is none. A unit that stands in a wall reaches all.
	##
	##     door = grid.beside({ x0: 20, z0: 8, x1: 26, z1: 14 }, unit_at, n)?
	beside : Grid, Grid.Area, Grid.Point, U32 -> Try(Grid.Point, [NoRoom])
	beside = |nav, area, from, n| {
		across = cells_over((area.x0 - nav.x) / nav.cell, (area.x1 - nav.x) / nav.cell)
		down = cells_over((area.z0 - nav.z) / nav.cell, (area.z1 - nav.z) / nav.cell)
		own = nav.labels.get(nav.index(from)) ?? Grid.no_island
		var $ring = 1.I64
		while $ring <= 3 {
			x0 = across.first - $ring
			x1 = across.last + $ring
			z0 = down.first - $ring
			z1 = down.last + $ring
			# Take the nearest cell of the ring, then the nearest one behind it, and so on.
			var $found = 0.U32
			var $far = -1.0.F32
			var $at = 0.U64
			var $more = Bool.True
			while $more and $found <= n % 5 {
				var $next_far = 1.0e30.F32
				var $next = 0.U64
				var $any = Bool.False
				var $z = z0
				while $z <= z1 {
					var $x = x0
					while $x <= x1 {
						if ($x == x0 or $x == x1 or $z == z0 or $z == z1) and walkable(nav, $x, $z) {
							i = $z.to_u64_wrap() * nav.width + $x.to_u64_wrap()
							place = nav.center(i)
							dx = place.x - from.x
							dz = place.z - from.z
							d = dx * dx + dz * dz
							behind = d > $far or (d >= $far and i > $at)
							reached = own == Grid.no_island or (nav.labels.get(i) ?? Grid.no_island) == own
							if behind and reached and d < $next_far {
								$next_far = d
								$next = i
								$any = Bool.True
							}
						}
						$x = $x + 1
					}
					$z = $z + 1
				}
				if $any {
					$far = $next_far
					$at = $next
					$found = $found + 1
				} else {
					$more = Bool.False
				}
			}
			if $found > 0 {
				# With fewer than five cells, `n` goes round them.
				wanted = n % 5 % $found
				return if (wanted == $found - 1) Ok(nav.center($at)) else nav.beside(area, from, wanted)
			}
			$ring = $ring + 1
		}
		Err(NoRoom)
	}

	## The cost that a kind of ground with this pace gets: 10 for a walk on a meadow (100), 8 for
	## 125, 25 for 40, and a wall for 0. A grid that is painted counts its costs in tenths.
	cost_of : U32 -> U32
	cost_of = |p| if (p == 0) 255 else ((1000 + p // 2) // p).max(1).min(254)

	## The ground of a map is made of layers, such as the kinds of soil, the slopes, areas of
	## the author, and snow that falls. `layer` writes one of them: `source(at)` is the kind of
	## the layer `name` at a point, a row of `table`. A row has for each class of unit the
	## percent of its pace that this layer leaves: 100 changes nothing, 0 is no way, and
	## `Grid.only(p)` replaces what the layers below say. The pace of a cell is the product of
	## its layers, in the order in which they were added, and that of the first class gives
	## its path cost (`cost_of`), so the way and the speed cannot disagree. Stamps stay.
	##
	## Any description of a map can be asked this way: a picture, shapes, a mesh. A later call
	## with the same name replaces the layer, and changes only what differs.
	##
	##     grid = Grid.square(size)
	##         .layer("soil", [[100, 100], [125, 140], [0, 0]], |at| map.soil(at))
	##         .layer("areas", [[100, 100], [Grid.only(110), Grid.only(80)]], |at| map.bridge(at))
	##     speed = walk * grid.pace(unit_at, class)
	layer : Grid, Str, List(List(U32)), (Grid.Point -> U32) -> Grid
	layer = |nav, name, table, source| {
		added = with_layer(nav, name, table, [])
		{ width, height, cell, x, z, now, land, labels, stack, changes, count, whole, layers, kinds, held, speeds, classes, laid: _, corners } = added.nav
		first = added.layer.first
		rows = added.layer.rows.len() // classes
		n = width * height
		var $kinds = kinds
		var $i = 0.U64
		while $i < n {
			row = source(nav.center($i)).to_u64()
			if row >= rows {
				crash "Grid.layer: a kind without a row in the table"
			}
			$kinds = $kinds.set(first + $i, row.to_u8_wrap()) ?? []
			$i = $i + 1
		}
		var $speeds = speeds
		var $k = 0.U64
		while $k < n {
			$speeds = baked($speeds, layers, $kinds, classes, $k)
			$k = $k + 1
		}
		all = { x: 0, z: 0, width: width.to_u32_wrap(), height: height.to_u32_wrap() }
		next : Grid
		next = { width, height, cell, x, z, now, land, labels, stack, changes, count, whole, layers, kinds: $kinds, held, speeds: $speeds, classes, laid: all, corners }
		next.renew()
	}

	## Ask the source of a layer again, only for the cells in these boxes: after a change of a part
	## of the map, as `Areas.Built.changed` gives it. The pace follows at once, and the path costs at
	## `renew`. It takes back a `lay` in the boxes.
	relayer : Grid, Str, List({ min : Grid.Point, max : Grid.Point }), (Grid.Point -> U32) -> Grid
	relayer = |nav, name, boxes, source| {
		found = layer_of(nav.layers, name)
		if found.heap != no_heap {
			crash "Grid.relayer: `${name}` is a layer of amounts"
		}
		boxes.fold(nav, |grid, { min, max }| changed_in(grid, found, { x0: min.x, z0: min.z, x1: max.x, z1: max.z }, Ask(|i| source(grid.center(i)))))
	}

	## `layer` of the layer "ground", for a map with one layer.
	##
	##     grid = Grid.square(size).paint([[100, 100], [125, 140], [40, 20]], |at| map.ground(at))
	paint : Grid, List(List(U32)), (Grid.Point -> U32) -> Grid
	paint = |nav, table, source| nav.layer("ground", table, source)

	## Change a layer of kinds in `area` to the kind `to`, for a road that is built or a bridge
	## that breaks. An area smaller than a cell of the grid, also a point, changes the ground
	## around its middle. `pace` answers with it at once, and the path costs stay until
	## `renew`, so frequent small changes cost the fields nothing. The other layers stay, and
	## what is below comes back when the kind is taken away.
	lay_on : Grid, Str, Grid.Area, U32 -> Grid
	lay_on = |nav, name, area, to| {
		found = layer_of(nav.layers, name)
		if found.heap != no_heap or to.to_u64() * nav.classes >= found.rows.len() {
			crash "Grid.lay: no layer of kinds of this name with a row for this kind"
		}
		changed_in(nav, found, area, Lay(to))
	}

	## `lay_on` the layer "ground".
	lay : Grid, Grid.Area, U32 -> Grid
	lay = |nav, area, to| nav.lay_on("ground", area, to)

	## A layer of amounts that change, such as snow, mud or fallen bodies. All cells have the
	## amount 0 at first. `levels` says where the kinds 1, 2, .. of `table` begin: a cell gets
	## the kind `k` when its amount reaches `from` of level `k`, and leaves it only when the
	## amount is below `until`, so that it does not switch back and forth.
	##
	##     grid2 = grid.amounts("snow", [[100], [70], [40]], [{ from: 10, until: 8 }, { from: 50, until: 40 }])
	##     grid3 = grid2.add("snow", { x0: 0, z0: 0, x1: 512, z1: 170 }, 1)
	amounts : Grid, Str, List(List(U32)), List({ from : U32, until : U32 }) -> Grid
	amounts = |nav, name, table, levels| {
		if table.len() != levels.len() + 1 or levels.any(|l| l.until > l.from or l.from == 0 or l.until == 0) {
			crash "Grid.amounts: a row for each level and one for none, and 0 < until <= from"
		}
		if nav.layers.any(|l| l.name == name) {
			crash "Grid.amounts: there is a layer of this name"
		}
		added = with_layer(nav, name, table, levels)
		{ width, height, cell, x, z, now, land, labels, stack, changes, count, whole, layers, kinds, held, speeds, classes, laid: _, corners } = added.nav
		n = width * height
		var $speeds = speeds
		var $k = 0.U64
		while $k < n {
			$speeds = baked($speeds, layers, kinds, classes, $k)
			$k = $k + 1
		}
		all = { x: 0, z: 0, width: width.to_u32_wrap(), height: height.to_u32_wrap() }
		next : Grid
		next = { width, height, cell, x, z, now, land, labels, stack, changes, count, whole, layers, kinds, held, speeds: $speeds, classes, laid: all, corners }
		next.renew()
	}

	## Add `delta` to the amount of each cell of `area` in a layer of amounts. An amount stays
	## from 0 to 65535. The pace changes at once where a level changes, and the path costs at
	## `renew`, as after `lay`.
	add : Grid, Str, Grid.Area, I32 -> Grid
	add = |nav, name, area, delta| {
		found = layer_of(nav.layers, name)
		if found.heap == no_heap {
			crash "Grid.add: no layer of amounts of this name"
		}
		changed_in(nav, found, area, Add(delta))
	}

	## Let the path costs follow the ground that `lay` and `add` changed: one change of the
	## grid, or none when no cost differs. The fields that read a changed cell are computed
	## again and units follow the old ones until then, so call it seldom: once in some seconds
	## is plenty.
	renew : Grid -> Grid
	renew = |nav| {
		{ width, height, cell, x, z, now, land, labels, stack, changes, count, whole, layers, kinds, held, speeds, classes, laid, corners } = nav
		var $now = now
		var $land = land
		var $box = no_cells
		var $walls = Bool.False
		var $cz = laid.z.to_u64()
		while $cz < laid.z.to_u64() + laid.height.to_u64() {
			var $cx = laid.x.to_u64()
			while $cx < laid.x.to_u64() + laid.width.to_u64() {
				i = $cz * width + $cx
				byte = byte_of(Grid.cost_of((speeds.get(i * classes) ?? 0).to_u32()))
				old = $land.get(i) ?? 0
				if byte != old {
					$land = $land.set(i, byte) ?? []
					# A stamped cell keeps the stamp: `Land` brings the new ground back.
					if ($now.get(i) ?? 0) == old {
						$now = $now.set(i, byte) ?? []
						$box = around($box, { x: $cx.to_u32_wrap(), z: $cz.to_u32_wrap(), width: 1, height: 1 })
						$walls = $walls or byte == 255 or old == 255
					}
				}
				$cx = $cx + 1
			}
			$cz = $cz + 1
		}
		if $box.width == 0 {
			return { width, height, cell, x, z, now: $now, land: $land, labels, stack, changes, count, whole, layers, kinds, held, speeds, classes, laid: no_cells, corners }
		}
		next = count + 1
		log = changes.set(next % kept_changes, $box) ?? []
		numbered = if $walls label(width, height, $now, labels, stack) else { labels, stack }
		{ width, height, cell, x, z, now: $now, land: $land, labels: numbered.labels, stack: numbered.stack, changes: log, count: next, whole, layers, kinds, held, speeds, classes, laid: no_cells, corners }
	}

	## The kind of the layer "ground" at a point. 0 on a grid without it.
	ground_at : Grid, Grid.Point -> U32
	ground_at = |nav, at|
		match nav.layers.find_first(|l| l.name == "ground") {
			Ok(found) => (nav.kinds.get(found.first + nav.index(at)) ?? 0).to_u32()
			Err(_) => 0
		}

	## Why a unit of `class` is as fast as it is at a point: the kind of each layer there, the
	## percent of its table, and whether that row is `only`. For a debug picture or a panel. It
	## allocates.
	explain : Grid, Grid.Point, U32 -> List({ layer : Str, kind : U32, percent : U32, only : Bool })
	explain = |nav, at, class| {
		i = nav.index(at)
		nav.layers.map(
			|l| {
				kind = (nav.kinds.get(l.first + i) ?? 0).to_u32()
				said = l.rows.get(kind.to_u64() * nav.classes + class.to_u64()) ?? 100
				{ layer: l.name, kind, percent: said.bitwise_and(0xFFFF), only: said >= only_bit }
			},
		)
	}

	## The part of its speed that a unit of `class` walks with at a point: 1 on a meadow. On
	## ground without a way it is 1, so that a unit that stands there gets out. 1 on a grid
	## without layers.
	pace : Grid, Grid.Point, U32 -> F32
	pace = |nav, at, class|
		if nav.speeds.is_empty() {
			1
		} else {
			if class.to_u64() >= nav.classes {
				crash "Grid.pace: a class that the tables of the layers do not have"
			}
			percent = nav.speeds.get(nav.index(at) * nav.classes + class.to_u64()) ?? 0
			if (percent == 0) 1 else percent.to_f32() / 100
		}

	## The number of changes so far.
	version : Grid -> U64
	version = |nav| nav.count

	## The cells of change number `n`, from 1 to `version`. `All`: a change of the whole grid, or
	## one that is too old to be kept.
	change : Grid, U64 -> Try(Grid.Rect, [All])
	change = |nav, n|
		if n <= nav.whole or n + kept_changes <= nav.count {
			Err(All)
		} else {
			Ok(nav.changes.get(n % kept_changes) ?? { x: 0, z: 0, width: 0, height: 0 })
		}

	size : Grid -> { width : U32, height : U32, cell : F32 }
	size = |nav| { width: nav.width.to_u32_wrap(), height: nav.height.to_u32_wrap(), cell: nav.cell }

	## The grid on which a step goes over a side only, never over a corner: the moves of most
	## board games. `Flows`, and the cells below, go by it.
	four_ways : Grid -> Grid
	four_ways = |nav| { ..nav, corners: Bool.False }

	## The number of ways to step from a cell: 8, or 4 after `four_ways`.
	directions : Grid -> U64
	directions = |nav| if (nav.corners) 8 else 4

	## The cell of a point. A point outside of the grid gets the nearest cell.
	cell_at : Grid, Grid.Point -> Grid.Cell
	cell_at = |nav, at| { i: nav.index(at) }

	## The point at the middle of a cell, for `cost`, `pace` and the picture.
	middle : Grid, Grid.Cell -> Grid.Point
	middle = |nav, cell| nav.center(cell.i)

	## The number of steps from `a` to `b` on a board without walls.
	distance : Grid, Grid.Cell, Grid.Cell -> U32
	distance = |nav, a, b| {
		(ax, az) = (a.i % nav.width, a.i // nav.width)
		(bx, bz) = (b.i % nav.width, b.i // nav.width)
		dx = if (ax > bx) ax - bx else bx - ax
		dz = if (az > bz) az - bz else bz - az
		(if (nav.corners) dx.max(dz) else dx + dz).to_u32_wrap()
	}

	## The cells one step from `cell`, walls among them, row by row.
	neighbours : Grid, Grid.Cell -> List(Grid.Cell)
	neighbours = |nav, cell| nav.ring(cell, 1)

	## The cells exactly `steps` from `cell`, row by row.
	ring : Grid, Grid.Cell, U32 -> List(Grid.Cell)
	ring = |nav, cell, steps| block_of(nav, cell, steps).keep_if(|c| nav.distance(cell, c) == steps)

	## The cells at most `steps` from `cell`, itself among them, row by row.
	disc : Grid, Grid.Cell, U32 -> List(Grid.Cell)
	disc = |nav, cell, steps| block_of(nav, cell, steps).keep_if(|c| nav.distance(cell, c) <= steps)

	## The cells of the straight line from `a` to `b`, both among them, each one step from the
	## one before. A game that asks what stands in the way of a shot reads them.
	line : Grid, Grid.Cell, Grid.Cell -> List(Grid.Cell)
	line = |nav, a, b| {
		w = nav.width
		(ax, az) = (a.i % w, a.i // w)
		(bx, bz) = (b.i % w, b.i // w)
		nx = if (bx > ax) bx - ax else ax - bx
		nz = if (bz > az) bz - az else az - bz
		cell = |along, down| {
			i: (if (bz > az) az + down else az - down) * w + (if (bx > ax) ax + along else ax - along),
		}
		var $out = [a]
		if nav.corners {
			# Step `k` of the longer way, and the other way rounded to it.
			n = nx.max(nz)
			var $k = 1.U64
			while $k <= n {
				$out = $out.append(cell((2 * nx * $k + n) // (2 * n), (2 * nz * $k + n) // (2 * n)))
				$k = $k + 1
			}
		} else {
			# The side that the line crosses first, one step at a time.
			var $x = 0.U64
			var $z = 0.U64
			while $x < nx or $z < nz {
				if (1 + 2 * $x) * nz < (1 + 2 * $z) * nx {
					$x = $x + 1
				} else {
					$z = $z + 1
				}
				$out = $out.append(cell($x, $z))
			}
		}
		$out
	}

	## The number of the cell of a point. A point outside of the grid gets the nearest cell.
	index : Grid, Grid.Point -> U64
	index = |nav, at| {
		cx = clamped(floor_of((at.x - nav.x) / nav.cell), nav.width)
		cz = clamped(floor_of((at.z - nav.z) / nav.cell), nav.height)
		cz * nav.width + cx
	}

	## The middle of the cell with number `i`.
	center : Grid, U64 -> Grid.Point
	center = |nav, i| {
		x: nav.x + ((i % nav.width).to_f32() + 0.5) * nav.cell,
		z: nav.z + ((i // nav.width).to_f32() + 0.5) * nav.cell,
	}

	## The costs of all cells, by cell number.
	cell_costs : Grid -> List(U8)
	cell_costs = |nav| nav.now

	## The island of each cell, by cell number.
	islands : Grid -> List(U32)
	islands = |nav| nav.labels

	## The cost at a point.
	cost : Grid, Grid.Point -> U32
	cost = |nav, at| (nav.now.get(nav.index(at)) ?? 255).to_u32()

	## Whether a unit can walk from `a` to `b` at all. It reads two cells.
	reaches : Grid, Grid.Point, Grid.Point -> Bool
	reaches = |nav, a, b| {
		island = nav.labels.get(nav.index(a)) ?? Grid.no_island
		island != Grid.no_island and island == (nav.labels.get(nav.index(b)) ?? Grid.no_island)
	}

	## Whether the straight line from `a` to `b` stays in the grid and crosses no wall. Through
	## a corner of cells it needs both cells beside the corner open. Costs do not matter.
	open : Grid, Grid.Point, Grid.Point -> Bool
	open = |nav, a, b| {
		ax = (a.x - nav.x) / nav.cell
		az = (a.z - nav.z) / nav.cell
		bx = (b.x - nav.x) / nav.cell
		bz = (b.z - nav.z) / nav.cell
		w = nav.width.to_f32()
		h = nav.height.to_f32()
		inside = |px, pz| px >= 0 and pz >= 0 and px < w and pz < h
		if !(inside(ax, az) and inside(bx, bz)) {
			return Bool.False
		}
		var $x = floor_of(ax)
		var $z = floor_of(az)
		end_x = floor_of(bx)
		end_z = floor_of(bz)
		if $x == end_x and $z == end_z {
			# A step of a unit mostly stays in its cell.
			return walkable(nav, $x, $z)
		}
		dx = bx - ax
		dz = bz - az
		step_x = if (dx < 0) -1.I64 else 1
		step_z = if (dz < 0) -1.I64 else 1
		# The part of the line at the next side of a cell in each direction.
		var $next_x = if (dx == 0) 2.F32 else (if (dx < 0) ax - $x.to_f32() else $x.to_f32() + 1 - ax) / dx.abs()
		var $next_z = if (dz == 0) 2.F32 else (if (dz < 0) az - $z.to_f32() else $z.to_f32() + 1 - az) / dz.abs()
		per_x = if (dx == 0) 0.F32 else 1 / dx.abs()
		per_z = if (dz == 0) 0.F32 else 1 / dz.abs()
		var $open = walkable(nav, $x, $z)
		while $open and ($x != end_x or $z != end_z) {
			go_x = $x != end_x and ($z == end_z or $next_x <= $next_z)
			go_z = $z != end_z and ($x == end_x or $next_z <= $next_x)
			if go_x and go_z {
				$open = walkable(nav, $x + step_x, $z) and walkable(nav, $x, $z + step_z)
			}
			if go_x {
				$x = $x + step_x
				$next_x = $next_x + per_x
			}
			if go_z {
				$z = $z + step_z
				$next_z = $next_z + per_z
			}
			$open = $open and walkable(nav, $x, $z)
		}
		$open
	}
}

# The cells along a side of `count` cells whose middle is from `a` to `b`, in cells, and always
# the cell of the middle of the two. None for a place outside of the grid.
cells_of : F32, F32, U64 -> { first : U64, end : U64 }
cells_of = |a, b, count| {
	middle = floor_of((a + b) * 0.5)
	low = (-floor_of(0.5 - a)).min(middle)
	high = (floor_of(b - 0.5) + 1).max(middle + 1)
	most = count.to_i64_wrap()
	{ first: low.max(0).min(most).to_u64_wrap(), end: high.max(0).min(most).to_u64_wrap() }
}

# The first and last cell along a side that lie at least partly from `a` to `b`, in cells.
cells_over : F32, F32 -> { first : I64, last : I64 }
cells_over = |a, b| {
	first = floor_of(a)
	{ first, last: (-floor_of(-b) - 1).max(first) }
}

only_bit : U32
only_bit = 0x8000_0000

no_heap : U64
no_heap = 0xFFFF_FFFF

max_layers : U64
max_layers = 8

layer_of : List(Grid.Layer), Str -> Grid.Layer
layer_of = |layers, name| layers.find_first(|l| l.name == name) ?? crash "Grid: no layer of this name"

# The cells of the block of `steps` cells to each side of `cell`, row by row.
block_of : Grid, Grid.Cell, U32 -> List(Grid.Cell)
block_of = |nav, cell, steps| {
	size = nav.size()
	(w, h) = (size.width.to_u64(), size.height.to_u64())
	(cx, cz) = (cell.i % w, cell.i // w)
	reach = steps.to_u64().min(w.max(h))
	var $out = []
	var $z = cz - cz.min(reach)
	while $z < (cz + reach + 1).min(h) {
		var $x = cx - cx.min(reach)
		while $x < (cx + reach + 1).min(w) {
			$out = $out.append({ i: $z * w + $x })
			$x = $x + 1
		}
		$z = $z + 1
	}
	$out
}

# The grid with room for the layer `name` and its table, and the layer. A new one has the kind
# 0 everywhere.
with_layer : Grid, Str, List(List(U32)), List({ from : U32, until : U32 }) -> { nav : Grid, layer : Grid.Layer }
with_layer = |nav, name, table, levels| {
	classes = (table.get(0) ?? []).len()
	if table.is_empty() or table.len() > 256 or classes == 0 or table.any(|row| row.len() != classes) {
		crash "Grid.layer: 1 to 256 kinds, each with the same number of classes, at least 1"
	}
	if nav.classes != 0 and classes != nav.classes {
		crash "Grid.layer: all layers have the same classes"
	}
	if table.any(|row| row.any(|p| p.bitwise_and(only_bit.bitwise_xor(0xFFFF_FFFF)) > 0xFFFF)) {
		crash "Grid.layer: a percent is at most 65535"
	}
	{ width, height, cell, x, z, now, land, labels, stack, changes, count, whole, layers, kinds, held, speeds, classes: _, laid, corners } = nav
	n = width * height
	rows = table.fold(List.with_capacity(table.len() * classes), |all, row| all.concat(row))
	old = layers.find_first(|l| l.name == name)
	made = match old {
		Ok(found) => {
			if found.heap != no_heap {
				crash "Grid.layer: this is a layer of amounts"
			}
			{ ..found, rows }
		}
		Err(_) => {
			if layers.len() >= max_layers {
				crash "Grid.layer: at most 8 layers"
			}
			{ name, rows, first: kinds.len(), heap: if (levels.is_empty()) no_heap else held.len(), levels }
		}
	}
	fresh = old.is_err()
	next : Grid
	next = {
		width,
		height,
		cell,
		x,
		z,
		now,
		land,
		labels,
		stack,
		changes,
		count,
		whole,
		layers: if (fresh) layers.append(made) else layers.map(|l| if (l.name == name) made else l),
		kinds: if (fresh) kinds.concat(List.repeat(0, n)) else kinds,
		held: if (fresh and !levels.is_empty()) held.concat(List.repeat(0, n)) else held,
		speeds: if (speeds.is_empty()) List.repeat(100, n * classes) else speeds,
		classes,
		laid,
		corners,
	}
	{ nav: next, layer: made }
}

# The speeds with cell `i` baked again from its kinds: the product of the percents of the
# layers, where `only` begins it anew.
baked : List(U16), List(Grid.Layer), List(U8), U64, U64 -> List(U16)
baked = |speeds, layers, kinds, classes, i| {
	var $speeds = speeds
	var $class = 0.U64
	while $class < classes {
		var $p = 100.U32
		var $l = 0.U64
		while $l < layers.len() {
			match layers.get($l) {
				Ok(found) => {
					said = found.rows.get((kinds.get(found.first + i) ?? 0).to_u64() * classes + $class) ?? 100
					$p =
						if said >= only_bit {
							said - only_bit
						} else if $p == 0 or said == 0 {
							0
						} else {
							((($p * said) + 50) // 100).max(1).min(0xFFFF)
						}
				}
				Err(_) => {}
			}
			$l = $l + 1
		}
		$speeds = $speeds.set(i * classes + $class, $p.to_u16_wrap()) ?? []
		$class = $class + 1
	}
	$speeds
}

# Write the kind, ask for it or add to the amount of each cell of `area`, and bake the cells whose kind of
# the layer changed.
changed_in : Grid, Grid.Layer, Grid.Area, [Lay(U32), Add(I32), Ask(U64 -> U32)] -> Grid
changed_in = |nav, found, area, what| {
	# The cells whose middle is in the area, and the cell of the middle of the area.
	across = cells_of((area.x0 - nav.x) / nav.cell, (area.x1 - nav.x) / nav.cell, nav.width)
	down = cells_of((area.z0 - nav.z) / nav.cell, (area.z1 - nav.z) / nav.cell, nav.height)
	{ width, height, cell, x, z, now, land, labels, stack, changes, count, whole, layers, kinds, held, speeds, classes, laid, corners } = nav
	var $kinds = kinds
	var $held = held
	var $speeds = speeds
	var $box = no_cells
	var $cz = down.first
	while $cz < down.end {
		var $cx = across.first
		while $cx < across.end {
			i = $cz * width + $cx
			old = ($kinds.get(found.first + i) ?? 0).to_u32()
			kind = match what {
				Lay(to) => to
				Ask(kind_of) => {
					asked = kind_of(i)
					if asked.to_u64() * classes >= found.rows.len() {
						crash "Grid.relayer: a kind without a row in the table"
					}
					asked
				}
				Add(delta) => {
					amount = (($held.get(found.heap + i) ?? 0).to_i64() + delta.to_i64()).max(0).min(0xFFFF)
					$held = $held.set(found.heap + i, amount.to_u16_wrap()) ?? []
					level_of(found.levels, old, amount.to_u32_wrap())
				}
			}
			if kind != old {
				$kinds = $kinds.set(found.first + i, kind.to_u8_wrap()) ?? []
				$speeds = baked($speeds, layers, $kinds, classes, i)
				$box = around($box, { x: $cx.to_u32_wrap(), z: $cz.to_u32_wrap(), width: 1, height: 1 })
			}
			$cx = $cx + 1
		}
		$cz = $cz + 1
	}
	{ width, height, cell, x, z, now, land, labels, stack, changes, count, whole, layers, kinds: $kinds, held: $held, speeds: $speeds, classes, laid: around(laid, $box), corners }
}

# The level of an amount, from the level that the cell had.
level_of : List({ from : U32, until : U32 }), U32, U32 -> U32
level_of = |levels, was, amount| {
	var $level = was
	while (levels.get($level.to_u64()).map_ok(|l| amount >= l.from) ?? Bool.False) {
		$level = $level + 1
	}
	while $level > 0 and (levels.get($level.to_u64() - 1).map_ok(|l| amount < l.until) ?? Bool.False) {
		$level = $level - 1
	}
	$level
}

no_cells : Grid.Rect
no_cells = { x: 0, z: 0, width: 0, height: 0 }

# The longest list of a `Saved`.
piece : U64
piece = 65536

joined : List(List(a)) -> List(a)
joined = |pieces| pieces.fold(List.with_capacity(pieces.fold(0, |n, p| n + p.len())), |all, p| all.concat(p))

# The smallest rectangle around two, of which one with no width is empty.
around : Grid.Rect, Grid.Rect -> Grid.Rect
around = |a, b|
	if a.width == 0 {
		b
	} else if b.width == 0 {
		a
	} else {
		x = a.x.min(b.x)
		z = a.z.min(b.z)
		{ x, z, width: (a.x + a.width).max(b.x + b.width) - x, height: (a.z + a.height).max(b.z + b.height) - z }
	}

# The changes that a `Flows` can read one by one.
kept_changes : U64
kept_changes = 64

byte_of : U32 -> U8
byte_of = |c| c.max(1).min(255).to_u8_wrap()

floor_of : F32 -> I64
floor_of = |v| (v.floor_to_i32_try() ?? 0).to_i64()

clamped : I64, U64 -> U64
clamped = |v, n|
	if v < 0 {
		0
	} else {
		v.to_u64_wrap().min(n - 1)
	}

walkable : Grid, I64, I64 -> Bool
walkable = |nav, x, z|
	x >= 0 and z >= 0 and x < nav.width.to_i64_wrap() and z < nav.height.to_i64_wrap()
		and (nav.now.get(z.to_u64_wrap() * nav.width + x.to_u64_wrap()) ?? 255) != 255

# A number for each set of open cells that are joined by their sides. A diagonal step needs both
# cells beside it open, so it joins no other cells. A flood fill with `stack` as its memory.
label : U64, U64, List(U8), List(U32), List(U32) -> { labels : List(U32), stack : List(U32) }
label = |width, height, costs, labels, stack| {
	n = width * height
	var $labels = labels
	var $stack = stack
	var $i = 0.U64
	while $i < n {
		$labels = $labels.set($i, 0xFFFF_FFFF) ?? []
		$i = $i + 1
	}
	var $island = 0.U32
	var $start = 0.U64
	while $start < n {
		if (costs.get($start) ?? 255) != 255 and ($labels.get($start) ?? 0) == 0xFFFF_FFFF {
			$labels = $labels.set($start, $island) ?? []
			$stack = $stack.set(0, $start.to_u32_wrap()) ?? []
			var $top = 1.U64
			while $top > 0 {
				$top = $top - 1
				c = ($stack.get($top) ?? 0).to_u64()
				x = c % width
				var $k = 0.U64
				while $k < 4 {
					to = match $k {
						0 => if (x + 1 < width) c + 1 else c
						1 => if (x > 0) c - 1 else c
						2 => if (c + width < n) c + width else c
						_ => if (c >= width) c - width else c
					}
					if (costs.get(to) ?? 255) != 255 and ($labels.get(to) ?? 0) == 0xFFFF_FFFF {
						$labels = $labels.set(to, $island) ?? []
						$stack = $stack.set($top, to.to_u32_wrap()) ?? []
						$top = $top + 1
					}
					$k = $k + 1
				}
			}
			$island = $island + 1
		}
		$start = $start + 1
	}
	{ labels: $labels, stack: $stack }
}

# A meadow, a road, a swamp and water, for men and riders.
grounds : List(List(U32))
grounds = [[100, 100], [125, 140], [40, 25], [0, 0]]

# 16 x 8 m in cells of 2 m: a road in the first 2 m, a swamp from 4 to 6 m, water in a corner.
land_of : Grid.Point -> U32
land_of = |at| if (at.z < 2) 1 else if (at.z >= 4 and at.z < 6) 2 else if (at.z >= 6 and at.x >= 14) 3 else 0

painted : Grid
painted = Grid.square({ width: 8, height: 4, cell: 2, x: 0, z: 0 }).paint(grounds, land_of)

spot : U32, U32 -> Grid.Point
spot = |x, z| { x: x.to_f32() * 2 + 1, z: z.to_f32() * 2 + 1 }

expect [100, 125, 130, 40, 0, 1, 2000, 3000].map(Grid.cost_of) == [10, 8, 8, 25, 255, 254, 1, 1]

# The same data gives the cost and the pace of each class.
expect {
	at = |z| (painted.cost(spot(1, z)), painted.pace(spot(1, z), 0), painted.pace(spot(1, z), 1), painted.ground_at(spot(1, z)))
	at(0) == (8, 1.25, 1.4, 1) and at(1) == (10, 1, 1, 0) and at(2) == (25, 0.4, 0.25, 2)
}

# Water is a wall, parts no islands here, and a unit in it walks at its normal pace.
expect painted.cost(spot(7, 3)) == 255 and painted.pace(spot(7, 3), 1) == 1 and painted.version() == 1

# A grid that is not painted has one pace.
expect Grid.square({ width: 2, height: 2, cell: 1, x: 0, z: 0 }).pace(spot(0, 0), 5) == 1

# `lay` changes the pace at once and the cost at `renew`, which writes one change around the
# cells that differ.
expect {
	laid = painted.lay({ x0: 4, z0: 2, x1: 6, z1: 4 }, 2).lay({ x0: 9, z0: 3, x1: 9, z1: 3 }, 2)
	again = laid.renew()
	laid.pace(spot(2, 1), 0) == 0.4 and laid.cost(spot(2, 1)) == 10 and laid.version() == 1
		and again.cost(spot(2, 1)) == 25 and again.cost(spot(4, 1)) == 25 and again.cost(spot(3, 1)) == 10
		and again.version() == 2 and again.change(2) == Ok({ x: 2, z: 1, width: 3, height: 1 })
}

# No change of a cost, no change of the grid: the same kind again, or a kind with the same pace.
expect {
	painted.lay({ x0: 0, z0: 0, x1: 16, z1: 2 }, 1).renew().version() == 1
		and painted.paint(grounds, land_of).version() == 1
		and painted.lay({ x0: -9, z0: -9, x1: -1, z1: -1 }, 1).renew().version() == 1
}

# `lay` changes the cells whose middle is in the area, and the one around the middle of the
# area where there is none. Nothing outside of the map.
expect {
	row = |area| {
		laid = painted.lay(area, 2)
		[0, 1, 2, 3, 4, 5, 6, 7].map(|x| laid.ground_at(spot(x, 1)))
	}
	row({ x0: 3, z0: 2, x1: 6, z1: 4 }) == [0, 2, 2, 0, 0, 0, 0, 0]
		and row({ x0: 3.5, z0: 3, x1: 3.6, z1: 3 }) == [0, 2, 0, 0, 0, 0, 0, 0]
		and row({ x0: 3.5, z0: 2, x1: 6, z1: 4 }) == [0, 0, 2, 0, 0, 0, 0, 0]
		and row({ x0: 2.2, z0: 3, x1: 2.6, z1: 3 }) == [0, 2, 0, 0, 0, 0, 0, 0]
		and row({ x0: -5, z0: 2, x1: 1, z1: 4 }) == [2, 0, 0, 0, 0, 0, 0, 0]
		and row({ x0: 30, z0: 2, x1: 40, z1: 4 }) == [0, 0, 0, 0, 0, 0, 0, 0]
}

# Uphill loses twice the slope, and a gentle way down nothing.
expect [0, 0.125, 0.25, 1, -0.125, -0.15, -0.25, -0.4, -2].map(Grid.slope_pace) == [1, 0.75, 0.5, 0.4, 1, 1, 0.9, 0.75, 0.7]

# A building of 2 x 2 cells of 2 m, with its cells from (2, 2) to (3, 3).
house : Grid
house = Grid.square({ width: 8, height: 8, cell: 2, x: 0, z: 0 }).stamp({ x: 2, z: 2, width: 2, height: 2 }, Wall)

walls_of_house : Grid.Area
walls_of_house = { x0: 4.5, z0: 4, x1: 8, z1: 7.5 }

# The nearest open cell on the side from which one comes, and five places for five units.
expect {
	door = |n| house.beside(walls_of_house, { x: 0, z: 5 }, n)
	door(0) == Ok(spot(1, 2)) and door(1) == Ok(spot(1, 1)) and door(2) == Ok(spot(1, 3)) and door(3) == Ok(spot(1, 4))
		and door(4) == Ok(spot(2, 1)) and door(5) == door(0)
}

expect house.beside(walls_of_house, { x: 16, z: 7 }, 0) == Ok(spot(4, 3))

# A cell that is walled or on another island is passed over, and a full ring gives the next.
expect {
	neighbour = house.stamp({ x: 1, z: 2, width: 1, height: 1 }, Wall)
	ringed = house.stamp({ x: 1, z: 1, width: 4, height: 4 }, Wall)
	cut = house.stamp({ x: 1, z: 0, width: 1, height: 8 }, Wall)
	neighbour.beside(walls_of_house, { x: 0, z: 5 }, 0) == Ok(spot(1, 1))
		and ringed.beside(walls_of_house, { x: 0, z: 5 }, 0) == Ok(spot(0, 2))
		and cut.beside(walls_of_house, { x: 0, z: 5 }, 0) == Ok(spot(0, 2))
		and cut.beside(walls_of_house, { x: 16, z: 5 }, 0) == Ok(spot(4, 2))
}

# Fewer cells than five go round, and a map that is all wall has no room.
expect {
	one = house.stamp({ x: 0, z: 0, width: 8, height: 8 }, Wall).stamp({ x: 1, z: 2, width: 1, height: 1 }, Cost(1))
	full = house.stamp({ x: 0, z: 0, width: 8, height: 8 }, Wall)
	two = one.stamp({ x: 4, z: 2, width: 1, height: 1 }, Cost(1))
	one.beside(walls_of_house, { x: 0, z: 0 }, 3) == Ok(spot(1, 2)) and two.beside(walls_of_house, { x: 16, z: 5 }, 0) == Ok(spot(4, 2))
		and two.beside(walls_of_house, { x: 16, z: 5 }, 2) == Ok(spot(4, 2)) and full.beside(walls_of_house, { x: 0, z: 0 }, 0) == Err(NoRoom)
}

# 8 x 5 cells of one metre.
chess : Grid
chess = Grid.square({ width: 8, height: 5, cell: 1, x: 0, z: 0 })

# The cells of a list, as (column, row).
places : Grid, List(Grid.Cell) -> List((U32, U32))
places = |grid, cells| cells.map(
	|c| {
		at = grid.middle(c)
		(at.x.floor_to_u32_try() ?? 99, at.z.floor_to_u32_try() ?? 99)
	},
)

# A step goes over a corner too, and over sides only after `four_ways`.
expect {
	four = chess.four_ways()
	at = |x, z| chess.cell_at(spot_at(x, z))
	[chess, four].map(
		|g| (
			g.directions(),
			g.distance(at(0, 0), at(3, 2)),
			g.distance(at(3, 2), at(0, 0)),
			places(g, g.neighbours(at(0, 0))),
			g.neighbours(at(3, 2)).len(),
			g.disc(at(3, 2), 2).len(),
			g.ring(at(3, 2), 2).len(),
			places(g, g.line(at(0, 0), at(2, 1))),
			places(g, g.line(at(2, 1), at(0, 0))),
		),
	)
		== [
			(8, 3, 3, [(1, 0), (0, 1), (1, 1)], 8, 25, 16, [(0, 0), (1, 1), (2, 1)], [(2, 1), (1, 0), (0, 0)]),
			(4, 5, 5, [(1, 0), (0, 1)], 4, 13, 8, [(0, 0), (1, 0), (1, 1), (2, 1)], [(2, 1), (1, 1), (1, 0), (0, 0)]),
		]
}

# Discs end at the edges, a huge one is the whole board, and a line of one cell is that cell.
expect {
	far = chess.cell_at(spot_at(7, 4))
	chess.disc(far, 0) == [far] and chess.ring(far, 0) == [far] and chess.line(far, far) == [far]
		and chess.disc(far, 0xFFFF_FFFF).len() == 40 and chess.ring(far, 9) == []
}

# The middle of the cell (x, z) of `chess`.
spot_at : U32, U32 -> Grid.Point
spot_at = |x, z| { x: x.to_f32() + 0.5, z: z.to_f32() + 0.5 }

# A stamp keeps its cells when the ground under it changes, and `Land` brings the new ground.
expect {
	built = painted.stamp({ x: 1, z: 1, width: 1, height: 1 }, Wall)
	snow = built.paint([[50, 50]], |_| 0)
	snow.cost(spot(1, 1)) == 255 and snow.cost(spot(2, 1)) == 20 and snow.stamp({ x: 1, z: 1, width: 1, height: 1 }, Land).cost(spot(1, 1)) == 20
}

# Ground without a way parts the islands, and a bridge brings them together.
expect {
	river = painted.lay({ x0: 6, z0: 0, x1: 8, z1: 8 }, 3).renew()
	bridge = river.lay({ x0: 7, z0: 3, x1: 7, z1: 3 }, 1).renew()
	!river.reaches(spot(0, 0), spot(6, 0)) and bridge.reaches(spot(0, 0), spot(6, 0)) and painted.reaches(spot(0, 0), spot(6, 0))
}

# Soil, slopes and an area of the author: the paces multiply, no way wins, and `only` is a
# bridge over it.
layered : Grid
layered = Grid.square({ width: 8, height: 4, cell: 2, x: 0, z: 0 })
	.layer("soil", [[100, 100], [125, 140], [0, 0]], |at| if (at.z < 2) 1 else if (at.x >= 8 and at.x < 10) 2 else 0)
	.layer("slope", [[100, 100], [80, 50]], |at| if (at.x >= 8) 1 else 0)
	.layer("areas", [[100, 100], [Grid.only(110), Grid.only(70)]], |at| if (at.z >= 6 and at.x >= 8 and at.x < 10) 1 else 0)

expect {
	at = |x, z| (layered.pace(spot(x, z), 0), layered.pace(spot(x, z), 1), layered.cost(spot(x, z)))
	at(1, 1) == (1, 1, 10) and at(1, 0) == (1.25, 1.4, 8) and at(6, 0) == (1, 0.7, 10) and at(6, 1) == (0.8, 0.5, 13)
		and at(4, 1) == (1, 1, 255) and at(4, 3) == (1.1, 0.7, 9)
}

# `explain` gives the parts of the product.
expect
	layered.explain(spot(4, 3), 1) == [
		{ layer: "soil", kind: 2, percent: 0, only: Bool.False },
		{ layer: "slope", kind: 1, percent: 50, only: Bool.False },
		{ layer: "areas", kind: 1, percent: 70, only: Bool.True },
	]

# One layer changes alone, what is below comes back, and a later `layer` of the same name
# replaces it.
expect {
	broken = layered.lay_on("areas", { x0: 8, z0: 6, x1: 10, z1: 8 }, 0)
	flat = layered.layer("slope", [[100, 100]], |_| 0)
	broken.pace(spot(4, 3), 0) == 1 and broken.renew().cost(spot(4, 3)) == 255
		and flat.pace(spot(6, 1), 0) == 1 and flat.cost(spot(6, 1)) == 10 and flat.cost(spot(4, 1)) == 255
}

# `relayer` asks again in its boxes only, and gives the grid that `layer` gives.
expect {
	slope = |from| |at| if (at.x >= from and at.x < 14) 1 else 0
	table = [[100, 100], [80, 50]]
	box = |x0, z0, x1, z1| { min: { x: x0, z: z0 }, max: { x: x1, z: z1 } }
	costs = |grid| grid.renew().cell_costs()
	whole = costs(layered.layer("slope", table, slope(4)))
	costs(layered.relayer("slope", [box(4, 0, 16, 4), box(4, 4, 16, 8)], slope(4))) == whole
		and costs(layered.relayer("slope", [box(4, 0, 16, 4)], slope(4))) != whole
		and costs(layered.relayer("slope", [], slope(4))) == costs(layered)
}

# Snow in two levels on a road: a level begins at `from` and ends below `until`, and the road
# is there again when the snow is gone.
expect {
	snowy = layered.amounts("snow", [[100, 100], [80, 80], [40, 40]], [{ from: 10, until: 8 }, { from: 50, until: 40 }])
	here = { x0: 3, z0: 1, x1: 3, z1: 1 }
	after = |deltas| deltas.fold(snowy, |g, d| g.add("snow", here, d))
	said = |deltas| after(deltas).pace(spot(1, 0), 0)
	[[9], [10], [10, -2], [10, -3], [50], [50, -10], [50, -11], [200000, -65535], [-5, 10], [50, -60]].map(said)
		== [1.25, 1, 1, 1.25, 0.5, 0.5, 1, 1.25, 1, 1.25]
		and after([50]).cost(spot(1, 0)) == 8 and after([50]).renew().cost(spot(1, 0)) == 20
		and after([50]).pace(spot(2, 0), 0) == 1.25
}

# Slow layers together stay a way, two layers of amounts keep their own, and an amount ends
# at 65535.
expect {
	two = layered
		.amounts("snow", [[100, 100], [1, 1]], [{ from: 10, until: 8 }])
		.amounts("mud", [[100, 100], [1, 1]], [{ from: 10, until: 8 }])
	here = { x0: 3, z0: 3, x1: 3, z1: 3 }
	full = two.add("snow", here, 200000).add("snow", here, -65000)
	half = two.add("snow", here, 5).add("mud", here, 5)
	both = two.add("snow", here, 20).add("mud", here, 20)
	full.pace(spot(1, 1), 0) == 0.01 and half.pace(spot(1, 1), 0) == 1
		and both.pace(spot(1, 1), 0) == 0.01 and both.renew().cost(spot(1, 1)) == 254
}

# A restored grid answers as the saved one does, with its stamps, amounts and a change that
# `renew` has not yet taken.
expect {
	fresh = Grid.square({ width: 8, height: 8, cell: 1, x: 0, z: 0 })
		.layer("soil", [[100], [50]], |at| if (at.x > 4) 1 else 0)
		.amounts("snow", [[100], [60]], [{ from: 2, until: 1 }])
	played = fresh.stamp({ x: 2, z: 0, width: 1, height: 8 }, Wall).add("snow", { x0: 0, z0: 0, x1: 2, z1: 8 }, 3)
	loaded = Grid.restored(fresh, played.saved()) ?? fresh
	points = [{ x: 0.5, z: 0.5 }, { x: 2.5, z: 3 }, { x: 6, z: 6 }]
	same = |a, b| points.all(|p| a.pace(p, 0) == b.pace(p, 0) and a.cost(p) == b.cost(p)) and a.version() == b.version()
	same(loaded, played)
		and same(loaded.renew(), played.renew())
			and loaded.reaches(points.get(0) ?? { x: 0, z: 0 }, points.get(2) ?? { x: 0, z: 0 }) == played.reaches(points.get(0) ?? { x: 0, z: 0 }, points.get(2) ?? { x: 0, z: 0 })
				and Grid.restored(Grid.square({ width: 4, height: 8, cell: 1, x: 0, z: 0 }), played.saved()).is_err()
}
