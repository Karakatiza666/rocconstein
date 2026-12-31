import math.Vec3
import stage.Stage

## The fallen by the squares of the ground on which they lie, so that a picture reads only the
## bodies of the squares in it. The bodies of a square are a list in the order of their fall.
## When the ring of the bodies is full, the oldest body is the first one of its square.
Blocks :: {
	# For each body its model, the next body of its square, and its square.
	models : List(U32),
	next : List(U32),
	home : List(U32),
	blocks : List(Blocks.Block),
	# The numbers of the squares by a hash of their place, or `nobody`. The length is a power of two.
	table : List(U32),
}.{

	Block : { x : I32, z : I32, first : U32, last : U32, low : F32, high : F32 }

	## The first body reserves the memory.
	none : Blocks
	none = { models: [], next: [], home: [], blocks: [], table: [] }

	clear : Blocks -> Blocks
	clear = |{ models, next, home, blocks, table }| { models: models.clear(), next: next.clear(), home: home.clear(), blocks: blocks.clear(), table: emptied(table, 0) }

	## Add body `i` of a ring. The bodies come in the order of the ring.
	add : Blocks, U32, { model : U32, x : F32, y : F32, z : F32 } -> Blocks
	add = |b, i, at| {
		{ models, next, home, blocks, table } = without(b, i.to_u64())
		(x, z) = (cell(at.x), cell(at.z))
		(roomy, slot) = place_of(blocks, table, x, z)
		found = roomy.get(slot) ?? nobody
		number = if (found == nobody) blocks.len().to_u32_wrap() else found
		old = blocks.get(number.to_u64()) ?? { x, z, first: nobody, last: nobody, low: at.y, high: at.y }
		block = { x, z, first: if (old.first == nobody) i else old.first, last: i, low: old.low.min(at.y), high: old.high.max(at.y) }
		linked = if (old.first == nobody) next else put(next, old.last.to_u64(), i)
		{
			models: put(models, i.to_u64(), at.model),
			next: put(linked, i.to_u64(), nobody),
			home: put(home, i.to_u64(), number),
			blocks: if (found == nobody) blocks.append(block) else blocks.set(number.to_u64(), block) ?? crash bad_place,
			table: if (found == nobody) roomy.set(slot, number) ?? crash bad_place else roomy,
		}
	}

	## Fold over the bodies of the squares in which a sphere of `reach` metres around a body can be in the picture,
	## or that is nearer than `far` to `shadow_at` of the view. `f` gets the number of the body, its model, the square of the distance from
	## the eye to the middle of the square, whether the square is in the picture, and whether its bodies cast shadows.
	fold_near : Blocks, Stage.View, F32, F32, a, (a, U32, U32, F32, Bool, Bool -> a) -> a
	fold_near = |b, view, reach, far, start, f| {
		var $acc = start
		for block in b.blocks {
			if block.first != nobody {
				middle = { x: (block.x.to_f32() + 0.5) * side, y: (block.low + block.high) / 2, z: (block.z.to_f32() + 0.5) * side }
				radius = half_diagonal + (block.high - block.low) / 2 + reach
				away = Vec3.sub(middle, view.eye)
				distance2 = Vec3.dot(away, away)
				to_shadow = Vec3.sub(middle, view.shadow_at)
				reached = far + radius
				casts = far > 0 and Vec3.dot(to_shadow, to_shadow) < reached * reached
				seen = Stage.sees(view, middle, radius)
				if seen or casts {
					$acc = of_block(b.models, b.next, block.first, { distance2, seen, casts }, $acc, f)
				}
			}
		}
		$acc
	}

	## The squares that have or had a body.
	len : Blocks -> U64
	len = |b| b.blocks.len()
}

# The edge of a square in metres.
side : F32
side = 16

half_diagonal : F32
half_diagonal = 11.3138

nobody : U32
nobody = 0xFFFF_FFFF

bad_place : Str
bad_place = "troops: no such place in the lists of the fallen"

cell : F32 -> I32
cell = |x| (x / side).floor_to_i32_try() ?? 0

of_block : List(U32), List(U32), U32, { distance2 : F32, seen : Bool, casts : Bool }, a, (a, U32, U32, F32, Bool, Bool -> a) -> a
of_block = |models, next, i, facts, acc, f|
	if i == nobody {
		acc
	} else {
		of_block(models, next, next.get(i.to_u64()) ?? nobody, facts, f(acc, i, models.get(i.to_u64()) ?? 0, facts.distance2, facts.seen, facts.casts), f)
	}

# Set item `i`, which can be the first one behind the list.
put : List(U32), U64, U32 -> List(U32)
put = |list, i, x| if (i == list.len()) list.append(x) else list.set(i, x) ?? crash bad_place

