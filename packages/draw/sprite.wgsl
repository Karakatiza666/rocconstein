// The sprite pipeline of draw, after the prelude of `stage`. One strip of 4 vertices for each
// record: a picture, a nine-slice, a glyph, an icon, a label or a white box.
//
// A record has 2 rows in `records` (packages/draw/Pen.roc writes them):
//
// | Word | Content |
// | --- | --- |
// | 0 to 2 | the anchor |
// | 3 | cell in 16 bits, ink in 8 bits, flags in 8 bits |
// | 4 | with GLYPH: the place on the line, 2 x i16 in 1/256 em, x and y down. Else: the width, f32 |
// | 5 | the em, or the height |
// | 6 | colour |
// | 7 | the angle in 16 bits, 65536 for a full turn. 16 bits free |

// packages/text/Book.roc writes the cells and the inks.
struct Cell {
  // Texels: x and y, width and height, each 2 x u16.
  corner : u32,
  size : u32,
  // The box on a line of text in 1/512 em, y up: left and bottom, right and top, 2 x i16.
  low : u32,
  high : u32,
  // The sides of a nine-slice in texels: left, top, right, bottom, 4 x u8.
  border : u32,
  // The layer in 16 bits, the kind in 8 bits, 1 for pixel art in 8 bits.
  layer : u32,
  // Texels from the outline to the end of a field.
  spread : f32,
  // The texels of an em of a field, or the units of a texel of a nine-slice.
  scale : f32,
};

struct Ink {
  // In em: the outline and its soft edge. In CSS pixels: the smallest and the largest em.
  outline : f32,
  soft : f32,
  min_px : f32,
  max_px : f32,
  colour : u32,
  free0 : u32,
  free1 : u32,
  free2 : u32,
};

@group(1) @binding(0) var<storage, read> cells : array<Cell>;
@group(1) @binding(1) var<storage, read> inks : array<Ink>;
@group(1) @binding(2) var pictures : texture_2d_array<f32>;
@group(1) @binding(3) var field_sampler : sampler;
@group(1) @binding(4) var fields : texture_2d_array<f32>;

const WORLD = 1u;
const GLYPH = 2u;
const ADD = 4u;
const MIDDLE = 8u;
const END = 16u;
const ROUND = 32u;

// The kinds of a cell. Any other kind is a white box.
const PICTURE = 1u;
const FIELD = 2u;
const MANY = 3u;

struct Out {
  @builtin(position) position : vec4<f32>,
  // From (0, 0) at the top left of the box to (1, 1).
  @location(0) at : vec2<f32>,
  @location(1) @interpolate(flat) look : u32,
  @location(2) @interpolate(flat) colour : u32,
  // A picture: the size of the box in texels. A field: the pixels of a texel and of an em.
  @location(3) @interpolate(flat) scale : vec2<f32>,
  // The box in device pixels.
  @location(4) @interpolate(flat) size : vec2<f32>,
};

fn halves(word : u32) -> vec2<f32> {
  return vec2<f32>(f32(word & 0xffffu), f32(word >> 16u));
}

fn signed_halves(word : u32) -> vec2<f32> {
  return vec2<f32>(f32(bitcast<i32>(word << 16u) >> 16u), f32(bitcast<i32>(word) >> 16u));
}

