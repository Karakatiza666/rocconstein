## Spatial queries of the CPU world: a uniform hashed grid for moving bodies and a bounding
## volume tree for static bodies. A query appends the slots whose stored bounds may touch a
## box, with repeats and some that do not touch: the caller sorts the slots, drops repeats
## and runs its own exact test in slot order. So a query gives the results of a scan of all
## slots, in the same order. Both structures are rebuilt in lists that they keep, so a build
## makes no allocation after warm-up.
import math.Vec3
import Keys

Broad :: [].{

	## `size`: the cell edge, a power of two. `counts`: the start of each bucket, then the
	## entry count; `cells`: the slots by bucket. A body that spans more than `span` cells on
	## an axis is in `big`. `ok`: the grid holds the bounds of now.
	Grid : { size : F32, mask : U64, counts : List(U32), cells : List(U32), big : List(U32), ok : Bool }

	## A node of the tree: a leaf has `count` slots from `start` of `leaves`; an inner node has
	## the children `left` and `right`.
	Node : { lo : Vec3.Vec3, hi : Vec3.Vec3, left : U32, right : U32, start : U32, count : U32 }

	## The root is the last node.
	Tree : { nodes : List(Broad.Node), leaves : List(U32), keys : List(U64), radix : List(U64), counts : List(U64) }

	## The slots that a query found (sorted, with repeats) and the work lists of the query.
	Near : { found : List(U64), radix : List(U64), counts : List(U64), stack : List(U32) }

	none_found : U64
	none_found = 0xFFFFFFFFFFFFFFFF

	## The slots that may touch lo..hi, sorted with repeats: from `grid`, from `tree` when
	## `statics`, and `extra`. `False`: the grid does not hold the box (or is not of now), so the
	## caller scans the live slots.
	gather : Broad.Near, Broad.Grid, Broad.Tree, Bool, List(U32), Vec3.Vec3, Vec3.Vec3 -> (Broad.Near, Bool)
	gather = |near, grid, tree, statics, extra, lo, hi| {
		{ found, radix, counts, stack } = near
		if !grid.ok {
			return ({ found, radix, counts, stack }, False)
		}
		(f1, ok) = Broad.query(grid, lo, hi, found.clear())
		if !ok {
			return ({ found: f1, radix, counts, stack }, False)
		}
		(stack2, f2) =
			if statics {
				Broad.query_tree(tree, stack, lo, hi, f1)
			} else {
				(stack, f1)
			}
		var $f = f2
		for s in extra {
			$f = $f.append(s.to_u64())
		}
		(sorted_found, radix2, counts2) = Keys.sort($f, radix, counts)
		({ found: sorted_found, radix: radix2, counts: counts2, stack: stack2 }, True)
	}

	touch : Vec3.Vec3, Vec3.Vec3, Vec3.Vec3, Vec3.Vec3 -> Bool
	touch = |lo_a, hi_a, lo_b, hi_b| touches(lo_a, hi_a, lo_b, hi_b)

	## The room of the cell list and of query results, a slot of the world.
	cells_room : U64
	cells_room = 8

	empty_grid : Broad.Grid
	empty_grid = { size: 1.0, mask: 0, counts: [], cells: [], big: [], ok: False }

	empty_tree : Broad.Tree
	empty_tree = { nodes: [], leaves: [], keys: [], radix: [], counts: [] }

	## The grid of `slots` (in ascending order) with their bounds `lo`, `hi` (by slot), each
	## grown by `grow`.
	build : Broad.Grid, List(U32), List(Vec3.Vec3), List(Vec3.Vec3), F32 -> Broad.Grid
	build = |grid, slots, lo, hi, grow| {
		{ size: _, mask: _, counts: counts0, cells: cells0, big: big0, ok: _ } = grid
		n = slots.len()
		var $sum = 0.0
		for s in slots {
			i = s.to_u64()
			e = Vec3.sub(hi.get(i) ?? Vec3.zero, lo.get(i) ?? Vec3.zero)
			$sum = $sum + e.x.max(e.y).max(e.z) + 2.0 * grow
		}
		size = power_at_least(if (n == 0) 1.0 else $sum / n.to_f32())
		var $buckets = 64.U64
		while $buckets < 2 * n {
			$buckets = $buckets * 2
		}
		mask = $buckets - 1
		# Room for the buckets of a grid of every slot (`lo` has a row for each slot) and for
		# every slot in `big`, so that more bodies later do not grow the lists.
		var $most = 64.U64
		while $most < 2 * lo.len() {
			$most = $most * 2
		}
		var $counts = Keys.room(counts0.clear(), $most + 1)
		var $b = 0.U64
		while $b <= $buckets {
			$counts = $counts.append(0)
			$b = $b + 1
		}
		var $big = Keys.room(big0.clear(), lo.len())
		var $total = 0.U32
		for s in slots {
			match cells_of(size, lo, hi, s, grow) {
				Ok(r) => {
					var $z = r.z0
					while $z <= r.z1 {
						var $y = r.y0
						while $y <= r.y1 {
							var $x = r.x0
							while $x <= r.x1 {
								k = bucket($x, $y, $z, mask)
								$counts = $counts.set(k, ($counts.get(k) ?? 0) + 1) ?? []
								$total = $total + 1
								$x = $x + 1
							}
							$y = $y + 1
						}
						$z = $z + 1
					}
				}
				Err(_) => {
					$big = $big.append(s)
				}
			}
		}
		# The end of each bucket; the fill below counts each one down to its start.
		var $end = 0.U32
		$b = 0
		while $b < $buckets {
			$end = $end + ($counts.get($b) ?? 0)
			$counts = $counts.set($b, $end) ?? []
			$b = $b + 1
		}
		$counts = $counts.set($buckets, $total) ?? []
		# Room for `cells_room` cells a slot of the world, so that a later step with more bodies
		# or more cells does not grow the list. A room by the body count grew the list at each
		# new body (perf-010 W12: examples/pile).
		var $cells = Keys.room(cells0.clear(), Broad.cells_room * lo.len())
		var $e = 0.U32
		while $e < $total {
			$cells = $cells.append(0)
			$e = $e + 1
		}
		for s in slots {
			match cells_of(size, lo, hi, s, grow) {
				Ok(r) => {
					var $z = r.z0
					while $z <= r.z1 {
						var $y = r.y0
						while $y <= r.y1 {
							var $x = r.x0
							while $x <= r.x1 {
								k = bucket($x, $y, $z, mask)
								at = ($counts.get(k) ?? 1) - 1
								$counts = $counts.set(k, at) ?? []
								$cells = $cells.set(at.to_u64(), s) ?? []
								$x = $x + 1
							}
							$y = $y + 1
						}
						$z = $z + 1
					}
				}
				Err(_) => {}
			}
		}
		{ size, mask, counts: $counts, cells: $cells, big: $big, ok: True }
	}

	## Append the slots of the grid whose bounds may touch lo..hi. `False` (and `out` as it
	## was) when the box spans more than `wide` cells: then the caller scans.
	query : Broad.Grid, Vec3.Vec3, Vec3.Vec3, List(U64) -> (List(U64), Bool)
	query = |grid, lo, hi, out| {
		match range_of(grid.size, lo, hi) {
			Err(_) => (out, False)
			Ok(r) => {
				cells = (r.x1 - r.x0 + 1).to_i64() * (r.y1 - r.y0 + 1).to_i64() * (r.z1 - r.z0 + 1).to_i64()
				if cells > wide {
					return (out, False)
				}
				var $out = out
				var $z = r.z0
				while $z <= r.z1 {
					var $y = r.y0
					while $y <= r.y1 {
						var $x = r.x0
						while $x <= r.x1 {
							k = bucket($x, $y, $z, grid.mask)
							var $at = (grid.counts.get(k) ?? 0).to_u64()
							stop = (grid.counts.get(k + 1) ?? 0).to_u64()
							while $at < stop {
								$out = $out.append((grid.cells.get($at) ?? 0).to_u64())
								$at = $at + 1
							}
							$x = $x + 1
						}
						$y = $y + 1
					}
					$z = $z + 1
				}
				for s in grid.big {
					$out = $out.append(s.to_u64())
				}
				($out, True)
			}
		}
	}

	## Append the keys `a << 32 | b` (a below b) of the pairs of slots of the build whose
	## bounds (grown by `grow`, as in the build) touch: a pair comes from the bucket of the cell
	## of the low corner of the overlap of its bounds, so it comes once (twice or more only when
	## that cell's bucket holds the pair for other cells too). A big body pairs with each slot
	## of `slots` whose bounds touch its bounds. The caller sorts the keys and drops repeats.
	pairs : Broad.Grid, List(U32), List(Vec3.Vec3), List(Vec3.Vec3), F32, List(U64) -> List(U64)
	pairs = |grid, slots, lo, hi, grow, out| {
		var $out = out
		buckets = grid.mask + 1
		g = { x: grow, y: grow, z: grow }
		if grid.counts.len().to_u64() > buckets {
			var $b = 0.U64
			while $b < buckets {
				start = (grid.counts.get($b) ?? 0).to_u64()
				stop = (grid.counts.get($b + 1) ?? 0).to_u64()
				var $i = start
				while $i < stop {
					a = grid.cells.get($i) ?? 0
					lo_a = Vec3.sub(lo.get(a.to_u64()) ?? Vec3.zero, g)
					hi_a = Vec3.add(hi.get(a.to_u64()) ?? Vec3.zero, g)
					var $j = $i + 1
					while $j < stop {
						c = grid.cells.get($j) ?? 0
						if a != c {
							lo_c = Vec3.sub(lo.get(c.to_u64()) ?? Vec3.zero, g)
							hi_c = Vec3.add(hi.get(c.to_u64()) ?? Vec3.zero, g)
							if touches(lo_a, hi_a, lo_c, hi_c) {
								corner = high(lo_a, lo_c)
								home =
									match (cell(corner.x, grid.size), cell(corner.y, grid.size), cell(corner.z, grid.size)) {
										(Ok(x), Ok(y), Ok(z)) => bucket(x, y, z, grid.mask)
										_ => $b
									}
								if home == $b {
									$out = $out.append(Broad.key(a, c))
								}
							}
						}
						$j = $j + 1
					}
					$i = $i + 1
				}
				$b = $b + 1
			}
		}
		for s in grid.big {
			lo_s = Vec3.sub(lo.get(s.to_u64()) ?? Vec3.zero, g)
			hi_s = Vec3.add(hi.get(s.to_u64()) ?? Vec3.zero, g)
			for t in slots {
				if t != s and touches(lo_s, hi_s, Vec3.sub(lo.get(t.to_u64()) ?? Vec3.zero, g), Vec3.add(hi.get(t.to_u64()) ?? Vec3.zero, g)) {
					$out = $out.append(Broad.key(s, t))
				}
			}
		}
		$out
	}

	## The key of a pair: the lower slot in the high 32 bits.
	key : U32, U32 -> U64
	key = |a, b| if (a < b) a.to_u64().shl_wrap(32).bitwise_or(b.to_u64()) else b.to_u64().shl_wrap(32).bitwise_or(a.to_u64())

	## The tree of `slots` (ascending) with the bounds `lo`, `hi` (by position in `slots`).
	## Leaves of at most 4 slots in the order of the Morton code of their centres (then slot);
	## each level above joins two neighbours.
	build_tree : Broad.Tree, List(U32), List(Vec3.Vec3), List(Vec3.Vec3) -> Broad.Tree
	build_tree = |tree, slots, lo, hi| {
		{ nodes: nodes0, leaves: leaves0, keys: keys0, radix, counts } = tree
		n = slots.len()
		if n == 0 {
			return { nodes: nodes0.clear(), leaves: leaves0.clear(), keys: keys0, radix, counts }
		}
		var $clo = { x: F32.infinity, y: F32.infinity, z: F32.infinity }
		var $chi = { x: -F32.infinity, y: -F32.infinity, z: -F32.infinity }
		var $i = 0.U64
		while $i < n {
			c = centre(lo.get($i) ?? Vec3.zero, hi.get($i) ?? Vec3.zero)
			$clo = low($clo, c)
			$chi = high($chi, c)
			$i = $i + 1
		}
		var $keys = keys0.clear()
		$i = 0
		while $i < n {
			c = centre(lo.get($i) ?? Vec3.zero, hi.get($i) ?? Vec3.zero)
			code = morton(quantum(c.x, $clo.x, $chi.x), quantum(c.y, $clo.y, $chi.y), quantum(c.z, $clo.z, $chi.z))
			$keys = $keys.append(code.shl_wrap(32).bitwise_or($i))
			$i = $i + 1
		}
		(sorted, radix2, counts2) = Keys.sort($keys, radix, counts)
		var $leaves = leaves0.clear()
		var $nodes = nodes0.clear()
		$i = 0
		while $i < n {
			var $lo = { x: F32.infinity, y: F32.infinity, z: F32.infinity }
			var $hi = { x: -F32.infinity, y: -F32.infinity, z: -F32.infinity }
			start = $i
			var $k = 0.U64
			while $k < 4 and $i < n {
				at = (sorted.get($i) ?? 0).bitwise_and(0xFFFFFFFF)
				$lo = low($lo, lo.get(at) ?? Vec3.zero)
				$hi = high($hi, hi.get(at) ?? Vec3.zero)
				$leaves = $leaves.append(slots.get(at) ?? 0)
				$i = $i + 1
				$k = $k + 1
			}
			$nodes = $nodes.append({ lo: $lo, hi: $hi, left: 0, right: 0, start: start.to_u32_wrap(), count: ($i - start).to_u32_wrap() })
		}
		var $from = 0.U64
		var $to = $nodes.len()
		while $to - $from > 1 {
			var $j = $from
			while $j < $to {
				a = $nodes.get($j) ?? no_node
				if $j + 1 < $to {
					b = $nodes.get($j + 1) ?? no_node
					$nodes = $nodes.append({ lo: low(a.lo, b.lo), hi: high(a.hi, b.hi), left: $j.to_u32_wrap(), right: ($j + 1).to_u32_wrap(), start: 0, count: 0 })
				} else {
					$nodes = $nodes.append(a)
				}
				$j = $j + 2
			}
			$from = $to
			$to = $nodes.len()
		}
		{ nodes: $nodes, leaves: $leaves, keys: sorted, radix: radix2, counts: counts2 }
	}

	## Append the slots of the tree whose bounds touch lo..hi. `stack`: a work list.
	query_tree : Broad.Tree, List(U32), Vec3.Vec3, Vec3.Vec3, List(U64) -> (List(U32), List(U64))
	query_tree = |tree, stack0, lo, hi, out| {
		nodes = tree.nodes
		leaves = tree.leaves
		if nodes.is_empty() {
			return (stack0, out)
		}
		var $stack = stack0.clear().append((nodes.len() - 1).to_u32_wrap())
		var $top = 1.U64
		var $out = out
		while $top > 0 {
			$top = $top - 1
			node = nodes.get(($stack.get($top) ?? 0).to_u64()) ?? no_node
			if touches(node.lo, node.hi, lo, hi) {
				if node.count > 0 {
					var $k = node.start.to_u64()
					while $k < node.start.to_u64() + node.count.to_u64() {
						$out = $out.append((leaves.get($k) ?? 0).to_u64())
						$k = $k + 1
					}
				} else {
					$stack = put($stack, $top, node.left)
					$stack = put($stack, $top + 1, node.right)
					$top = $top + 2
				}
			}
		}
		($stack, $out)
	}
}

