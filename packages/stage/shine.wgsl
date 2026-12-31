// `sky_light` with `Config.shine`, in place of sky.wgsl: a reflection has the colour of the sky or
// of the ground by its direction. shine_plain.wgsl or sky_map.wgsl comes with it and has
// `matte_sky`, the light on a matte surface, and `mirrored_sky`. tests/gpu/StageCases.roc has the twin in Roc.

// The part of the upper colour in a reflection. `up` is the y of its direction. A mirror shows a
// sharp horizon, and a rough surface the mix that matte light has.
fn upper_part(up : f32, rough : f32) -> f32 {
  return clamp(0.5 + 0.5 * up / max(rough, 0.05), 0.0, 1.0);
}

// The part of the light from the reflected direction that reaches the eye: x times the colour of
// the reflection at normal incidence, plus y. `nv` is the cosine between the normal and the eye.
// Karis, "Physically Based Shading on Mobile", 2014.
fn sky_curve(rough : f32, nv : f32) -> vec2<f32> {
  let r = rough * vec4<f32>(-1.0, -0.0275, -0.572, 0.022) + vec4<f32>(1.0, 0.0425, 1.04, -0.04);
  let a = min(r.x * r.x, exp2(-9.28 * nv)) * r.x + r.y;
  return vec2<f32>(-1.04, 1.04) * a + r.zw;
}

fn sky_light(s : Surface, to_eye : vec3<f32>) -> vec3<f32> {
  let mirrored = mirrored_sky(reflect(-to_eye, s.normal), s.rough);
  let part = sky_curve(s.rough, max(dot(s.normal, to_eye), 0.0));
  let f0 = mix(vec3<f32>(0.04), s.base, s.metal);
  return (s.base * (1.0 - s.metal) * matte_sky(s.normal) + (f0 * part.x + part.y) * mirrored) * s.occlusion;
}
