import assets.Pack
import Files
import Png exposing [Pixels]

## The images of a pack for sprites, side by side in sheets of their own. A sheet is not larger
## than a page of the `Book` of `text`, has one level and is cut to its images.
Atlas :: [].{

	## Put the images into sheets, whose numbers start at `first`. The places come in the order of
	## `images`, whose sides are not longer than `page`.
	build : List(Pixels), U64, U32, Files -> { files : Files, sheets : List(Pack.Sheet), places : List(Pack.Image) }
	build = |images, page, first, files| {
		order = images
			.map_with_index(|p, i| { i, p })
			.sort_with(|a, b| if (a.p.height > b.p.height) Before else if (a.p.height < b.p.height) After else if (a.p.width > b.p.width) Before else if (a.p.width < b.p.width) After else if (a.i < b.i) Before else After)
		pages = shelves(order, page, width_for(images, page))
		var $files = files
		var $sheets = []
		var $places = images.map(|_| { sheet: 0, layer: 0, x: 0, y: 0, width: 0, height: 0 })
		for list in pages {
			width = list.fold(0.U64, |w, s| w.max(s.width))
			height = list.fold(0.U64, |h, s| h + s.height)
			number = first + $sheets.len().to_u32_wrap()
			(next, section) = $files.picture(Png.encode({ width, height, rgba: drawn(list, width) }), 4 * width * height)
			$files = next
			$sheets = $sheets.append({ width: width.to_u32_wrap(), height: height.to_u32_wrap(), layers: 1, variants: [{ variant: Plain, format: Rgba8Srgb, levels: 1, layers: [section] }] })
			$places = placed($places, list, number)
		}
		{ files: $files, sheets: $sheets, places: $places }
	}
}

Item : { i : U64, p : Pixels }

# Images side by side. The first one is the highest.
Shelf : { items : List(Item), width : U64, height : U64 }

# A width that makes a page about as wide as high.
width_for : List(Pixels), U64 -> U64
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

placed : List(Pack.Image), List(Shelf), U32 -> List(Pack.Image)
placed = |before, list, sheet| list.fold(
	(before, 0.U64),
	|(places, y), shelf| {
		(out, _) = shelf.items.fold(
			(places, 0.U64),
			|(l, x), { i, p }| (
				l.set(i, { sheet, layer: 0, x: x.to_u32_wrap(), y: y.to_u32_wrap(), width: p.width.to_u32_wrap(), height: p.height.to_u32_wrap() }) ?? [],
				x + p.width,
			),
		)
		(out, y + shelf.height)
	},
).0

drawn : List(Shelf), U64 -> List(U8)
drawn = |list, width| {
	zeros = List.repeat(0.U8, 4 * width)
	var $out = List.with_capacity(4 * width * list.fold(0.U64, |h, s| h + s.height))
	for shelf in list {
		var $y = 0.U64
		while $y < shelf.height {
			for { p, i: _ } in shelf.items {
				row = 4 * p.width
				$out = if ($y < p.height) $out.append_sublist(p.rgba, { start: $y * row, len: row }) else $out.append_sublist(zeros, { start: 0, len: row })
			}
			$out = $out.append_sublist(zeros, { start: 0, len: 4 * (width - shelf.width) })
			$y = $y + 1
		}
	}
	$out
}

# Tests.

one_colour : U64, U64, U8 -> Pixels
one_colour = |width, height, c| { width, height, rgba: List.repeat(c, 4 * width * height) }

test_images : List(Pixels)
test_images = [(3, 2), (5, 7), (8, 1), (1, 8), (4, 4), (2, 7), (6, 3), (8, 8), (1, 1)].map_with_index(|(w, h), i| one_colour(w, h, i.to_u8_wrap() + 1))

# The pixels at the place of each image are its own, in pages of 8 x 8 and in a large one.
expect [8.U64, 64].all(
	|page| {
		built = Atlas.build(test_images, page, 3, Files.new(0))
		sheets = built.sheets.keep_oks(
			|s| {
				at = s.variants.first()?.layers.first()?
				Png.decode(built.files.bytes().sublist({ start: at.at, len: at.len })).map_err(|_| ListWasEmpty)
			},
		)
		built.sheets.all(|s| s.width.to_u64() <= page and s.height.to_u64() <= page)
			and sheets.len() == built.sheets.len()
			and built.places.map2(test_images, |place, p| (place, p)).all(
				|(place, p)| match sheets.get((place.sheet - 3).to_u64()) {
					Err(_) => Bool.False
					Ok(sheet) => (place.width.to_u64(), place.height.to_u64()) == (p.width, p.height) and p.rgba == List.repeat(0.U64, p.height).map_with_index(|_, y| sheet.rgba.sublist({ start: 4 * ((place.y.to_u64() + y) * sheet.width + place.x.to_u64()), len: 4 * p.width })).join()
				},
			)
	},
)

expect Atlas.build([], 64, 0, Files.new(0)).sheets.is_empty()
