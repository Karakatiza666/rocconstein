import assets.Pack
import Coat
import Files
import Mesh
import Png
import Texture

## The textures of the models of a pack as sets of sheets, which are array textures (the README of
## `draw`). A set of the kind `Colour` has base colours. One of the kind `Pbr` also has normal maps and
## maps of occlusion, roughness and metal. All sheets of a set have the same pages with the same
## places. A material that repeats its texture has a page of its own, and the others lie side by side in
## rectangles. All materials of a model are in one set.
Sheets :: { sets : List(Group), models : List({ home : Try(U64, [None]), own : List(Own) }) }.{

	## A picture of a file. `id` is `Files.id_of(bytes)`.
	Image : { number : U64, bytes : List(U8), id : Str }

	## The textures that a model needs, from `need`.
	Need : { set : Str, cells : List(Cell), own : List(Own) }

	## What the author says about the sets with a name. A set of the kind `Colour` takes no other maps. Without a kind it
	## is `Pbr` when one of its models needs that. `page`: the side of its pages.
	Named : { name : Str, kind ?: [Colour, Pbr], page ?: U32 }

	## Where the textures of a material are. `maps`: the word of a row for them. The texture coordinates 0 to 1
	## of the material are `x` to `x` + `width` and `y` to `y` + `height` of the page.
	Spot : { maps : U32, x : F64, y : F64, width : F64, height : F64 }

	## The bit of the word `maps` for a map of emitted light, which is in the base colours.
	has_glow : U32
	has_glow = 0x100000

	## The bit for a material in a rectangle, which has no use for the smallest levels. The bits above it count the
	## 64 texels from its base colour down to its map of emitted light. That map is in the next page without a
	## rectangle.
	in_rectangle : U32
	in_rectangle = 0x200_0000

	## `rects` are the texture coordinates of the materials (`Mesh.bounds`).
	## `set` is the name of their set, or "".
	need : List({ coat : Coat.Material, rect : Mesh.Rect }), Str, List(Sheets.Image) -> Try(Sheets.Need, [Refused(Str)])
	need = |materials, set, images| {
		read = materials.map_try(|m| set_of(m.coat, images).map_ok(|maps| (maps, m.coat.tile or repeats(m.rect))))?
		own = read.map(|(maps, _)| { key: key_of(maps), bits: bits_of(maps) })
		cells = read.keep_if(|(maps, _)| bits_of(maps) != 0).map(|(maps, tiles)| cell_of(maps, tiles)).fold([], with_cell)
		Ok({ set, cells, own })
	}

	## The sets of all models of a pack, with pages of `page` texels at most, unless a texture is larger.
	## `TooMany`: the number of a model with more textures than one set can have. `Richer`: a model with other maps than
	## colours, for a set of the kind `Colour`.
	of : List(Sheets.Need), List(Sheets.Named), U32 -> Try(Sheets, [TooMany(U64), Richer(U64)])
	of = |needs, named, page| {
		rules = needs.fold([], |list, n| if (list.any(|r| r.name == n.set)) list else list.append(rule_of(n.set, needs, named, page)))
		rule = |name| rules.find_first(|r| r.name == name) ?? { name, pbr: Bool.False, is_fixed: Bool.False, side: 1024 }
		match needs.find_first_index(|n| rule(n.set).is_fixed and !rule(n.set).pbr and is_pbr(n.cells)) {
			Ok(i) => return Err(Richer(i))
			Err(_) => {}
		}
		numbered = needs.map_with_index(|n, i| (i, n)).drop_if(|(_, n)| n.cells.is_empty())
		tiled = |(_, n)| n.cells.any(|c| c.tiles)
		# A model without a repeated texture can then find its textures in the set of one with them.
		sets = numbered.keep_if(tiled).concat(numbered.drop_if(tiled)).fold_try([], |list, (i, n)| joined_by(list, n.cells, kind_for(rule(n.set), n.cells)).map_err(|_| TooMany(i)))?
		home = |n| if (n.cells.is_empty()) Err(None) else sets.find_first_index(|set| holds(set, kind_for(rule(n.set), n.cells), n.cells)).map_err(|_| None)
		Ok({ sets, models: needs.map(|n| { home: home(n), own: n.own }) })
	}

	## The bytes in blocks that model `i` wastes, because it has only colours and its set has all maps.
	wasted : Sheets, U64 -> U64
	wasted = |{ sets, models }, i| match models.get(i) {
		Ok({ home: Ok(h), own }) => match sets.get(h) {
			Ok(set) if set.kind.pbr => {
				cells = set.cells.keep_if(|c| own.any(|o| o.key == c.key))
				if (is_pbr(cells)) 0 else cells.fold(0.U64, |sum, c| sum + (if (c.tiles) set.width * set.height else c.width * c.height)) * 2 * 4 // 3
			}
			_ => 0
		}
		_ => 0
	}

	## The set of model `i`, for `firsts` of `finish`.
	set_of_model : Sheets, U64 -> Try(U64, [None])
	set_of_model = |sheets, i| (sheets.models.get(i).map_err(|_| None)?).home

	## The places of the materials of model `i`.
	spots : Sheets, U64 -> List(Sheets.Spot)
	spots = |{ sets, models }, i| {
		nowhere = { maps: 0, x: 0, y: 0, width: 1, height: 1 }
		match models.get(i) {
			Err(_) => []
			Ok({ home, own }) => {
				set = home.map_ok(|h| sets.get(h) ?? no_set) ?? no_set
				own.map(|o| set.cells.find_first_index(|c| c.key == o.key).map_ok(|at| spot_of(set, set.places.get(at) ?? no_place, o.bits)) ?? nowhere)
			}
		}
	}

	## The textures of all sheets for the encoder. `finish` needs a run of each.
	textures : Sheets -> List(Texture.Spec)
	textures = |{ sets, .. }| Texture.unique(sets.join_map(|set| plans_of(set).join_map(|p| p.layers)))

	## The sheets of all sets, and the first sheet of each set. `encoded` has the output for
	## each of `textures`. What a game needs before it starts goes into `first`, the other levels
	## into `later`.
	finish : Sheets, List(List(U8)), { first : Files, later : Files } -> Try({ files : { first : Files, later : Files }, sheets : List(Pack.Sheet), firsts : List(U32) }, [Damaged(Str)])
	finish = |sheets, encoded, files| {
		(stored, places) = store_all(Sheets.textures(sheets), encoded, files)?
		Ok(
			sheets.sets.fold(
				{ files: stored, sheets: [], firsts: [] },
				|acc, set| { ..acc, sheets: acc.sheets.concat(plans_of(set).map(|p| sheet_of(p, places))), firsts: acc.firsts.append(acc.sheets.len().to_u32_wrap()) },
			),
		)
	}
}

