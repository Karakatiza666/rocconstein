import math.Math
import math.Random
import scene.Ref
import Area
import Picture
import Cells
import Heights
import Shape

## A map as areas of free shape in layers, each with a kind of the game: a tag such as
## `Wood` or `Wall`. A later area lies on the earlier ones. An area that another area owns lies
## on its owner and only inside of it. `x` and `z` are metres in a square from 0 to `side`.
## A `.rocl` file lowers to this type, and Roc code can write it by hand:
##
##     yard : Areas.Built(Zone)
##     yard = Areas.new({ side: 48, below: Floor })
##         .add([
##             Areas.outline(Mud, [(6, 30), (15, 27), (19, 36), (9, 41)]).round(2),
##             Areas.line(Wall, 0.4, [(4, 4), (44, 4), (44, 44)]),
##         ])
##         .build()
##
## Make the built areas a constant, so that a mistake is a compile error. A message names the
## line of the area in the `.rocl` file.
##
## All tests of a point use integers in units of 1/16 m, so each machine gives the same answer.
Areas(k) :: { side : F32, below : k, items : List(Area(k)) }.{

	## A map with the side length `side` in metres, at most 8192. `below` is the kind where
	## there is no area.
	new : { side : F32, below : k } -> Areas(k)
	new = |{ side, below }| { side, below, items: [] }

	add : Areas(k), List(Area(k)) -> Areas(k)
	add = |areas, more| { ..areas, items: areas.items.concat(more) }

	own : Areas(k), U32, c -> Areas(k) where [c.to_area_part : c -> [AreaPart(Area(k))]]
	own = |areas, at_line, item| match item.to_area_part() {
		AreaPart(x) => { ..areas, items: areas.items.append(x.at_line(at_line)) }
	}

	## A closed outline of at least 3 points that does not cross itself.
	outline : k, List(Area.P) -> Area(k)
	outline = |kind, points| Area.of(kind, Outline(points))

	## A line with a width, such as a road or a wall, with round ends and joins. When the
	## last point is the first one, the line is closed.
	line : k, F32, List(Area.P) -> Area(k)
	line = |kind, width, points| Area.of(kind, Line(points, width))

	circle : k, F32, F32, F32 -> Area(k)
	circle = |kind, x, z, radius| Area.of(kind, Circle(x, z, radius))

	## Check the areas and cut them into rings of points. It stops at a wrong area with the
	## line of the area.
	build : Areas(k) -> Areas.Built(k)
	build = |areas| {
		if !(areas.side > 0 and areas.side <= 8192) {
			crash "the side of a map is above 0 and at most 8192 m"
		}
		built = flatten(areas.items, Shape.none, []).fold(empty_map(areas.side, areas.below), |b, flat| insert(b, flat, areas.side))
		match twice_named(built) {
			Ok(item) => fault(item.line, "the name `${item.name}` is used twice")
			Err(_) => {}
		}
		built
	}

	## The areas as plain data: the bytes of a map for a game that runs, and for an editor.
	Rows(k) : { side : F32, below : k, areas : List(Areas.Flat(k)) }

	rows : Areas(k) -> Areas.Rows(k)
	rows = |{ side, below, items }| { side, below, areas: flatten(items, Shape.none, []) }

	## `build` for `rows`. A wrong area is an error with its line.
	of_rows : Areas.Rows(k) -> Try(Areas.Built(k), [Bad(Str)])
	of_rows = |{ side, below, areas }| {
		if !(side > 0 and side <= 8192) {
			return Err(Bad("the side of a map is above 0 and at most 8192 m"))
		}
		built = areas.fold_try(
			empty_map(side, below),
			|b, flat|
				if flat.owner != Shape.none and flat.owner.to_u64() >= b.kinds.len() {
					Err(Bad(fault_text(flat.line, "an area comes before its owner")))
				} else {
					placed(b, flat, side).map_err(|why| Bad(fault_text(flat.line, why)))
				},
		)?
		match twice_named(built) {
			Ok(item) => Err(Bad(fault_text(item.line, "the name `${item.name}` is used twice")))
			Err(_) => Ok(built)
		}
	}

	## Another form for the area of a source line, for `reshaped`.
	Reshape : { line : U32, form : Area.Form, round : F32, soft : F32 }

	## One area of a built map, as `lay` and the save keep it.
	Flat(k) : { name : Str, line : U32, owner : U32, form : Area.Form, kind : k, round : F32, soft : F32, does : Area.Heights }

	Change(k) : [Kind(U32, k), Laid(List(Areas.Flat(k)))]

	## What changed since `build`, for a save.
	Saved(k) : { changes : List(Areas.Change(k)) }

	## The polygons of all areas, from the lowest to the top one, for a mesh or a picture.
	## A point is in shape `i` when the winding number over all its rings is not 0 and it is
	## in the owner of the shape. The top such shape has `kinds` number `i`, and where there
	## is none the kind is `below`. Points are in units of 1/16 m. A ring closes by itself,
	## has at least 3 points and may cross or touch itself and other rings.
	Outlines(k) : {
		side : I32,
		points : List({ x : I32, z : I32 }),
		rings : List({ first : U32, count : U32 }),
		shapes : List({ ring : U32, rings : U32, owner : U32 }),
		kinds : List(k),
		below : k,
	}

	## How the picture shows a kind: `colour` (sRGB, r in the low byte), `rough` (0 a mirror, 1
	## matte), `vary` (how much the brightness varies in patches, 0 for a flat colour) and `hold`
	## (the share of the amounts, such as snow, that shows on it). Start with `Areas.look`.
	Look : { colour : U32, rough : F32, vary : F32, hold : F32 }

	## A look with this colour.
	look : U32 -> Areas.Look
	look = |colour| { colour, rough: 0.95, vary: 0.1, hold: 1 }

	## The look of a kind that shows what is below the areas, such as the tile of a terrain.
	keep : Areas.Look
	keep = { colour: 0, rough: 0.95, vary: 0.1, hold: 1 }

	## A layer of the picture from amounts, such as snow: bytes from 0 (none) to 255 on a grid of
	## `wide` cells on each side, `cell` metres long, shown in `colour`.
	Amounts : { wide : U32, cell : F32, colour : U32, rough : F32 }

	## What a ground shader needs, for `terrain` or `draw.Floor`: `data` for its buffer and
	## `source`, the WGSL function that reads it. The amounts start at byte `amounts_at`.
	## `rough` is the one roughness of all that the picture paints, or below 0 when it varies.
	Layer : { data : List(U8), amounts_at : U64, source : Str, level : U32, rough : F32 }

	Built(k) :: {
		limit : I32,
		below : k,
		kinds : List(k),
		info : List(Info),
		points : List(Shape.Point),
		rings : List(Shape.Ring),
		forms : List(Shape.Form),
		spines : List(Shape.Point),
		cells : Cells,
		changes : List(Areas.Change(k)),
	}.{

		## The side length of the map in metres.
		side : Areas.Built(k) -> F32
		side = |b| b.limit.to_f32() / 16

		## The kind where there is no area.
		base_kind : Areas.Built(k) -> k
		base_kind = |b| b.below

		## The number of areas. They are numbered from the lowest one, and an area comes
		## right before the areas that it owns.
		len : Areas.Built(k) -> U64
		len = |b| b.kinds.len()

		## A grid of cells of `size` metres, which makes `at` fast on a map with many areas.
		## It changes no answer. `set` and `lay` keep it. A map of 512 m with cells of 2 m
		## has 65,536 cells.
		indexed : Areas.Built(k), F32 -> Areas.Built(k)
		indexed = |b, size| {
			units = Shape.unit(size).to_i64().max(16)
			if b.limit.to_i64() > units * 4096 {
				crash "indexed: at most 4096 cells on each side of the map"
			}
			{ ..b, cells: Cells.make(b.points, b.rings, b.forms, units, b.limit.to_i64()) }
		}

		## The number of the top area at a point. `Below` where there is none, also outside
		## of the map.
		number_at : Areas.Built(k), { x : F32, z : F32 } -> [Number(U64), Below]
		number_at = |b, { x, z }| {
			(px, pz) = match on_map(b.limit, x, z) {
				In(p) => (p.x, p.z)
				Off => {
					return Below
				}
			}
			if Cells.is_on(b.cells) {
				found = Cells.find(b.cells, b.points, b.forms, px, pz)
				return if (found == 0) Below else Number(found.to_u64() - 1)
			}
			var $i = b.forms.len()
			while $i > 0 {
				$i = $i - 1
				if covered(b, $i, px, pz) {
					return Number($i)
				}
			}
			Below
		}

		## The kind at a point, exact to 1/16 m.
		at : Areas.Built(k), { x : F32, z : F32 } -> k
		at = |b, p|
			match b.number_at(p) {
				Number(i) => b.kinds.get(i) ?? b.below
				Below => b.below
			}

		## All areas at a point, from the top one down, without `below`: `f` gets the state,
		## the kind and the number of the area.
		each_at : Areas.Built(k), { x : F32, z : F32 }, s, (s, k, U64 -> s) -> s
		each_at = |b, { x, z }, start, f| {
			(px, pz) = match on_map(b.limit, x, z) {
				In(p) => (p.x, p.z)
				Off => {
					return start
				}
			}
			var $state = start
			var $i = b.forms.len()
			while $i > 0 {
				$i = $i - 1
				if covered(b, $i, px, pz) {
					$state = f($state, b.kinds.get($i) ?? b.below, $i)
				}
			}
			$state
		}

		## The nearest outline of an area within `reach` metres: the number of the area, the
		## distance in metres, below 0 inside of the area, and the unit direction to the
		## nearest point of the outline. It takes the outline of each area as written, also
		## where another area lies on it. A side on the border of the map is none.
		edge : Areas.Built(k), { x : F32, z : F32 }, F32 -> [Edge({ number : U64, distance : F32, x : F32, z : F32 }), NoEdge]
		edge = |b, p, reach| {
			here = { x: p.x * 16, z: p.z * 16 }
			var $best = reach * 16
			var $found = NoEdge
			for i in 0.U64..<b.forms.len() {
				form = b.forms.get(i) ?? no_form
				if form.x0.to_f32() - here.x <= $best
					and here.x - form.x1.to_f32() <= $best
					and form.z0.to_f32() - here.z <= $best
					and here.z - form.z1.to_f32() <= $best
					{
						near = to_edge(b, i, form, here)
						if near.distance.abs() <= $best {
							$best = near.distance.abs()
							$found = Edge({ number: i, distance: near.distance / 16, x: near.x, z: near.z })
						}
					}
			}
			$found
		}

		## The heights that the areas give the ground. Make it once for a map, as a constant or after a
		## change: it holds only the areas with `level`, `flat`, `cut` or `raise`.
		heights : Areas.Built(k) -> Heights
		heights = |b| {
			var $list = []
			for i in 0.U64..<b.info.len() {
				does = b.info.get(i).map_ok(|x| x.does) ?? Area.untouched
				if does != Area.untouched {
					$list = $list.append({ does, shells: shells(b, i) })
				}
			}
			Heights.new($list)
		}

		## The number of the area with this name.
		find : Areas.Built(k), Ref -> Try(U64, [Unknown])
		find = |b, ref| {
			name = ref.text()
			b.info.find_first_index(|x| x.name == name).map_err(|_| Unknown)
		}

		## The kind of the area with this number.
		kind : Areas.Built(k), U64 -> Try(k, [NoArea])
		kind = |b, i| b.kinds.get(i).map_err(|_| NoArea)

		## The width that `soft` gave the area.
		soft_width : Areas.Built(k), U64 -> F32
		soft_width = |b, i| b.info.get(i).map_ok(|x| x.soft) ?? 0

		## The middle and the box of an area, in metres. `NoArea` also for an area that is
		## outside of the map.
		place : Areas.Built(k), U64 -> Try({ x : F32, z : F32, min : { x : F32, z : F32 }, max : { x : F32, z : F32 } }, [NoArea])
		place = |b, i| {
			form = b.forms.get(i) ?? no_form
			if form.x0 > form.x1 {
				Err(NoArea)
			} else {
				m = |v| v.to_f32() / 16
				Ok({ x: (m(form.x0) + m(form.x1)) / 2, z: (m(form.z0) + m(form.z1)) / 2, min: { x: m(form.x0), z: m(form.z0) }, max: { x: m(form.x1), z: m(form.z1) } })
			}
		}

		## Another kind for a named area, such as for a bridge that breaks. A name that no
		## area has stops the program.
		set : Areas.Built(k), Ref, k -> Areas.Built(k)
		set = |b, ref, new_kind| {
			number = match b.find(ref) {
				Ok(i) => i
				Err(_) => {
					crash "set: no area has the name `${ref.text()}`"
				}
			}
			set_number(b, number.to_u32_wrap(), new_kind)
		}

		## A new area on top of all others, such as a crater. What it owns comes with it.
		lay : Areas.Built(k), Area(k) -> Areas.Built(k)
		lay = |b, area| lay_flat(b, flatten([area], Shape.none, []))

		saved : Areas.Built(k) -> Areas.Saved(k)
		saved = |b| { changes: b.changes }

		## Make the changes of a save again, on the areas as `build` gave them.
		restore : Areas.Built(k), Areas.Saved(k) -> Try(Areas.Built(k), [Bad(Str)])
		restore = |b, save|
			save.changes.fold_try(
				b,
				|so_far, change|
					match change {
						Kind(number, saved_kind) =>
							if (number.to_u64() < so_far.kinds.len()) Ok(set_number(so_far, number, saved_kind)) else Err(Bad("areas: no area ${number.to_str()}"))
						Laid(list) =>
							if (sound(list, so_far.limit)) Ok(lay_flat(so_far, list)) else Err(Bad("areas: a laid area is wrong"))
					},
			)

		## `fresh`, a new version of the map, with what `set` and `lay` changed on the old one and
		## with its index. A change of a named area goes to the area with that name, and it is lost
		## when no area has the name any more.
		renewed : Areas.Built(k), Areas.Built(k) -> Areas.Built(k)
		renewed = |old, fresh| {
			(before, now) = (written(old), fresh.kinds.len())
			changes = old.changes.map(
				|change|
					match change {
						Laid(list) => Ok(Laid(list))
						Kind(number, played) =>
							if number.to_u64() >= before {
								Ok(Kind((number.to_u64() - before + now).to_u32_wrap(), played))
							} else {
								name = old.info.get(number.to_u64()).map_ok(|x| x.name) ?? ""
								match fresh.info.find_first_index(|x| x.name == name) {
									Ok(i) if name != "" => Ok(Kind(i.to_u32_wrap(), played))
									_ => Err(Gone)
								}
							}
					},
			).keep_oks(|c| c)
			next = if (Cells.is_on(old.cells)) { ..fresh, cells: Cells.make(fresh.points, fresh.rings, fresh.forms, Cells.cell_size(old.cells), fresh.limit.to_i64()) } else fresh
			next.restore({ changes: changes }) ?? next
		}

		## The map with other forms for some of its areas, found by their source lines. Only these
		## are cut into rings again. An error leaves the map as it is and names the line.
		reshaped : Areas.Built(k), List(Areas.Reshape) -> Try(Areas.Built(k), [Bad(Str)])
		reshaped = |b, list| {
			long = b.limit.to_f32() / 16
			count = written(b)
			var $next = empty_map(long, b.below)
			for i in 0.U64..<count {
				info = b.info.get(i) ?? no_info
				form = b.forms.get(i) ?? no_form
				$next = match list.find_first(|x| x.line == info.line) {
					Ok({ line: row, form: shape, round, soft }) => {
						flat = { name: info.name, line: row, owner: form.owner, form: shape, kind: b.kinds.get(i) ?? b.below, round, soft, does: info.does }
						placed($next, flat, long).map_err(|why| Bad(fault_text(row, why)))?
					}
					Err(_) => copied($next, b, i)
				}
			}
			match list.find_first(|x| !b.info.take_first(count).any(|info| info.line == x.line)) {
				Ok(x) => Err(Bad("line ${x.line.to_str()} has no area"))
				Err(_) => Ok(b.renewed($next))
			}
		}

		## The boxes in metres outside of which two versions of a map have the same kinds and the
		## same picture. Areas that are the same from the first and from the last one on do not count.
		changed : Areas.Built(k), Areas.Built(k) -> List({ min : { x : F32, z : F32 }, max : { x : F32, z : F32 } })
			where [k.is_eq : k, k -> Bool]
		changed = |old, now| {
			if old.limit != now.limit or old.below != now.below {
				long = now.limit.max(old.limit).to_f32() / 16
				return [{ min: { x: 0, z: 0 }, max: { x: long, z: long } }]
			}
			(old_count, count) = (old.kinds.len(), now.kinds.len())
			least = old_count.min(count)
			var $first = 0.U64
			while $first < least and same_area(old, $first, now, $first) {
				$first = $first + 1
			}
			var $last = 0.U64
			while $last < least - $first and same_area(old, old_count - 1 - $last, now, count - 1 - $last) {
				$last = $last + 1
			}
			var $boxes = []
			for i in $first..<old_count.max(count) - $last {
				if i >= least - $last or !same_area(old, i, now, i) {
					gone = if (i < old_count - $last) seen_box(old, i) else []
					come = if (i < count - $last) seen_box(now, i) else []
					$boxes = $boxes.concat(gone).concat(come)
				}
			}
			$boxes
		}

		## The picture of the map: each point has the look of the top area there, with exact edges,
		## mixed over the `soft` width of the area. `cell` is the side of the grid in metres that
		## the shader reads, 2 by default. `level` is the texels of a level of the atlas in which a
		## terrain keeps drawn ground, 1024 by default, or 512 for a quarter of the memory. Make it
		## again after `set` or `lay`.
		picture : Areas.Built(k), { look : (k -> Areas.Look), cell ?: F32, level ?: U32, amounts ?: Areas.Amounts } -> Areas.Layer
		picture = |b, options| {
			shown = options.look
			cell = options.?cell ?? 2
			if !(cell >= 0.25) {
				crash "picture: a cell is at least 0.25 m"
			}
			amounts = options.?amounts ?? { wide: 0, cell: 1, colour: 0, rough: 0 }
			areas = b.forms.map_with_index(
				|form, i| {
					info = b.info.get(i) ?? no_info
					{ form, soft: info.soft, half: info.half, spine: b.spines.sublist({ start: info.spine_first.to_u64(), len: info.spine_count.to_u64() }) }
				},
			)
			looks = [shown(b.below)].concat(b.kinds.map(shown))
			if amounts.wide % 4 != 0 {
				crash "picture: the cells of the amounts on a side are a multiple of 4"
			}
			made = Picture.encode({ limit: b.limit, cell, points: b.points, rings: b.rings, areas, looks, amounts })
			roughs = looks.keep_if(|l| l.colour.shr_zf_wrap(24) != 0).map(|l| l.rough).concat(if (amounts.wide == 0) [] else [amounts.rough])
			first = roughs.first() ?? 1
			rough = if (roughs.all(|r| r == first)) first else -1
			{ data: made.data, amounts_at: made.amounts_at, source: Picture.source, level: options.?level ?? 1024, rough }
		}

		## The polygons of the areas. `simplify` in metres takes points away: the outline
		## moves by at most that, and at most by 1/8 of the width of a line.
		outlines : Areas.Built(k), F32 -> Areas.Outlines(k)
		outlines = |b, simplify| {
			tolerance = Shape.unit(simplify)
			var $points = List.with_capacity(b.points.len())
			var $rings = List.with_capacity(b.rings.len())
			var $shapes = List.with_capacity(b.forms.len())
			for i in 0.U64..<b.forms.len() {
				form = b.forms.get(i) ?? no_form
				half = b.info.get(i).map_ok(|x| x.half) ?? 0
				most = if (half > 0) tolerance.min((half / 4).floor_to_i64_try().map_ok(|v| v.to_i32_wrap()) ?? 0) else tolerance
				first_ring = $rings.len().to_u32_wrap()
				for r in form.ring.to_u64()..<form.ring.to_u64() + form.rings.to_u64() {
					ring = b.rings.get(r) ?? { first: 0, count: 0 }
					fewer = Shape.simplify(b.points.sublist({ start: ring.first.to_u64(), len: ring.count.to_u64() }), most)
					$rings = $rings.append({ first: $points.len().to_u32_wrap(), count: fewer.len().to_u32_wrap() })
					$points = $points.concat(fewer)
				}
				$shapes = $shapes.append({ ring: first_ring, rings: form.rings, owner: form.owner })
			}
			{ side: b.limit, points: $points, rings: $rings, shapes: $shapes, kinds: b.kinds, below: b.below }
		}

		## Places for trees, stones and such, in metres, with the kind under each. `per_100_m2`
		## says how many a kind has on 100 m², at most `most`. A place is at least `clear`
		## metres from the outline of each area. The same seed gives the same places.
		scatter : Areas.Built(k), { seed : U32, most : F32, clear : F32 }, (k -> F32) -> List({ x : F32, z : F32, kind : k })
		scatter = |b, { seed, most, clear }, per_100_m2| {
			long = b.limit.to_f32() / 16
			squares = (long / 10).floor_to_u64_try().map_ok(|n| n + 1) ?? 0
			tries = if (most > 0) most.floor_to_u64_try().map_ok(|n| n + 1) ?? 0 else 0
			var $out = []
			for j in 0.U64..<squares {
				for i in 0.U64..<squares {
					key = (j * squares + i).to_u32_wrap()
					for t in 0.U64..<tries {
						dice = |salt| Random.at({ seed, key, salt: (t * 3 + salt).to_u32_wrap() }).unit()
						p = { x: (i.to_f32() + dice(0)) * 10, z: (j.to_f32() + dice(1)) * 10 }
						if p.x < long and p.z < long {
							under = b.at(p)
							# `tries` places in each square of 100 m², of which this share stays.
							if dice(2) * tries.to_f32() < per_100_m2(under).min(most) and (clear <= 0 or b.edge(p, clear) == NoEdge) {
								$out = $out.append({ x: p.x, z: p.z, kind: under })
							}
						}
					}
				}
			}
			$out
		}
	}
}

