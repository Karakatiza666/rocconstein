// The light of the sky on a surface: the colour above and the one below, mixed by the normal. A
// reflection has the same mix, so metal looks flat. `Config.shine` puts shine.wgsl in its place.
fn sky_light(s : Surface, to_eye : vec3<f32>) -> vec3<f32> {
  let sky = mix(lit.sky_down.rgb, lit.sky_up.rgb, 0.5 + 0.5 * s.normal.y);
  let f0 = mix(vec3<f32>(0.04), s.base, s.metal);
  return (s.base * (1.0 - s.metal) + f0) * sky * s.occlusion;
}
