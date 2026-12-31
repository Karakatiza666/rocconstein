// Figures of a crowd, behind model.wgsl of `draw`, whose materials and light they have.
//
// The clips of a crowd have a key for each joint and pose that takes a vertex from the rest pose
// straight to the pose in metres (the option `crowd` of `gltf`). So the vertex shader finds the pose of
// a figure from its record and the time, and nothing runs before the passes.

@group(3) @binding(0) var<storage, read> keys : array<vec4<u32>>;
// The records of the fallen. Those of the others are in `records`.
@group(3) @binding(1) var<storage, read> fallen : array<vec4<u32>>;

// What is equal for all figures of a draw.
struct Unit {
  // The extent of the model, and the time of the picture.
  @location(7) scale : vec2<f32>,
  // The first material in the low half, then the number of the joints.
  @location(8) parts : u32,
  // Where the table of the clips starts in `records`: the first key, the number of poses, the poses for each
  // second, and the extent.
  @location(9) clips : u32,
};

const FALLEN = 0x80000000u;

struct Key {
  turn : vec4<f32>,
  at : vec3<f32>,
  size : f32,
};

// The two poses around a moment of a clip.
struct Moment {
  a : u32,
  b : u32,
  part : f32,
  extent : f32,
};

struct Figure {
  at : vec3<f32>,
  turn : vec4<f32>,
  team : vec3<f32>,
  clip : Moment,
  other : Moment,
  // How much of `other` is left.
  fade : f32,
};

fn moment_of(clip : u32, start : u32, rate : u32, since : f32, unit : Unit) -> Moment {
  let row = records[unit.clips + clip];
  let last = f32(max(row.y, 1u) - 1u);
  let x = max(f32(start & 0x7fffu) / 512.0 + since * f32(rate) / 32.0, 0.0) * bitcast<f32>(row.z);
  // The last pose of a loop is the first one.
  let looped = x - floor(x / max(last, 1.0)) * last;
  let place = clamp(select(looped, x, (start & 0x8000u) != 0u), 0.0, last);
  let pose = u32(place);
  let joints = unit.parts >> 16u;
  return Moment(row.x + pose * joints, row.x + min(pose + 1u, u32(last)) * joints, place - f32(pose), bitcast<f32>(row.w));
}

fn figure_of(slot : u32, unit : Unit) -> Figure {
  let i = slot & ~FALLEN;
  var a : vec4<u32>;
  var b : vec4<u32>;
  if ((slot & FALLEN) != 0u) {
    a = fallen[i];
    b = fallen[i + 1u];
  } else {
    a = records[i];
    b = records[i + 1u];
  }
  let t = unpack2x16snorm(a.w).x;
  let lean = unpack4x8snorm(b.y).zw;
  let upright = sqrt(max(1.0 - dot(lean, lean), 0.0)) / (1.0 + t * t);
  let tint = unpack4x8unorm(b.x);
  let since = unit.scale.y - bitcast<f32>(b.z);
  let length = tint.w * 2.55;
  var figure : Figure;
  figure.at = bitcast<vec3<f32>>(a.xyz);
  figure.turn = vec4<f32>(lean.x, 2.0 * t * upright, lean.y, (1.0 - t * t) * upright);
  figure.team = to_linear(tint.rgb);
  figure.clip = moment_of(b.y & 0xffu, b.w & 0xffffu, (a.w >> 16u) & 0xffu, since, unit);
  figure.fade = select(0.0, 1.0 - since / length, since < length);
  figure.other = moment_of((b.y >> 8u) & 0xffu, b.w >> 16u, a.w >> 24u, since, unit);
  return figure;
}

fn key_of(i : u32, extent : f32) -> Key {
  let k = keys[i];
  return Key(
    vec4<f32>(unpack2x16snorm(k.x), unpack2x16snorm(k.y)),
    vec3<f32>(unpack2x16snorm(k.z), unpack2x16snorm(k.w).x) * extent,
    f32(k.w >> 16u) / 8192.0,
  );
}

fn between(a : Key, b : Key, part : f32) -> Key {
  let near = b.turn * select(1.0, -1.0, dot(a.turn, b.turn) < 0.0);
  return Key(normalize(mix(a.turn, near, part)), mix(a.at, b.at, part), mix(a.size, b.size, part));
}

fn pose_at(joint : u32, m : Moment) -> Key {
  return between(key_of(m.a + joint, m.extent), key_of(m.b + joint, m.extent), m.part);
}

fn joint_of(joint : u32, figure : Figure) -> Key {
  let own = pose_at(joint, figure.clip);
  if (figure.fade > 0.0) {
    return between(own, pose_at(joint, figure.other), figure.fade);
  }
  return own;
}

fn placed(k : Key, p : Point) -> Point {
  return Point(turned(k.turn, p.at) * k.size + k.at, turned(k.turn, p.normal));
}

fn show_troop(mesh : Vertex, p : Point, figure : Figure, unit : Unit) -> Out {
  var out : Out;
  out.at = figure.at + turned(figure.turn, p.at);
  out.position = clip_of(out.at);
  out.normal = turned(figure.turn, p.normal);
  return coloured(out, mesh, vec4<f32>(figure.team, 1.0), unit.parts & 0xffffu);
}

@vertex
fn vertex_troop(mesh : Vertex, unit : Unit, @location(4) slot : u32, @location(5) joints : vec4<u32>, @location(6) weights : vec4<f32>) -> Out {
  let figure = figure_of(slot, unit);
  let rest = Point(mesh.at.xyz * unit.scale.x, normal_of(mesh));
  var p = placed(joint_of(joints.x, figure), rest);
  if (weights.y > 0.0) {
    let q = placed(joint_of(joints.y, figure), rest);
    p = Point(mix(p.at, q.at, weights.y), mix(p.normal, q.normal, weights.y));
  }
  return show_troop(mesh, p, figure, unit);
}

// For a figure of a few pixels: one joint in the nearest pose.
@vertex
fn vertex_far(mesh : Vertex, unit : Unit, @location(4) slot : u32, @location(5) joints : vec4<u32>) -> Out {
  let figure = figure_of(slot, unit);
  let k = key_of(select(figure.clip.a, figure.clip.b, figure.clip.part > 0.5) + joints.x, figure.clip.extent);
  return show_troop(mesh, placed(k, Point(mesh.at.xyz * unit.scale.x, normal_of(mesh))), figure, unit);
}

@vertex
fn cast_troop(@location(0) at : vec4<f32>, unit : Unit, @location(4) slot : u32, @location(5) joints : vec4<u32>) -> @builtin(position) vec4<f32> {
  let figure = figure_of(slot, unit);
  let k = key_of(select(figure.clip.a, figure.clip.b, figure.clip.part > 0.5) + joints.x, figure.clip.extent);
  return clip_of(figure.at + turned(figure.turn, turned(k.turn, at.xyz * unit.scale.x) * k.size + k.at));
}
