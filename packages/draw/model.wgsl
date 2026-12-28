// Models and streams. `Stage.fit_of` puts the prelude of `stage` before this source.
//
// | Entry | Instances |
// | --- | --- |
// | `vertex` | 48-byte records that a list of slots names (Models.record). One on a joint has a second record behind it (Models.attach) |
// | `vertex_skinned` | the same records, for a mesh whose vertices follow the joints of a skeleton |
// | `vertex_flow` | records of any layout in a buffer that a kernel writes (Streams.stream) |
// | `vertex_cloth` | none: a kernel writes the positions and normals of one mesh (Streams.mesh) |

// 48 bytes. The README of `draw` states the layout.
struct Material {
  emissive : vec3<f32>,
  base : u32,
  rough : f32,
  metal : f32,
  cutoff : f32,
  // The layer in the low half, then the bits of HAS_*.
  maps : u32,
  // The corner and the size of the rectangle that the texture coordinates 0 to 1 stand for.
  uv : vec4<f32>,
};

const HAS_BASE = 0x10000u;
const HAS_NORMAL = 0x20000u;
const HAS_ORM = 0x40000u;
// Red of the map of roughness is occlusion.
const HAS_OCCLUSION = 0x80000u;
// The base colour of the next layer is multiplied with the emitted light.
const HAS_GLOW = 0x100000u;

@group(1) @binding(0) var<storage, read> materials : array<Material>;
@group(1) @binding(1) var sheet_sampler : sampler;
@group(1) @binding(2) var base_map : texture_2d_array<f32>;
@group(1) @binding(3) var normal_map : texture_2d_array<f32>;
@group(1) @binding(4) var orm_map : texture_2d_array<f32>;

// The same bindings as `records`, as words.
@group(2) @binding(0) var<storage, read> words : array<u32>;
@group(3) @binding(0) var<storage, read> normal_words : array<u32>;
// The three rows of a matrix for each joint of each actor, which the kernel of `anim` writes.
// Positions before and after are parts of the extent of the model.
@group(3) @binding(0) var<storage, read> poses : array<mat3x4<f32>>;

// The first material of a model that has none.
const NO_MATERIAL = 0xffffu;

// Bits of the high half of `extra` in a `Flow`. In a record the high half is 0, CAPSULE, or the
// number of a matrix of `poses`.
const CAPSULE = 1u;
const FLAT = 2u;
const GROUND = 4u;

struct Vertex {
  // xyz: the position as a part of the extent of the model. w: the material slot / 32767.
  @location(0) at : vec4<f32>,
  @location(1) normal : vec2<f32>,
  @location(2) uv : vec2<f32>,
  @location(3) colour : vec4<f32>,
};

// What is equal for all instances of a stream or a cloth.
struct Flow {
  @location(5) scale : vec3<f32>,
  @location(6) extra : u32,
  @location(7) colour : u32,
  @location(8) first : u32,
  // Four numbers of words, a byte each.
  @location(9) fields : u32,
  @location(10) other : u32,
  // Where the point (0, 0, 0) of a stream is in the world.
  @location(11) origin : vec3<f32>,
};

struct Out {
  @builtin(position) position : vec4<f32>,
  @location(0) at : vec3<f32>,
  @location(1) normal : vec3<f32>,
  @location(2) uv : vec2<f32>,
  // Linear, straight alpha.
  @location(3) colour : vec4<f32>,
  @location(4) @interpolate(flat) material : u32,
};

fn unfold(e : vec2<f32>) -> vec3<f32> {
  let z = 1.0 - abs(e.x) - abs(e.y);
  let t = max(-z, 0.0);
  return normalize(vec3<f32>(e - select(vec2<f32>(-t), vec2<f32>(t), e >= vec2<f32>(0.0)), z));
}

struct Point {
  at : vec3<f32>,
  normal : vec3<f32>,
};

fn point_of(mesh : Vertex) -> Point {
  return Point(mesh.at.xyz, unfold(mesh.normal));
}

// The normal turns by the cofactors of the matrix, which works for a scale along each axis too.
fn moved(p : Point, m : mat3x4<f32>) -> Point {
  let a = m[0].xyz;
  let b = m[1].xyz;
  let c = m[2].xyz;
  return Point(vec4<f32>(p.at, 1.0) * m, p.normal * mat3x3<f32>(cross(b, c), cross(c, a), cross(a, b)));
}

