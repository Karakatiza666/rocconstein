// The picture of a `Canvas` as a rectangle of the screen. `Stage.fit_of` puts the prelude of
// `stage` before this source. A record is 32 bytes: the rectangle in CSS pixels (x, y, width,
// height) and 16 bytes not read.
@group(1) @binding(0) var picture : texture_2d<f32>;
@group(1) @binding(1) var picture_sampler : sampler;

struct Out {
  @builtin(position) position : vec4<f32>,
  @location(0) uv : vec2<f32>,
};

@vertex
fn vertex(@builtin(vertex_index) corner : u32, @builtin(instance_index) i : u32) -> Out {
  let rect = bitcast<vec4<f32>>(records[2u * i]);
  let uv = vec2<f32>(f32(corner & 1u), f32(corner >> 1u));
  return Out(clip_of(vec3<f32>(rect.xy + uv * rect.zw, 0.0)), uv);
}

@fragment
fn fragment(in : Out) -> @location(0) vec4<f32> {
  let texel = textureSample(picture, picture_sampler, in.uv);
  return show_paint(vec4<f32>(texel.rgb * texel.a, texel.a));
}