## The most cells that a grid query visits; a wider box is a scan.
wide : I64
wide = 512

## The most cells on an axis of a body in the grid; a wider body is in `big`.
span : I32
span = 8

Cells : { x0 : I32, x1 : I32, y0 : I32, y1 : I32, z0 : I32, z1 : I32 }

no_node : Broad.Node
no_node = { lo: Vec3.zero, hi: Vec3.zero, left: 0, right: 0, start: 0, count: 0 }

touches : Vec3.Vec3, Vec3.Vec3, Vec3.Vec3, Vec3.Vec3 -> Bool
touches = |lo_a, hi_a, lo_b, hi_b| lo_a.x <= hi_b.x and hi_a.x >= lo_b.x and lo_a.y <= hi_b.y and hi_a.y >= lo_b.y and lo_a.z <= hi_b.z and hi_a.z >= lo_b.z

low : Vec3.Vec3, Vec3.Vec3 -> Vec3.Vec3
low = |a, b| { x: a.x.min(b.x), y: a.y.min(b.y), z: a.z.min(b.z) }

high : Vec3.Vec3, Vec3.Vec3 -> Vec3.Vec3
high = |a, b| { x: a.x.max(b.x), y: a.y.max(b.y), z: a.z.max(b.z) }

centre : Vec3.Vec3, Vec3.Vec3 -> Vec3.Vec3
centre = |lo, hi| Vec3.scale(Vec3.add(lo, hi), 0.5)

