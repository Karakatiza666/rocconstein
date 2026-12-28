// The prelude of `stage`, part 1: the view, the records and the colours. `Stage.fit_of` puts the
// prelude before the source of a package. The README lists the names.
struct View {
  // From a position relative to the eye to clip space.
  to_clip : mat4x4<f32>,
  // xyz: the eye in the world.
  eye : vec4<f32>,
  // The width and height of the target in pixels, the pixels of a CSS pixel, and the pixels of
  // a unit (at distance 1 for a perspective view).
  size : vec4<f32>,
  // The unit axes of the picture. In w: near, far, and 1 for a perspective view.
  right : vec4<f32>,
  up : vec4<f32>,
  forward : vec4<f32>,
  free : array<vec4<f32>, 7>,
};

@group(0) @binding(0) var<uniform> view : View;
@group(2) @binding(0) var<storage, read> records : array<vec4<u32>>;

// The clip position of a point in the world, in CSS pixels in the phase `Screen`.
fn clip_of(at : vec3<f32>) -> vec4<f32> {
  return view.to_clip * vec4<f32>(at - view.eye.xyz, 1.0);
}

fn to_linear(c : vec3<f32>) -> vec3<f32> {
  return select(pow((c + 0.055) / 1.055, vec3<f32>(2.4)), c / 12.92, c <= vec3<f32>(0.04045));
}

fn to_srgb(c : vec3<f32>) -> vec3<f32> {
  let x = clamp(c, vec3<f32>(0.0), vec3<f32>(1.0));
  return select(1.055 * pow(x, vec3<f32>(1.0 / 2.4)) - 0.055, 12.92 * x, x <= vec3<f32>(0.0031308));
}

// A colour of the API (sRGB, r in the low byte) in linear light, with straight alpha.
fn linear_of(colour : u32) -> vec4<f32> {
  let c = unpack4x8unorm(colour);
  return vec4<f32>(to_linear(c.rgb), c.a);
}

// A colour of the API as encoded colour with premultiplied alpha, for `show_paint`.
fn paint_of(colour : u32) -> vec4<f32> {
  let c = unpack4x8unorm(colour);
  return vec4<f32>(c.rgb * c.a, c.a);
}

// `v` turned by the unit quaternion `q`.
fn turned(q : vec4<f32>, v : vec3<f32>) -> vec3<f32> {
  let t = 2.0 * cross(q.xyz, v);
  return v + q.w * t + cross(q.xyz, t);
}

// Neutral tone mapping of Khronos: colours below 0.76 keep their hue and contrast.
fn tone(colour : vec3<f32>) -> vec3<f32> {
  let low = min(colour.r, min(colour.g, colour.b));
  let c = colour - select(0.04, low - 6.25 * low * low, low < 0.08);
  let peak = max(c.r, max(c.g, c.b));
  if (peak < 0.76) {
    return c;
  }
  let squeezed = 1.0 - 0.0576 / (peak - 0.52);
  let grey = 1.0 - 1.0 / (0.15 * (peak - squeezed) + 1.0);
  return mix(c * squeezed / peak, vec3<f32>(squeezed), grey);
}