# The slices of a texture in the file of the pack.
Stored : { key : Str, small : List(Pack.Section), whole : Pack.Section }

# The files whose channels make the picture, and the size of the largest one.
Picture : { width : U64, height : U64, from : List({ channels : U32, id : Str, bytes : List(U8) }) }

Map : [NoMap, Map(Picture)]

Trio : { base : Map, normal : Map, orm : Map }

# The maps of one material. `shaded`: red of `orm` is occlusion. `place`: the bits for the weight of the light
# through the surface, which is 0 in its row, 1 in blue of `orm`, and 2 in alpha of it.
Maps : { trio : Trio, shaded : Bool, glow : Map, place : U32 }

# The textures of materials that show the same ones. `tiles`: one of them repeats its texture.
Cell : { key : Str, maps : Maps, width : U64, height : U64, tiles : Bool }

# The bits of a material for its maps.
Own : { key : Str, bits : U32 }

# A place in the pages. `Whole`: all of the page, and the next one has the map of emitted light. A rectangle is given
# without its edge, and that map lies `down` texels below.
Place : { page : U64, at : [Whole, Rectangle({ left : U64, top : U64, width : U64, height : U64, down : U64 })] }

# What the models of one set have in common: its name and kind, whether a texture repeats, and the size of the pages.
Like : { name : Str, pbr : Bool, tiles : Bool, size : (U64, U64), side : U64 }

# `places` are those of the cells. All pages have the same size.
Group : { kind : Like, cells : List(Cell), places : List(Place), width : U64, height : U64, pages : U64 }

no_set : Group
no_set = { kind: { name: "", pbr: Bool.False, tiles: Bool.False, size: (1, 1), side: 64 }, cells: [], places: [], width: 1, height: 1, pages: 0 }

no_place : Place
no_place = { page: 0, at: Whole }

# The texels of a rectangle that repeat its edge, on each side. Then a filter of any level that the shader allows
# reads no neighbour.
edge : U64
edge = 8

# The largest way from a base colour down to its map of emitted light: 6 bits count it in 64 texels.
longest_down : U64
longest_down = 63 * 64

# The rectangle of a texture with its edges, in steps of 64 texels, and the texture in it. The edges take room from
# the texture. But a texture with a short side is often a list of colours, so it keeps each texel.
room_of : Cell -> { width : U64, height : U64, inner : (U64, U64) }
room_of = |{ width, height, .. }| {
	rounded = |n| (n + 63) // 64 * 64
	if width.min(height) < 64 {
		{ width: rounded(width + 2 * edge), height: rounded(height + 2 * edge), inner: (width, height) }
	} else {
		{ width: rounded(width), height: rounded(height), inner: (rounded(width) - 2 * edge, rounded(height) - 2 * edge) }
	}
}

all_channels : U32
all_channels = 15

picture_of : List(U8), Str -> Try(Picture, [Refused(Str)])
picture_of = |bytes, id| {
	{ width, height, .. } = Png.size(bytes)?
	Ok({ width, height, from: [{ channels: all_channels, id, bytes }] })
}

found : List(Sheets.Image), Try(U64, [None]) -> Try(Map, [Refused(Str)])
found = |images, map| match map {
	Err(None) => Ok(NoMap)
	Ok(number) => {
		image = images.find_first(|i| i.number == number) ? |_| Refused("a picture is missing")
		Ok(Map(picture_of(image.bytes, image.id)?))
	}
}

