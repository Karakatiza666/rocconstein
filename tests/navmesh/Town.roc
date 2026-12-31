import areas.Areas
import navmesh.Ground
import navmesh.Mesh

# The made-up maps and houses of the checks of `navmesh`.
Town :: [].{
	Kind := [Meadow, Wood, Road, Swamp, Water].{
		is_eq : _
	}

	mix : U64 -> U64
	mix = |n| {
		a = n.plus_wrap(0x9E37_79B9_7F4A_7C15)
		b = a.bitwise_xor(a.shr_zf_wrap(30)).times_wrap(0xBF58_476D_1CE4_E5B9)
		c = b.bitwise_xor(b.shr_zf_wrap(27)).times_wrap(0x94D0_49BB_1331_11EB)
		c.bitwise_xor(c.shr_zf_wrap(31))
	}

	## From 0 to 1.
	dice : U64 -> F32
	dice = |n| (Town.mix(n) % 4096).to_f32() / 4096

	## Two woods, a swamp with a road through it, a lake and a wall of water with one gap.
	mesh : F32, U64 -> Mesh(Town.Kind)
	mesh = |side, seed| {
		at = |k| (0.15 + 0.7 * Town.dice(seed * 1000 + k)) * side
		blob = |kind, k| {
			(x, z, r) = (at(k), at(k + 1), side / 12 + at(k + 2) / 12)
			Areas.outline(kind, [(x + r, z), (x + r * 0.6, z + r * 0.7), (x, z + r * 1.1), (x - r * 0.8, z + r * 0.5), (x - r, z - 0.2), (x - r * 0.4, z - r), (x + r * 0.5, z - r * 0.8)])
		}
		Areas.new({ side, below: Town.Kind.Meadow })
			.add([
				blob(Town.Kind.Wood, 1),
				blob(Town.Kind.Wood, 11),
				blob(Town.Kind.Swamp, 21),
				Areas.circle(Town.Kind.Water, at(31), at(32), side / 16),
				Areas.line(Town.Kind.Water, 2, [(side * 0.1, side / 2), (side * 0.6, side / 2), (side * 0.7, side * 0.35)]),
				Areas.line(Town.Kind.Road, 3, [(0, at(41)), (at(42), side * 0.3), (side, at(43))]),
			])
			.build()
			.outlines(0.1)
			|> Mesh.new({ side: 20, least: 2.5 })
	}

	## Men, carts and boats. A cart does not go into a wood, and a boat goes on water only.
	ground : Mesh(Town.Kind) -> Ground
	ground = |map| Ground.new(
		map,
		{
			radii: [0.3, 1.2, 1.5],
			paces: |kind| match kind {
				Meadow => [100, 100, 0]
				Wood => [60, 0, 0]
				Road => [125, 140, 0]
				Swamp => [50, 25, 0]
				Water => [0, 0, 100]
			},
			# A house, a yard that men cross slowly, and a pier.
			houses: [[0, 0, 0], [40, 0, 0], [100, 100, 0]],
		},
	)

	House : { corners : List(Ground.Point), kind : U32 }

	## A house for a number: on a grid so that houses touch, turned, thin, with a corner inwards, across
	## itself, or with a side of another house.
	house : U64, F32, List(Town.House) -> Town.House
	house = |n, side, stand| {
		r = |k, m| Town.mix(n + k * 7919) % m
		f = |k, m| r(k, m).to_f32()
		whole = |v| v.floor_to_u64_try() ?? 0
		(x, z) = (f(2, whole(side * 16)) / 16, f(3, whole(side * 16)) / 16)
		corners = match r(1, 6) {
			0 => {
				(gx, gz, w, d) = (f(2, whole(side / 4)) * 4, f(3, whole(side / 4)) * 4, 4 + f(4, 3) * 4, 4 + f(5, 3) * 4)
				[{ x: gx, z: gz }, { x: gx + w, z: gz }, { x: gx + w, z: gz + d }, { x: gx, z: gz + d }]
			}
			1 => {
				(a, b) = (3 + f(4, 100) / 16, f(5, 100) / 16)
				[{ x, z }, { x: x + a, z: z + b }, { x: x + a - b, z: z + b + a }, { x: x - b, z: z + a }]
			}
			2 => {
				(a, b) = (2 + f(4, 200) / 16, f(5, 200) / 16)
				[{ x, z }, { x: x + a, z: z + b }, { x: x + a, z: z + b + 0.0625 }, { x, z: z + 0.0625 }]
			}
			3 => {
				w = 1 + f(4, 40) / 16
				[{ x, z }, { x: x + 3 * w, z: z + 0.0625 }, { x: x + 3 * w, z: z + w }, { x: x + w, z: z + w }, { x: x + w, z: z + 4 * w }, { x, z: z + 4 * w }]
			}
			4 => [{ x, z }, { x: x + 5, z: z + 4 }, { x: x + 5, z }, { x, z: z + 4 }]
			_ => {
				other = stand.get(r(2, stand.len().max(1))).map_ok(|h| h.corners) ?? [{ x: 20, z: 20 }, { x: 26, z: 20 }, { x: 23, z: 27 }]
				i = r(3, other.len())
				(p, q) = (other.get(i) ?? { x: 0, z: 0 }, other.get((i + 1) % other.len()) ?? { x: 0, z: 0 })
				(dx, dz) = (q.z - p.z, p.x - q.x)
				[q, p, { x: p.x + dx, z: p.z + dz }, { x: q.x + dx, z: q.z + dz }]
			}
		}
		{
			corners,
			kind: match r(9, 8) {
				0 => 1
				1 | 2 => 2
				_ => 0
			},
		}
	}

	## A hash of the bits of numbers, in their order.
	hash : U64, List(F32) -> U64
	hash = |start, numbers| numbers.fold(start, |h, v| Town.mix(h.bitwise_xor(v.to_bits().to_u64())))

	## A hash of all triangles that does not depend on their numbers or their first corner.
	triangles : Ground, U32 -> U64
	triangles = |g, class| g.triangles(class).fold(
		0,
		|sum, t| {
			rest = (t.percent.to_u64()).shl_wrap(32) + t.time.to_u64()
			turned = |a, b, c| Town.hash(rest, [a.x, a.z, b.x, b.z, c.x, c.z])
			sum.plus_wrap(Town.mix(turned(t.a, t.b, t.c).plus_wrap(turned(t.b, t.c, t.a)).plus_wrap(turned(t.c, t.a, t.b))))
		},
	)
}