emptied : List(U32), U64 -> List(U32)
emptied = |table, i| if (i == table.len()) table else emptied(table.set(i, nobody) ?? crash bad_place, i + 1)

# The lists without the body whose place in the ring is taken again. It is the first of its square.
without : Blocks, U64 -> Blocks
without = |{ models, next, home, blocks, table }, i|
	if i >= models.len() {
		{ models, next, home, blocks, table }
	} else {
		number = (home.get(i) ?? 0).to_u64()
		after = next.get(i) ?? nobody
		block = blocks.get(number) ?? crash bad_place
		{ models, next, home, blocks: blocks.set(number, { ..block, first: after }) ?? crash bad_place, table }
	}

# The place of a square in the table, or a free place for it. At most half of the table is in use.
place_of : List(Blocks.Block), List(U32), I32, I32 -> (List(U32), U64)
place_of = |blocks, table, x, z|
	if 2 * blocks.len() >= table.len() {
		grown = List.repeat(nobody, (2 * table.len()).max(64))
		filled = blocks.fold(
			(grown, 0.U32),
			|(list, n), block| (list.set(probe(blocks, list, block.x, block.z, start_of(list, block.x, block.z)), n) ?? crash bad_place, n + 1),
		).0
		slot = probe(blocks, filled, x, z, start_of(filled, x, z))
		(filled, slot)
	} else {
		slot = probe(blocks, table, x, z, start_of(table, x, z))
		(table, slot)
	}

start_of : List(U32), I32, I32 -> U64
start_of = |table, x, z| {
	mixed = x.to_u32_wrap().times_wrap(0x9E37_79B1).bitwise_xor(z.to_u32_wrap().times_wrap(0x85EB_CA77))
	mixed.bitwise_xor(mixed.shr_zf_wrap(15)).to_u64().bitwise_and(table.len() - 1)
}

probe : List(Blocks.Block), List(U32), I32, I32, U64 -> U64
probe = |blocks, table, x, z, slot| {
	number = table.get(slot) ?? nobody
	is_here = match blocks.get(number.to_u64()) {
		Ok(block) => block.x == x and block.z == z
		Err(_) => Bool.True
	}
	if (is_here) slot else probe(blocks, table, x, z, (slot + 1).bitwise_and(table.len() - 1))
}

# ---- Tests

# A ring of `room` bodies with these places.
ring : U32, List((F32, F32)) -> Blocks
ring = |room, places| places.fold((Blocks.none, 0.U32), |(b, n), (x, z)| (b.add(n % room, { model: n, x, y: 0, z }), n + 1)).0

high_view : Stage.View
high_view = {
	config = { ..Stage.light_solid, frame_bytes: 8192, shadows: Cascades({ count: 1, size: 16, far: 60 }) }
	camera = { eye: { x: 8, y: 30, z: 8 }, target: { x: 8, y: 0, z: 8.01 }, up: { x: 0, y: 1, z: 0 }, fovy: 0.6, near: 0.1, far: 1000 }
	Stage.new(config).install(Stage.no_parts).turn().begin(Deep(camera), { width: 100, height: 100, scale: 1 }).eye_of()
}

# The models of the bodies that a picture from above the square (0, 0) reads.
models_near : Blocks, F32 -> List(U32)
models_near = |b, far| b.fold_near(high_view, 1, far, [], |list, _, model, _, seen, _| if (seen or far > 0) list.append(model) else list)

# Two bodies of the square below the eye are read in their order, and one 200 m away is not.
expect {
	b = ring(8, [(1, 1), (200, 0), (15, 15), (-200, -200)])
	models_near(b, 0) == [0, 2] and b.len() == 3 and models_near(b, 400) == [0, 2, 1, 3]
}

# A full ring drops the oldest bodies from their squares, also the last one of a square.
expect {
	b = ring(3, [(1, 1), (2, 2), (200, 0), (3, 3), (4, 4), (5, 5)])
	models_near(b, 0) == [3, 4, 5] and b.len() == 2 and models_near(b, 400) == [3, 4, 5]
}

# Many squares, also left of and behind the origin, stay apart while the table grows.
expect {
	places = List.repeat({}, 300).map_with_index(|_, i| ((i % 20).to_f32() * 16 - 160, (i // 20).to_f32() * 16 - 120))
	b = ring(1000, places.concat(places))
	b.len() == 300 and models_near(b, 10000).len() == 600 and models_near(b.clear(), 10000) == [] and b.clear().add(0, { model: 7, x: 0, y: 0, z: 0 }).len() == 1
}
