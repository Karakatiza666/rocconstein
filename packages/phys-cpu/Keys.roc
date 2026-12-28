## A sort of U64 keys with no allocation after warm-up: LSD radix, 8 bits a pass. A pass
## whose digit is the same in every key is left out. The caller keeps the work lists.
Keys :: [].{

	## The list with room for n items. It allocates only when the list has less room; callers
	## give a room from the capacity of the world, so that a later step with more items does
	## not grow the list (a turn of the browser checks makes at most 2 allocations).
	room : List(a), U64 -> List(a)
	room = |list, n| if (list.capacity() >= n) list else list.reserve(n - list.len())

	## The list with item `i` set to x. Past the end: no items, so callers check the bounds. With
	## `--opt=size` this is a call, which keeps the code small. The loops over all bodies and
	## points use `set` instead, because the calls made a step 3 % slower.
	put : List(a), U64, a -> List(a)
	put = |list, i, x| list.set(i, x) ?? []

	## `n` items `x`, in the list (no allocation when it has room for them).
	fill : List(a), a, U64 -> List(a)
	fill = |list, x, n| {
		var $l = Keys.room(list.clear(), n)
		while $l.len() < n {
			$l = $l.append(x)
		}
		$l
	}

	## (`keys` sorted ascending, the scratch list, the count list). The two lists change
	## places in the passes, so the scratch list gets the room of `keys`.
	sort : List(U64), List(U64), List(U64) -> (List(U64), List(U64), List(U64))
	sort = |keys, scratch0, counts0| {
		# The rooms come first, also for a short list: so the first long list of a later step
		# grows nothing.
		scratch = Keys.room(scratch0, keys.capacity())
		counts = Keys.room(counts0, 256)
		n = keys.len()
		if n < 2 {
			return (keys, scratch, counts)
		}
		if n <= 32 {
			return (insertion(keys), scratch, counts)
		}
		var $src = keys
		var $dst = scratch.clear()
		var $i = 0.U64
		while $i < n {
			$dst = $dst.append(0)
			$i = $i + 1
		}
		var $counts = counts.clear()
		$i = 0
		while $i < 256 {
			$counts = $counts.append(0)
			$i = $i + 1
		}
		var $shift = 0.U8
		while $shift < 64 {
			$i = 0
			while $i < 256 {
				$counts = $counts.set($i, 0) ?? []
				$i = $i + 1
			}
			$i = 0
			while $i < n {
				d = digit($src.get($i) ?? 0, $shift)
				$counts = $counts.set(d, ($counts.get(d) ?? 0) + 1) ?? []
				$i = $i + 1
			}
			first = digit($src.get(0) ?? 0, $shift)
			if ($counts.get(first) ?? 0) != n {
				var $sum = 0.U64
				$i = 0
				while $i < 256 {
					c = $counts.get($i) ?? 0
					$counts = $counts.set($i, $sum) ?? []
					$sum = $sum + c
					$i = $i + 1
				}
				$i = 0
				while $i < n {
					k = $src.get($i) ?? 0
					d = digit(k, $shift)
					at = $counts.get(d) ?? 0
					$dst = $dst.set(at, k) ?? []
					$counts = $counts.set(d, at + 1) ?? []
					$i = $i + 1
				}
				t = $src
				$src = $dst
				$dst = t
			}
			$shift = $shift + 8
		}
		($src, $dst, $counts)
	}
}

## In place; for short lists.
insertion : List(U64) -> List(U64)
insertion = |keys| {
	var $list = keys
	var $i = 1.U64
	while $i < $list.len() {
		e = $list.get($i) ?? 0
		var $j = $i
		var $moving = True
		while $moving and $j > 0 {
			prev = $list.get($j - 1) ?? 0
			if e < prev {
				$list = $list.set($j, prev) ?? []
				$j = $j - 1
			} else {
				$moving = False
			}
		}
		if $j != $i {
			$list = $list.set($j, e) ?? []
		}
		$i = $i + 1
	}
	$list
}

digit : U64, U8 -> U64
digit = |k, shift| k.shr_zf_wrap(shift).bitwise_and(255)

# Tests.

## A small generator of keys (xorshift).
keys_of : U64, U64 -> List(U64)
keys_of = |n, seed| {
	var $x = seed
	var $out = []
	var $i = 0.U64
	while $i < n {
		$x = $x.bitwise_xor($x.shl_wrap(13))
		$x = $x.bitwise_xor($x.shr_zf_wrap(7))
		$x = $x.bitwise_xor($x.shl_wrap(17))
		$out = $out.append(if ($i % 3 == 0) $x.bitwise_and(0xFFFF) else $x)
		$i = $i + 1
	}
	$out
}

by_value : U64, U64 -> [Before, Same, After]
by_value = |a, b| if (a < b) Before else if (a > b) After else Same

# The radix sort equals a sort by value, also with equal keys and small keys.
expect {
	ks = keys_of(500, 88172645463325252)
	(got, _, _) = Keys.sort(ks.concat(ks.take_first(40)), [], [])
	got == ks.concat(ks.take_first(40)).sort_with(by_value)
}
expect Keys.sort([], [], []).0 == [] and Keys.sort([5], [], []).0 == [5]
expect Keys.sort([3, 1, 2, 1], [9, 9], []).0 == [1, 1, 2, 3]
expect {
	ks = keys_of(30, 99)
	Keys.sort(ks, [], []).0 == ks.sort_with(by_value)
}