## Set item k of a stack, or append it when k is its length.
put : List(U32), U64, U32 -> List(U32)
put = |stack, k, x| if (k < stack.len()) stack.set(k, x) ?? [] else stack.append(x)

## The smallest power of two at or above x (from 2^-16 to 2^30), by exact steps.
power_at_least : F32 -> F32
power_at_least = |x| {
	var $s = 1.0
	var $k = 0.U32
	while $s < x and $k < 30 {
		$s = $s * 2.0
		$k = $k + 1
	}
	$k = 0
	while $s * 0.5 >= x and $k < 16 {
		$s = $s * 0.5
		$k = $k + 1
	}
	$s
}

cell : F32, F32 -> Try(I32, [OutOfRange])
cell = |x, size| {
	c = (x / size).floor_to_i32_try()?
	if c > 1000000000 or c < -1000000000 {
		Err(OutOfRange)
	} else {
		Ok(c)
	}
}

## The cells of a box.
range_of : F32, Vec3.Vec3, Vec3.Vec3 -> Try(Cells, [OutOfRange])
range_of = |size, lo, hi| {
	x0 = cell(lo.x, size)?
	x1 = cell(hi.x, size)?
	y0 = cell(lo.y, size)?
	y1 = cell(hi.y, size)?
	z0 = cell(lo.z, size)?
	z1 = cell(hi.z, size)?
	Ok({ x0, x1, y0, y1, z0, z1 })
}

