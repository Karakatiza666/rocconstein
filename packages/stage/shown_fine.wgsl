// For display.wgsl, in place of shown_one.wgsl: a main picture that is larger than the target. Four
// places of a pixel are blended after the tone curve, so the edge of a bright thing stays smooth too.
fn shown(uv : vec2<f32>, glow : vec3<f32>) -> vec3<f32> {
  let part = 0.25 / view.size.xy;
  var sum = vec3<f32>(0.0);
  for (var i = 0u; i < 4u; i++) {
    let side = vec2<f32>(f32(i & 1u), f32(i >> 1u)) * 2.0 - 1.0;
    sum += tone(textureSampleLevel(picture, picture_sampler, uv + side * part, 0.0).rgb + glow);
  }
  return sum * 0.25;
}