# The point in units that stands for (x, z). Tests take the point just above and to the right
# (`Shape.wind`), so a point on the far border of the map is taken one unit inside.
on_map : I32, F32, F32 -> [In({ x : I64, z : I64 }), Off]
on_map = |limit, x, z| {
	(px, pz) = (Shape.unit(x).to_i64(), Shape.unit(z).to_i64())
	far = limit.to_i64()
	if (px < 0 or pz < 0 or px > far or pz > far) Off else In({ x: px.min(far - 1), z: pz.min(far - 1) })
}

no_form : Shape.Form
no_form = { ring: 0, rings: 0, owner: Shape.none, x0: 1, z0: 1, x1: 0, z1: 0 }

fault : U32, Str -> a
fault = |line, why| crash fault_text(line, why)

fault_text : U32, Str -> Str
fault_text = |line, why| if (line == 0) why else "line ${line.to_str()}: ${why}"

no_info : Info
no_info = { name: "", line: 0, soft: 0, half: 0, spine_first: 0, spine_count: 0, does: Area.untouched }

Info : { name : Str, line : U32, soft : F32, half : F32, spine_first : U32, spine_count : U32, does : Area.Heights }

empty_map : F32, k -> Areas.Built(k)
empty_map = |side, below| { limit: Shape.unit(side), below, kinds: [], info: [], points: [], rings: [], forms: [], spines: [], cells: Cells.no, changes: [] }