## The cells of body s with its bounds grown; `Err` for a big body.
cells_of : F32, List(Vec3.Vec3), List(Vec3.Vec3), U32, F32 -> Try(Cells, [Big])
cells_of = |size, lo, hi, s, grow| {
	i = s.to_u64()
	g = { x: grow, y: grow, z: grow }
	match range_of(size, Vec3.sub(lo.get(i) ?? Vec3.zero, g), Vec3.add(hi.get(i) ?? Vec3.zero, g)) {
		Ok(r) =>
			if r.x1 - r.x0 >= span or r.y1 - r.y0 >= span or r.z1 - r.z0 >= span {
				Err(Big)
			} else {
				Ok(r)
			}
		Err(_) => Err(Big)
	}
}

bucket : I32, I32, I32, U64 -> U64
bucket = |x, y, z, mask| {
	h = x.to_u32_wrap().times_wrap(73856093).bitwise_xor(y.to_u32_wrap().times_wrap(19349663)).bitwise_xor(z.to_u32_wrap().times_wrap(83492791))
	h.to_u64().bitwise_and(mask)
}

## A coordinate in 10 bits of the range lo..hi.
quantum : F32, F32, F32 -> U64
quantum = |x, lo, hi| {
	if hi <= lo {
		return 0
	}
	t = ((x - lo) / (hi - lo) * 1023.0).max(0.0).min(1023.0)
	(t.floor_to_u32_try() ?? 0).to_u64()
}

