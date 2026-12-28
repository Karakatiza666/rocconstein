// The prelude of `stage`, part 3, for the world phases of `Direct`: tone mapping in the shader
// that draws.

// The output for linear light with straight alpha.
fn show_light(colour : vec3<f32>, alpha : f32) -> vec4<f32> {
  return vec4<f32>(to_srgb(tone(colour)) * alpha, alpha);
}

// The output for encoded colour with premultiplied alpha: sprites and glyphs. An additive
// paint has colour above its alpha.
fn show_paint(paint : vec4<f32>) -> vec4<f32> {
  let cover = max(paint.a, max(paint.r, max(paint.g, paint.b)));
  if (cover <= 0.0) {
    return vec4<f32>(0.0);
  }
  return vec4<f32>(to_srgb(tone(to_linear(paint.rgb / cover))) * cover, paint.a);
}