# The first area whose name another area before it has.
twice_named : Areas.Built(k) -> Try(Info, [NotFound])
twice_named = |b| {
	found = b.info.map_with_index(|item, i| (item, i)).find_first(|(item, i)| item.name != "" and b.info.find_first_index(|x| x.name == item.name) != Ok(i))
	found.map_ok(|(item, _)| item).map_err(|_| NotFound)
}

# The number of areas that `build` made, without those of `lay`.
written : Areas.Built(k) -> U64
written = |b|
	b.kinds.len()
		- b.changes.fold(
			0,
			|sum, change| match change {
				Laid(list) => sum + list.len()
				Kind(_, _) => sum
			},
		)

# `b` with area `i` of the map `from` on top.
copied : Areas.Built(k), Areas.Built(k), U64 -> Areas.Built(k)
copied = |b, from, i| {
	form = from.forms.get(i) ?? no_form
	info = from.info.get(i) ?? no_info
	{ limit, below, kinds, info: infos, points, rings, forms, spines, cells, changes } = b
	var $points = points
	var $rings = rings
	for r in form.ring.to_u64()..<form.ring.to_u64() + form.rings.to_u64() {
		ring = from.rings.get(r) ?? { first: 0, count: 0 }
		$rings = $rings.append({ first: $points.len().to_u32_wrap(), count: ring.count })
		$points = $points.concat(from.points.sublist({ start: ring.first.to_u64(), len: ring.count.to_u64() }))
	}
	{
		limit,
		below,
		kinds: kinds.append(from.kinds.get(i) ?? below),
		info: infos.append({ ..info, spine_first: spines.len().to_u32_wrap() }),
		points: $points,
		rings: $rings,
		forms: forms.append({ ..form, ring: rings.len().to_u32_wrap() }),
		spines: spines.concat(from.spines.sublist({ start: info.spine_first.to_u64(), len: info.spine_count.to_u64() })),
		cells,
		changes,
	}
}

# Whether two areas have the same kind, form and picture. The owner counts by its number.
same_area : Areas.Built(k), U64, Areas.Built(k), U64 -> Bool
	where [k.is_eq : k, k -> Bool]
same_area = |a, i, b, j| {
	(form, other) = (a.forms.get(i) ?? no_form, b.forms.get(j) ?? no_form)
	(info, other_info) = (a.info.get(i) ?? no_info, b.info.get(j) ?? no_info)
	spine = |map, x| map.spines.sublist({ start: x.spine_first.to_u64(), len: x.spine_count.to_u64() })
	same_owner = if (form.owner == Shape.none or other.owner == Shape.none) form.owner == other.owner else i.to_i64_wrap() - form.owner.to_i64() == j.to_i64_wrap() - other.owner.to_i64()
	same_owner
		and (a.kinds.get(i) ?? a.below) == (b.kinds.get(j) ?? b.below)
		and info.soft == other_info.soft
		and info.half == other_info.half
		and rings_of(a, form) == rings_of(b, other)
		and spine(a, info) == spine(b, other_info)
}

rings_of : Areas.Built(k), Shape.Form -> List(List(Shape.Point))
rings_of = |b, form|
	b.rings.sublist({ start: form.ring.to_u64(), len: form.rings.to_u64() }).map(|ring| b.points.sublist({ start: ring.first.to_u64(), len: ring.count.to_u64() }))

# The box in metres in which an area changes the picture. None for an area outside of the map.
seen_box : Areas.Built(k), U64 -> List({ min : { x : F32, z : F32 }, max : { x : F32, z : F32 } })
seen_box = |b, i|
	match b.place(i) {
		Ok({ min, max, .. }) => {
			more = Picture.margin(b.soft_width(i))
			[{ min: { x: min.x - more, z: min.z - more }, max: { x: max.x + more, z: max.z + more } }]
		}
		Err(_) => []
	}

# The areas and what they own as one list, each owner before what it owns.
flatten : List(Area(k)), U32, List(Areas.Flat(k)) -> List(Areas.Flat(k))
flatten = |areas, owner, list|
	areas.fold(
		list,
		|so_far, a| {
			number = so_far.len().to_u32_wrap()
			{ name, line, form, kind, round, soft, does, owns } = a.parts()
			flat = { name, line, owner, form, kind, round, soft, does }
			flatten(owns, number, so_far.append(flat))
		},
	)

# Why an area is wrong.
check : Areas.Flat(k), F32 -> [Sound, Faulty(Str)]
check = |flat, side| {
	near = |(x, z)| x >= -4 * side and x <= 5 * side and z >= -4 * side and z <= 5 * side
	if !(flat.round >= 0) {
		Faulty("`round` needs a radius of 0 or more")
	} else if !(flat.soft >= 0) {
		Faulty("`soft` needs a width of 0 or more")
	} else if wrong_heights(flat.does, side) {
		Faulty("a height and a bank are at most the side of the map, and a bank is 0 or more")
	} else if is_flat(flat.does) and !is_line(flat.form) {
		Faulty("`flat` is for a line. For another area use `level`")
	} else {
		match flat.form {
			Outline(points) =>
				if points.len() < 3 {
					Faulty("an outline has at least 3 points")
				} else if !points.all(near) {
					Faulty("a point of the outline is far outside of the map")
				} else if crosses(points) {
					Faulty("the outline crosses itself")
				} else {
					Sound
				}
			Line(points, width) =>
				if points.len() < 2 {
					Faulty("a line has at least 2 points")
				} else if !(width >= 0.125 and width <= side) {
					Faulty("the width of a line is from 0.125 m to the side of the map")
				} else if !points.all(near) {
					Faulty("a point of the line is far outside of the map")
				} else {
					Sound
				}
			Circle(x, z, radius) =>
				if !(radius >= 0.125 and radius <= side) {
					Faulty("the radius of a circle is from 0.125 m to the side of the map")
				} else if !near((x, z)) {
					Faulty("the circle is far outside of the map")
				} else {
					Sound
				}
		}
	}
}

wrong_heights : Area.Heights, F32 -> Bool
wrong_heights = |{ outline, inside }, side| {
	good = |metres, bank| metres.abs() <= side.max(100) and bank >= 0 and bank <= side
	is_good = match outline {
		Ground => True
		Level({ at, bank }) => good(at, bank)
		Flat({ by, bank }) => good(by, bank)
	}
	!is_good or match inside {
		Even => False
		Up({ height, bank }) => !good(height, bank)
	}
}