## The bits of x, y and z in turn (z highest), 30 bits.
morton : U64, U64, U64 -> U64
morton = |x, y, z| spread(x).bitwise_or(spread(y).shl_wrap(1)).bitwise_or(spread(z).shl_wrap(2))

spread : U64 -> U64
spread = |v| {
	var $out = 0.U64
	var $bit = 0.U8
	while $bit < 10 {
		if v.shr_zf_wrap($bit).bitwise_and(1) != 0 {
			$out = $out.bitwise_or(1.U64.shl_wrap(3 * $bit))
		}
		$bit = $bit + 1
	}
	$out
}

# Tests.

## Boxes of mixed sizes from a seed (xorshift).
boxes_of : U64, U64 -> (List(Vec3.Vec3), List(Vec3.Vec3))
boxes_of = |n, seed| {
	var $x = seed
	var $lo = []
	var $hi = []
	var $i = 0.U64
	while $i < n {
		var $f = []
		var $k = 0
		while $k < 4 {
			$x = $x.bitwise_xor($x.shl_wrap(13))
			$x = $x.bitwise_xor($x.shr_zf_wrap(7))
			$x = $x.bitwise_xor($x.shl_wrap(17))
			$f = $f.append($x.bitwise_and(0xFFFF).to_f32() / 65536.0)
			$k = $k + 1
		}
		at = { x: ($f.get(0) ?? 0.0) * 40.0 - 20.0, y: ($f.get(1) ?? 0.0) * 10.0, z: ($f.get(2) ?? 0.0) * 40.0 - 20.0 }
		r0 = ($f.get(3) ?? 0.0)
		r = if ($i % 17 == 0) r0 * 30.0 else r0 * 0.8 + 0.05
		$lo = $lo.append(Vec3.sub(at, { x: r, y: r, z: r }))
		$hi = $hi.append(Vec3.add(at, { x: r, y: r, z: r }))
		$i = $i + 1
	}
	($lo, $hi)
}