@vertex
fn vertex(@builtin(vertex_index) v : u32, @builtin(instance_index) i : u32) -> Out {
  let a = records[2u * i];
  let b = records[2u * i + 1u];
  let flags = a.w >> 24u;
  let cell = cells[a.w & 0xffffu];
  let ink = inks[(a.w >> 16u) & 0xffu];
  let kind = (cell.layer >> 16u) & 0xffu;
  let corner = vec2<f32>(f32(v & 1u), f32(v >> 1u));
  var clip = clip_of(bitcast<vec3<f32>>(a.xyz));
  var out : Out;
  out.at = corner;
  out.look = a.w;
  out.colour = b.z;
  if (clip.w <= 0.0) {
    // Behind the eye: all corners at one point, outside of the picture.
    out.position = vec4<f32>(2.0, 2.0, 2.0, 1.0);
    return out;
  }
  // The device pixels of a unit of the size.
  let unit = select(view.size.z, view.size.w / clip.w, (flags & WORLD) != 0u);
  var height = bitcast<f32>(b.y) * unit;
  // The corner in device pixels from the anchor, y down.
  var offset : vec2<f32>;
  if ((flags & GLYPH) != 0u) {
    height = max(height, ink.min_px * view.size.z);
    if (ink.max_px > 0.0) {
      height = min(height, ink.max_px * view.size.z);
    }
    let low = signed_halves(cell.low) / 512.0;
    let high = signed_halves(cell.high) / 512.0;
    var place = signed_halves(b.x) / 256.0;
    if ((flags & MIDDLE) != 0u) {
      place.x -= (low.x + high.x) * 0.5;
    }
    if ((flags & END) != 0u) {
      place.x -= high.x - cell.spread / max(cell.scale, 1.0);
    }
    offset = (place + mix(vec2<f32>(low.x, -high.y), vec2<f32>(high.x, -low.y), corner)) * height;
    out.scale = vec2<f32>(height / max(cell.scale, 1.0), height);
    out.size = (high - low) * height;
  } else {
    let size = vec2<f32>(bitcast<f32>(b.x) * unit, height);
    var reach = vec2<f32>(1.0);
    out.size = size;
    if (kind == FIELD) {
      // The ink fills the box, so the space around it lies outside.
      let texels = halves(cell.size);
      let inked = max(texels - 2.0 * cell.spread, vec2<f32>(1.0));
      reach = texels / inked;
      out.scale = vec2<f32>(min(size.x / inked.x, size.y / inked.y), height);
    } else {
      out.scale = size / (unit * max(cell.scale, 1e-6));
    }
    let turn = f32(b.w & 0xffffu) * 6.2831853 / 65536.0;
    let p = (corner - 0.5) * size * reach;
    offset = vec2<f32>(cos(turn) * p.x - sin(turn) * p.y, sin(turn) * p.x + cos(turn) * p.y);
  }
  clip.x += offset.x * 2.0 / view.size.x * clip.w;
  clip.y -= offset.y * 2.0 / view.size.y * clip.w;
  out.position = clip;
  return out;
}

// The texel of a nine-slice along one axis, and its change for a step of 1 of `at`: `at` and
// `size` in texels of the box, `length` in texels of the picture. The sides keep their size, and
// shrink when the box is too small.
fn slice(at : f32, size : f32, low : f32, high : f32, length : f32) -> vec2<f32> {
  let shrink = min(1.0, size / max(low + high, 1e-6));
  let first = low * shrink;
  let last = high * shrink;
  if (at < first) {
    return vec2<f32>(at, 1.0) / shrink;
  }
  if (at > size - last) {
    return vec2<f32>(length - (size - at) / shrink, 1.0 / shrink);
  }
  // A stretched texel of a side would show as a smear, so the middle takes only its own texels.
  let rate = (length - low - high) / max(size - first - last, 1e-6);
  let middle = low + (at - first) * rate;
  return vec2<f32>(clamp(middle, low + 0.5, max(low, length - high - 1.0) + 0.5), rate);
}

// The place to read a texel of pixel art, so that the mix of two texels is one device pixel
// wide. `step` is the way of a device pixel in texels. All texels then have the same size, also
// when a texel is no whole number of pixels, and they do not flicker when they move. A picture
// that is drawn smaller than its texels gets the smooth filter.
fn sharp(at : vec2<f32>, step : vec2<f32>) -> vec2<f32> {
  let edge = floor(at + 0.5);
  return edge + clamp((at - edge) / clamp(step, vec2<f32>(1e-6), vec2<f32>(1.0)), vec2<f32>(-0.5), vec2<f32>(0.5));
}

// The picture at the texel `at` of a cell, premultiplied. The texels have straight alpha, so
// they are multiplied before they are mixed. No texel comes from outside of the cell.
fn picture(cell : Cell, at : vec2<f32>) -> vec4<f32> {
  let corner = halves(cell.corner);
  let last = halves(cell.size) - 1.0;
  let layer = cell.layer & 0xffffu;
  let p = at - 0.5;
  let base = floor(p);
  let part = p - base;
  var sum = vec4<f32>(0.0);
  for (var i = 0u; i < 4u; i++) {
    let next = vec2<f32>(f32(i & 1u), f32(i >> 1u));
    let c = textureLoad(pictures, vec2<i32>(corner + clamp(base + next, vec2<f32>(0.0), last)), layer, 0);
    let w = mix(1.0 - part, part, next);
    sum += vec4<f32>(c.rgb * c.a, c.a) * w.x * w.y;
  }
  return sum;
}