is_flat : Area.Heights -> Bool
is_flat = |does| match does.outline {
	Flat(_) => True
	_ => False
}

is_line : Area.Form -> Bool
is_line = |form| match form {
	Line(_, _) => True
	_ => False
}

# Whether two sides of an outline that are no neighbors meet.
crosses : List(Area.P) -> Bool
crosses = |points| {
	units = Shape.tidy(points.map(|(x, z)| { x: Shape.unit(x), z: Shape.unit(z) }))
	n = units.len()
	at = |i| units.get(i % n) ?? { x: 0, z: 0 }
	for i in 0.U64..<n {
		for j in i + 2..<n {
			if !(i == 0 and j == n - 1) and Shape.meet(at(i), at(i + 1), at(j), at(j + 1)) {
				return True
			}
		}
	}
	False
}

# Whether a list of a save is one that `lay` can have written.
sound : List(Areas.Flat(k)), I32 -> Bool
sound = |list, limit|
	list.fold_with_index(
		True,
		|ok, flat, i| ok and (flat.owner == Shape.none or flat.owner.to_u64() < i) and check(flat, limit.to_f32() / 16) == Sound,
	)

# Put one area on top. `flat.owner` is the number of an area of `b`, or none.
insert : Areas.Built(k), Areas.Flat(k), F32 -> Areas.Built(k)
insert = |b, flat, side|
	match placed(b, flat, side) {
		Ok(next) => next
		Err(why) => fault(flat.line, why)
	}

# `insert`, or why the area is wrong.
placed : Areas.Built(k), Areas.Flat(k), F32 -> Try(Areas.Built(k), Str)
placed = |b, flat, side| {
	match check(flat, side) {
		Sound => {}
		Faulty(why) => {
			return Err(why)
		}
	}
	metres = |list| list.map(|(x, z)| { x, z })
	(outlines, half, spine) =
		match flat.form {
			Outline(points) => ([Shape.round_closed(metres(points), flat.round)], 0, [])
			Line(points, width) => {
				full = metres(points)
				closed = full.len() >= 4 and full.first() == full.last()
				bent = if closed {
					loop = Shape.round_closed(full.drop_last(1), flat.round)
					loop.concat(loop.take_first(1))
				} else Shape.round_open(full, flat.round)
				(Shape.thick(bent, width / 2), width * 8, bent)
			}
			Circle(x, z, radius) => ([Shape.circle({ x, z }, radius)], 0, [])
		}
	{ limit, below, kinds, info, points, rings, forms, spines, cells, changes } = b
	var $points = points
	var $rings = rings
	var $form = { ring: $rings.len().to_u32_wrap(), rings: 0, owner: flat.owner, x0: limit, z0: limit, x1: 0, z1: 0 }
	for outline in outlines {
		ring = Shape.clip(Shape.tidy(outline.map(|p| { x: Shape.unit(p.x), z: Shape.unit(p.z) })), limit)
		if ring.len() >= 3 {
			$rings = $rings.append({ first: $points.len().to_u32_wrap(), count: ring.len().to_u32_wrap() })
			for p in ring {
				$points = $points.append(p)
				$form = { ..$form, x0: $form.x0.min(p.x), z0: $form.z0.min(p.z), x1: $form.x1.max(p.x), z1: $form.z1.max(p.z) }
			}
			$form = { ..$form, rings: $form.rings + 1 }
		}
	}
	if $form.rings == 0 {
		if flat.line != 0 {
			return Err("the area is outside of the map")
		}
		$form = { ..$form, x0: 1, z0: 1, x1: 0, z1: 0 }
	}
	entry = { name: flat.name, line: flat.line, soft: flat.soft, half, spine_first: spines.len().to_u32_wrap(), spine_count: spine.len().to_u32_wrap(), does: flat.does }
	Ok({
		limit,
		below,
		kinds: kinds.append(flat.kind),
		info: info.append(entry),
		points: $points,
		rings: $rings,
		forms: forms.append($form),
		spines: spine.fold(spines, |l, p| l.append({ x: Shape.unit(p.x), z: Shape.unit(p.z) })),
		cells,
		changes,
	})
}

# The outline of area `i` for `Heights`, and those of its owners.
shells : Areas.Built(k), U64 -> List(Heights.Shell)
shells = |b, i| {
	(form, info, limit) = (b.forms.get(i) ?? no_form, b.info.get(i) ?? no_info, b.limit)
	var $sides = []
	if info.half > 0 {
		spine = b.spines.sublist({ start: info.spine_first.to_u64(), len: info.spine_count.to_u64() })
		$sides = spine.map2(spine.drop_first(1), |a, c| { a, b: c, hidden: False })
	} else {
		for ring in rings_of(b, form) {
			$sides = $sides.concat(ring.map2(ring.drop_first(1).concat(ring.take_first(1)), |a, c| { a, b: c, hidden: on_border(limit, a, c) }))
		}
	}
	own = Heights.shell(info.half, $sides)
	if (form.owner == Shape.none) [own] else [own].concat(shells(b, form.owner.to_u64()))
}

# Whether a side of a ring lies on the border of the map.
on_border : I32, Shape.Point, Shape.Point -> Bool
on_border = |limit, a, c| (a.x == c.x and (a.x == 0 or a.x == limit)) or (a.z == c.z and (a.z == 0 or a.z == limit))

lay_flat : Areas.Built(k), List(Areas.Flat(k)) -> Areas.Built(k)
lay_flat = |b, list| {
	base = b.kinds.len().to_u32_wrap()
	side = b.limit.to_f32() / 16
	var $built = b
	var $box = { x0: b.limit.to_i64(), z0: b.limit.to_i64(), x1: -1.I64, z1: -1.I64 }
	for flat in list {
		owner = if (flat.owner == Shape.none) Shape.none else flat.owner + base
		$built = insert($built, { ..flat, owner }, side)
		form = $built.forms.last() ?? no_form
		if form.x0 <= form.x1 {
			$box = { x0: $box.x0.min(form.x0.to_i64()), z0: $box.z0.min(form.z0.to_i64()), x1: $box.x1.max(form.x1.to_i64()), z1: $box.z1.max(form.z1.to_i64()) }
		}
	}
	{ limit, below, kinds, info, points, rings, forms, spines, cells, changes } = $built
	updated = if (Cells.is_on(cells)) Cells.update(cells, points, rings, forms, $box) else cells
	{ limit, below, kinds, info, points, rings, forms, spines, cells: updated, changes: changes.append(Laid(list)) }
}

set_number : Areas.Built(k), U32, k -> Areas.Built(k)
set_number = |b, number, kind| {
	{ limit, below, kinds, info, points, rings, forms, spines, cells, changes } = b
	# One change for each area stays in the list.
	other = changes.drop_if(
		|c| match c {
			Kind(n, _) => n == number
			Laid(_) => False
		},
	)
	# A change of an area that `lay` put comes after it.
	{ limit, below, kinds: kinds.set(number.to_u64(), kind) ?? [], info, points, rings, forms, spines, cells, changes: other.append(Kind(number, kind)) }
}

# Whether form `i` and its owners cover the point.
covered : Areas.Built(k), U64, I64, I64 -> Bool
covered = |b, i, x, z| {
	form = b.forms.get(i) ?? no_form
	Shape.covers(b.points, b.rings, form, x, z) and (form.owner == Shape.none or covered(b, form.owner.to_u64(), x, z))
}

# The signed distance in units from a point to the outline of form `i`, and the direction.
to_edge : Areas.Built(k), U64, Shape.Form, Shape.Metres -> { distance : F32, x : F32, z : F32 }
to_edge = |b, i, form, here| {
	info = b.info.get(i) ?? no_info
	var $near = { distance: 1.0e12.F32, dx: 0.F32, dz: 0.F32 }
	if info.half > 0 {
		# A line: the distance to its middle, less the half width.
		first = info.spine_first.to_u64()
		for k in 0.U64..<info.spine_count.to_u64() - 1 {
			a = b.spines.get(first + k) ?? { x: 0, z: 0 }
			c = b.spines.get(first + k + 1) ?? { x: 0, z: 0 }
			found = Shape.nearest(here, a, c)
			if found.distance < $near.distance {
				$near = found
			}
		}
		length = $near.distance
		out = length - info.half
		# The way to the middle leads out of the line when the point is outside of it.
		turn : F32
		turn = if (out < 0) -1 else 1
		unit = if (length > 0) turn / length else 0
		{ distance: out, x: $near.dx * unit, z: $near.dz * unit }
	} else {
		limit = b.limit
		for r in form.ring.to_u64()..<form.ring.to_u64() + form.rings.to_u64() {
			ring = b.rings.get(r) ?? { first: 0, count: 0 }
			for k in 0.U32..<ring.count {
				a = b.points.get((ring.first + k).to_u64()) ?? { x: 0, z: 0 }
				c = b.points.get((ring.first + (if (k + 1 == ring.count) 0 else k + 1)).to_u64()) ?? { x: 0, z: 0 }
				if !on_border(limit, a, c) {
					found = Shape.nearest(here, a, c)
					if found.distance < $near.distance {
						$near = found
					}
				}
			}
		}
		inside = Shape.covers(b.points, b.rings, form, (here.x + 0.5).floor_to_i64_try() ?? 0, (here.z + 0.5).floor_to_i64_try() ?? 0)
		unit = if ($near.distance > 0) 1 / $near.distance else 0
		{ distance: if (inside) -$near.distance else $near.distance, x: $near.dx * unit, z: $near.dz * unit }
	}
}

# ------------------------------------------------------------ tests

Kind : [Ground, Wood, Road, Wall, Water, Ford]

