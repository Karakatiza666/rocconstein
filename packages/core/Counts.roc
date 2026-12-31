## The two steps over the list of counts of a counting sort, for `Near` and `Bounded`.
Counts :: [].{

	## `counts` with 0 in each place. `map` writes into the memory of the list, and the compiler
	## makes vector code of it. A loop with `set` takes 30 times as long.
	zeroed : List(U32) -> List(U32)
	zeroed = |counts| counts.map(|_| 0)

	## Each number plus all numbers before it.
	sums : List(U32) -> List(U32)
	sums = |counts| {
		var $counts = counts
		var $sum = 0.U32
		var $i = 0.U64
		while $i < $counts.len() {
			sum = $sum + ($counts.get($i) ?? 0)
			$counts = $counts.update($i, |_| sum) ?? []
			$sum = sum
			$i = $i + 1
		}
		$counts
	}
}

# ------------------------------------------------------------ tests

expect Counts.zeroed([3, 1, 2]) == [0, 0, 0] and Counts.zeroed([]) == []
expect Counts.sums([1, 0, 2, 5]) == [1, 1, 3, 8] and Counts.sums([]) == []
