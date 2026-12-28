## A packer of rectangles into square layers, in rows from the top. It keeps 1 texel between
## two rectangles.
Shelf :: { side : U32, layer : U32, x : U32, y : U32, row : U32, used : Bool }.{

	new : U32 -> Shelf
	new = |side| { side, layer: 0, x: 0, y: 0, row: 0, used: False }

	## `Full` for a rectangle that is larger than a layer.
	put : Shelf, { width : U32, height : U32 } -> Try((Shelf, { layer : U32, x : U32, y : U32 }), [Full])
	put = |s, r|
		if r.width > s.side or r.height > s.side {
			Err(Full)
		} else if s.x + r.width <= s.side and s.y + r.height <= s.side {
			Ok(({ ..s, x: s.x + r.width + 1, row: s.row.max(r.height), used: True }, { layer: s.layer, x: s.x, y: s.y }))
		} else if s.y + s.row + 1 + r.height <= s.side {
			Shelf.put({ ..s, x: 0, y: s.y + s.row + 1, row: 0 }, r)
		} else {
			Shelf.put({ ..s, layer: s.layer + 1, x: 0, y: 0, row: 0 }, r)
		}

	layers : Shelf -> U32
	layers = |s| if (s.used) s.layer + 1 else 0
}

# The places of rectangles, one after another, in layers of 10 x 10.
places : List((U32, U32)) -> List((U32, U32, U32))
places = |sizes|
	sizes.fold(
		(Shelf.new(10), []),
		|(s, out), (width, height)|
			match s.put({ width, height }) {
				Ok((s2, at)) => (s2, out.append((at.layer, at.x, at.y)))
				Err(Full) => (s, out.append((99, 0, 0)))
			},
	).1

# A row, the next row under the highest of the last one, the next layer, and a full layer.
expect places([(4, 3), (5, 2), (4, 6), (6, 1), (10, 10), (11, 1), (1, 11), (1, 1)]) == [(0, 0, 0), (0, 5, 0), (0, 0, 4), (1, 0, 0), (2, 0, 0), (99, 0, 0), (99, 0, 0), (3, 0, 0)]

expect Shelf.new(4).layers() == 0

expect match Shelf.new(4).put({ width: 1, height: 1 }) {
	Ok((s, _)) => s.layers() == 1
	Err(_) => False
}