yard : Areas.Built(Kind)
yard = Areas.new({ side: 64, below: Ground })
	.add([
		Area.of(Wood, Outline([(4, 4), (30, 4), (30, 30), (4, 30)])).named(Ref.of("wood")).add([
			Area.of(Ground, Circle(30, 17, 5)).named(Ref.of("clearing")),
		]),
		Areas.line(Road, 4, [(0, 17), (64, 17)]).named(Ref.of("road")),
		Areas.line(Wall, 1, [(40, 40), (56, 40), (56, 56), (40, 56), (40, 40)]),
	])
	.build()

probe : F32, F32 -> Kind
probe = |x, z| yard.at({ x, z })

# A later area lies on an earlier one, and what an area owns lies only inside of it.
expect [probe(10, 10), probe(10, 17), probe(28, 13), probe(33, 13), probe(2, 2), probe(50, 17)] == [Wood, Road, Ground, Ground, Ground, Road]

# A closed line has a hole.
expect [probe(48, 40), probe(48, 48), probe(56.4, 48), probe(57, 48)] == [Wall, Ground, Wall, Ground]

# Outside of the map there is no area.
expect [probe(-1, 17), probe(65, 17), probe(0, 17), probe(64, 17)] == [Ground, Ground, Road, Road]

expect yard.len() == 4 and yard.find(Ref.of("road")) == Ok(2) and yard.find(Ref.of("sea")) == Err(Unknown) and yard.kind(3) == Ok(Wall) and yard.kind(4) == Err(NoArea)

expect yard.place(0) == Ok({ x: 17, z: 17, min: { x: 4, z: 4 }, max: { x: 30, z: 30 } })

expect yard.number_at({ x: 10, z: 10 }) == Number(0) and yard.number_at({ x: 2, z: 2 }) == Below

# All areas at a point, from the top.
expect yard.each_at({ x: 27, z: 17 }, [], |l, kind, i| l.append((kind, i))) == [(Road, 2), (Ground, 1), (Wood, 0)]

# `set` changes the kind of a named area, also in an index.
expect {
	broken = yard.indexed(8).set(Ref.of("road"), Water)
	[broken.at({ x: 50, z: 17 }), broken.at({ x: 10, z: 10 }), yard.at({ x: 50, z: 17 })] == [Water, Wood, Road]
}

# `lay` puts an area on top, also in an index.
expect {
	laid = yard.indexed(8).lay(Areas.circle(Water, 48, 48, 6).add([Areas.circle(Ford, 48, 48, 2)]))
	[laid.at({ x: 48, z: 48 }), laid.at({ x: 52, z: 48 }), laid.at({ x: 48, z: 40 }), laid.at({ x: 60, z: 48 })] == [Ford, Water, Wall, Ground] and laid.len() == 6
}

# A save has what changed, one kind for each area.
expect {
	played = yard.set(Ref.of("road"), Water).lay(Areas.circle(Ford, 10, 10, 3)).set(Ref.of("road"), Ford)
	saved = played.saved()
	loaded = yard.indexed(4).restore(saved)
	saved.changes.len() == 2
		and loaded.map_ok(|b| [b.at({ x: 50, z: 17 }), b.at({ x: 10, z: 10 }), b.at({ x: 20, z: 20 })]) == Ok([Ford, Ford, Wood])
}

# A save that does not fit the map is refused.
expect yard.restore({ changes: [Kind(4, Water)] }).is_err()

expect yard.restore({ changes: [Laid([{ name: "", line: 0, owner: 0, form: Circle(1, 1, 1), kind: Water, round: 0, soft: 0, does: Area.untouched }])] }).is_err()

# The nearest outline: inside of the area the distance is below 0, and the direction leads to
# the outline.
expect {
	near = |x, z|
		match yard.edge({ x, z }, 3) {
			Edge(e) => (e.number, (e.distance * 10 + 1000).floor_to_i64_try() ?? 0, (e.x * 10 + 1000).floor_to_i64_try() ?? 0, (e.z * 10 + 1000).floor_to_i64_try() ?? 0)
			NoEdge => (99, 0, 0, 0)
		}
	# Above the road by 1 m, below its middle by 1 m, and in the wood near its left side.
	near(50, 20) == (2, 1010, 1000, 990) and near(50, 18) == (2, 990, 1000, 1010) and near(5, 10) == (0, 990, 990, 1000)
}

expect yard.edge({ x: 50, z: 30 }, 3) == NoEdge

# A side on the border of the map is no outline.
expect
	match yard.edge({ x: 63.5, z: 17 }, 3) {
		Edge(e) => e.distance == -2
		NoEdge => False
	}

# The outlines have one shape for each area, in the order of the areas, with its owner.
expect {
	o = yard.outlines(0)
	o.side == 1024 and o.shapes.map(|s| (s.rings, s.owner)) == [(1, Shape.none), (1, 0), (1, Shape.none), (2, Shape.none)] and o.kinds == [Wood, Ground, Road, Wall]
}

# `simplify` takes points away, and at most 1/8 of the width of a line.
expect {
	bent = Areas.new({ side: 64, below: Ground }).add([Areas.line(Road, 2, [(4, 4), (32, 30), (60, 4)]).round(10), Areas.circle(Wood, 32, 48, 12)]).build()
	fine = bent.outlines(0)
	coarse = bent.outlines(1)
	coarse.points.len() * 2 < fine.points.len() and coarse.rings.all(|r| r.count >= 3) and coarse.shapes.len() == 2
}

# Places keep their distance to each outline, and only kinds with a density have some.
expect {
	trees = yard.scatter({ seed: 3, most: 10, clear: 1 }, |k| if (k == Wood) 8 else 0)
	trees.len() > 30
		and trees.len() < 70
		and trees.all(|t| t.kind == Wood and yard.at({ x: t.x, z: t.z }) == Wood and yard.edge({ x: t.x, z: t.z }, 1) == NoEdge)
		and trees == yard.indexed(4).scatter({ seed: 3, most: 10, clear: 1 }, |k| if (k == Wood) 8 else 0)
		and trees != yard.scatter({ seed: 4, most: 10, clear: 1 }, |k| if (k == Wood) 8 else 0)
}

# ---- a new version of the map

expect Areas.of_rows(Areas.rows(two_ponds(40))).map_ok(|b| b.changed(two_ponds(40).build())) == Ok([])

# A wrong area is an error with its line, and a crash of `build` in no way.
expect {
	at_line_7 = |area| Areas.of_rows({ side: 64, below: Ground, areas: [{ name: "", line: 7, owner: Shape.none, form: area, kind: Wood, round: 0, soft: 0, does: Area.untouched }] }).map_ok(|b| b.len())
	[at_line_7(Outline([(1, 1), (9, 9), (9, 1), (1, 9)])), at_line_7(Outline([(1, 1), (9, 9)])), at_line_7(Circle(200, 200, 4)), at_line_7(Circle(9, 9, 4))]
		== [Err(Bad("line 7: the outline crosses itself")), Err(Bad("line 7: an outline has at least 3 points")), Err(Bad("line 7: the area is outside of the map")), Ok(1)]
}

expect {
	pond = { name: "a", line: 2, owner: Shape.none, form: Circle(9, 9, 4), kind: Water, round: 0.F32, soft: 0.F32, does: Area.untouched }
	rows = |areas, side| Areas.of_rows({ side, below: Ground, areas }).map_ok(|b| b.len())
	[rows([pond, { ..pond, line: 3 }], 64), rows([{ ..pond, owner: 0 }], 64), rows([pond], 9000)]
		== [Err(Bad("line 3: the name `a` is used twice")), Err(Bad("line 2: an area comes before its owner")), Err(Bad("the side of a map is above 0 and at most 8192 m"))]
}

# Two ponds with an island in the second one, as lines 3 to 5 of a file.
two_ponds : F32 -> Areas(Kind)
two_ponds = |x|
	Areas.new({ side: 64, below: Ground })
		.own(3, Areas.circle(Water, 12, 12, 6).named(Ref.of("first")))
		.own(4, Areas.circle(Water, x, 40, 8).named(Ref.of("second")).own(5, Areas.circle(Wood, x, 40, 2)))

# `reshaped` gives the map that `build` gives, and keeps what the game changed.
expect {
	forms = [{ line: 4, form: Circle(44, 40, 8), round: 0, soft: 0 }, { line: 5, form: Circle(44, 40, 2), round: 0, soft: 0 }]
	played = |b| b.indexed(4).set(Ref.of("second"), Road).lay(Areas.circle(Ford, 30, 12, 3)).set(Ref.of("first"), Wall)
	next = played(two_ponds(40).build()).reshaped(forms)
	same = played(two_ponds(44).build())
	next.map_ok(|b| (b.changed(same), b.saved().changes.len(), [b.at({ x: 50, z: 40 }), b.at({ x: 33, z: 40 }), b.at({ x: 30, z: 12 }), b.at({ x: 12, z: 12 }), b.at({ x: 44, z: 40 })])) == Ok(([], 3, [Road, Ground, Ford, Wall, Wood]))
}

# After a random series of forms, some of them wrong, the map is the one that `build` gives for the last good forms.
expect {
	dice = |i, salt, most| Random.at({ seed: 5, key: i, salt }).below(most).to_f32()
	form = |i| match i % 4 {
		0 => Circle(dice(i, 1, 64), dice(i, 2, 64), dice(i, 3, 9))
		1 => Line([(dice(i, 1, 64), dice(i, 2, 64)), (dice(i, 3, 64), dice(i, 4, 64))], dice(i, 5, 6))
		_ => Outline([(dice(i, 1, 32), dice(i, 2, 32)), (dice(i, 3, 32) + 32, dice(i, 4, 32)), (dice(i, 5, 64), dice(i, 6, 32) + 32)])
	}
	start = [Circle(12, 12, 6), Circle(40, 40, 8), Circle(40, 40, 2)]
	map_of = |forms| {
		get = |i| forms.get(i) ?? Circle(1, 1, 1)
		pond = Area.of(Water, get(1)).named(Ref.of("second")).own(5, Area.of(Wood, get(2)))
		Areas.new({ side: 64, below: Ground }).own(3, Area.of(Water, get(0)).named(Ref.of("first"))).own(4, pond)
	}
	(edited, forms, refused) = List.repeat({}, 80).map_with_index(|_, i| i.to_u32_wrap()).fold(
		(map_of(start).build().indexed(4), start, 0.U64),
		|(map, now, bad), i| {
			at = (i % 3).to_u64()
			match map.reshaped([{ line: 3 + i % 3, form: form(i), round: 0, soft: 0 }]) {
				Ok(next) => (next, now.set(at, form(i)) ?? [], bad)
				Err(_) => (map, now, bad + 1)
			}
		},
	)
	fresh = map_of(forms).build().indexed(4)
	points = List.repeat({}, 400).map_with_index(|_, i| { x: dice(i.to_u32_wrap(), 8, 1024) / 16, z: dice(i.to_u32_wrap(), 9, 1024) / 16 })
	refused > 0 and refused < 40 and edited.changed(fresh) == [] and points.all(|p| edited.at(p) == fresh.at(p))
}

