// The prelude of `stage`, part 2: the lights. Only the world phases of `Direct` and `Hdr` have
// the bindings 1 to 3, so other pipelines must not use `lit`, `sun_shadow` or `light_surface`.
// Lit.roc writes the block.
struct Lamp {
  // Relative to the eye. w: the range.
  at : vec4<f32>,
  // w: the cosine of the outer angle, -2 for a lamp that shines in all directions.
  colour : vec4<f32>,
  // w: the cosine of the inner angle.
  toward : vec4<f32>,
};

struct Lit {
  // xyz: the unit direction to the sun. w: the number of cascades, 0 for no shadow.
  sun : vec4<f32>,
  // w: the side of a cascade in texels.
  sun_colour : vec4<f32>,
  sky_up : vec4<f32>,
  sky_down : vec4<f32>,
  // The distance along the view at which each cascade ends.
  splits : vec4<f32>,
  lamp_count : u32,
  tan_x : f32,
  tan_y : f32,
  free : f32,
  cascades : array<mat4x4<f32>, 4>,
  // One bit for each lamp, 16 x 9 tiles from the top left, 4 in a vector.
  tiles : array<vec4<u32>, 36>,
  lamps : array<Lamp, 32>,
};

@group(0) @binding(1) var<uniform> lit : Lit;
@group(0) @binding(2) var shadow_atlas : texture_depth_2d;
@group(0) @binding(3) var shadow_sampler : sampler_comparison;

// What the light falls on. `at` is in the world, `normal` has length 1, `base` is linear.
struct Surface {
  at : vec3<f32>,
  normal : vec3<f32>,
  base : vec3<f32>,
  metal : f32,
  rough : f32,
  occlusion : f32,
};

// The part of the sunlight that reaches a point, 0 to 1.
fn sun_shadow(at : vec3<f32>, normal : vec3<f32>) -> f32 {
  let count = lit.sun.w;
  let from_eye = at - view.eye.xyz;
  let depth = dot(from_eye, view.forward.xyz);
  if (count < 1.0 || depth > lit.splits.w) {
    return 1.0;
  }
  let i = min(dot(step(lit.splits, vec4<f32>(depth)), vec4<f32>(1.0)), count - 1.0);
  let p = lit.cascades[u32(i)] * vec4<f32>(from_eye, 1.0);
  let edge = 0.5 / lit.sun_colour.w;
  let uv = clamp(vec2<f32>(0.5 + 0.5 * p.x, 0.5 - 0.5 * p.y), vec2<f32>(edge), vec2<f32>(1.0 - edge));
  return textureSampleCompareLevel(shadow_atlas, shadow_sampler, vec2<f32>((uv.x + i) / count, uv.y), p.z);
}

// The light that one source sends to the eye. White light of colour 1 straight onto a white
// matte surface gives 1. `to_eye` and `to_light` have length 1.
fn light_from(s : Surface, to_eye : vec3<f32>, to_light : vec3<f32>, colour : vec3<f32>) -> vec3<f32> {
  let facing = dot(s.normal, to_light);
  if (facing <= 0.0) {
    return vec3<f32>(0.0);
  }
  let half_way = normalize(to_eye + to_light);
  let seen = max(dot(s.normal, to_eye), 0.0001);
  let nh = max(dot(s.normal, half_way), 0.0);
  let a = max(s.rough * s.rough, 0.002);
  // The GGX distribution, without the 1 / pi that the colour of the light also leaves out.
  let k = nh * nh * (a * a - 1.0) + 1.0;
  let spread = a * a / (k * k);
  let visible = 0.5 / mix(2.0 * facing * seen, facing + seen, a);
  let f0 = mix(vec3<f32>(0.04), s.base, s.metal);
  let fresnel = f0 + (1.0 - f0) * pow(1.0 - max(dot(to_eye, half_way), 0.0), 5.0);
  return (s.base * (1.0 - s.metal) + fresnel * spread * visible) * colour * facing;
}

// All light of the frame on a surface, in linear light. Give the result to `show_light`.
fn light_surface(s : Surface) -> vec3<f32> {
  let to_eye = normalize(view.eye.xyz - s.at);
  let sky = mix(lit.sky_down.rgb, lit.sky_up.rgb, 0.5 + 0.5 * s.normal.y);
  let f0 = mix(vec3<f32>(0.04), s.base, s.metal);
  let from_sky = (s.base * (1.0 - s.metal) + f0) * sky * s.occlusion;
  let from_sun = light_from(s, to_eye, lit.sun.xyz, lit.sun_colour.rgb);
  return from_sky + from_sun * sun_shadow(s.at, s.normal);
}