fn place(mesh : Vertex, point : Point, at : vec3<f32>, turn : vec4<f32>, scale : vec3<f32>, colour : u32, extra : u32, capsule : bool) -> Out {
  var local = point.at * scale;
  // The normal by the cofactors of the scale: along normal / scale, with no division by 0.
  var n = point.normal * scale.yzx * scale.zxy;
  if (capsule) {
    // The mesh has radius 1 and half balls around y = -1 and y = 1, so its extent is 2.
    let p = point.at * 2.0;
    local = vec3<f32>(p.x * scale.x, sign(p.y) * (scale.y + (abs(p.y) - 1.0) * scale.x), p.z * scale.x);
    n = point.normal;
  }
  let own = unpack4x8unorm(colour);
  let first = extra & 0xffffu;
  let slot = u32(round(mesh.at.w * 32767.0));
  var out : Out;
  out.at = at + turned(turn, local);
  out.position = clip_of(out.at);
  out.normal = turned(turn, n);
  out.uv = mesh.uv;
  out.colour = vec4<f32>(to_linear(own.rgb) * to_linear(mesh.colour.rgb), own.a * mesh.colour.a);
  out.material = select(first + slot, NO_MATERIAL, first == NO_MATERIAL);
  return out;
}

@vertex
fn vertex(mesh : Vertex, @location(4) slot : u32) -> Out {
  let a = records[slot - 1u];
  let c = records[slot + 1u];
  let joint = c.w >> 16u;
  var point = point_of(mesh);
  if (joint > CAPSULE) {
    let own = mat3x4<f32>(bitcast<vec4<f32>>(records[slot + 2u]), bitcast<vec4<f32>>(records[slot + 3u]), bitcast<vec4<f32>>(records[slot + 4u]));
    point = moved(moved(point, own), poses[joint]);
  }
  return place(mesh, point, bitcast<vec3<f32>>(a.xyz), bitcast<vec4<f32>>(records[slot]), bitcast<vec3<f32>>(c.xyz), a.w, c.w, joint == CAPSULE);
}

@vertex
fn vertex_skinned(mesh : Vertex, @location(4) slot : u32, @location(5) joints : vec4<u32>, @location(6) weights : vec4<f32>) -> Out {
  let a = records[slot - 1u];
  let c = records[slot + 1u];
  let first = c.w >> 16u;
  var point = point_of(mesh);
  if (first != 0u) {
    let i = joints + first;
    point = moved(point, poses[i.x] * weights.x + poses[i.y] * weights.y + poses[i.z] * weights.z + poses[i.w] * weights.w);
  }
  return place(mesh, point, bitcast<vec3<f32>>(a.xyz), bitcast<vec4<f32>>(records[slot]), bitcast<vec3<f32>>(c.xyz), a.w, c.w, false);
}

fn float_at(i : u32) -> f32 {
  return bitcast<f32>(words[i]);
}

@vertex
fn vertex_flow(mesh : Vertex, flow : Flow, @builtin(instance_index) i : u32) -> Out {
  let field = unpack4xU8(flow.fields);
  let record = flow.first + i * field.x;
  let p = record + field.y;
  let kind = flow.extra >> 16u;
  var at = vec3<f32>(float_at(p), float_at(p + 1u), 0.0);
  if ((kind & GROUND) != 0u) {
    at = at.xzy;
  } else if ((kind & FLAT) == 0u) {
    at.z = float_at(p + 2u);
  }
  var turn = vec4<f32>(0.0, 0.0, 0.0, 1.0);
  if (field.z != 255u) {
    let q = record + field.z;
    turn = vec4<f32>(float_at(q), float_at(q + 1u), float_at(q + 2u), float_at(q + 3u));
  }
  var out = place(mesh, point_of(mesh), at + flow.origin, turn, flow.scale, flow.colour, flow.extra, (kind & CAPSULE) != 0u);
  if (field.w != 255u && words[record + field.w] >= flow.other) {
    // All corners at one point: no triangle is drawn.
    out.position = vec4<f32>(0.0, 0.0, 0.0, 1.0);
  }
  return out;
}

@vertex
fn vertex_cloth(flow : Flow, @builtin(vertex_index) i : u32) -> Out {
  let field = unpack4xU8(flow.fields);
  let p = flow.first + i * field.x + field.y;
  let n = flow.other + i * field.z + field.w;
  let own = unpack4x8unorm(flow.colour);
  var out : Out;
  out.at = vec3<f32>(float_at(p), float_at(p + 1u), float_at(p + 2u));
  out.position = clip_of(out.at);
  out.normal = bitcast<vec3<f32>>(vec3<u32>(normal_words[n], normal_words[n + 1u], normal_words[n + 2u]));
  out.colour = vec4<f32>(to_linear(own.rgb), own.a);
  out.material = NO_MATERIAL;
  return out;
}

