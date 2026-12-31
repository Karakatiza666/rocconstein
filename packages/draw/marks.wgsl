// Flat pictures on the ground: rings, discs, framed squares and images of a book. `Stage.fit_of`
// puts the prelude of `stage` before this source (packages/draw/Marks.roc writes the records).
//
// A flat mark is 2 rows in `records`: the middle and the colour, then the half sizes, the normal
// of the ground (x and z, 2 x snorm16) and a word with the angle in the low 16 bits (65536 for a
// full turn). Its high half has the shape in 8 bits and the width of the band in 8 bits, of
// 255 for the half size. For a picture, the high half is the cell of the book.
//
// A draped mark is 24 rows: colour, the middle x and z, the half sizes, the angle and shape
// word, 2 words free, and the heights of 9 x 9 points from word 8 on.

// The cells of packages/text/Book.roc, as in sprite.wgsl.
struct Cell {
  corner : u32,
  size : u32,
  low : u32,
  high : u32,
  border : u32,
  layer : u32,
  spread : f32,
  scale : f32,
};

@group(1) @binding(0) var<storage, read> cells : array<Cell>;
@group(1) @binding(2) var pictures : texture_2d_array<f32>;
@group(1) @binding(3) var picture_sampler : sampler;

struct Out {
  @builtin(position) position : vec4<f32>,
  // -1 to 1 over the mark.
  @location(0) uv : vec2<f32>,
  @location(1) @interpolate(flat) colour : u32,
  // The high half of the angle word.
  @location(2) @interpolate(flat) kind : u32,
};

struct PictureOut {
  @builtin(position) position : vec4<f32>,
  @location(0) texel : vec2<f32>,
  @location(1) @interpolate(flat) colour : u32,
  @location(2) @interpolate(flat) layer : u32,
};

fn turn_of(word : u32) -> vec2<f32> {
  let angle = f32(word & 0xffffu) * (6.2831853 / 65536.0);
  return vec2<f32>(cos(angle), sin(angle));
}

// The place of the point (u, v) of a mark before it is put on the ground: a turn about +y, in
// which u goes along +x and v along +z at angle 0.
fn spread(uv : vec2<f32>, half : vec2<f32>, turn : vec2<f32>) -> vec2<f32> {
  let p = uv * half;
  return vec2<f32>(turn.x * p.x + turn.y * p.y, turn.x * p.y - turn.y * p.x);
}

// A little above the ground and nearer to the eye, so that the ground does not cut the mark.
fn above(at : vec3<f32>) -> vec4<f32> {
  var p = clip_of(at + vec3<f32>(0.0, 0.03, 0.0));
  if (view.forward.w > 0.5) {
    p.z *= 1.004;
  }
  return p;
}

fn corner_uv(corner : u32) -> vec2<f32> {
  return vec2<f32>(f32(corner & 1u), f32(corner >> 1u)) * 2.0 - 1.0;
}

// The point of the flat mark `i` at (u, v) on the plane of the ground there.
fn on_ground(a : vec4<u32>, b : vec4<u32>, uv : vec2<f32>) -> vec3<f32> {
  let flat_at = spread(uv, bitcast<vec2<f32>>(b.xy), turn_of(b.w));
  let n = unpack2x16snorm(b.z);
  let up = sqrt(max(1.0 - dot(n, n), 0.04));
  return bitcast<vec3<f32>>(a.xyz) + vec3<f32>(flat_at.x, -dot(n, flat_at) / up, flat_at.y);
}

@vertex
fn vertex(@builtin(vertex_index) corner : u32, @builtin(instance_index) i : u32) -> Out {
  let a = records[2u * i];
  let b = records[2u * i + 1u];
  let uv = corner_uv(corner);
  return Out(above(on_ground(a, b, uv)), uv, a.w, b.w >> 16u);
}

