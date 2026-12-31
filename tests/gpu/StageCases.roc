import math.Camera
import math.Math
import math.Vec3
import rbgpu.Cpu
import rbgpu.Rg
import rbgpu.Words
import stage.Stage
import Rec

## The light of the sky on a ball (`Stage.sky_shine`): the function `sky_light` of the shaders and
## its twin in Roc, for each step of roughness, with and without metal, with the two colours and with a
## map (`Stage.sky_map`), whose texture is a function of the place here. And the lamps: with the masks
## that the stage writes, a point near a lamp has the light of all lamps.
StageCases :: [].{}

# 8 by 8 points of a ball, 4 roughnesses, matte and metal, and 3 colours of each.
capacity : U32
capacity = 8 * 8 * 4 * 2 * 3

# What the shader of `stage` reads, without its bindings.
stubs : Str
stubs =
	\\struct Lit { sky_up : vec4<f32>, sky_down : vec4<f32> };
	\\struct Surface { normal : vec3<f32>, base : vec3<f32>, metal : f32, rough : f32, occlusion : f32 };
	\\const lit = Lit(vec4<f32>(0.4, 0.6, 1.0, 0.0), vec4<f32>(0.3, 0.2, 0.1, 0.0));

# The words of a colour are multiples of 1/512, because exp2 may round in other ways.
ball_source : Str
ball_source =
	\\@group(0) @binding(0) var<storage, read_write> out : array<f32>;
	\\@compute @workgroup_size(64)
	\\fn main(@builtin(global_invocation_id) gid : vec3<u32>) {
	\\  let i = gid.x / 3u;
	\\  if (gid.x >= arrayLength(&out)) { return; }
	\\  let p = vec2<f32>(f32(i % 8u), f32(i / 8u % 8u)) * 0.25 - 0.875;
	\\  let d = 1.0 + dot(p, p);
	\\  let normal = vec3<f32>(2.0 * p / d, (2.0 - d) / d);
	\\  let s = Surface(normal, vec3<f32>(0.9, 0.6, 0.3), f32(i / 256u), f32(i / 64u % 4u) / 3.0, 0.8);
	\\  let light = sky_light(s, vec3<f32>(0.0, 0.6, 0.8));
	\\  out[gid.x] = floor(light[gid.x % 3u] * 512.0 + 0.5) / 512.0;
	\\}

source : Str
source = with_sky(Stage.sky_shine)

# The shader has no texture here, and its 9 numbers are a constant.
map_source : Str
map_source = {
	numbers = matte_numbers.map(|k| "vec4<f32>(${F32.to_str(k.x)}, ${F32.to_str(k.y)}, ${F32.to_str(k.z)}, 0.0)")
	with_sky(Stage.sky_map)
		.replace_each("@group(0) @binding(8) var sky_texture : texture_2d<f32>;", "")
		.replace_each("@group(0) @binding(9) var sky_sampler : sampler;", "")
		.replace_each("@group(0) @binding(10) var<uniform> sky_numbers : array<vec4<f32>, 9>;", "const sky_numbers = array<vec4<f32>, 9>(${Str.join_with(numbers, ", ")});")
		.replace_each("textureSampleLevel(sky_texture, sky_sampler, ", "drawn(")
		.concat("\nfn drawn(at : vec2<f32>, level : f32) -> vec4<f32> { return vec4<f32>(at, 0.25 * level, 1.0); }\n")
}

matte_numbers : List(Vec3.Vec3)
matte_numbers = [{ x: 0.75, y: 0.5, z: 0.625 }, { x: 0.25, y: 0, z: 0.125 }, { x: 0, y: 0.25, z: 0 }, { x: 0.125, y: 0, z: 0 }, { x: 0.0625, y: 0, z: 0 }, { x: 0, y: 0.0625, z: 0 }, { x: 0, y: 0, z: 0.0625 }, { x: 0.125, y: 0.125, z: 0 }, { x: 0, y: 0.125, z: 0.0625 }]

