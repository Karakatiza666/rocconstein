// The bloom of `Hdr`: light brighter than white spreads to the pixels around it. Each of 4 passes
// halves the picture. Then each of 3 passes adds a small picture to the next larger one, and
// `display.wgsl` adds the last result to the main picture. The filters are from Jimenez, "Next
// Generation Post Processing in Call of Duty: Advanced Warfare", 2014.
@group(1) @binding(0) var source : texture_2d<f32>;
@group(1) @binding(1) var source_sampler : sampler;

struct Corner {
  @builtin(position) position : vec4<f32>,
  @location(0) uv : vec2<f32>,
};

@vertex
fn vertex(@builtin(vertex_index) i : u32) -> Corner {
  let uv = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
  return Corner(vec4<f32>(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.0, 1.0), uv);
}

// The source at `offset` texels from `uv`.
fn tap(uv : vec2<f32>, offset : vec2<f32>) -> vec3<f32> {
  return textureSampleLevel(source, source_sampler, uv + offset / vec2<f32>(textureDimensions(source)), 0.0).rgb;
}

// Five overlapping squares of 4 x 4 texels: the middle one, then the corners.
fn squares(uv : vec2<f32>) -> array<vec3<f32>, 5> {
  let a = tap(uv, vec2<f32>(-2.0, -2.0));
  let b = tap(uv, vec2<f32>(0.0, -2.0));
  let c = tap(uv, vec2<f32>(2.0, -2.0));
  let d = tap(uv, vec2<f32>(-2.0, 0.0));
  let e = tap(uv, vec2<f32>(0.0, 0.0));
  let f = tap(uv, vec2<f32>(2.0, 0.0));
  let g = tap(uv, vec2<f32>(-2.0, 2.0));
  let h = tap(uv, vec2<f32>(0.0, 2.0));
  let i = tap(uv, vec2<f32>(2.0, 2.0));
  let j = tap(uv, vec2<f32>(-1.0, -1.0));
  let k = tap(uv, vec2<f32>(1.0, -1.0));
  let l = tap(uv, vec2<f32>(-1.0, 1.0));
  let m = tap(uv, vec2<f32>(1.0, 1.0));
  return array<vec3<f32>, 5>((j + k + l + m) * 0.25, (a + b + d + e) * 0.25, (b + c + e + f) * 0.25, (d + e + g + h) * 0.25, (e + f + h + i) * 0.25);
}

// The part of the light that is brighter than white. The rest does not spread, so a picture
// with no bright light looks as in `Direct`.
fn above_white(light : vec3<f32>) -> vec3<f32> {
  let peak = max(light.r, max(light.g, light.b));
  return light * (max(peak - 1.0, 0.0) / max(peak, 1.0));
}

// The first pass. A square counts less the brighter it is, so that a single bright pixel does
// not flicker as a large spot.
@fragment
fn first(in : Corner) -> @location(0) vec4<f32> {
  let s = squares(in.uv);
  var sum = vec3<f32>(0.0);
  var weights = 0.0;
  for (var i = 0; i < 5; i++) {
    let weight = select(0.125, 0.5, i == 0) / (1.0 + max(s[i].r, max(s[i].g, s[i].b)));
    sum += above_white(s[i]) * weight;
    weights += weight;
  }
  return vec4<f32>(sum / weights, 1.0);
}

@fragment
fn smaller(in : Corner) -> @location(0) vec4<f32> {
  let s = squares(in.uv);
  return vec4<f32>(s[0] * 0.5 + (s[1] + s[2] + s[3] + s[4]) * 0.125, 1.0);
}

// A tent of 3 x 3 texels of the smaller picture. The pipeline adds it to the target.
@fragment
fn larger(in : Corner) -> @location(0) vec4<f32> {
  let sides = tap(in.uv, vec2<f32>(-1.0, 0.0)) + tap(in.uv, vec2<f32>(1.0, 0.0)) + tap(in.uv, vec2<f32>(0.0, -1.0)) + tap(in.uv, vec2<f32>(0.0, 1.0));
  let corners = tap(in.uv, vec2<f32>(-1.0, -1.0)) + tap(in.uv, vec2<f32>(1.0, -1.0)) + tap(in.uv, vec2<f32>(-1.0, 1.0)) + tap(in.uv, vec2<f32>(1.0, 1.0));
  return vec4<f32>(tap(in.uv, vec2<f32>(0.0)) * 0.25 + sides * 0.125 + corners * 0.0625, 0.0);
}