@vertex
fn picture_vertex(@builtin(vertex_index) corner : u32, @builtin(instance_index) i : u32) -> PictureOut {
  let a = records[2u * i];
  let b = records[2u * i + 1u];
  let uv = corner_uv(corner);
  let cell = cells[b.w >> 16u];
  let origin = vec2<f32>(f32(cell.corner & 0xffffu), f32(cell.corner >> 16u));
  let span = vec2<f32>(f32(cell.size & 0xffffu), f32(cell.size >> 16u));
  // The top of the picture is toward +z.
  let part = vec2<f32>(0.5 - 0.5 * uv.x, 0.5 - 0.5 * uv.y);
  return PictureOut(above(on_ground(a, b, uv)), origin + part * span, a.w, cell.layer & 0xffffu);
}

// The word `i` of the draped mark that starts at row `row`.
fn word(row : u32, i : u32) -> u32 {
  return records[row + i / 4u][i % 4u];
}

@vertex
fn draped_vertex(@builtin(vertex_index) vertex : u32, @builtin(instance_index) base : u32) -> Out {
  // 8 x 8 squares of 2 triangles for each mark.
  let row = 2u * base + 24u * (vertex / 384u);
  let square = (vertex % 384u) / 6u;
  let k = vertex % 6u;
  let at = vec2<u32>(square % 8u + select(0u, 1u, k == 1u || k == 4u || k == 5u), square / 8u + select(0u, 1u, k == 2u || k == 3u || k == 5u));
  let uv = vec2<f32>(at) * 0.25 - 1.0;
  let shape = word(row, 5u);
  let flat_at = spread(uv, vec2<f32>(bitcast<f32>(word(row, 3u)), bitcast<f32>(word(row, 4u))), turn_of(shape));
  let height = bitcast<f32>(word(row, 8u + at.x + 9u * at.y));
  let middle = vec2<f32>(bitcast<f32>(word(row, 1u)), bitcast<f32>(word(row, 2u)));
  return Out(above(vec3<f32>(middle.x + flat_at.x, height, middle.y + flat_at.y)), uv, word(row, 0u), shape >> 16u);
}

@fragment
fn fragment(in : Out) -> @location(0) vec4<f32> {
  let shape = in.kind & 0xffu;
  let band = f32(in.kind >> 8u) / 255.0;
  // 0 in the middle, 1 on the outline: a circle for the ring and the disc, else a square.
  let d = select(length(in.uv), max(abs(in.uv.x), abs(in.uv.y)), shape >= 2u);
  let soft = max(fwidth(d), 0.0001);
  let inside = clamp((1.0 - d) / soft + 0.5, 0.0, 1.0);
  let rim = inside * clamp((d - (1.0 - band)) / soft + 0.5, 0.0, 1.0);
  // The distance along +v from the line of the arrow, which goes from its tip at (0, 1) to its ends
  // at (1, 0) and (-1, 0).
  let bent = 1.0 - abs(in.uv.x) - in.uv.y;
  let edge = max(fwidth(bent), 0.0001);
  // A ring has its band only. A disc and a bar are full. A frame has its band and a faint inside.
  var cover = rim;
  if (shape == 1u || shape == 3u) {
    cover = inside;
  } else if (shape == 4u) {
    cover = inside * clamp(bent / edge + 0.5, 0.0, 1.0) * clamp((0.7 - bent) / edge + 0.5, 0.0, 1.0);
  } else if (shape == 2u) {
    cover = max(rim, 0.35 * inside);
  }
  let c = linear_of(in.colour);
  return show_light(c.rgb, c.a * cover);
}

@fragment
fn picture_fragment(in : PictureOut) -> @location(0) vec4<f32> {
  let size = vec2<f32>(textureDimensions(pictures));
  let texel = textureSample(pictures, picture_sampler, in.texel / size, in.layer);
  let tint = linear_of(in.colour);
  return show_light(to_linear(texel.rgb) * tint.rgb, texel.a * tint.a);
}