with_sky : [NoShine, Shine(Stage.ShinePart)] -> Str
with_sky = |shine| {
	sky = match shine {
		Shine(part) => (part.sky)({})
		NoShine => ""
	}
	Str.join_with([stubs, sky, ball_source], "\n")
}

mix : Vec3.Vec3, Vec3.Vec3, F32 -> Vec3.Vec3
mix = |a, b, t| Vec3.add(Vec3.scale(a, 1 - t), Vec3.scale(b, t))

times : Vec3.Vec3, Vec3.Vec3 -> Vec3.Vec3
times = |a, b| { x: a.x * b.x, y: a.y * b.y, z: a.z * b.z }

# The number e to the power -x, for x from 0 on.
decay : F32 -> F32
decay = |x| if (x > 0.01) decay(x / 2) * decay(x / 2) else 1 - x + x * x / 2 - x * x * x / 6

# The colours of the map: the light on a matte surface, and that of a direction and a roughness.
Map : { matte : Vec3.Vec3 -> Vec3.Vec3, mirrored : Vec3.Vec3, F32 -> Vec3.Vec3 }

lit_by : Map, { normal : Vec3.Vec3, base : Vec3.Vec3, metal : F32, rough : F32, occlusion : F32 }, Vec3.Vec3 -> Vec3.Vec3
lit_by = |map, s, to_eye| {
	up = { x: 0.4, y: 0.6, z: 1 }
	down = { x: 0.3, y: 0.2, z: 0.1 }
	nv = Vec3.dot(s.normal, to_eye)
	matte = times((map.matte)(s.normal), mix(down, up, 0.5 + 0.5 * s.normal.y))
	way = Vec3.sub(Vec3.scale(s.normal, 2 * nv), to_eye)
	mirrored = times((map.mirrored)(way, s.rough), mix(down, up, (0.5 + 0.5 * way.y / s.rough.max(0.05)).max(0).min(1)))
	x = 1 - s.rough
	least = (x * x).min(decay(9.28 * 0.6931472 * nv.max(0)))
	a = least * x + 0.0425 - 0.0275 * s.rough
	(scale, more) = (1.04 - 0.572 * s.rough - 1.04 * a, 0.022 * s.rough - 0.04 + 1.04 * a)
	f0 = mix({ x: 0.04, y: 0.04, z: 0.04 }, s.base, s.metal)
	shine = { x: f0.x * scale + more, y: f0.y * scale + more, z: f0.z * scale + more }
	Vec3.scale(Vec3.add(times(Vec3.scale(s.base, 1 - s.metal), matte), times(shine, mirrored)), s.occlusion)
}

# With `Stage.sky_shine` there is no map.
plain_map : Map
plain_map = { matte: |_| Vec3.one, mirrored: |_, _| Vec3.one }

drawn_map : Map
drawn_map = {
	matte: |n| {
		parts = [1, n.y, n.z, n.x, n.x * n.y, n.y * n.z, 3 * n.z * n.z - 1, n.x * n.z, n.x * n.x - n.y * n.y]
		sum = matte_numbers.map2(parts, |k, part| Vec3.scale(k, part)).fold(Vec3.zero, Vec3.add)
		{ x: sum.x.max(0), y: sum.y.max(0), z: sum.z.max(0) }
	},
	mirrored: |d, rough| {
		all = d.x.abs() + d.y.abs() + d.z.abs()
		(p, q) = (d.x / all, d.z / all)
		sign = |v| if (v < 0) -1 else 1
		(a, b) = if (d.y >= 0) (p, q) else ((1 - q.abs()) * sign(p), (1 - p.abs()) * sign(q))
		{ x: 0.5 + 0.46875 * a, y: 0.5 + 0.46875 * b, z: rough.min(0.25 + 0.5 * rough) }
	},
}