# A wrong form, and a line without an area, leave the map.
expect two_ponds(40).build().reshaped([{ line: 4, form: Circle(44, 40, 0), round: 0, soft: 0 }]).map_ok(|_| {}) == Err(Bad("line 4: the radius of a circle is from 0.125 m to the side of the map"))
expect two_ponds(40).build().reshaped([{ line: 9, form: Circle(44, 40, 3), round: 0, soft: 0 }]).map_ok(|_| {}) == Err(Bad("line 9 has no area"))

# A change of a named area follows its name to another number, and goes with the name. A laid
# area stays on top.
expect {
	old = two_ponds(40).build().lay(Areas.circle(Ford, 30, 12, 3).named(Ref.of("crater"))).set(Ref.of("second"), Road).set(Ref.of("crater"), Wall)
	base = Areas.new({ side: 64, below: Ground }).own(3, Areas.circle(Wood, 50, 12, 3))
	other = old.renewed(base.own(4, Areas.circle(Water, 40, 40, 8).named(Ref.of("second"))).own(5, Areas.circle(Wood, 5, 5, 1)).build())
	without = old.renewed(base.own(4, Areas.circle(Water, 40, 40, 8)).build())
	[other.at({ x: 40, z: 40 }), other.at({ x: 30, z: 12 }), without.at({ x: 40, z: 40 }), without.at({ x: 30, z: 12 })] == [Road, Wall, Water, Wall]
}

# The points of a circle are up to 1/16 m inside of it.
whole_boxes : List({ min : { x : F32, z : F32 }, max : { x : F32, z : F32 } }) -> List({ min : { x : I64, z : I64 }, max : { x : I64, z : I64 } })
whole_boxes = |boxes| {
	near = |p| { x: (p.x + 0.5).floor_to_i64_try() ?? 0, z: (p.z + 0.5).floor_to_i64_try() ?? 0 }
	boxes.map(|b| { min: near(b.min), max: near(b.max) })
}

# The changed boxes hold the old and the new place with the soft margin, and nothing else.
expect whole_boxes(two_ponds(40).build().changed(two_ponds(44).build())) == [
	{ min: { x: 31, z: 31 }, max: { x: 49, z: 49 } },
	{ min: { x: 35, z: 31 }, max: { x: 53, z: 49 } },
	{ min: { x: 37, z: 37 }, max: { x: 43, z: 43 } },
	{ min: { x: 41, z: 37 }, max: { x: 47, z: 43 } },
]

# A new area in the middle changes its own box only.
expect {
	list = |middle| Areas.new({ side: 64, below: Ground }).add([Areas.circle(Wood, 12, 12, 6)].concat(middle).append(Areas.circle(Water, 40, 40, 8))).build()
	box = { min: { x: 7, z: 49 }, max: { x: 13, z: 55 } }
	pond = [Areas.circle(Water, 10, 52, 2)]
	whole_boxes(list([]).changed(list(pond))) == [box] and whole_boxes(list(pond).changed(list([]))) == [box]
}

# ---- random maps: the index, a loop over all areas and the true shapes agree

# Area `i` of the map of a seed: a circle, a line with one bend or a closed triangle, and each
# fourth one owns a circle.
random_area : U32, U32 -> Area(U32)
random_area = |seed, i| {
	dice = |salt, most| Random.at({ seed, key: i, salt }).below(most).to_f32()
	p = |salt| (dice(salt, 68) - 2, dice(salt + 1, 68) - 2)
	area =
		match i % 3 {
			0 => Areas.circle(i + 1, dice(1, 64), dice(2, 64), dice(3, 12) + 1)
			1 => Areas.line(i + 1, dice(4, 60) / 8 + 0.25, [p(5), p(7), p(9)])
			_ => Area.of(i + 1, Outline([(dice(11, 32), dice(12, 32)), (dice(13, 32) + 32, dice(14, 32)), (dice(15, 64), dice(16, 32) + 32)]))
		}
	if (i % 4 == 0) area.add([Areas.circle(i + 101, dice(17, 64), dice(18, 64), dice(19, 16) + 2)]) else area
}

random_map : U32, U32 -> Areas.Built(U32)
random_map = |seed, count| {
	var $items = []
	for i in 0.U32..<count {
		$items = $items.append(random_area(seed, i))
	}
	Areas.new({ side: 64, below: 0 }).add($items).build()
}

# The number of points, of `tries`, where two maps differ. Half of the points are on the lines
# of a grid of cells or next to them.
differences : Areas.Built(U32), Areas.Built(U32), U32, U32 -> U64
differences = |a, b, seed, tries| {
	var $wrong = 0.U64
	for i in 0.U32..<tries {
		dice = |salt, most| Random.at({ seed, key: i, salt }).below(most).to_f32()
		(x, z) =
			if i % 2 == 0 {
				(dice(1, 1025) / 16, dice(2, 1025) / 16)
			} else {
				(dice(1, 17) * 4 + (dice(3, 3) - 1) / 16, dice(2, 17) * 4 + (dice(4, 3) - 1) / 16)
			}
		if a.number_at({ x, z }) != b.number_at({ x, z }) {
			$wrong = $wrong + 1
		}
	}
	$wrong
}

expect {
	var $wrong = 0.U64
	for seed in 1.U32..=6 {
		plain = random_map(seed, 24)
		$wrong = $wrong + differences(plain, plain.indexed(4), seed, 1500) + differences(plain, plain.indexed(16), seed + 100, 500)
	}
	$wrong == 0
}

# `lay` in an index gives what an index of the whole map gives, also after many areas, when
# the unused blocks are collected.
expect {
	var $plain = random_map(9, 6)
	var $fast = $plain.indexed(4)
	var $wrong = 0.U64
	for i in 0.U32..<40 {
		$plain = $plain.lay(random_area(11, i))
		$fast = $fast.lay(random_area(11, i))
		$wrong = $wrong + differences($plain, $fast, i, 200)
	}
	$wrong == 0
}

# The rings of lines and circles cover what the distance says, but for points at the outline.
expect {
	var $wrong = 0.U64
	var $tested = 0.U64
	for i in 0.U32..<60 {
		dice = |salt, most| Random.at({ seed: 5, key: i, salt }).below(most).to_f32()
		p = |salt| (8 + dice(salt, 48), 8 + dice(salt + 1, 48))
		# A third of the lines has segments shorter than the width.
		short = i % 3 == 2
		width = if (short) 4 + dice(1, 6) else dice(1, 48) / 8 + 0.25
		(bx0, bz0) = p(13)
		near_start = |salt| (bx0 + dice(salt, 48) / 12, bz0 + dice(salt + 1, 48) / 12)
		spine = if (short) [near_start(3), near_start(5), near_start(7), near_start(9)] else if (i % 2 == 0) [p(3), p(5), p(7), p(9)] else [p(3), p(5), p(7), p(3)]
		built = Areas.new({ side: 64, below: 0.U32 }).add([Areas.line(1, width, spine)]).build()
		for k in 0.U32..<150 {
			x = Random.at({ seed: 6, key: i * 200 + k, salt: 1 }).below(1025).to_f32() / 16
			z = Random.at({ seed: 6, key: i * 200 + k, salt: 2 }).below(1025).to_f32() / 16
			var $near = 1000.F32
			for s in 0.U64..<3 {
				(ax, az) = spine.get(s) ?? (0, 0)
				(bx, bz) = spine.get(s + 1) ?? (0, 0)
				(sx, sz) = (bx - ax, bz - az)
				square = sx * sx + sz * sz
				t = if (square > 0) (((x - ax) * sx + (z - az) * sz) / square).max(0).min(1) else 0
				(dx, dz) = (ax + t * sx - x, az + t * sz - z)
				$near = $near.min(Math.sqrt(dx * dx + dz * dz))
			}
			if ($near - width / 2).abs() > 0.15 {
				$tested = $tested + 1
				if (built.at({ x, z }) == 1) != ($near < width / 2) {
					$wrong = $wrong + 1
				}
			}
		}
	}
	$wrong == 0 and $tested > 6000
}

# Rounded corners cut the corner and keep the middle of the sides.
expect {
	square = Areas.new({ side: 64, below: Ground }).add([Areas.outline(Wood, [(10, 10), (50, 10), (50, 50), (10, 50)]).round(10)]).build()
	[square.at({ x: 11, z: 11 }), square.at({ x: 14, z: 14 }), square.at({ x: 30, z: 10.1 }), square.at({ x: 10.1, z: 30 }), square.at({ x: 49, z: 49 }), square.at({ x: 30, z: 9.8 })] == [Ground, Wood, Wood, Wood, Ground, Ground]
}

# A radius that the sides are too short for rounds as far as they allow.
expect {
	square = Areas.new({ side: 64, below: Ground }).add([Areas.outline(Wood, [(10, 10), (20, 10), (20, 20), (10, 20)]).round(100)]).build()
	[square.at({ x: 15, z: 15 }), square.at({ x: 15, z: 10.5 }), square.at({ x: 19.5, z: 15 }), square.at({ x: 10.3, z: 10.3 }), square.at({ x: 21, z: 15 })] == [Wood, Wood, Wood, Ground, Ground]
}

