import Rec

import "../../packages/stage/through.wgsl" as through_file : Str

## The case of the light through surfaces of `stage`: through.wgsl gives the light of a leaf, of a solid body and of
## skin, in parts of 1,000, that the functions here give.
ThroughCases :: [].{}

# What through.wgsl needs of the prelude. The front has no light, so the case sees only the light that comes through.
source : Str
source = Str.join_with(
	[
		"struct Surface { at : vec3<f32>, normal : vec3<f32>, base : vec3<f32>, metal : f32, rough : f32, occlusion : f32 };",
		"struct Lit { sun : vec4<f32> };",
		"var<private> lit : Lit;",
		"fn sun_shadow(at : vec3<f32>, normal : vec3<f32>) -> f32 { return 1.0; }",
		"fn light_front(s : Surface, to_eye : vec3<f32>, to_light : vec3<f32>, colour : vec3<f32>) -> vec3<f32> { return vec3<f32>(0.0); }",
		through_file,
		"struct Case { normal : vec2<f32>, eye : vec2<f32>, kind : u32, weight : f32, power : f32, bend : f32 };",
		"@group(0) @binding(0) var<storage, read> cases : array<Case>;",
		"@group(0) @binding(1) var<storage, read_write> out : array<vec4<i32>>;",
		"@compute @workgroup_size(1)",
		"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
		"  let c = cases[id.x];",
		"  through = Through(c.kind, c.weight, vec3<f32>(1.0, 0.5, 0.25), 0.5, c.power, c.bend, 1.2);",
		"  let s = Surface(vec3<f32>(0.0), vec3<f32>(c.normal, 0.0), vec3<f32>(0.8, 0.6, 0.4), 0.0, 0.5, 1.0);",
		"  let light = light_from(s, vec3<f32>(c.eye, 0.0), vec3<f32>(0.0, 1.0, 0.0), vec3<f32>(2.0));",
		"  out[id.x] = vec4<i32>(vec3<i32>(round(light * 1000.0)), 0);",
		"}",
	],
	"\n",
)

Case : { nx : F32, ny : F32, ex : F32, ey : F32, kind : U32, weight : F32, power : F32, bend : F32 }

# The light is from above, with the colour 2.
cases : List(Case)
cases = [(0.6, 0.8), (0.8, -0.6), (1, 0), (0, -1)].join_map(
	|(nx, ny)| [(0.28, -0.96), (0.6, 0.8)].join_map(
		|(ex, ey)| [(0, 1, 1, 0), (1, 0.7, 3, 0), (2, 0.4, 2, 0.3), (3, 1, 0, 0), (4, 0.5, 0, 0)].map(|(kind, weight, power, bend)| { nx, ny, ex, ey, kind, weight, power, bend }),
	),
)

skin_of : F32, F32 -> F32
skin_of = |mu, width| {
	flatness = (width * width).max(0.0001)
	e = (2.7182818.F32).pow(-1 / flatness)
	scale = 1 + 2 * e * e - flatness
	bias = (e - e * e) * flatness - e * e
	x = (1 - scale).max(0.0001).sqrt()
	(x0, x1) = (0.36 * mu, x / 1.44)
	lobe = if (x0.abs() <= x1) (x0 + x1) * (x0 + x1) / x else mu.max(0).min(1)
	(scale * lobe + bias).max(0)
}

light_of : Case -> List(F32)
light_of = |c| {
	tint = [1.F32, 0.5, 0.25]
	base = [0.8.F32, 0.6, 0.4]
	match c.kind {
		0 => [0, 0, 0]
		1 => tint.map2(base, |t, b| 2 * b * t * c.weight * ((0 - c.ey).max(0).pow(c.power) + 0.25 * (0 - c.ny).max(0)))
		2 => {
			(x, y) = (c.nx * c.bend, 1 + c.ny * c.bend)
			behind = (0 - (c.ex * x + c.ey * y) / (x * x + y * y).sqrt()).max(0)
			tint.map2(base, |t, b| 2 * b * t * c.weight * behind.pow(c.power))
		}
		_ => tint.map2(base, |t, b| 2 * b * (skin_of(c.ny, (t * 0.5 * c.weight * 1.2).min(1)) - c.ny.max(0)))
	}
}

le32 : U32 -> List(U8)
le32 = |w| [w.to_u8_wrap(), w.shr_zf_wrap(8).to_u8_wrap(), w.shr_zf_wrap(16).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]

# Skin that is flat has the cosine. A curve takes light to the side that looks away, and more of red than of blue.
expect {
	near = |a, b| (a - b).abs() < 0.01
	near(skin_of(0.8, 0), 0.8) and near(skin_of(-0.3, 0), 0) and skin_of(-0.1, 0.6) > skin_of(-0.1, 0.15) + 0.01 and skin_of(1, 0.6) < 1
}

expect {
	thousand = |x| (x * 1000 + 100000.5).to_u32_wrap().minus_wrap(100000)
	rows = cases.join_map(|c| [c.nx.to_bits(), c.ny.to_bits(), c.ex.to_bits(), c.ey.to_bits(), c.kind, c.weight.to_bits(), c.power.to_bits(), c.bend.to_bits()].join_map(le32))
	want = cases.join_map(|c| light_of(c).map(thousand).append(0).join_map(le32))
	count = cases.len().to_str()
	dbg "CASE {\"name\":\"stage through\",\"buffers\":[{\"id\":0,\"init\":\"${Rec.hex(rows)}\"},{\"id\":1,\"size\":${want.len().to_str()}}],\"kernels\":[{\"source\":\"${Rec.esc(source)}\",\"entry\":\"main\",\"slots\":[0,1]}],\"frames\":[{\"commands\":[[\"dispatch\",0,${count},1,1],[\"bind\",0,0,${rows.len().to_str()}],[\"bind\",1,0,${want.len().to_str()}]],\"expect\":{\"0\":\"${Rec.hex(rows)}\",\"1\":\"${Rec.hex(want)}\"}}]}"
	Bool.True
}
