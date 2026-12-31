// All light of the frame on a surface, in linear light. Give the result to `show_light`.
fn light_surface(s : Surface) -> vec3<f32> {
  let to_eye = normalize(view.eye.xyz - s.at);
  var light = sky_light(s, to_eye) + light_lamps(s, to_eye);
  if (dot(s.normal, lit.sun.xyz) > 0.0) {
    light += light_from(s, to_eye, lit.sun.xyz, lit.sun_colour.rgb) * sun_shadow(s.at, s.normal);
  }
  return light;
}
