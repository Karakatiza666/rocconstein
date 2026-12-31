// `light_surface` with `Config.haze`. Stage.roc gives the function of surface.wgsl or veil.wgsl the
// name `clear_light`, and declares `haze_bits` with the numbers of the config: the bits of `near`
// and `far`, and the colour (sRGB, r in the low byte).

// All light of the frame on a surface, in linear light. Give the result to `show_light`.
fn light_surface(s : Surface) -> vec3<f32> {
  let range = bitcast<vec2<f32>>(haze_bits.xy);
  let part = smoothstep(range.x, range.y, distance(s.at, view.eye.xyz));
  return mix(clear_light(s), linear_of(haze_bits.z).rgb, part);
}
