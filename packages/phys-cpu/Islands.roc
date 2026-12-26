## Islands of the CPU world: the awake dynamic bodies joined by their solver points with
## another awake dynamic body (static, kinematic and character bodies join no island). Built
## again each step by union and find on slots; the root of an island is its lowest slot. The
## solver walks the points island by island (`order`), and an island sleeps as one (`low`).
## The lists are kept, so a step makes no allocation after warm-up.

Islands :: [].{

	## `parent`: by slot, the union and find forest (a slot that is in no island is its own
	## parent). `low`: by root slot, the least `still` of the island. `order`: the points by
	## island (islands by root, points in their order). `counts`: work list of `order`.
	## `roots`: work list, the root of each point.
	Work : { parent : List(U32), low : List(U32), order : List(U32), counts : List(U32), roots : List(U32) }

	empty : Islands.Work
	empty = { parent: [], low: [], order: [], counts: [], roots: [] }

	## A forest of `cap` slots, each its own root.
	reset : Islands.Work, U64 -> Islands.Work
	reset = |work, cap| {
		{ parent: parent0, low, order, counts, roots } = work
		var $parent = parent0.clear()
		var $i = 0.U64
		while $i < cap {
			$parent = $parent.append($i.to_u32_wrap())
			$i = $i + 1
		}
		{ parent: $parent, low, order, counts, roots }
	}

	## The root of slot x, with path halving.
	find : List(U32), U32 -> (List(U32), U32)
	find = |parent, x| {
		var $parent = parent
		var $x = x
		var $more = True
		while $more {
			up = $parent.get($x.to_u64()) ?? $x
			if up == $x {
				$more = False
			} else {
				top = $parent.get(up.to_u64()) ?? up
				$parent = $parent.set($x.to_u64(), top) ?? []
				$x = top
			}
		}
		($parent, $x)
	}

	## Join the islands of a and b; the lower root stays the root.
	join : List(U32), U32, U32 -> List(U32)
	join = |parent, a, b| {
		(p1, ra) = Islands.find(parent, a)
		(p2, rb) = Islands.find(p1, b)
		if ra == rb {
			p2
		} else if ra < rb {
			p2.set(rb.to_u64(), ra) ?? []
		} else {
			p2.set(ra.to_u64(), rb) ?? []
		}
	}

	## The points in island order: point k goes to the island of root slot `roots[k]`;
	## islands by root, points of an island in their order (a counting sort).
	sort_points : Islands.Work, List(U32), U64 -> Islands.Work
	sort_points = |work, roots, cap| {
		{ parent, low, order: order0, counts: counts0, roots: _ } = work
		var $counts = counts0.clear()
		var $i = 0.U64
		while $i <= cap {
			$counts = $counts.append(0)
			$i = $i + 1
		}
		for r in roots {
			k = r.to_u64() + 1
			$counts = $counts.set(k, ($counts.get(k) ?? 0) + 1) ?? []
		}
		$i = 1
		while $i <= cap {
			$counts = $counts.set($i, ($counts.get($i) ?? 0) + ($counts.get($i - 1) ?? 0)) ?? []
			$i = $i + 1
		}
		order1 = order0.clear()
		var $order = if (order1.capacity() >= roots.capacity()) order1 else order1.reserve(roots.capacity())
		for _ in roots {
			$order = $order.append(0)
		}
		var $k = 0.U32
		for r in roots {
			at = $counts.get(r.to_u64()) ?? 0
			$order = $order.set(at.to_u64(), $k) ?? []
			$counts = $counts.set(r.to_u64(), at + 1) ?? []
			$k = $k + 1
		}
		{ parent, low, order: $order, counts: $counts, roots }
	}
}

# Tests.

# Roots are the lowest slot of each island; a slot alone is its own root.
expect {
	w = Islands.reset(Islands.empty, 8)
	p = Islands.join(Islands.join(Islands.join(w.parent, 5, 3), 3, 6), 7, 1)
	roots = [0, 1, 2, 3, 4, 5, 6, 7].map(|s| Islands.find(p, s).1)
	roots == [0, 1, 2, 3, 4, 3, 3, 1]
}

# Points go island by island, in their order inside an island.
expect {
	w = Islands.reset(Islands.empty, 8)
	sorted = Islands.sort_points(w, [3, 1, 3, 0, 1], 8)
	sorted.order == [3, 1, 4, 0, 2]
}
