// `light_surface` with `Config.veil`, in place of surface.wgsl. `view.free[0]` has the x and z of
// the corner of the first cell, and 1 over the size of all cells in x and in z (`put_view`). A
// texel is one cell: 0 dark, 1 lit.
@group(0) @binding(5) var veil_map : texture_2d<f32>;
@group(0) @binding(6) var veil_sampler : sampler;

fn veil_light(at : vec3<f32>) -> f32 {
  return textureSampleLevel(veil_map, veil_sampler, (at.xz - view.free[0].xy) * view.free[0].zw, 0.0).r;
}

// All light of the frame on a surface, in linear light. Give the result to `show_light`.
fn light_surface(s : Surface) -> vec3<f32> {
  let to_eye = normalize(view.eye.xyz - s.at);
  var light = sky_light(s, to_eye) + light_lamps(s, to_eye);
  if (dot(s.normal, lit.sun.xyz) > 0.0) {
    light += light_from(s, to_eye, lit.sun.xyz, lit.sun_colour.rgb) * sun_shadow(s.at, s.normal);
  }
  return light * veil_light(s.at);
}