## The sorted slots of a list of keys, with no repeats.
unique : List(U64) -> List(U64)
unique = |keys| {
	sorted = Keys.sort(keys, [], []).0
	var $out = []
	for k in sorted {
		if $out.last() != Ok(k) {
			$out = $out.append(k)
		}
	}
	$out
}

## The slots whose bounds touch lo..hi: the found ones that touch equal a scan.
exact : List(U64), List(Vec3.Vec3), List(Vec3.Vec3), Vec3.Vec3, Vec3.Vec3 -> List(U64)
exact = |found, lo, hi, qlo, qhi| unique(found).keep_if(|i| touches(lo.get(i) ?? Vec3.zero, hi.get(i) ?? Vec3.zero, qlo, qhi))

scan : List(Vec3.Vec3), List(Vec3.Vec3), Vec3.Vec3, Vec3.Vec3 -> List(U64)
scan = |lo, hi, qlo, qhi| List.repeat(0, lo.len()).map_with_index(|_, i| i).keep_if(|i| touches(lo.get(i) ?? Vec3.zero, hi.get(i) ?? Vec3.zero, qlo, qhi))

# Grid queries find every body that a scan finds, for 300 boxes of mixed sizes, a big one among them.
expect {
	(lo, hi) = boxes_of(300, 88172645463325252)
	slots = List.repeat(0, 300).map_with_index(|_, i| i.to_u32_wrap())
	grid = Broad.build(Broad.empty_grid, slots, lo, hi, 0.0)
	(qlo, qhi) = boxes_of(40, 1234567)
	checks = List.repeat(0, 40).map_with_index(|_, i| i).map(|k| {
		a = qlo.get(k) ?? Vec3.zero
		b = qhi.get(k) ?? Vec3.zero
		(found, ok) = Broad.query(grid, a, b, [])
		(ok, !ok or exact(found, lo, hi, a, b) == scan(lo, hi, a, b))
	})
	checks.all(|(_, same)| same) and checks.keep_if(|(ok, _)| ok).len() > 30 and !grid.big.is_empty()
}

