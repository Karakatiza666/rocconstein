// For display.wgsl: the main picture with the tone curve, where it has the size of the target or less.
fn shown(uv : vec2<f32>, glow : vec3<f32>) -> vec3<f32> {
  return tone(textureSampleLevel(picture, picture_sampler, uv, 0.0).rgb + glow);
}