set_of : Coat.Material, List(Sheets.Image) -> Try(Maps, [Refused(Str)])
set_of = |coat, images| {
	find = |map| found(images, map)
	(rough, shade, weight) = (find(coat.rough_map)?, find(coat.shade_map)?, find(Coat.weight_map(coat))?)
	# The channel of metal is free in a material without metal.
	place = if (weight == NoMap) 0 else if (coat.metal == 0) 1 else 2
	orm = weighted(joined(rough, shade), weight, place)
	Ok({ trio: { base: seen(find(coat.base_map)?, coat.kind), normal: find(coat.normal_map)?, orm }, shaded: shade != NoMap, glow: find(coat.glow_map)?, place })
}

# The weight in a channel of the map of roughness.
weighted : Map, Map, U32 -> Map
weighted = |orm, weight, place| match weight {
	NoMap => orm
	Map(w) => {
		channel = if (place == 1) 4.U32 else 8 + Texture.turned_alpha
		own = w.from.map(|f| { ..f, channels: channel })
		match orm {
			NoMap => Map({ ..w, from: own })
			Map(o) => {
				others = if (place == 1) 3.U32 else 7
				Map({ width: o.width.max(w.width), height: o.height.max(w.height), from: o.from.map(|f| { ..f, channels: f.channels.bitwise_and(others) }).keep_if(|f| f.channels != 0).concat(own) })
			}
		}
	}
}

# A solid material does not show the alpha of its picture, which would cost quality.
seen : Map, [Solid, Mask(F64), Glass] -> Map
seen = |map, kind| match (map, kind) {
	(Map(p), Solid) => Map({ ..p, from: p.from.map(|f| { ..f, channels: 7 }) })
	_ => map
}

# One picture with occlusion in r, roughness in g and metal in b from two of the file.
joined : Map, Map -> Map
joined = |rough, shade| {
	only = |p, channels| p.from.map(|f| { ..f, channels })
	match (rough, shade) {
		(Map(r), Map(s)) if r != s => Map({ width: r.width.max(s.width), height: r.height.max(s.height), from: only(s, 1).concat(only(r, 14)) })
		(NoMap, Map(s)) => Map({ ..s, from: only(s, 1) })
		_ => rough
	}
}

key_of : Maps -> Str
key_of = |{ trio, glow, .. }| Str.join_with([trio.base, trio.normal, trio.orm, glow].map(map_key), "|")

map_key : Map -> Str
map_key = |map| match map {
	NoMap => ""
	Map(p) => Str.join_with(p.from.map(|f| "${f.channels.to_str()} ${f.id}"), " ")
}

bits_of : Maps -> U32
bits_of = |{ trio, shaded, glow, place }| {
	bit = |map, b| if (map == NoMap) 0.U32 else b
	bit(trio.base, 0x10000) + bit(trio.normal, 0x20000) + bit(trio.orm, 0x40000) + (if (shaded) 0x80000 else 0) + bit(glow, Sheets.has_glow) + place * 0x20_0000
}

# Whether texture coordinates leave the picture.
repeats : Mesh.Rect -> Bool
repeats = |r| r.u1 >= r.u0 and (r.u0.min(r.v0) < -0.002 or r.u1.max(r.v1) > 1.002)

cell_of : Maps, Bool -> Cell
cell_of = |maps, tiles| {
	{ trio, glow, .. } = maps
	(width, height) = [trio.base, trio.normal, trio.orm, glow].fold((1, 1), larger)
	{ key: key_of(maps), maps, width, height, tiles }
}

larger : (U64, U64), Map -> (U64, U64)
larger = |(w, h), map| match map {
	Map(p) => (w.max(p.width), h.max(p.height))
	NoMap => (w, h)
}

with_cell : List(Cell), Cell -> List(Cell)
with_cell = |cells, cell| match cells.find_first_index(|c| c.key == cell.key) {
	Ok(i) => if (cell.tiles) cells.map_with_index(|c, k| if (k == i) { ..c, tiles: Bool.True } else c) else cells
	Err(_) => cells.append(cell)
}

is_pbr : List(Cell) -> Bool
is_pbr = |cells| cells.any(|c| c.maps.trio.normal != NoMap or c.maps.trio.orm != NoMap)

# The size of the pages for cells: that of the largest one when a texture repeats, because it fills its page.
size_for : List(Cell), U64 -> (U64, U64)
size_for = |cells, side| {
	(w, h) = cells.fold((1, 1), |(a, b), c| (a.max(c.width), b.max(c.height)))
	# A long list of colours needs a wider page for its edges.
	wide = cells.fold(side.max(w).max(h), |a, c| if (c.width.min(c.height) < 64) a.max(room_of(c).width).max(room_of(c).height) else a)
	if (cells.any(|c| c.tiles)) (w, h) else (wide.min(8192), wide.min(8192))
}

# The rule of the set `name` for all models that are in it.
Rule : { name : Str, pbr : Bool, is_fixed : Bool, side : U64 }

