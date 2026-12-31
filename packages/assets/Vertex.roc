## A vertex of the pools `Vertices` and `Skinned` of a pack: 20 bytes, and the joints and weights
## behind them in `Skinned`. model.wgsl of `draw` reads them, and hostlib/pack/row.zig of roc-boink
## packs them. The README of `draw` has the table of the bits.
Vertex :: [].{

	## `x`, `y`, `z`: the bits of a snorm16. `nx`, `ny`: the numbers of an octahedral normal, from 0 to
	## 2 * `normal_one`. `u`, `v`: a unorm16. `colour`: sRGB with r in the low byte, whose alpha is that
	## of `alpha`. `team` and `other` are bytes.
	Parts : { x : U32, y : U32, z : U32, nx : U32, ny : U32, u : U32, v : U32, colour : U32, material : U32, team : U32, other : U32 }

	bytes : U64
	bytes = 20

	skinned_bytes : U64
	skinned_bytes = 28

	## The number n of a normal, -1 to 1, is stored as `normal_one` * (n + 1).
	normal_one : U32
	normal_one = 511

	## The materials that a model can have, for the 12 bits of `material`.
	most_materials : U64
	most_materials = 4096

	## The alpha byte: how light goes through the surface, and with that the opacity from 0 to 1. 0 is an
	## opaque surface. Else bits 6 and 7 are the type and bits 0 to 5 the opacity in 63 steps. A leaf has
	## at least step 1.
	alpha : [Opaque, Leaf(F64), Solid(F64), Skin(F64), Hero(F64)] -> U32
	alpha = |scatter| {
		step = |opacity| (opacity.max(0).min(1) * 63 + 0.5).to_u32_wrap()
		match scatter {
			Opaque => 0
			Leaf(o) => step(o).max(1)
			Solid(o) => 64 + step(o)
			Skin(o) => 128 + step(o)
			Hero(o) => 192 + step(o)
		}
	}

	put : List(U8), Vertex.Parts -> List(U8)
	put = |list, p|
		list
			|> word(p.x + 65536 * p.y)
			|> word(p.z + 65536 * (p.nx // 4) + 16777216 * (p.ny // 4))
			|> word(p.u + 65536 * p.v)
			|> word(p.colour)
			|> word(p.material + 4096 * (p.nx % 4) + 16384 * (p.ny % 4) + 65536 * p.team + 16777216 * p.other)

	## The vertex that starts at the byte `at`.
	read : List(U8), U64 -> Vertex.Parts
	read = |list, at| {
		w = |i| U32.from_le_bytes(list, at + 4 * i) ?? 0
		byte = |i| (list.get(at + i) ?? 0).to_u32()
		extra = w(4)
		{
			x: w(0) % 65536,
			y: w(0) // 65536,
			z: w(1) % 65536,
			nx: 4 * byte(6) + extra // 4096 % 4,
			ny: 4 * byte(7) + extra // 16384 % 4,
			u: w(2) % 65536,
			v: w(2) // 65536,
			colour: w(3),
			material: extra % 4096,
			team: byte(18),
			other: byte(19),
		}
	}
}

word : List(U8), U32 -> List(U8)
word = |list, w| list.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap())

# Tests.

# Each field comes back from its bits, with all others at the other end of their range.
expect {
	low = { x: 0, y: 0, z: 0, nx: 0, ny: 0, u: 0, v: 0, colour: 0, material: 0, team: 0, other: 0 }
	high = { x: 65535, y: 65535, z: 65535, nx: 1022, ny: 1022, u: 65535, v: 65535, colour: 0xFFFF_FFFF, material: 4095, team: 255, other: 255 }
	parts = |p| [
		{ ..p, x: 65535 - p.x },
		{ ..p, y: 65535 - p.y },
		{ ..p, z: 65535 - p.z },
		{ ..p, nx: 1022 - p.nx },
		{ ..p, ny: 1022 - p.ny },
		{ ..p, u: 65535 - p.u },
		{ ..p, v: 65535 - p.v },
		{ ..p, colour: 0xFFFF_FFFF - p.colour },
		{ ..p, material: 4095 - p.material },
		{ ..p, team: 255 - p.team },
		{ ..p, other: 255 - p.other },
	]
	[low, high].join_map(parts).all(
		|p| {
			made = Vertex.put([9], p)
			made.len() == 1 + Vertex.bytes and Vertex.read(made, 1) == p
		},
	)
}

# The low bits of a normal, which lie apart from the others.
expect [0.U32, 1, 2, 3, 510, 511, 1021].all(
	|n| {
		p = { x: 1, y: 2, z: 3, nx: n, ny: 1022 - n, u: 4, v: 5, colour: 6, material: 7, team: 8, other: 9 }
		Vertex.read(Vertex.put([], p), 0) == p
	},
)

# The borders of the types in an alpha byte. A leaf cannot be 0, which is opaque.
expect {
	ends = |f| (Vertex.alpha(f(0)), Vertex.alpha(f(1)))
	(Vertex.alpha(Opaque), ends(|o| Leaf(o)), ends(|o| Solid(o)), ends(|o| Skin(o)), ends(|o| Hero(o))) == (0, (1, 63), (64, 127), (128, 191), (192, 255))
		and Vertex.alpha(Leaf(0.5)) == 32 and Vertex.alpha(Leaf(7)) == 63 and Vertex.alpha(Hero(-1)) == 192
}
