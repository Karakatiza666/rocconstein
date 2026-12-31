import stage.Stage

## A counting sort of the instances of a picture, for a renderer with one draw for each bucket. `Models`
## and `Troops` have it, with a bucket for each level of detail of each model. In the main picture each
## of these has `steps` buckets by distance, so its near instances come first.
##
## ```roc
## sorted = m.sort.sort(buckets, 4 * models, |i| first + 3 * i.to_u32_wrap())
## (stage1, room) = stage.room(4, |b| sorted.put(b))
## ```
##
## Bucket `b` then has the instances from `sorted.end_of(b - 1)` to `sorted.end_of(b)`. The lists of an
## earlier picture keep their memory.
Buckets :: {
	# After `sort`, the end of each bucket.
	ends : List(U32),
	order : List(U32),
	total : U64,
}.{
	## Room for `instances`. More of them make the lists grow.
	new : U64 -> Buckets
	new = |instances| { ends: [], order: List.with_capacity(instances), total: 0 }

	## The bucket of an instance that is not drawn.
	no_bucket : U32
	no_bucket = 0xFFFF_FFFF

	## The number of steps of distance of `step_of`.
	steps : U32
	steps = 32

	## The step of an instance by the square of its distance to the eye. Each step is about a fifth
	## longer than the one before it. The first one ends at 2.4 m and the last one starts at 440 m.
	step_of : F32 -> U32
	step_of = |distance2| distance2.to_bits().shr_zf_wrap(22).minus_saturated(258).min(31)

	## Sorts by bucket. The order in a bucket stays that of the list. `slot_of` gives the number that the
	## vertex shader gets for the instance at a place of the list. Each bucket must be below `total`.
	sort : Buckets, List(U32), U64, (U64 -> U32) -> Buckets
	sort = |{ ends, order, total: _ }, buckets, total, slot_of| {
		counts = if (ends.len() < total) List.repeat(0, total) else cleared(ends, 0, total)
		starts = starts_of(count_each(counts, buckets, 0), 0, total, 0)
		sorted = scatter(starts.ends, room_for(order, starts.sum.to_u64()), buckets, 0, slot_of)
		{ ends: sorted.ends, order: sorted.order, total }
	}

	## The number of drawn instances.
	count : Buckets -> U32
	count = |b| if (b.total == 0) 0 else b.end_of(b.total - 1)

	## The place behind the last instance of a bucket in the sorted list.
	end_of : Buckets, U64 -> U32
	end_of = |b, bucket| b.ends.get(bucket) ?? 0

	## Writes the slots of the drawn instances in their order.
	put : Buckets, Stage.Bytes -> Stage.Bytes
	put = |b, bytes| put_words(bytes, b.order, 0, b.count().to_u64())

	## Writes the first `n` numbers of a list.
	put_first : Stage.Bytes, List(U32), U64 -> Stage.Bytes
	put_first = |bytes, list, n| put_words(bytes, list, 0, n)
}

cleared : List(U32), U64, U64 -> List(U32)
cleared = |list, i, total| if (i == total) list else cleared(list.set(i, 0) ?? crash bad_bucket, i + 1, total)

count_each : List(U32), List(U32), U64 -> List(U32)
count_each = |counts, buckets, i|
	match buckets.get(i) {
		Err(_) => counts
		Ok(b) => count_each(if (b == Buckets.no_bucket) counts else counts.set(b.to_u64(), (counts.get(b.to_u64()) ?? 0) + 1) ?? crash bad_bucket, buckets, i + 1)
	}

starts_of : List(U32), U64, U64, U32 -> { ends : List(U32), sum : U32 }
starts_of = |counts, i, total, sum|
	if i == total {
		{ ends: counts, sum }
	} else {
		n = counts.get(i) ?? 0
		starts_of(counts.set(i, sum) ?? crash bad_bucket, i + 1, total, sum + n)
	}

# The start of a bucket moves behind each instance that goes into it, so at last it is the end.
scatter : List(U32), List(U32), List(U32), U64, (U64 -> U32) -> { ends : List(U32), order : List(U32) }
scatter = |ends, order, buckets, i, slot_of|
	match buckets.get(i) {
		Err(_) => { ends, order }
		Ok(b) =>
			if b == Buckets.no_bucket {
				scatter(ends, order, buckets, i + 1, slot_of)
			} else {
				at = ends.get(b.to_u64()) ?? 0
				scatter(ends.set(b.to_u64(), at + 1) ?? crash bad_bucket, order.set(at.to_u64(), slot_of(i)) ?? crash bad_bucket, buckets, i + 1, slot_of)
			}
	}

bad_bucket : Str
bad_bucket = "draw: a bucket is outside of the lists of the sort"

room_for : List(U32), U64 -> List(U32)
room_for = |order, n| if (order.len() < n) room_for(order.append(0), n) else order

put_words : Stage.Bytes, List(U32), U64, U64 -> Stage.Bytes
put_words = |b, list, i, n|
	if i + 1 < n {
		put_words(b.two(list.get(i) ?? 0, list.get(i + 1) ?? 0), list, i + 2, n)
	} else if i < n {
		b.u32(list.get(i) ?? 0)
	} else {
		b
	}

# ---- Tests

# The slots in their order, and the ends of the buckets.
sorted_of : Buckets -> (List(U32), List(U32))
sorted_of = |b| (b.order.take_first(b.count().to_u64()), b.ends.take_first(b.total))

# The order in a bucket stays, and an instance without a bucket has no slot.
expect sorted_of(Buckets.new(0).sort([2, 0, Buckets.no_bucket, 2, 3, 0], 4, |i| 100 + i.to_u32_wrap())) == ([101, 105, 100, 103, 104], [2, 2, 4, 5])

# A second sort has nothing of the first one, also with fewer buckets and instances, or more.
expect {
	first = Buckets.new(0).sort([1, 1, 0, 2], 3, |i| i.to_u32_wrap())
	fewer = first.sort([1], 2, |i| i.to_u32_wrap())
	more = fewer.sort([4, 0], 5, |i| i.to_u32_wrap())
	(sorted_of(fewer), sorted_of(more)) == (([0], [0, 1]), ([1, 0], [1, 1, 1, 1, 2]))
}

# The steps grow with the distance, from the first one near the eye to the last one, which has no end.
expect [0.F32, 2.4, 2.5, 10, 12, 100, 120, 440, 445, 100000].map(|d| Buckets.step_of(d * d)) == [0, 0, 1, 9, 10, 22, 23, 30, 31, 31]

expect Buckets.new(0).sort([], 0, |_| 0).count() == 0
expect Buckets.new(0).sort([Buckets.no_bucket], 4, |_| 7).count() == 0