rule_of : Str, List(Sheets.Need), List(Sheets.Named), U32 -> Rule
rule_of = |name, needs, named, page| {
	own = named.find_first(|n| n.name == name) ?? { name: name }
	needs_all = name != "" and needs.any(|n| n.set == name and is_pbr(n.cells))
	(pbr, is_fixed) = match own.?kind {
		Ok(kind) => (kind == Pbr, Bool.True)
		Err(_) => (needs_all, Bool.False)
	}
	{ name, pbr, is_fixed, side: ((own.?page ?? page).to_u64() // 64).max(1) * 64 }
}

# The kind of the set for a model. The set without a name has a set for each kind.
kind_for : Rule, List(Cell) -> Like
kind_for = |{ name, pbr, side, .. }, cells| { name, pbr: pbr or is_pbr(cells), tiles: cells.any(|c| c.tiles), size: size_for(cells, side), side }

# Whether the set has the cells in a form that serves them.
holds : Group, Like, List(Cell) -> Bool
holds = |set, kind, cells| set.kind.name == kind.name and (set.kind.pbr == kind.pbr or kind.name == "") and cells.all(|c| set.cells.any(|own| own.key == c.key and (own.tiles or !c.tiles)))

# The sets with these cells in one of them.
joined_by : List(Group), List(Cell), Like -> Try(List(Group), [TooManyPages])
joined_by = |sets, cells, kind| {
	if sets.any(|set| holds(set, kind, cells)) {
		return Ok(sets)
	}
	for (i, set) in sets.map_with_index(|set, i| (i, set)) {
		if set.kind == kind {
			more = laid(cells.fold(set.cells, with_cell), kind)
			if more.pages <= 256 {
				return Ok(sets.set(i, more) ?? sets)
			}
		}
	}
	alone = laid(cells, kind)
	if (alone.pages <= 256) Ok(sets.append(alone)) else Err(TooManyPages)
}

# The cells in pages. The order of the rectangles comes from their sizes and from the order of the cells, so another
# picture of the same size changes no place.
laid : List(Cell), Like -> Group
laid = |cells, kind| {
	(full_width, full_height) = if (cells.len() == 1) cells.first().map_ok(|c| (c.width, c.height)) ?? (1, 1) else size_for(cells, kind.side)
	count = |c| if (c.maps.glow == NoMap) 1.U64 else 2
	is_whole = |c| c.tiles or (c.width == full_width and c.height == full_height) or room_of(c).width > full_width or room_of(c).height * count(c) > full_height or (count(c) == 2 and room_of(c).height > longest_down)
	(wholes, pages) = cells.fold(([], 0.U64), |(list, page), c| if (is_whole(c)) (list.append(page), page + count(c)) else (list.append(0), page))
	small = cells.map_with_index(|c, i| (i, c)).drop_if(|(_, c)| is_whole(c)).map(|(i, c)| { i, room: room_of(c), width: room_of(c).width, all: room_of(c).height * count(c) })
	order = small.sort_with(
		|a, b| if (a.all > b.all) Before else if (a.all < b.all) After else if (a.width > b.width) Before else if (a.width < b.width) After else if (a.i < b.i) Before else After,
	)
	var $places = wholes.map(|page| { page, at: Whole })
	var $page = pages
	# The next free corner, and the bottom of the row.
	var $x = 0.U64
	var $y = 0.U64
	var $bottom = 0.U64
	var $right = 0.U64
	for r in order {
		if $x + r.width > full_width {
			$x = 0
			$y = $bottom
		}
		if $y + r.all > full_height {
			$page = $page + 1
			$x = 0
			$y = 0
			$bottom = 0
		}
		$places = $places.set(r.i, { page: $page, at: Rectangle({ left: $x + edge, top: $y + edge, width: r.room.inner.0, height: r.room.inner.1, down: r.room.height }) }) ?? []
		$x = $x + r.width
		$right = $right.max($x)
		$bottom = $bottom.max($y + r.all)
	}
	total = if (order.is_empty()) pages else $page + 1
	# One page of rectangles is cut to them.
	is_cut = total == 1 and !order.is_empty()
	{ kind, cells, places: $places, width: if (is_cut) $right else full_width, height: if (is_cut) $bottom else full_height, pages: total }
}

spot_of : Group, Place, U32 -> Sheets.Spot
spot_of = |set, { page, at }, bits| match at {
	Whole => { maps: page.to_u32_wrap() + bits, x: 0, y: 0, width: 1, height: 1 }
	Rectangle({ left, top, width, height, down }) => {
		(w, h) = (set.width.to_f64(), set.height.to_f64())
		steps = if (bits.bitwise_and(Sheets.has_glow) == 0) 0 else (down // 64).to_u32_wrap()
		{
			maps: page.to_u32_wrap() + bits + Sheets.in_rectangle + 2 * Sheets.in_rectangle * steps,
			x: left.to_f64() / w,
			y: top.to_f64() / h,
			width: width.to_f64() / w,
			height: height.to_f64() / h,
		}
	}
}

# A sheet before its textures are encoded.
Plan : { format : Pack.SheetFormat, layers : List(Texture.Spec) }

# The sheets of a set: the base colours, the normals, and occlusion, roughness and metal.
plans_of : Group -> List(Plan)
plans_of = |set| {
	base = { format: Colour, layers: specs_of(set, |c| c.maps.trio.base, Colour, white) }
	normal = { format: Normal, layers: specs_of(set, |c| c.maps.trio.normal, Normal, level) }
	orm = { format: Mask, layers: specs_of(set, |c| c.maps.trio.orm, Mask, white) }
	# A linear sheet behind the base is the normal map, so a set with only the other map needs
	# one that changes nothing.
	if (!set.kind.pbr) [base] else if (set.cells.all(|c| c.maps.trio.orm == NoMap)) [base, normal] else [base, normal, orm]
}

# Texels that change nothing: white, and a normal that points straight out.
white : U32
white = 0xFFFF_FFFF

level : U32
level = 0xFFFF_8080

# One texture for each page. A page without such a map gets that of another page, which takes no room in the
# file. With no such map at all, one texel is enough.
specs_of : Group, (Cell -> Map), Texture.Role, U32 -> List(Texture.Spec)
specs_of = |set, role_of, role, fill| {
	is_colour = role == Colour
	# The map of each place. A map of emitted light has its own.
	drawn = set.cells.map2(
		set.places,
		|c, { page, at }| {
			below = match at {
				Whole => { page: page + 1, at }
				Rectangle(r) => { page, at: Rectangle({ ..r, top: r.top + r.down }) }
			}
			[(role_of(c), { page, at }), (if (is_colour) c.maps.glow else NoMap, below)]
		},
	).join().keep_oks(
		|(map, place)| match map {
			Map(p) => Ok((p, place))
			NoMap => Err({})
		},
	)
	is_simple = set.places.all(|p| p.at == Whole)
	# Without rectangles the sheets of a set can have different sizes.
	(width, height) = if (drawn.is_empty()) (1, 1) else if (is_simple) drawn.fold((1, 1), |size, (p, _)| larger(size, Map(p))) else (set.width, set.height)
	parts_of = |page| drawn.keep_if(|(_, place)| place.page == page).join_map(
		|(p, { at, .. })| {
			(left, top, w, h, around) = match at {
				Whole => (0, 0, width, height, 0)
				Rectangle(r) => (r.left, r.top, r.width, r.height, edge)
			}
			p.from.map(|{ channels, id, bytes }| { channels, left, top, width: w, height: h, edge: around, id, bytes })
		},
	)
	spare = drawn.first().map_ok(|(_, { page, .. })| parts_of(page)) ?? []
	List.repeat({}, set.pages).map_with_index(
		|_, page| {
			parts = parts_of(page)
			{ role, width, height, levels: All, fill, parts: if (parts.is_empty()) spare else parts }
		},
	)
}

store_all : List(Texture.Spec), List(List(U8)), { first : Files, later : Files } -> Try(({ first : Files, later : Files }, List(Stored)), [Damaged(Str)])
store_all = |specs, encoded, files| {
	var $first = files.first
	var $later = files.later
	var $places = []
	for (spec, output) in specs.map2(encoded, |spec, output| (spec, output)) {
		{ small, whole } = Texture.slices(spec, output).map_err(|Unreadable(n)| Damaged(spec.parts.get(n).map_ok(|p| p.id) ?? ""))?
		(next, small_ones) = small.fold(
			($first, []),
			|(f, list), s| {
				(g, section) = f.encoded(s.bytes, s.size)
				(g, list.append(section))
			},
		)
		# A texture without small levels is small itself.
		(first, later, section) = if small.is_empty() {
			(f, place) = next.encoded(whole.bytes, whole.size)
			(f, $later, place)
		} else {
			(f, place) = $later.encoded(whole.bytes, whole.size)
			(next, f, place)
		}
		$first = first
		$later = later
		$places = $places.append({ key: Texture.key_of(spec), small: small_ones, whole: section })
	}
	Ok(({ first: $first, later: $later }, $places))
}

# First the small levels of all layers, then all levels.
sheet_of : Plan, List(Stored) -> Pack.Sheet
sheet_of = |{ format, layers }, places| {
	own = layers.keep_oks(|spec| places.find_first(|p| p.key == Texture.key_of(spec)))
	{ width, height, levels } = match layers {
		[spec, ..] => { width: spec.width.to_u32_wrap(), height: spec.height.to_u32_wrap(), levels: Texture.levels_of(spec) }
		[] => { width: 1, height: 1, levels: 1 }
	}
	{ width, height, layers: layers.len().to_u32_wrap(), variants: [{ variant: Any, format, levels, layers: own.join_map(|p| p.small).concat(own.map(|p| p.whole)) }] }
}

# Tests.

test_image : U64, U64, U8 -> Sheets.Image
test_image = |number, side, shade| {
	bytes = Png.encode({ width: side, height: side, rgba: List.repeat(shade, 4 * side * side) })
	{ number, bytes, id: Files.id_of(bytes) }
}

# A JPEG of a size, of which only the head is read.
test_jpeg : U64, U8 -> Sheets.Image
test_jpeg = |number, side| {
	bytes = [0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0, side, 0, side, 3, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0]
	{ number, bytes, id: Files.id_of(bytes) }
}

# The sheets with their sizes, and for each layer the images and the channels that it takes from them.
test_plans : Sheets, List(Sheets.Image) -> List((Pack.SheetFormat, (U64, U64), List(List((U64, U32)))))
test_plans = |{ sets, .. }, images| sets.join_map(plans_of).map(
	|{ format, layers }| {
		size = layers.first().map_ok(|l| (l.width, l.height)) ?? (0, 0)
		number = |id| images.find_first(|i| i.id == id).map_ok(|i| i.number) ?? 99
		(format, size, layers.map(|l| l.parts.map(|p| (number(p.id), p.channels))))
	},
)

test_rect : F64 -> Mesh.Rect
test_rect = |u1| { u0: 0, v0: 0, u1, v1: 1 }

# The sets of models, each with its materials, whose textures repeat when `u1` is above 1.
test_sets : List(List(Coat.Material)), List(Sheets.Image), F64 -> Try(Sheets, [Refused(Str), TooMany(U64), Richer(U64)])
test_sets = |models, images, u1| {
	needs = models.map_try(|coats| Sheets.need(coats.map(|coat| { coat, rect: test_rect(u1) }), "", images))?
	Sheets.of(needs, [], 1024)
}

test_maps : Sheets, U64 -> List(U32)
test_maps = |sheets, model| Sheets.spots(sheets, model).map(|s| s.maps)

# Equal materials share a page, and a small texture that repeats grows to the size of the largest one.
expect {
	images = [test_image(0, 1, 7), test_image(1, 2, 9)]
	coat = |n| { ..Coat.plain, base_map: Ok(n) }
	sheets = test_sets([[coat(0), coat(1), coat(0), Coat.plain]], images, 2)?
	test_maps(sheets, 0) == [0x10000, 0x10001, 0x10000, 0] and test_plans(sheets, images) == [(Colour, (2, 2), [[(0, 7)], [(1, 7)]])]
}

# Each map with more than one texel has a material that reads it, for each kind of set.
expect {
	images = [test_image(0, 4, 7), test_image(1, 8, 9)]
	(none, some) = (Coat.plain, |n| Ok(n))
	coats = [none, { ..none, base_map: some(0) }, { ..none, normal_map: some(0) }, { ..none, rough_map: some(1) }, { ..none, shade_map: some(1) }, { ..none, glow_map: some(1) }]
	bit = |format| match format {
		Normal => 0x20000.U32
		Mask => 0x40000
		_ => Sheets.has_glow + 0x10000
	}
	[1.F64, 2].all(
		|u1| coats.join_map(|a| coats.map(|b| [a, b])).all(
			|pair| match test_sets([pair], images, u1) {
				Ok(sheets) => test_plans(sheets, images).all(|(format, size, _)| size == (1, 1) or test_maps(sheets, 0).any(|m| m.bitwise_and(bit(format)) != 0))
				Err(_) => Bool.False
			},
		),
	)
}

# Only a material that shows alpha takes it from the picture.
expect {
	images = [test_image(0, 1, 7)]
	coat = |kind| { ..Coat.plain, base_map: Ok(0), kind }
	sheets = test_sets([[coat(Solid), coat(Mask(0.5)), coat(Glass)]], images, 2)?
	test_maps(sheets, 0) == [0x10000, 0x10001, 0x10001] and test_plans(sheets, images) == [(Colour, (1, 1), [[(0, 7)], [(0, 15)]])]
}

# Occlusion goes into red. A roughness map without occlusion stays as it is, without the bit for
# occlusion. The normal sheet in front of it changes nothing. A JPEG works as a PNG does.
expect {
	images = [test_image(0, 1, 7), test_image(1, 2, 9), test_jpeg(2, 4)]
	orm = |rough, shade| {
		sheets = test_sets([[{ ..Coat.plain, rough_map: rough, shade_map: shade }]], images, 1)?
		Ok((test_maps(sheets, 0), test_plans(sheets, images).drop_first(1)))
	}
	level_sheet = (Normal, (1, 1), [[]])
	orm(Ok(0), Ok(1)) == Ok(([0xC0000], [level_sheet, (Mask, (2, 2), [[(1, 1), (0, 14)]])]))
		and orm(Ok(0), Ok(0)) == Ok(([0xC0000], [level_sheet, (Mask, (1, 1), [[(0, 15)]])]))
		and orm(Ok(0), Err(None)) == Ok(([0x40000], [level_sheet, (Mask, (1, 1), [[(0, 15)]])]))
		and orm(Err(None), Ok(1)) == Ok(([0xC0000], [level_sheet, (Mask, (2, 2), [[(1, 1)]])]))
		and orm(Ok(2), Ok(1)) == Ok(([0xC0000], [level_sheet, (Mask, (4, 4), [[(1, 1), (2, 14)]])]))
}

# Emitted light on whole pages is the base colour of the page behind the one of the material. A material without a
# base map and one with only a base map have their own.
expect {
	images = [test_image(0, 1, 7), test_image(1, 2, 9)]
	coat = |base_map, glow_map| { ..Coat.plain, base_map, glow_map }
	sheets = test_sets([[coat(Ok(0), Ok(1)), coat(Err(None), Ok(1)), coat(Ok(0), Ok(1)), coat(Ok(0), Err(None))]], images, 2)?
	alone = test_sets([[coat(Err(None), Ok(1))]], images, 1)?
	test_maps(sheets, 0) == [0x110000, 0x100002, 0x110000, 0x10004]
		and test_plans(sheets, images) == [(Colour, (2, 2), [[(0, 7)], [(1, 15)], [(0, 7)], [(1, 15)], [(0, 7)]])]
		and test_maps(alone, 0) == [0x100000] and test_plans(alone, images) == [(Colour, (2, 2), [[(1, 15)], [(1, 15)]])]
}

# The pages with the same texture have the same sections. The small levels come first.
expect {
	images = [test_image(0, 128, 7), test_image(1, 1, 9)]
	coat = |base_map, normal_map| { ..Coat.plain, base_map, normal_map }
	sheets = test_sets([[coat(Ok(0), Err(None)), coat(Ok(1), Ok(1)), coat(Ok(0), Ok(1))]], images, 2)?
	specs = Sheets.textures(sheets)
	outputs = specs.map_with_index(|_, i| [if (i == 2) 0 else 2, 0, 0, 0].concat(List.repeat(i.to_u8_wrap(), 3)))
	done = sheets.finish(outputs, { first: Files.new(0), later: Files.new(1) })?
	parts = done.sheets.map(|s| s.variants.join_map(|v| v.layers.map(|l| (l.file, (if (l.file == 0) done.files.first else done.files.later).bytes().get(l.at) ?? 9, l.len, l.codec))))
	specs.map(|s| s.role) == [Colour, Colour, Normal] and done.firsts == [0]
		and parts == [[(0, 0, 2, Packed), (0, 1, 2, Packed), (0, 0, 2, Packed), (1, 0, 1, Packed), (1, 1, 1, Packed), (1, 0, 1, Packed)], [(0, 2, 3, Packed), (0, 2, 3, Packed), (0, 2, 3, Packed)]]
		and sheets.finish([[0, 0, 0, 0]], done.files).map_ok(|_| {}) == Err(Damaged(images.first()?.id))
}

# Rectangles: sizes with a short side, one that is no multiple of 64, and more than fit in one page.
test_sides : List((U64, U64))
test_sides = [(4, 5), (64, 1), (100, 2), (256, 3), (512, 4), (512, 6), (700, 7), (640, 8), (64, 9), (2, 11)]

test_many : List((U64, U64)), U8 -> List(Sheets.Image)
test_many = |sides, more| sides.map_with_index(|(side, shade), i| test_image(i, side, shade.to_u8_wrap() + more))

# Each rectangle has the texture and 8 texels on all sides for itself, and starts at a multiple of 64 texels.
expect {
	images = test_many(test_sides, 0)
	coats = images.map(|i| { ..Coat.plain, base_map: Ok(i.number), glow_map: if (i.number == 3) Ok(4) else Err(None) })
	sheets = test_sets([coats], images, 1)?
	pages = Sheets.textures(sheets)
	outer = |p| { left: p.left - p.edge, top: p.top - p.edge, right: p.left + p.width + p.edge, bottom: p.top + p.height + p.edge }
	apart = |a, b| a.right <= b.left or b.right <= a.left or a.bottom <= b.top or b.bottom <= a.top
	pages.len() > 1 and pages.fold(0.U64, |n, p| n + p.parts.len()) == images.len() + 1
		and pages.all(
			|page| {
				rects = page.parts.map(outer)
				page.width == 1024 and page.parts.all(|p| p.edge == 8)
					and rects.all(|r| r.left % 64 == 0 and r.top % 64 == 0 and r.right <= page.width and r.bottom <= page.height)
					and rects.map_with_index(|a, i| (a, i)).all(|(a, i)| rects.map_with_index(|b, k| (b, k)).all(|(b, k)| i == k or apart(a, b)))
			},
		)
}

# The row of a material points at its rectangle, and at that of its emitted light.
expect {
	images = test_many(test_sides, 0)
	coats = images.map(|i| { ..Coat.plain, base_map: Ok(i.number), glow_map: if (i.number == 3) Ok(4) else Err(None) })
	sheets = test_sets([coats], images, 1)?
	pages = Sheets.textures(sheets)
	at = |s, number, down| {
		page = pages.get(s.maps.bitwise_and(0xFFFF).to_u64())?
		id = images.get(number)?.id
		(w, h) = (page.width.to_f64(), page.height.to_f64())
		place = |p| (p.left.to_f64() / w, p.top.to_f64() / h, p.width.to_f64() / w, p.height.to_f64() / h)
		Ok(page.parts.any(|p| p.id == id and place(p) == (s.x, s.y + down / h, s.width, s.height)))
	}
	spots_ = Sheets.spots(sheets, 0)
	fourth = spots_.get(3)?
	spots_.map_with_index(|s, i| at(s, i, 0) ?? Bool.False).all(|ok| ok)
		and spots_.all(|s| s.maps.bitwise_and(Sheets.in_rectangle) != 0)
		and at(fourth, 4, (fourth.maps.shr_zf_wrap(26) * 64).to_f64())?
}

# Another picture of the same size leaves each place as it was.
expect {
	coats = test_sides.map_with_index(|_, i| { ..Coat.plain, base_map: Ok(i) })
	places = |more| Ok(Sheets.spots(test_sets([coats], test_many(test_sides, more), 1)?, 0))
	(places(0) ?? []) == (places(100) ?? [{ maps: 0, x: 0, y: 0, width: 0, height: 0 }])
}

# A list of colours keeps each texel, and one page is cut to what is in it.
expect {
	images = [test_image(0, 32, 7), test_image(1, 200, 9)]
	sheets = test_sets([[{ ..Coat.plain, base_map: Ok(0) }, { ..Coat.plain, base_map: Ok(1) }]], images, 1)?
	Sheets.textures(sheets).map(|t| (t.width, t.height, t.parts.map(|p| (p.left, p.top, p.width, p.height)))) == [(320, 256, [(264, 8, 32, 32), (8, 8, 240, 240)])]
}

# The models of a pack share a set of each kind. All materials of a model are in one set, and the same texture is
# there once.
expect {
	images = [test_image(0, 64, 7), test_image(1, 64, 9), test_image(2, 64, 11)]
	colour = |n| { ..Coat.plain, base_map: Ok(n) }
	relief = { ..Coat.plain, base_map: Ok(0), normal_map: Ok(2) }
	sheets = test_sets([[colour(0)], [colour(1), relief], [colour(1), colour(0)], [Coat.plain], [colour(2)]], images, 1)?
	[0.U64, 1, 2, 3, 4].map(|i| Sheets.set_of_model(sheets, i)) == [Ok(0), Ok(1), Ok(0), Err(None), Ok(0)]
		and sheets.sets.map(|s| s.cells.len()) == [3, 2]
}

# A model with more textures than a set has pages is refused, with its number.
expect {
	image = test_image(0, 2, 7)
	images = List.repeat({}, 257).map_with_index(|_, number| { ..image, number, id: number.to_str() })
	coats = images.map(|i| { ..Coat.plain, base_map: Ok(i.number) })
	test_sets([[Coat.plain], coats], images, 2).map_ok(|_| {}) == Err(TooMany(1)) and test_sets([coats.drop_first(1)], images, 2).is_ok()
}

# The weight of the light through a surface: in blue without metal, in alpha beside metal, and nowhere without a map.
expect {
	images = [test_image(0, 1, 7), test_image(1, 2, 9), test_image(2, 4, 11)]
	leaf = |weight_map| Scatter({ kind: Leaf, weight: 1, weight_map, tint: 0, reach: 0, power: 1, bend: 0 })
	made = |coat| {
		sheets = test_sets([[coat]], images, 1)?
		Ok((test_maps(sheets, 0), test_plans(sheets, images).drop_first(2)))
	}
	thin = { ..Coat.plain, metal: 0, scatter: leaf(Ok(2)) }
	turned = 8 + Texture.turned_alpha
	made(thin) == Ok(([0x24_0000], [(Mask, (4, 4), [[(2, 4)]])]))
		and made({ ..thin, rough_map: Ok(0), shade_map: Ok(1) }) == Ok(([0x2C_0000], [(Mask, (4, 4), [[(1, 1), (0, 2), (2, 4)]])]))
		and made({ ..thin, metal: 1, rough_map: Ok(0) }) == Ok(([0x44_0000], [(Mask, (4, 4), [[(0, 7), (2, turned)]])]))
		and made({ ..thin, scatter: leaf(Err(None)) }) == Ok(([0], []))
}

# Each row of the table of kinds in docs/renderer.md: a model whose kind is that of its set, a poorer one with the
# bytes that it wastes, and a richer one.
expect {
	images = [test_image(0, 64, 7), test_image(1, 64, 9), test_image(2, 64, 11)]
	coat = |n, normal_map| { coat: { ..Coat.plain, base_map: Ok(n), normal_map }, rect: test_rect(1) }
	(plain, relief) = (Sheets.need([coat(0, Err(None))], "signs", images)?, Sheets.need([coat(1, Ok(2))], "signs", images)?)
	(other, same) = (Sheets.need([coat(1, Err(None))], "", images)?, Sheets.need([coat(0, Err(None))], "", images)?)
	sets = |needs, named| Sheets.of(needs, named, 1024).map_ok(|s| (needs.map_with_index(|_, i| (Sheets.set_of_model(s, i), Sheets.wasted(s, i))), s.sets.map(|own| own.kind.pbr)))
	apart = Ok(([(Ok(0), 0), (Ok(1), 0)], [Bool.False, Bool.False]))
	sets([plain, other], [{ name: "signs", kind: Colour }]) == apart and sets([plain, same], [{ name: "signs" }]) == apart
		and sets([plain, relief], [{ name: "signs", kind: Pbr }]) == Ok(([(Ok(0), 10922), (Ok(0), 0)], [Bool.True]))
		and sets([plain, relief], [{ name: "signs" }]) == Ok(([(Ok(0), 10922), (Ok(0), 0)], [Bool.True]))
		and sets([plain, relief], [{ name: "signs", kind: Colour }]) == Err(Richer(1))
}

# A set with a name has pages of its own size, and `tile` gives a texture a page of its own.
expect {
	images = [test_image(0, 200, 7), test_image(1, 200, 9)]
	needs = |tile| Sheets.need([0.U64, 1].map(|n| { coat: { ..Coat.plain, base_map: Ok(n), tile }, rect: test_rect(1) }), "signs", images)
	pages = |tile| Ok(Sheets.textures(Sheets.of([needs(tile)?], [{ name: "signs", page: 256 }], 1024)?).map(|t| (t.width, t.parts.len())))
	pages(Bool.False) == Ok([(256, 1), (256, 1)]) and pages(Bool.True) == Ok([(200, 1), (200, 1)])
}
