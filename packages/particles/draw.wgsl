// The draw of a population, after the prelude of `stage` and the struct `Particle` of
// StepsGpu.roc. One strip of 4 vertices for each slot, which faces the camera. A dead slot has
// no area.

// A squared length up to this counts as 0. It is a normal F32, so a GPU that flushes denormal
// numbers to 0 takes the same branch and does not divide by 0.
const TINY : f32 = 1.0e-30;

// Particles.roc writes the styles.
struct Style {
  // The width of a young and of an old particle.
  young_size : f32,
  old_size : f32,
  // The seconds of travel that a particle is longer than wide.
  stretch : f32,
  // A factor of the light.
  light : f32,
  young_colour : u32,
  old_colour : u32,
  // 0 for a glow, 1 for a disc, 2 for the picture `cell`.
  kind : u32,
  // The cell in 16 bits, then 1 to add the light.
  cell : u32,
};

// A cell of a book as in packages/draw/sprite.wgsl, with the fields that a picture needs.
struct Cell {
  corner : u32,
  size : u32,
  box : vec2<u32>,
  border : u32,
  layer : u32,
  field : vec2<f32>,
};

@group(1) @binding(0) var<storage, read> cells : array<Cell>;
@group(1) @binding(2) var pictures : texture_2d_array<f32>;
@group(3) @binding(0) var<storage, read> particles : array<Particle>;
@group(3) @binding(1) var<uniform> styles : array<Style, 16>;

struct Out {
  @builtin(position) position : vec4<f32>,
  // From (0, 0) at the top left to (1, 1).
  @location(0) at : vec2<f32>,
  @location(1) @interpolate(flat) style : u32,
  // Encoded, straight alpha.
  @location(2) @interpolate(flat) colour : vec4<f32>,
};

@vertex
fn vertex(@builtin(vertex_index) v : u32, @builtin(instance_index) i : u32) -> Out {
  let p = particles[i];
  var out : Out;
  out.style = p.look & 15u;
  out.at = vec2<f32>(f32(v & 1u), f32(v >> 1u));
  if (p.life <= 0.0) {
    out.position = vec4<f32>(2.0, 2.0, 2.0, 1.0);
    return out;
  }
  let style = styles[out.style];
  let whole = max(f32(p.look >> 8u) * 0.001, 0.001);
  let age = clamp(1.0 - p.life / whole, 0.0, 1.0);
  let size = mix(style.young_size, style.old_size, age);
  out.colour = mix(unpack4x8unorm(style.young_colour), unpack4x8unorm(style.old_colour), age);
  let velocity = vec3<f32>(p.vx, p.vy, p.vz);
  // The velocity in the plane of the picture. A stretched particle lies along it.
  let seen = vec2<f32>(dot(velocity, view.right.xyz), dot(velocity, view.up.xyz));
  let speed2 = dot(seen, seen);
  let speed = sqrt(speed2);
  var along = vec2<f32>(1.0, 0.0);
  var reach = size;
  if (style.stretch > 0.0 && speed2 > TINY) {
    along = seen / speed;
    reach = size + style.stretch * speed;
  }
  let corner = vec2<f32>((out.at.x - 0.5) * reach, (0.5 - out.at.y) * size);
  let turned_corner = vec2<f32>(along.x * corner.x - along.y * corner.y, along.y * corner.x + along.x * corner.y);
  out.position = clip_of(vec3<f32>(p.x, p.y, p.z) + view.right.xyz * turned_corner.x + view.up.xyz * turned_corner.y);
  return out;
}

// The picture of a cell at `at`, premultiplied. The texels have straight alpha, so they are
// multiplied before they are mixed. No texel comes from outside of the cell.
fn picture(cell : Cell, at : vec2<f32>) -> vec4<f32> {
  let corner = vec2<f32>(f32(cell.corner & 0xffffu), f32(cell.corner >> 16u));
  let size = vec2<f32>(f32(cell.size & 0xffffu), f32(cell.size >> 16u));
  let p = at * size - 0.5;
  let base = floor(p);
  let part = p - base;
  var sum = vec4<f32>(0.0);
  for (var i = 0u; i < 4u; i++) {
    let next = vec2<f32>(f32(i & 1u), f32(i >> 1u));
    let c = textureLoad(pictures, vec2<i32>(corner + clamp(base + next, vec2<f32>(0.0), size - 1.0)), cell.layer & 0xffffu, 0);
    let w = mix(1.0 - part, part, next);
    sum += vec4<f32>(c.rgb * c.a, c.a) * w.x * w.y;
  }
  return sum;
}

@fragment
fn fragment(in : Out) -> @location(0) vec4<f32> {
  let r = length(in.at * 2.0 - 1.0);
  let edge = max(fwidth(r), 1e-6);
  let style = styles[in.style];
  var paint = vec4<f32>(in.colour.rgb, 1.0) * in.colour.a;
  if (style.kind == 0u) {
    let left = max(1.0 - r, 0.0);
    paint *= left * left;
  } else if (style.kind == 1u) {
    paint *= clamp((1.0 - r) / edge, 0.0, 1.0);
  } else {
    let cell = cells[style.cell & 0xffffu];
    // Another kind of cell than a picture is a white box.
    if (((cell.layer >> 16u) & 0xffu) == 1u) {
      paint *= picture(cell, in.at);
    }
  }
  if (style.cell >= 0x10000u) {
    paint.a = 0.0;
  }
  let shown = show_paint(paint);
  return vec4<f32>(shown.rgb * style.light, shown.a);
}
