// The first draw of the display pass of `Hdr`: tone mapping of the main picture, on a triangle
// that covers the target.
@group(1) @binding(0) var picture : texture_2d<f32>;
@group(1) @binding(1) var picture_sampler : sampler;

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
