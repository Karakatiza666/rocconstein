// The two lights of the sky for shine.wgsl, with `Stage.sky_map`: a map of a real sky, times the
// colours of `Ambient`. A white map gives what shine_plain.wgsl gives. packages/gltf/Sky.roc of the
// build makes the map and has its layout.
@group(0) @binding(8) var sky_texture : texture_2d<f32>;
@group(0) @binding(9) var sky_sampler : sampler;
@group(0) @binding(10) var<uniform> sky_numbers : array<vec4<f32>, 9>;

fn matte_sky(n : vec3<f32>) -> vec3<f32> {
  let k = sky_numbers;
  let light = k[0].rgb + k[1].rgb * n.y + k[2].rgb * n.z + k[3].rgb * n.x
    + k[4].rgb * (n.x * n.y) + k[5].rgb * (n.y * n.z) + k[6].rgb * (3.0 * n.z * n.z - 1.0)
    + k[7].rgb * (n.x * n.z) + k[8].rgb * (n.x * n.x - n.y * n.y);
  return max(light, vec3<f32>(0.0)) * mix(lit.sky_down.rgb, lit.sky_up.rgb, 0.5 + 0.5 * n.y);
}

// The place of a direction in the unfolded octahedron, 0 to 1, inside of the border of 1/32.
fn sky_place(d : vec3<f32>) -> vec2<f32> {
  let p = d.xz / (abs(d.x) + abs(d.y) + abs(d.z));
  let folded = (1.0 - abs(p.yx)) * select(vec2<f32>(-1.0), vec2<f32>(1.0), p >= vec2<f32>(0.0));
  return 0.5 + 0.46875 * select(folded, p, d.y >= 0.0);
}

fn mirrored_sky(d : vec3<f32>, rough : f32) -> vec3<f32> {
  // The levels are for the roughness 0, 1/4, 1/2 and 1.
  let level = min(4.0 * rough, 1.0 + 2.0 * rough);
  let light = textureSampleLevel(sky_texture, sky_sampler, sky_place(d), level).rgb;
  return light * mix(lit.sky_down.rgb, lit.sky_up.rgb, upper_part(d.y, rough));
}
