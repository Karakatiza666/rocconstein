import assets.Pack
import Files
import Texture

## The images of a pack for sprites, side by side in sheets of their own. A sheet is not larger
## than a page of the `Book` of `text`, has one level and is cut to its images.
Atlas :: [].{

	Image : { width : U64, height : U64, id : Str, bytes : List(U8) }

	## The pages for the images, whose sides are not longer than `page`, and the places of the
	## images. The numbers of the sheets start at `first`.
	pages : List(Atlas.Image), U64, U32 -> { textures : List(Texture.Spec), places : List(Pack.Image) }
	pages = |images, page, first| {
		order = images
			.map_with_index(|p, i| { i, p })
			.sort_with(|a, b| if (a.p.height > b.p.height) Before else if (a.p.height < b.p.height) After else if (a.p.width > b.p.width) Before else if (a.p.width < b.p.width) After else if (a.i < b.i) Before else After)
		var $textures = []
		var $places = images.map(|_| { sheet: 0, layer: 0, x: 0, y: 0, width: 0, height: 0 })
		for list in shelves(order, page, width_for(images, page)) {
			$places = placed($places, list, first + $textures.len().to_u32_wrap())
			$textures = $textures.append(texture_of(list))
		}
		{ textures: $textures, places: $places }
	}

	## The sheets of the pages, from the output of a run for each.
	finish : List(Texture.Spec), List(List(U8)), Files -> Try({ files : Files, sheets : List(Pack.Sheet) }, [Damaged(Str)])
	finish = |textures, encoded, files| {
		var $files = files
		var $sheets = []
		for (spec, output) in textures.map2(encoded, |spec, output| (spec, output)) {
			{ whole, .. } = Texture.slices(spec, output).map_err(|Unreadable(n)| Damaged(spec.parts.get(n).map_ok(|p| p.id) ?? ""))?
			(next, section) = $files.encoded(whole.bytes, whole.size)
			$files = next
			$sheets = $sheets.append({ width: spec.width.to_u32_wrap(), height: spec.height.to_u32_wrap(), layers: 1, variants: [{ variant: Any, format: Pixels, levels: 1, layers: [section] }] })
		}
		Ok({ files: $files, sheets: $sheets })
	}
}

Item : { i : U64, p : Atlas.Image }

# Images side by side. The first one is the highest.
Shelf : { items : List(Item), width : U64, height : U64 }

# A width that makes a page about as wide as high.
width_for : List(Atlas.Image), U64 -> U64
width_for = |images, page| {
	area = images.fold(0.U64, |sum, p| sum + p.width * p.height)
	widest = images.fold(1.U64, |w, p| w.max(p.width))
	var $side = 1.U64
	while $side * $side < area and $side < page {
		$side = $side * 2
	}
	$side.max(widest).min(page)
}

shelves : List(Item), U64, U64 -> List(List(Shelf))
shelves = |order, page, room| {
	var $pages = []
	var $shelves = []
	var $shelf = { items: [], width: 0, height: 0 }
	var $used = 0.U64
	for item in order {
		(w, h) = (item.p.width, item.p.height)
		if $shelf.width + w > room and !$shelf.items.is_empty() {
			$shelves = $shelves.append($shelf)
			$used = $used + $shelf.height
			$shelf = { items: [], width: 0, height: 0 }
		}
		if $shelf.items.is_empty() and $used + h > page {
			$pages = $pages.append($shelves)
			$shelves = []
			$used = 0
		}
		$shelf = { items: $shelf.items.append(item), width: $shelf.width + w, height: $shelf.height.max(h) }
	}
	if ($shelf.items.is_empty()) [] else $pages.append($shelves.append($shelf))
}

# The images of a page with their left and top.
spots : List(Shelf) -> List({ item : Item, x : U64, y : U64 })
spots = |list| list.fold(
	([], 0.U64),
	|(out, y), shelf| {
		(more, _) = shelf.items.fold((out, 0.U64), |(l, x), item| (l.append({ item, x, y }), x + item.p.width))
		(more, y + shelf.height)
	},
).0

placed : List(Pack.Image), List(Shelf), U32 -> List(Pack.Image)
placed = |before, list, sheet| spots(list).fold(
	before,
	|places, { item, x, y }| places.set(item.i, { sheet, layer: 0, x: x.to_u32_wrap(), y: y.to_u32_wrap(), width: item.p.width.to_u32_wrap(), height: item.p.height.to_u32_wrap() }) ?? [],
)

texture_of : List(Shelf) -> Texture.Spec
texture_of = |list| {
	role: Pixels,
	width: list.fold(0.U64, |w, s| w.max(s.width)),
	height: list.fold(0.U64, |h, s| h + s.height),
	levels: One,
	fill: 0,
	parts: spots(list).map(|{ item, x, y }| { channels: 15, left: x, top: y, width: item.p.width, height: item.p.height, edge: 0, id: item.p.id, bytes: item.p.bytes }),
}

# Tests.

test_images : List(Atlas.Image)
test_images = [(3, 2), (5, 7), (8, 1), (1, 8), (4, 4), (2, 7), (6, 3), (8, 8), (1, 1)].map_with_index(|(width, height), i| { width, height, id: i.to_str(), bytes: [i.to_u8_wrap()] })

# Each image is in its page at its place, and no two overlap, in pages of 8 x 8 and in a large one.
expect [8.U64, 64].all(
	|page| {
		built = Atlas.pages(test_images, page, 3)
		in_page = |place, id| built.textures.get((place.sheet - 3).to_u64()).map_ok(|t| t.parts.any(|p| p.id == id and (p.left, p.top, p.width, p.height) == (place.x.to_u64(), place.y.to_u64(), place.width.to_u64(), place.height.to_u64()))) ?? Bool.False
		apart = |a, b| a.left + a.width <= b.left or b.left + b.width <= a.left or a.top + a.height <= b.top or b.top + b.height <= a.top
		built.places.map2(test_images, |place, i| in_page(place, i.id) and (place.width.to_u64(), place.height.to_u64()) == (i.width, i.height)).all(|ok| ok)
			and built.textures.all(|t| t.width <= page and t.height <= page and t.parts.all(|p| p.left + p.width <= t.width and p.top + p.height <= t.height and t.parts.all(|q| p.id == q.id or apart(p, q))))
			and built.textures.fold(0.U64, |n, t| n + t.parts.len()) == test_images.len()
	},
)

expect Atlas.pages([], 64, 0) == { textures: [], places: [] }

expect {
	{ textures, .. } = Atlas.pages(test_images, 64, 0)
	done = Atlas.finish(textures, [[0, 0, 0, 0, 5, 6]], Files.new(1))?
	Atlas.finish(textures, [[3, 0, 0, 0]], Files.new(1)).map_ok(|_| {}) == Err(Damaged(textures.first()?.parts.get(3)?.id))
		and done.files.bytes() == [5, 6, 0, 0] and done.sheets.map(|s| (s.layers, s.variants.map(|v| (v.format, v.levels)))) == [(1, [(Pixels, 1)])]
}