// A material at one pixel. The derivatives are taken before any branch, as WGSL demands.
struct Coat {
  material : Material,
  base : vec4<f32>,
  uv : vec2<f32>,
  uv_dx : vec2<f32>,
  uv_dy : vec2<f32>,
};

fn coat_of(in : Out) -> Coat {
  let dx = dpdx(in.uv);
  let dy = dpdy(in.uv);
  var m = Material(vec3<f32>(0.0), 0xffffffffu, 0.8, 0.0, 0.0, 0u, vec4<f32>(0.0, 0.0, 1.0, 1.0));
  if (in.material != NO_MATERIAL) {
    m = materials[in.material];
  }
  var coat = Coat(m, in.colour * linear_of(m.base), m.uv.xy + in.uv * m.uv.zw, dx * m.uv.zw, dy * m.uv.zw);
  if ((m.maps & HAS_BASE) != 0u) {
    coat.base *= textureSampleGrad(base_map, sheet_sampler, coat.uv, m.maps & 0xffffu, coat.uv_dx, coat.uv_dy);
  }
  return coat;
}

fn light_of(in : Out, coat : Coat, front : bool) -> vec3<f32> {
  let at_dx = dpdx(in.at);
  let at_dy = dpdy(in.at);
  let m = coat.material;
  // Pipelines without culling light a back face from its own side.
  var n = normalize(in.normal) * select(-1.0, 1.0, front);
  var occlusion = 1.0;
  var rough = m.rough;
  var metal = m.metal;
  if ((m.maps & HAS_ORM) != 0u) {
    let orm = textureSampleGrad(orm_map, sheet_sampler, coat.uv, m.maps & 0xffffu, coat.uv_dx, coat.uv_dy).rgb;
    occlusion = select(1.0, orm.r, (m.maps & HAS_OCCLUSION) != 0u);
    rough *= orm.g;
    metal *= orm.b;
  }
  if ((m.maps & HAS_NORMAL) != 0u) {
    let xy = textureSampleGrad(normal_map, sheet_sampler, coat.uv, m.maps & 0xffffu, coat.uv_dx, coat.uv_dy).xy * 2.0 - 1.0;
    // The directions of u and v on the surface from the derivatives (Mikkelsen, "Surface
    // Gradient-Based Bump Mapping Framework", 2020). v goes down in the texture and the green
    // channel up, as in glTF.
    let cross_y = cross(at_dy, n);
    let cross_x = cross(n, at_dx);
    let along_u = cross_y * coat.uv_dx.x + cross_x * coat.uv_dy.x;
    let along_v = cross_y * coat.uv_dx.y + cross_x * coat.uv_dy.y;
    let longest = max(dot(along_u, along_u), dot(along_v, along_v));
    if (longest > 0.0) {
      // The axes of the pixels turn either way around the normal. The sign takes that out.
      let k = inverseSqrt(longest) * sign(dot(at_dx, cross_y));
      let z = sqrt(max(1.0 - dot(xy, xy), 0.0));
      n = normalize(along_u * (k * xy.x) - along_v * (k * xy.y) + n * z);
    }
  }
  var glow = m.emissive;
  if ((m.maps & HAS_GLOW) != 0u) {
    glow *= textureSampleGrad(base_map, sheet_sampler, coat.uv, (m.maps & 0xffffu) + 1u, coat.uv_dx, coat.uv_dy).rgb;
  }
  return light_surface(Surface(in.at, n, coat.base.rgb, metal, rough, occlusion)) + glow;
}

@fragment
fn fragment(in : Out, @builtin(front_facing) front : bool) -> @location(0) vec4<f32> {
  return show_light(light_of(in, coat_of(in), front), 1.0);
}

@fragment
fn fragment_cutout(in : Out, @builtin(front_facing) front : bool) -> @location(0) vec4<f32> {
  let coat = coat_of(in);
  let light = light_of(in, coat, front);
  if (coat.base.a < coat.material.cutoff) {
    discard;
  }
  return show_light(light, 1.0);
}

@fragment
fn fragment_blend(in : Out, @builtin(front_facing) front : bool) -> @location(0) vec4<f32> {
  let coat = coat_of(in);
  return show_light(light_of(in, coat, front), coat.base.a);
}

// The shadow of a cutout. The pipeline has no colour target.
@fragment
fn cast_cutout(in : Out) {
  let coat = coat_of(in);
  if (coat.base.a < coat.material.cutoff) {
    discard;
  }
}
