import Exact

## Which boxes lie near a place, by an index of square cells. It does not change after `of`.
Near :: { cell : I64, across : I64, first : List(U32), items : List(U32), boxes : List({ x0 : I64, z0 : I64, x1 : I64, z1 : I64 }) }.{
	Span : { x0 : I64, z0 : I64, x1 : I64, z1 : I64 }

	of : I64, List(Near.Span) -> Near
	of = |width, boxes| {
		cell = (128.I64).max(width // 512 + 1)
		across = width // cell + 1
		size = { cell, across }
		# How many in each cell, then where each cell ends, then the items from the end of each cell.
		var $first = List.repeat(0.U32, (across * across).to_u64_wrap() + 1)
		var $b = 0.U64
		while $b < boxes.len() {
			r = cells(size, boxes.get($b) ?? empty)
			var $z = r.z0
			while $z <= r.z1 {
				var $x = r.x0
				while $x <= r.x1 {
					i = ($z * across + $x).to_u64_wrap()
					n = $first.get(i) ?? 0
					$first = $first.set(i, n + 1) ?? []
					$x = $x + 1
				}
				$z = $z + 1
			}
			$b = $b + 1
		}
		var $sum = 0.U32
		var $i = 0.U64
		while $i < $first.len() {
			$sum = $sum + ($first.get($i) ?? 0)
			$first = $first.set($i, $sum) ?? []
			$i = $i + 1
		}
		var $items = List.repeat(0.U32, $sum.to_u64())
		while $b > 0 {
			$b = $b - 1
			r = cells(size, boxes.get($b) ?? empty)
			var $z = r.z0
			while $z <= r.z1 {
				var $x = r.x0
				while $x <= r.x1 {
					i = ($z * across + $x).to_u64_wrap()
					n = ($first.get(i) ?? 1) - 1
					$first = $first.set(i, n) ?? []
					$items = $items.set(n.to_u64(), $b.to_u32_wrap()) ?? []
					$x = $x + 1
				}
				$z = $z + 1
			}
		}
		{ cell, across, first: $first, items: $items, boxes }
	}

	## Append the number of each box that meets `box`, each once.
	add_to : Near, List(U32), Near.Span -> List(U32)
	add_to = |{ cell, across, first, items, boxes }, list, box| {
		size = { cell, across }
		q = cells(size, box)
		var $list = list
		var $z = q.z0
		while $z <= q.z1 {
			var $x = q.x0
			while $x <= q.x1 {
				i = ($z * across + $x).to_u64_wrap()
				end = first.get(i + 1) ?? 0
				var $n = first.get(i) ?? 0
				while $n < end {
					item = items.get($n.to_u64()) ?? 0
					other = boxes.get(item.to_u64()) ?? empty
					if Near.meet(box, other) {
						# A box in several cells counts in the first one that both share.
						r = cells(size, other)
						if $x == r.x0.max(q.x0) and $z == r.z0.max(q.z0) {
							$list = $list.append(item)
						}
					}
					$n = $n + 1
				}
				$x = $x + 1
			}
			$z = $z + 1
		}
		$list
	}

	meet : Near.Span, Near.Span -> Bool
	meet = |a, b| a.x0 <= b.x1 and b.x0 <= a.x1 and a.z0 <= b.z1 and b.z0 <= a.z1

	## The box around two points, wider by `more` on each side.
	around : Exact.Point, Exact.Point, I64 -> Near.Span
	around = |a, b, more| { x0: a.x.min(b.x) - more, z0: a.z.min(b.z) - more, x1: a.x.max(b.x) + more, z1: a.z.max(b.z) + more }
}

empty : Near.Span
empty = { x0: 0, z0: 0, x1: 0, z1: 0 }

# The cells that a box covers. A box outside of the map counts in the cells at the border.
cells : { cell : I64, across : I64 }, Near.Span -> Near.Span
cells = |{ cell, across }, b| {
	place = |v| (v // cell).max(0).min(across - 1)
	{ x0: place(b.x0), z0: place(b.z0), x1: place(b.x1), z1: place(b.z1) }
}