ball_twin : Map -> Rg.Twin
ball_twin = |map| |d, windows| {
	out = Words.each(
		d.groups,
		d.workgroup,
		windows.get(0) ?? [],
		|o, id|
			if 4 * id.x.to_u64() >= o.len() {
				o
			} else {
				i = id.x // 3
				(x, y) = ((i % 8).to_f32() / 4 - 0.875, (i // 8 % 8).to_f32() / 4 - 0.875)
				r = 1 + x * x + y * y
				normal = { x: 2 * x / r, y: 2 * y / r, z: (2 - r) / r }
				light = lit_by(map, { normal, base: { x: 0.9, y: 0.6, z: 0.3 }, metal: (i // 256).to_f32(), rough: (i // 64 % 4).to_f32() / 3, occlusion: 0.8 }, { x: 0, y: 0.6, z: 0.8 })
				part = if (id.x % 3 == 0) light.x else if (id.x % 3 == 1) light.y else light.z
				Words.set_f32(o, 4 * id.x.to_u64(), ((part * 512 + 0.5).floor_to_i32_try() ?? 0).to_f32() / 512)
			},
	)
	[out]
}

spec_of : U32, List({ stride : U32, doubled : Bool }) -> Rg.Spec
spec_of = |slots, streams| { capacity: slots, streams, params_windows: 1, events: [], reads: [], latency: Fixed(1), max_steps: 1, stall_frames: 30, tag: 9 }

graph : Str, Map -> Rg.Graph
graph = |text, map| {
	kernels: [{ gpu: { contract: 1, source: text, entry: "main", workgroup: 64, bindings: [{ slot: 0, access: ReadWrite, stride: 4 }] }, twin: ball_twin(map) }],
	passes: [{ kernel: 0, binds: [Fixed(0)], items: Slots, repeat: 1 }],
}

ball_case : Str, Rg.Graph -> Bool
ball_case = |name, g| {
	r = Cpu.start(spec_of(capacity, [{ stride: 4, doubled: Bool.False }]), g) ?? crash "start"
	ids = r.store.handles()
	(_, rec) = r.store.step(r.compiled, Rec.new(r.cpu))
	cpu = rec.executor()
	dbg Rec.case({ name, faults: cpu.faults().len(), kernels: g.kernels, buffers: Rec.zeroed(cpu, ids), frames: [rec.frame(ids)], extra: "" })
	Bool.True
}

expect ball_case("stage the sky on a ball", graph(source, plain_map))

expect ball_case("stage the map of a sky on a ball", graph(map_source, drawn_map))

# ---- The lamps

# 40 lamps, so a mask has two words. Each has 8 points around it.
lamps : U32
lamps = 40

lamp_points : U32
lamp_points = 8 * lamps

config : Stage.Config
config = { ..Stage.light_solid, frame_bytes: 16384 }

# The frame buffer of a picture with the lamps, at many distances.
frame : {} -> List(U8)
frame = |{}| {
	made = { ..Stage.no_parts, frame: 1 }
	eye = Deep(Camera.look_at({ x: 3, y: 2, z: -4 }, { x: 0, y: 0, z: 30 }))
	stage = Stage.new(config).install(made).turn().begin(eye, { width: 640, height: 480, scale: 1 })
	lit = List.repeat({}, lamps.to_u64()).map_with_index(|_, i| i.to_f32()).fold(
		stage,
		|s, i| s.light(Point({ at: { x: Math.sin(i * 2.4) * (0.5 + i * 0.2), y: Math.cos(i * 1.7) * (0.3 + i * 0.1), z: 3 + i * i * 0.05 }, range: 1 + i * 0.05, colour: Vec3.one })),
	)
	# The words of the list and of the write before the bytes of the frame buffer.
	lit.finish().commands().drop_first(28).take_first(16 * lamp_points.to_u64())
}

# The prelude of the stage, whose two uniform blocks come from the frame buffer. `all_lamps` is
# `light_lamps` without the masks. A word is 1 if both give the same light, and it is not 0.
lamp_source : Str
lamp_source = {
	prelude = Stage.fit_of(config, Opaque, Replace).prelude
		.replace_each("@group(0) @binding(0) var<uniform> view", "var<private> view")
		.replace_each("@group(0) @binding(1) var<uniform> lit", "var<private> lit")
	start = "fn light_lamps("
	after = prelude.split_on(start).get(1) ?? ""
	body = after.split_on("\n}\n").first() ?? ""
	masks = "mask_at(tile.x * words + w) & mask_at((COLUMNS + tile.y) * words + w) & mask_at((COLUMNS + ROWS + slice) * words + w)"
	all = "select(0xffffffffu, (1u << (lit.lamp_count % 32u)) - 1u, 32u * w + 32u > lit.lamp_count)"
	range = "w = used & 0xffffu; w <= used >> 16u;"
	whole = body.replace_each(masks, all).replace_each(range, "w = 0u; w < words;")
	Str.join_with([prelude, "fn all_lamps(${whole}\n}", lamp_main], "\n")
}

lamp_main : Str
lamp_main =
	\\@group(0) @binding(9) var<storage, read_write> out : array<u32>;
	\\@compute @workgroup_size(64)
	\\fn main(@builtin(global_invocation_id) gid : vec3<u32>) {
	\\  if (gid.x >= arrayLength(&out)) { return; }
	\\  view.eye = bitcast<vec4<f32>>(lamp_words[4]);
	\\  view.right = bitcast<vec4<f32>>(lamp_words[6]);
	\\  view.up = bitcast<vec4<f32>>(lamp_words[7]);
	\\  view.forward = bitcast<vec4<f32>>(lamp_words[8]);
	\\  let counts = lamp_words[37];
	\\  lit.lamp_count = counts.x;
	\\  lit.tan_x = bitcast<f32>(counts.y);
	\\  lit.tan_y = bitcast<f32>(counts.z);
	\\  lit.lamps_at = counts.w;
	\\  let words = (counts.x + 31u) / 32u;
	\\  let lamp = bitcast<vec4<f32>>(lamp_words[counts.w + (82u * words + 35u) / 4u + 3u * (gid.x / 8u)]);
	\\  let way = vec3<f32>(vec3<u32>(gid.x, gid.x / 2u, gid.x / 4u) % 2u) * 2.0 - 1.0;
	\\  let at = view.eye.xyz + lamp.xyz + way * lamp.w * 0.55;
	\\  let s = Surface(at, -normalize(way), vec3<f32>(1.0), 0.0, 0.5, 1.0);
	\\  let to_eye = normalize(view.eye.xyz - at);
	\\  let light = light_lamps(s, to_eye);
	\\  out[gid.x] = u32(all(light == all_lamps(s, to_eye)) && light.x > 0.0);
	\\}

lamp_twin : Rg.Twin
lamp_twin = |_, windows| {
	n = (windows.get(1) ?? []).len() // 4
	[windows.get(0) ?? [], Words.bytes_of(List.repeat(1, n))]
}

lamp_graph : Rg.Graph
lamp_graph = {
	kernels: [{ gpu: { contract: 1, source: lamp_source, entry: "main", workgroup: 64, bindings: [{ slot: 4, access: Read, stride: 16 }, { slot: 9, access: ReadWrite, stride: 4 }] }, twin: lamp_twin }],
	passes: [{ kernel: 0, binds: [Fixed(0), Fixed(1)], items: Slots, repeat: 1 }],
}

expect {
	r = Cpu.start(spec_of(lamp_points, [{ stride: 16, doubled: Bool.False }, { stride: 4, doubled: Bool.False }]), lamp_graph) ?? crash "start"
	ids = r.store.handles()
	bytes = frame({})
	pen = List.repeat({}, 4 * lamp_points.to_u64()).map_with_index(|_, i| Words.get(bytes, 4 * i)).fold(r.store.put_range(Rec.new(r.cpu), 0, 0, lamp_points), |p, word| p.u32(word))
	(_, rec) = r.store.step(r.compiled, pen)
	cpu = rec.executor()
	dbg Rec.case({ name: "stage the lamps of a cluster", faults: cpu.faults().len(), kernels: lamp_graph.kernels, buffers: Rec.zeroed(cpu, ids), frames: [rec.frame(ids)], extra: "" })
	Bool.True
}