// The ink of a field at the texel `at` of a cell, premultiplied.
fn inked(cell : Cell, kind : u32, ink : Ink, colour : u32, at : vec2<f32>, scale : vec2<f32>) -> vec4<f32> {
  let corner = halves(cell.corner);
  let inside = clamp(at, vec2<f32>(0.5), halves(cell.size) - 0.5);
  let layer = cell.layer & 0xffffu;
  // The field of the fill, and the one of the outline.
  var near : f32;
  var far : f32;
  if (kind == FIELD) {
    near = textureSampleLevel(fields, field_sampler, (corner + inside) / vec2<f32>(textureDimensions(fields)), layer, 0.0).r;
    far = near;
  } else {
    let t = textureSampleLevel(pictures, field_sampler, (corner + inside) / vec2<f32>(textureDimensions(pictures)), layer, 0.0);
    near = max(min(t.r, t.g), min(max(t.r, t.g), t.b));
    far = t.a;
  }
  // Device pixels from one end of a field to the other. The outline of the glyph is at 0.5.
  let pixels = 2.0 * cell.spread * scale.x;
  let fill = clamp((near - 0.5) * pixels + 0.5, 0.0, 1.0);
  let tint = unpack4x8unorm(colour);
  var paint = vec4<f32>(tint.rgb, 1.0) * fill;
  if (ink.outline + ink.soft > 0.0) {
    let edge = (far - 0.5) * pixels + ink.outline * scale.y;
    let soft = ink.soft * scale.y;
    let cover = select(clamp(edge + 0.5, 0.0, 1.0), clamp(1.0 + edge / max(soft, 1e-6), 0.0, 1.0), soft > 1.0);
    paint += paint_of(ink.colour) * cover * (1.0 - fill);
  }
  return paint * tint.a;
}

@fragment
fn fragment(in : Out) -> @location(0) vec4<f32> {
  let flags = in.look >> 24u;
  let cell = cells[in.look & 0xffffu];
  let kind = (cell.layer >> 16u) & 0xffu;
  var paint : vec4<f32>;
  if (kind == FIELD || kind == MANY) {
    paint = inked(cell, kind, inks[(in.look >> 16u) & 0xffu], in.colour, in.at * halves(cell.size), in.scale);
  } else {
    var tint = unpack4x8unorm(in.colour);
    if ((flags & GLYPH) != 0u) {
      // An image or an emoji in a text keeps its colours.
      tint = vec4<f32>(1.0, 1.0, 1.0, tint.a);
    }
    paint = vec4<f32>(tint.rgb * tint.a, tint.a);
    if (kind == PICTURE) {
      let texels = halves(cell.size);
      var at = in.at * texels;
      var step = texels / max(in.size, vec2<f32>(1e-6));
      if (cell.border != 0u && (flags & GLYPH) == 0u) {
        let border = (vec4<u32>(cell.border) >> vec4<u32>(0u, 8u, 16u, 24u)) & vec4<u32>(0xffu);
        let p = in.at * in.scale;
        let x = slice(p.x, in.scale.x, f32(border.x), f32(border.z), texels.x);
        let y = slice(p.y, in.scale.y, f32(border.y), f32(border.w), texels.y);
        at = vec2<f32>(x.x, y.x);
        step = vec2<f32>(x.y, y.y) * in.scale / max(in.size, vec2<f32>(1e-6));
      }
      if (cell.layer >= 0x1000000u) {
        at = sharp(at, step);
      }
      paint *= picture(cell, at);
    }
  }
  if ((flags & ROUND) != 0u) {
    // The distance to the ellipse, about one device pixel wide at the edge.
    let from_middle = length(2.0 * in.at - 1.0);
    paint *= clamp((1.0 - from_middle) * 0.5 * min(in.size.x, in.size.y) + 0.5, 0.0, 1.0);
  }
  if ((flags & ADD) != 0u) {
    paint.a = 0.0;
  }
  return show_paint(paint);
}
