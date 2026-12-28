// The first draw of the display pass of `Hdr`: tone mapping of the main picture, on a triangle
// that covers the target.
@group(1) @binding(0) var picture : texture_2d<f32>;
@group(1) @binding(1) var picture_sampler : sampler;
// The sum of the 4 levels of bloom.wgsl. Only `fragment_bloom` has it.
@group(1) @binding(2) var bloom : texture_2d<f32>;

// The strength of the average of the 4 levels.
const bloom_strength : f32 = 0.25;

struct Corner {
  @builtin(position) position : vec4<f32>,
  @location(0) uv : vec2<f32>,
};

@vertex
fn vertex(@builtin(vertex_index) i : u32) -> Corner {
  let uv = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
  return Corner(vec4<f32>(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.0, 1.0), uv);
}

@fragment
fn fragment(in : Corner) -> @location(0) vec4<f32> {
  let light = textureSampleLevel(picture, picture_sampler, in.uv, 0.0).rgb;
  return vec4<f32>(to_srgb(tone(light)), 1.0);
}

@fragment
fn fragment_bloom(in : Corner) -> @location(0) vec4<f32> {
  let light = textureSampleLevel(picture, picture_sampler, in.uv, 0.0).rgb;
  let glow = textureSampleLevel(bloom, picture_sampler, in.uv, 0.0).rgb * (bloom_strength / 4.0);
  return vec4<f32>(to_srgb(tone(light + glow)), 1.0);
}