# The outlines of areas that reach out of the map end at its border.
expect {
	out = Areas.new({ side: 64, below: Ground }).add([Areas.circle(Wood, 32, 64, 8), Areas.circle(Wood, 0, 32, 8), Areas.circle(Wood, 64, 0, 8)]).build().outlines(0)
	out.points.len() > 12 and out.points.all(|p| p.x >= 0 and p.z >= 0 and p.x <= 1024 and p.z <= 1024)
}

# The border of the map is no outline.
expect {
	half = Areas.new({ side: 64, below: Ground }).add([Areas.circle(Wood, 0, 32, 8)]).build()
	match half.edge({ x: 0.5, z: 32 }, 12) {
		Edge(e) => (e.distance + 7.5).abs() < 0.1
		NoEdge => False
	}
}

# A point far outside of the map is in no area, also in an index with small cells.
expect {
	fine = yard.indexed(0.5)
	[fine.at({ x: -300, z: 17 }), fine.at({ x: -1, z: 17 }), fine.at({ x: 17, z: -300 }), fine.at({ x: 300, z: 17 })] == [Ground, Ground, Ground, Ground]
}

# In a cell that an owned area covers, its owner stays for the area above it.
expect {
	map = Areas.new({ side: 64, below: Ground }).add([Areas.outline(Wood, [(1, 1), (63, 1), (63, 63), (1, 63)]).add([Areas.outline(Water, [(2, 2), (62, 2), (62, 62), (2, 62)])])]).build()
	laid = map.indexed(8).lay(Areas.circle(Ford, 20, 20, 1))
	[laid.at({ x: 17, z: 17 }), laid.at({ x: 20, z: 20 }), laid.at({ x: 1.5, z: 30 })] == [Water, Ford, Wood]
}

# Sides on the lines of the grid: each point of a lattice has the same answer in an index.
expect {
	plain = Areas.new({ side: 32, below: Ground }).add([Areas.outline(Wood, [(8, 8), (24, 8), (24, 16), (16, 16), (16, 24), (8, 24)]), Areas.outline(Water, [(4, 16), (8, 12), (12, 16), (8, 20)])]).build()
	fast = plain.indexed(8)
	var $wrong = 0.U64
	for j in 0.U32..<513 {
		for i in 0.U32..<129 {
			p = { x: i.to_f32() / 4, z: j.to_f32() / 16 }
			if plain.at(p) != fast.at(p) {
				$wrong = $wrong + 1
			}
		}
	}
	$wrong == 0
}

# A line keeps its width: no `simplify` takes more than 1/8 of it away.
expect {
	bent = Areas.new({ side: 64, below: Ground }).add([Areas.line(Road, 8, [(4, 4), (32, 40), (60, 4)]).round(20)]).build()
	bent.outlines(4).points == bent.outlines(1).points and bent.outlines(1).points.len() < bent.outlines(0).points.len()
}

# A line with round corners cuts the corner too, and keeps its two ends.
expect {
	road = Areas.new({ side: 64, below: Ground }).add([Areas.line(Road, 2, [(4, 4), (40, 4), (40, 40)]).round(12)]).build()
	[road.at({ x: 4, z: 4 }), road.at({ x: 40, z: 40 }), road.at({ x: 40, z: 4 }), road.at({ x: 36.5, z: 7.5 })] == [Road, Road, Ground, Road]
}

# ---- the picture: what a shader reads in its data gives the areas of `at`

word : List(U8), U64 -> U32
word = |data, i| {
	at = |k| data.get(4 * i + k).map_ok(|b| b.to_u32()) ?? 0
	at(0).bitwise_or(at(1).shl_wrap(8)).bitwise_or(at(2).shl_wrap(16)).bitwise_or(at(3).shl_wrap(24))
}

float : List(U8), U64 -> F32
float = |data, i| F32.from_bits(word(data, i))

# `paint_distance` of picture.wgsl.
shader_distance : List(U8), U64, (F32, F32), (F32, F32) -> F32
shader_distance = |data, at, (px, pz), (cx, cz)| {
	near = word(data, at + 5).to_u64()
	border = word(data, at + 6).to_u64()
	if near + border == 0 {
		return 100000
	}
	line = word(data, at).bitwise_and(0x8000_0000) != 0
	var $winding = word(data, at + 1).to_i32_wrap()
	var $far = 100000.F32
	for i in 0.U64..<near + border {
		s = at + 7 + 4 * i
		(ax, az, bx, bz) = (float(data, s), float(data, s + 1), float(data, s + 2), float(data, s + 3))
		(sx, sz) = (bx - ax, bz - az)
		if !line {
			before = sx * (cz - az) - sz * (cx - ax) > 0
			after = sx * (pz - az) - sz * (px - ax) > 0
			(wx, wz) = (px - cx, pz - cz)
			if before != after and (wx * (az - cz) - wz * (ax - cx) > 0) != (wx * (bz - cz) - wz * (bx - cx) > 0) {
				$winding = $winding + (if (after) 1 else -1)
			}
		}
		if i < near {
			square = sx * sx + sz * sz
			t = if (square > 0) (((px - ax) * sx + (pz - az) * sz) / square).max(0).min(1) else 0
			(dx, dz) = (ax + t * sx - px, az + t * sz - pz)
			$far = $far.min(Math.sqrt(dx * dx + dz * dz))
		}
	}
	if (line) float(data, at + 3) - $far else if ($winding != 0) $far else -$far
}

# The number plus 1 of the top area that a shader finds at a point, or 0.
shown_at : List(U8), F32, F32 -> U64
shown_at = |data, x, z| {
	count = word(data, 0).to_u64()
	size = float(data, 1)
	cell = |v| (v / size).floor_to_u64_try().map_ok(|n| n.min(count - 1)) ?? 0
	(i, j) = (cell(x), cell(z))
	center = ((i.to_f32() + 0.5) * size + 0.0217, (j.to_f32() + 0.5) * size + 0.0331)
	var $at = word(data, 16 + j * count + i).to_u64()
	if $at == 0 {
		return 0
	}
	entries = word(data, $at)
	$at = $at + 1
	var $top = 0.U64
	for _ in 0.U32..<entries {
		var $d = shader_distance(data, $at, (x, z), center)
		var $owner = word(data, $at + 4).to_u64()
		while $owner != 0 {
			$d = $d.min(shader_distance(data, $owner, (x, z), center))
			$owner = word(data, $owner + 4).to_u64()
		}
		if $d > 0 {
			$top = word(data, $at).bitwise_and(0x7FFF_FFFF).to_u64()
		}
		$at = $at + 7 + 4 * (word(data, $at + 5) + word(data, $at + 6)).to_u64()
	}
	$top
}

# The points, of `tries`, where the picture shows another area than `at` gives. Points within
# 0.2 m of an outline do not count: there the rings and the true curves can differ.
misshown : Areas.Built(k), List(U8), U32, U32 -> { wrong : U64, told : U64 }
misshown = |map, data, seed, tries| {
	var $wrong = 0.U64
	var $told = 0.U64
	for i in 0.U32..<tries {
		x = Random.at({ seed, key: i, salt: 20 }).unit() * 64
		z = Random.at({ seed, key: i, salt: 21 }).unit() * 64
		if map.edge({ x, z }, 0.2) == NoEdge {
			top = match map.number_at({ x, z }) {
				Number(n) => n + 1
				Below => 0
			}
			$told = $told + 1
			if shown_at(data, x, z) != top {
				$wrong = $wrong + 1
			}
		}
	}
	{ wrong: $wrong, told: $told }
}

expect {
	var $wrong = 0.U64
	var $told = 0.U64
	for seed in 1.U32..=6 {
		map = random_map(seed, 24)
		for cell in [2.F32, 5] {
			got = misshown(map, map.picture({ look: |_| Areas.look(1), cell }).data, seed, 600)
			$wrong = $wrong + got.wrong
			$told = $told + got.told
		}
	}
	$wrong == 0 and $told > 4000
}

# The yard: a line that owns nothing, a wood with a clearing and a wall around a hole.
expect {
	got = misshown(yard, yard.picture({ look: |_| Areas.look(1) }).data, 3, 3000)
	got.wrong == 0 and got.told > 2000
}

# The style table starts with that of `below`, and the amounts follow the lists.
expect {
	look = |kind| if (kind == Ground) Areas.keep else { ..Areas.look(7), hold: 0.5 }
	made = yard.picture({ look, amounts: { wide: 8, cell: 8, colour: 9, rough: 0.5 } })
	styles = word(made.data, 2).to_u64()
	[word(made.data, styles), word(made.data, styles + 4), word(made.data, styles + 8)] == [0, 7, 0]
		and word(made.data, 4).to_u64() * 4 == made.amounts_at
		and made.data.len() == made.amounts_at + 64
		and word(made.data, 5) == 8
}

# One roughness of all that the picture paints is given, else -1. What shows below does not count.
expect {
	rough = |shown| yard.picture({ look: shown }).rough
	kinds = |wood| |kind| if (kind == Ground) { ..Areas.keep, rough: 0.1 } else if (kind == Wood) { ..Areas.look(0xFF00_0007), rough: wood } else Areas.look(0xFF00_0007)
	rough(kinds(0.95)) == 0.95 and rough(kinds(0.5)) == -1
		and yard.picture({ look: kinds(0.95), amounts: { wide: 4, cell: 16, colour: 9, rough: 0.5 } }).rough == -1
}

# A map with no areas has no lists.
expect {
	empty = Areas.new({ side: 8, below: Ground }).build().picture({ look: |_| Areas.look(1) })
	empty.data.len() == 4 * (16 + 16 + 4) and shown_at(empty.data, 3, 3) == 0
}

# ---- Heights

# Land that rises by 0.1 m for each metre to the east.
rising : F32, F32 -> F32
rising = |x, _| x * 0.1

is_near : F32, F32 -> Bool
is_near = |a, b| (a - b).abs() < 0.02

