import core.Hash
import core.Store

## The hashes of the parts of a world, one for each entity of a store. When two machines differ,
## `Split` compares them and names the part and the entity:
##
##     prints = |w, p|
##         p.store("units", w.units, |h, u| h.f32(u.x).f32(u.z).u32(u.hp))
##             .value("gold", |h| h.u32(w.gold))
##
## Give the parts in the same order each time, at most 32. What a part leaves out can differ with no
## message until it changes a part that is there. So give everything that the rules read, and nothing
## that belongs to one machine, such as a camera.
Prints :: { all : List(Prints.Part), ids : List(U64), rows : List(U32) }.{

	## `from`: the first row in `ids` and `rows`.
	Part : { name : Str, from : U64, count : U64, hash : U32 }

	## Room for so many entities in all stores.
	with_capacity : U64 -> Prints
	with_capacity = |n| { all: List.with_capacity(8), ids: List.with_capacity(n), rows: List.with_capacity(n) }

	## No parts, with the room of before.
	clear : Prints -> Prints
	clear = |{ all, ids, rows }| { all: all.clear(), ids: ids.clear(), rows: rows.clear() }

	## A row for each entity, with its id and what `f` adds.
	store : Prints, Str, Store(e), (Hash, e -> Hash) -> Prints
	store = |{ all, ids, rows }, name, entities, f| {
		from = rows.len()
		s = entities.fold(
			{ ids, rows, sum: Hash.start },
			|{ ids: i, rows: r, sum }, who, e| {
				row = f(Hash.start.id(who), e).short()
				{ ids: i.append(who.key()), rows: r.append(row), sum: sum.u32(row) }
			},
		)
		{ all: all.append({ name, from, count: s.rows.len() - from, hash: s.sum.short() }), ids: s.ids, rows: s.rows }
	}

	## One row for what is no store: numbers, a list, the hash of a physics world.
	value : Prints, Str, (Hash -> Hash) -> Prints
	value = |{ all, ids, rows }, name, f| {
		hash = f(Hash.start).short()
		{ all: all.append({ name, from: rows.len(), count: 1, hash }), ids: ids.append(0), rows: rows.append(hash) }
	}

	## Rows with hashes of your own, such as the bodies of a physics world.
	list : Prints, Str, List({ id : U64, hash : U32 }) -> Prints
	list = |{ all, ids, rows: old }, name, new| {
		s = new.fold({ ids, rows: old, sum: Hash.start }, |{ ids: i, rows: r, sum }, row| { ids: i.append(row.id), rows: r.append(row.hash), sum: sum.u32(row.hash) })
		{ all: all.append({ name, from: old.len(), count: new.len(), hash: s.sum.short() }), ids: s.ids, rows: s.rows }
	}

	parts : Prints -> List(Prints.Part)
	parts = |p| p.all

	## The hash of all parts.
	total : Prints -> U32
	total = |p| p.all.fold(Hash.start, |h, part| h.u64(part.count).u32(part.hash)).short()

	## The hash of each block of `size` rows of a part.
	blocks : Prints, Prints.Part, U64 -> List(U32)
	blocks = |p, part, size| {
		var $out = List.with_capacity(part.count // size + 1)
		var $at = 0.U64
		while $at < part.count {
			some = p.rows.sublist({ start: part.from + $at, len: size.min(part.count - $at) })
			$out = $out.append(some.fold(Hash.start, |h, row| h.u32(row)).short())
			$at = $at + size
		}
		$out
	}

	## The ids and hashes of block `number`.
	block : Prints, Prints.Part, U64, U64 -> List({ id : U64, hash : U32 })
	block = |p, part, size, number| {
		start = (number * size).min(part.count)
		range = { start: part.from + start, len: size.min(part.count - start) }
		p.ids.sublist(range).map2(p.rows.sublist(range), |id, hash| { id, hash })
	}
}

# ------------------------------------------------------------ tests

Dot := { x : F32 }.{
	pose : Dot -> Store.Pose
	pose = |d| { x: d.x, y: 0, angle: 0 }
}

dots : U64 -> Store(Dot)
dots = |n| List.repeat({}, n).fold_with_index(Store.with_capacity(n), |s, _, i| s.spawn({ x: i.to_f32() }).0)

of : Prints, Store(Dot), U32 -> Prints
of = |p, s, gold| p.clear().store("dots", s, |h, d| h.f32(d.x)).value("gold", |h| h.u32(gold))

# One changed entity changes its row, its block and its part, and nothing else.
expect {
	s = dots(10)
	(_, id) = s.spawn({ x: 0 })
	last = s.fold(id, |_, who, _| who)
	a = of(Prints.with_capacity(4), s, 5)
	b = of(Prints.with_capacity(4), s.update(last, |_| { x: -1 }), 5)
	(pa, pb) = (a.parts(), b.parts())
	match (pa, pb) {
		([dots_a, gold_a], [dots_b, gold_b]) => {
			same = |i| a.blocks(dots_a, 4).get(i) == b.blocks(dots_b, 4).get(i)
			(rows_a, rows_b) = (a.block(dots_a, 4, 2), b.block(dots_b, 4, 2))
			a.total() != b.total() and gold_a.hash == gold_b.hash and dots_a.hash != dots_b.hash and dots_a.count == 10
				and same(0) and same(1) and !same(2) and a.blocks(dots_a, 4).len() == 3
				and rows_a.len() == 2 and rows_a.first() == rows_b.first() and rows_a.last() != rows_b.last() and rows_a.last().map_ok(|r| r.id) == Ok(last.key())
		}
		_ => False
	}
}

# The room is used again, and an empty store is a part too.
expect {
	p = of(of(Prints.with_capacity(4), dots(9), 1), dots(0), 1)
	p.parts().map(|x| (x.name, x.from, x.count)) == [("dots", 0, 0), ("gold", 0, 1)] and p.total() == of(Prints.with_capacity(0), dots(0), 1).total()
		and p.parts().all(|x| p.blocks(x, 64).len() == x.count) and p.block({ name: "", from: 0, count: 0, hash: 0 }, 64, 3) == []
}
