// The prelude of `stage`, part 3, where the target holds encoded colour and nothing maps tones:
// `Flat`, and the phases `Over` and `Screen` of each picture.

// The output for linear light with straight alpha.
fn show_light(colour : vec3<f32>, alpha : f32) -> vec4<f32> {
  return vec4<f32>(to_srgb(colour) * alpha, alpha);
}

// The output for encoded colour with premultiplied alpha: sprites and glyphs.
fn show_paint(paint : vec4<f32>) -> vec4<f32> {
  return paint;
}
