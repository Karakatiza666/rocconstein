import assets.Vertex
import Rec

import "../../packages/draw/model.wgsl" as model_file : Str

## The case of the vertex of `draw`: `Vertex.put` of `assets` writes rows, and the functions of
## model.wgsl read the numbers of the normal and the light of the alpha from them.
VertexCases :: [].{}

# The functions of the shader, without what they do not need.
functions : Str
functions = {
	from = model_file.split_on("// tests/gpu/VertexCases.roc runs").get(1) ?? {
		crash "model.wgsl has no mark for this case"
	}
	"// ${from.split_on("// What the fragment shader gets of a vertex apart").first() ?? ""}"
}

source : Str
source = Str.join_with(
	[
		functions,
		"@group(0) @binding(0) var<storage, read> rows : array<array<u32, 5>>;",
		"@group(0) @binding(1) var<storage, read_write> out : array<vec4<u32>>;",
		"@compute @workgroup_size(1)",
		"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
		"  let row = rows[id.x];",
		"  let n = numbers_of_normal(vec2<u32>((row[1] >> 16u) & 255u, row[1] >> 24u), row[4]);",
		"  let light = light_of_alpha(row[3] >> 24u);",
		"  out[id.x] = vec4<u32>(n, light.kind, u32(round(light.opacity * 63.0)));",
		"}",
	],
	"\n",
)

# The borders of the types: the alpha, then the kind and the opacity in parts of 63.
borders : List((U32, U32, U32))
borders = [(0, 0, 63), (1, 1, 1), (63, 1, 63), (64, 2, 0), (127, 2, 63), (128, 3, 0), (191, 3, 63), (192, 4, 0), (255, 4, 63)]

normals : List((U32, U32))
normals = [(0, 1022), (1022, 0), (511, 510), (1, 2), (3, 4), (1021, 513), (256, 767), (5, 1018), (1020, 7)]

le32 : U32 -> List(U8)
le32 = |w| [w.to_u8_wrap(), w.shr_zf_wrap(8).to_u8_wrap(), w.shr_zf_wrap(16).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]

expect {
	cases = normals.map2(borders, |n, b| (n, b))
	rows = cases.fold([], |list, ((nx, ny), (alpha, _, _))| Vertex.put(list, { x: 9, y: 8, z: 7, nx, ny, u: 6, v: 5, colour: 0x030201 + 16777216 * alpha, material: 4095, team: 1, other: 254 }))
	want = cases.join_map(|((nx, ny), (_, kind, opacity))| [nx, ny, kind, opacity].join_map(le32))
	count = cases.len().to_str()
	dbg "CASE {\"name\":\"draw vertex\",\"buffers\":[{\"id\":0,\"init\":\"${Rec.hex(rows)}\"},{\"id\":1,\"size\":${want.len().to_str()}}],\"kernels\":[{\"source\":\"${Rec.esc(source)}\",\"entry\":\"main\",\"slots\":[0,1]}],\"frames\":[{\"commands\":[[\"dispatch\",0,${count},1,1],[\"bind\",0,0,${rows.len().to_str()}],[\"bind\",1,0,${want.len().to_str()}]],\"expect\":{\"0\":\"${Rec.hex(rows)}\",\"1\":\"${Rec.hex(want)}\"}}]}"
	Bool.True
}
