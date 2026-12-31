// The two lights of the sky for shine.wgsl, with `Stage.sky_shine`: the two colours of `Ambient`.
fn matte_sky(n : vec3<f32>) -> vec3<f32> {
  return mix(lit.sky_down.rgb, lit.sky_up.rgb, 0.5 + 0.5 * n.y);
}

fn mirrored_sky(d : vec3<f32>, rough : f32) -> vec3<f32> {
  return mix(lit.sky_down.rgb, lit.sky_up.rgb, upper_part(d.y, rough));
}