# Tree queries equal a scan; one slot is not lost or repeated by the levels.
expect {
	(lo, hi) = boxes_of(123, 42)
	slots = List.repeat(0, 123).map_with_index(|_, i| i.to_u32_wrap())
	tree = Broad.build_tree(Broad.empty_tree, slots, lo, hi)
	(qlo, qhi) = boxes_of(30, 777)
	all = Broad.query_tree(tree, [], { x: -100.0, y: -100.0, z: -100.0 }, { x: 100.0, y: 100.0, z: 100.0 }, []).1
	all.len() == 123 and unique(all).len() == 123 and List.repeat(0, 30).map_with_index(|_, i| i).all(|k| {
		a = qlo.get(k) ?? Vec3.zero
		b = qhi.get(k) ?? Vec3.zero
		exact(Broad.query_tree(tree, [], a, b, []).1, lo, hi, a, b) == scan(lo, hi, a, b)
	})
}

expect power_at_least(0.3) == 0.5 and power_at_least(1.0) == 1.0 and power_at_least(5.0) == 8.0
expect Broad.build_tree(Broad.empty_tree, [], [], []).nodes == [] and Broad.query_tree(Broad.empty_tree, [], Vec3.zero, Vec3.zero, []).1 == []

# Grid pairs: every pair whose bounds touch is found, for 300 boxes with big ones, and only
# slots of the build.
expect {
	(lo, hi) = boxes_of(300, 88172645463325252)
	slots = List.repeat(0, 300).map_with_index(|_, i| i.to_u32_wrap()).keep_if(|s| s % 5 != 3)
	grid = Broad.build(Broad.empty_grid, slots, lo, hi, 0.0)
	raw = Broad.pairs(grid, slots, lo, hi, 0.0, [])
	found = unique(raw)
	var $want = []
	for a in slots {
		for b in slots {
			if a < b and touches(lo.get(a.to_u64()) ?? Vec3.zero, hi.get(a.to_u64()) ?? Vec3.zero, lo.get(b.to_u64()) ?? Vec3.zero, hi.get(b.to_u64()) ?? Vec3.zero) {
				$want = $want.append(Broad.key(a, b))
			}
		}
	}
	got = found.keep_if(|k| {
		a = k.shr_zf_wrap(32)
		b = k.bitwise_and(0xFFFFFFFF)
		touches(lo.get(a) ?? Vec3.zero, hi.get(a) ?? Vec3.zero, lo.get(b) ?? Vec3.zero, hi.get(b) ?? Vec3.zero)
	})
	got == $want and raw.len() < 2 * found.len() and !grid.big.is_empty() and found.all(|k| k.bitwise_and(0xFFFFFFFF) % 5 != 3 and k.shr_zf_wrap(32) % 5 != 3)
}

expect Broad.key(7, 3) == 0x300000007 and Broad.key(3, 7) == 0x300000007
expect Broad.pairs(Broad.empty_grid, [], [], [], 0.0, []) == []
