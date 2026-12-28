## Free space of the fixed GPU buffers and sheet slots of a `Library`: one list of free ranges
## per space, and a budget of texture bytes. All-or-nothing `take`, first fit.
Room :: { spaces : List(List(Room.Span)), bytes : U64 }.{
	Span : { first : U32, count : U32 }

	new : List(U32), U64 -> Room
	new = |capacities, bytes| { spaces: capacities.map(|count| [{ first: 0, count }]), bytes }

	## Take `counts.get(i)` elements from space `i`, and `bytes` of the budget. `Ok` gives the
	## first element of each range. `Err` names the first space that has no range large enough,
	## where the number of spaces stands for the byte budget.
	take : Room, List(U32), U64 -> Try((Room, List(U32)), [Full(U64)])
	take = |{ spaces, bytes: free_bytes }, counts, bytes| {
		var $spaces = spaces
		var $firsts = List.with_capacity(counts.len())
		var $i = 0.U64
		while $i < counts.len() {
			count = counts.get($i) ?? 0
			if count == 0 {
				$firsts = $firsts.append(0)
			} else {
				spans = $spaces.get($i) ?? []
				at = match first_fit(spans, count, 0) {
					Ok(found) => found
					Err(NoFit) => return Err(Full($i))
				}
				span = spans.get(at) ?? { first: 0, count: 0 }
				rest = if (span.count == count) {
					spans.drop_at(at)
				} else {
					spans.set(at, { first: span.first + count, count: span.count - count }) ?? spans
				}
				$spaces = $spaces.set($i, rest) ?? $spaces
				$firsts = $firsts.append(span.first)
			}
			$i = $i + 1
		}
		if bytes > free_bytes {
			Err(Full(counts.len()))
		} else {
			Ok(({ spaces: $spaces, bytes: free_bytes - bytes }, $firsts))
		}
	}

	## Give back what a `take` gave.
	give : Room, List(U32), List(U32), U64 -> Room
	give = |{ spaces, bytes: free_bytes }, firsts, counts, bytes| {
		var $spaces = spaces
		var $i = 0.U64
		while $i < counts.len() {
			count = counts.get($i) ?? 0
			if count > 0 {
				spans = $spaces.get($i) ?? []
				$spaces = $spaces.set($i, merge(spans, { first: firsts.get($i) ?? 0, count })) ?? $spaces
			}
			$i = $i + 1
		}
		{ spaces: $spaces, bytes: free_bytes + bytes }
	}
}

first_fit : List(Room.Span), U32, U64 -> Try(U64, [NoFit])
first_fit = |spans, count, i|
	match spans.get(i) {
		Ok(span) => if (span.count >= count) Ok(i) else first_fit(spans, count, i + 1)
		Err(_) => Err(NoFit)
	}

# The list with `new` in its place, joined with the ranges that touch it.
merge : List(Room.Span), Room.Span -> List(Room.Span)
merge = |spans, new| {
	var $out = List.with_capacity(spans.len() + 1)
	var $new = new
	var $placed = False
	for span in spans {
		if span.first + span.count == $new.first {
			$new = { first: span.first, count: span.count + $new.count }
		} else if $new.first + $new.count == span.first {
			$new = { first: $new.first, count: $new.count + span.count }
		} else if !$placed and span.first > $new.first {
			$out = $out.append($new).append(span)
			$placed = True
		} else {
			$out = $out.append(span)
		}
	}
	if ($placed) $out else $out.append($new)
}

# A freed range joins both neighbours, so the whole space can be taken again.
expect {
	room = Room.new([10], 0)
	match room.take([4], 0) {
		Ok((r1, a)) => match r1.take([4], 0) {
			Ok((r2, b)) => r2.give(a, [4], 0).give(b, [4], 0).take([10], 0).is_ok() and r2.take([3], 0).is_err()
			Err(_) => False
		}
		Err(_) => False
	}
}