# Each form alone: inside, at the outline, half way over the bank, and past it.
expect {
	of = |area| Areas.new({ side: 64, below: Ground }).add([area]).build().heights()
	box = Areas.outline(Water, [(20, 20), (40, 20), (40, 40), (20, 40)])
	across = |area, xs| xs.map(|x| of(area).at(rising, x, 30))
	level = across(box.level({ at: 5, bank: 4 }), [30, 20, 18, 16, 10])
	cut = across(box.cut({ depth: 2, bank: 4 }), [30, 24, 22, 20, 18])
	raised = across(box.raise({ height: 2, bank: 0 }), [30, 20.5, 19.5])
	road = Areas.line(Road, 4, [(30, 8), (30, 56)]).flat({ by: 0 - 1, bank: 2 })
	flat = across(road, [30, 28.5, 31.5, 33, 34.5])
	level.map2([5, 5, 2.6, 1.6, 1], is_near).all(|x| x)
		and cut.map2([1, 0.4, 1.2, 2, 1.8], is_near).all(|x| x)
		and raised.map2([5, 4.05, 1.95], is_near).all(|x| x)
		and flat.map2([2, 2, 2, 2.975, 3.45], is_near).all(|x| x)
}

# After `level`, the bottom starts with the slope of the bank outside, and it only goes down.
expect {
	pond = Areas.new({ side: 64, below: Ground }).add([Areas.circle(Water, 32, 32, 16).level({ at: 0, bank: 5 }).cut({ depth: 2, bank: 5 })]).build().heights()
	at = |x| pond.at(|_, _| 0.8, x, 32)
	(out, inner) = ((at(48.2) - at(48)) / 0.2, (at(47.9) - at(47.7)) / 0.2)
	goes_down = List.repeat(0.U64, 60).map_with_index(|_, i| at(48 - i.to_f32() * 0.1)).fold({ last: 1.F32, good: True }, |s, h| { last: h, good: s.good and h <= s.last + 0.0001 }).good
	(out - inner).abs() < 0.06 and out > 0.25 and is_near(at(48), 0) and is_near(at(42.9), -2) and is_near(at(32), -2) and is_near(at(53), 0.8) and goes_down
}

# A later area lies on an earlier one: the road goes over the plateau, flat across. What an area owns acts
# only inside of its owner. A side on the border of the map has no bank.
expect {
	map = Areas.new({ side: 64, below: Ground })
		.add([
			Areas.outline(Wood, [(0, 0), (30, 0), (30, 64), (0, 64)]).level({ at: 4, bank: 0 }).cut({ depth: 1, bank: 10 }).add([Areas.circle(Ground, 30, 40, 6).raise({ height: 3, bank: 0 })]),
			Areas.line(Road, 4, [(8, 20), (50, 20)]).flat({ by: 0, bank: 1 }),
		])
		.build()
	h = map.heights()
	at = |x, z| h.at(|_, _| 0, x, z)
	is_near(at(0, 60), 3) and is_near(at(15, 60), 3) and is_near(at(28, 40), 6.9) and at(32, 40) == 0 and is_near(at(10, 21.5), 3) and at(40, 20) == 0
}

# A map with no heights keeps none, and gives the ground.
expect yard.heights().is_none() and yard.heights().at(rising, 10, 10) == 1 and yard.heights().changed(yard.heights()) == []

# The height by its rules, from the distance to every side of every area.
slow_height : Areas.Built(U32), F32, F32 -> F32
slow_height = |b, x, z| slow_below(b, b.kinds.len(), { x: x * 16, z: z * 16 })

slow_below : Areas.Built(U32), U64, Shape.Metres -> F32
slow_below = |b, count, p| {
	var $h = rising(p.x / 16, 0)
	for i in 0.U64..<count {
		does = b.info.get(i).map_ok(|x| x.does) ?? Area.untouched
		own = to_edge(b, i, b.forms.get(i) ?? no_form, p)
		var $far = own.distance / 16
		var $owner = b.forms.get(i).map_ok(|f| f.owner) ?? Shape.none
		while $owner != Shape.none {
			form = b.forms.get($owner.to_u64()) ?? no_form
			$far = $far.max(to_edge(b, $owner.to_u64(), form, p).distance / 16)
			$owner = form.owner
		}
		far = $far
		under = $h
		way = if (own.distance < 0) 0 - own.distance else own.distance
		half = b.info.get(i).map_ok(|x| x.half) ?? 0
		(edge, bank) = match does.outline {
			Ground => (under, 0)
			Level(to) => (to.at, to.bank)
			Flat(to) => {
				# The direction leads to the outline, so inside of the line it leads away from the middle.
				(middle, turn) = if (own.distance < 0) (half - way, 0 - 1) else (half + way, 1)
				(slow_below(b, i, { x: p.x + own.x * middle * turn, z: p.z + own.z * middle * turn }) + to.by, to.bank)
			}
		}
		$h = if far >= bank and far > 0 {
			under
		} else if far > 0 {
			under + (edge - under) * (1 - far / bank) * (1 - far / bank)
		} else {
			match does.inside {
				Even => edge
				Up({ height, bank: inner }) => {
					t = if (inner > 0) (0 - far / inner).min(1) else if (far < 0) 1 else 0
					start = if (bank > 0) (0 - 2 * (under - edge) * inner / (bank * height)).max(0).min(3) else 0
					edge + height * (start * (t * t * t - 2 * t * t + t) + 3 * t * t - 2 * t * t * t)
				}
			}
		}
	}
	$h
}

# A random map where each area shapes the ground. Kind `move` of its areas lies in another place.
shaped_map : U32, U64 -> Areas(U32)
shaped_map = |seed, move| {
	dice = |i, salt, most| Random.at({ seed, key: i.to_u32_wrap(), salt }).unit() * most
	area = |i| {
		away = if (i == move) 9 else 0
		(x, z) = (4 + dice(i, 1, 48) + away, 4 + dice(i, 2, 56))
		plain = match i % 3 {
			0 => Areas.circle(0.U32, x, z, 2 + dice(i, 3, 9))
			1 => Areas.outline(0, [(x, z), (x + 12, z + 3), (x + 9, z + 14), (x + 2, z + 9)]).round(1)
			_ => Areas.line(0, 1 + dice(i, 3, 5), [(x, z), (dice(i, 4, 64), dice(i, 5, 64)), (dice(i, 6, 64), dice(i, 7, 64))]).round(3)
		}
		outside = if (i % 3 == 2) plain.flat({ by: dice(i, 8, 2) - 1, bank: dice(i, 9, 5) }) else if (i % 2 == 0) plain.level({ at: dice(i, 8, 6), bank: dice(i, 9, 6) }) else plain
		if (i % 4 == 1) outside else outside.cut({ depth: dice(i, 10, 5) - 2, bank: dice(i, 11, 6) })
	}
	owned = area(20).at_line(20)
	Areas.new({ side: 64, below: 0.U32 }).add([0.U64, 1, 2, 3, 4, 5, 6].map(|i| if (i == 3) area(i).add([owned]) else area(i)))
}

# The heights are those of the rules, on random maps and with every kind of area.
expect {
	var $wrong = 0.U64
	for seed in 0.U32..<12 {
		map = shaped_map(seed, 99).build()
		h = map.heights()
		for k in 0.U32..<120 {
			dice = |salt| Random.at({ seed: 300 + seed, key: k, salt }).below(1025).to_f32() / 16
			(x, z) = (dice(1), dice(2))
			$wrong = $wrong + if ((h.at(rising, x, z) - slow_height(map, x, z)).abs() < 0.01) 0 else 1
		}
	}
	$wrong == 0
}

# Outside of the boxes of `changed` two maps have the same heights, also where a flat line takes a changed
# height to its sides. The boxes do not cover the whole map.
expect {
	var $wrong = 0.U64
	var $moved = 0.U64
	var $outside = 0.U64
	for seed in 0.U32..<14 {
		(old, now) = (shaped_map(seed, 99).build().heights(), shaped_map(seed, (seed % 7).to_u64()).build().heights())
		boxes = old.changed(now)
		for k in 0.U32..<200 {
			dice = |salt| Random.at({ seed: 500 + seed, key: k, salt }).below(1025).to_f32() / 16
			(x, z) = (dice(1), dice(2))
			is_same = old.at(rising, x, z) == now.at(rising, x, z)
			is_in = boxes.any(|b| x >= b.min.x and x <= b.max.x and z >= b.min.z and z <= b.max.z)
			$wrong = $wrong + if (is_same or is_in) 0 else 1
			$moved = $moved + if (is_same) 0 else 1
			$outside = $outside + if (is_in) 0 else 1
		}
	}
	$wrong == 0 and $moved > 200 and $outside > 600
}

# A moved point keeps the heights of its area.
expect {
	map = |x| Areas.new({ side: 64, below: Ground }).add([Areas.circle(Water, x, 20, 5).at_line(3).cut({ depth: 2, bank: 1 })]).build()
	match map(20).reshaped([{ line: 3, form: Circle(40, 20, 5), round: 0, soft: 0 }]) {
		Ok(moved) => moved.heights().changed(map(40).heights()) == [] and moved.heights().at(|_, _| 0, 40, 20) == -2
		Err(_) => False
	}
}

# Heights that no map can have.
expect {
	why = |area| Areas.of_rows(Areas.new({ side: 64, below: Ground }).add([area.at_line(5)]).rows()).map_ok(|_| {})
	circle = Areas.circle(Water, 20, 20, 5)
	why(circle.flat({ by: 0, bank: 1 })) == Err(Bad("line 5: `flat` is for a line. For another area use `level`"))
		and why(circle.level({ at: 101, bank: 1 })).is_err()
		and why(circle.cut({ depth: 1, bank: 0 - 1 })).is_err()
		and why(circle.level({ at: 3, bank: 65 })).is_err()
		and why(circle.level({ at: 3, bank: 5 }).cut({ depth: 2, bank: 5 })) == Ok({})
}
