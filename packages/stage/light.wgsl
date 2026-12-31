// The prelude of `stage`, part 2: the lights. Only the world phases of `Direct` and `Hdr` have
// the bindings 1 to 3, so other pipelines must not use `lit`, `sun_shadow` or `light_surface`.
// Lit.roc writes the block.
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
  // The place of the masks of the lamps in `lamp_words`.
  lamps_at : u32,
  cascades : array<mat4x4<f32>, 4>,
};

@group(0) @binding(1) var<uniform> lit : Lit;
@group(0) @binding(2) var shadow_atlas : texture_depth_2d;
@group(0) @binding(3) var shadow_sampler : sampler_comparison;
// The frame buffer. From `lit.lamps_at` on it has the masks and then the lamps (Lamps.roc).
@group(0) @binding(4) var<storage, read> lamp_words : array<vec4<u32>>;

const COLUMNS = 32u;
const ROWS = 18u;
const SLICES = 32u;

// What the light falls on. `at` is in the world, `normal` has length 1, `base` is linear.
struct Surface {
  at : vec3<f32>,
  normal : vec3<f32>,
  base : vec3<f32>,
  metal : f32,
  rough : f32,
  occlusion : f32,
};

// The part of the sunlight that reaches a point, 0 to 1. `normal` has length 1.
fn sun_shadow(at : vec3<f32>, normal : vec3<f32>) -> f32 {
  let count = u32(lit.sun.w);
  let from_eye = at - view.eye.xyz;
  let depth = dot(from_eye, view.forward.xyz);
  if (count == 0u || depth >= lit.splits.w) {
    return 1.0;
  }
  let i = min(u32(dot(step(lit.splits, vec4<f32>(depth)), vec4<f32>(1.0))), count - 1u);
  let near = cascade_shadow(i, from_eye, normal);
  // The last tenth of a cascade blends into the next one, and that of the last one into light.
  let blend = 10.0 * depth / lit.splits[i] - 9.0;
  if (blend <= 0.0) {
    return near;
  }
  if (i + 1u == count) {
    return mix(near, 1.0, blend);
  }
  return mix(near, cascade_shadow(i + 1u, from_eye, normal), blend);
}

// The same from one cascade: a tent of 3 x 3 texels from 4 filtered samples (Castano, "Shadow
// Mapping Summary", 2013). `from_eye` is relative to the eye.
fn cascade_shadow(i : u32, from_eye : vec3<f32>, normal : vec3<f32>) -> f32 {
  let side = lit.sun_colour.w;
  let to_map = lit.cascades[i];
  // The length of a row is 2 / the width of the cascade in units.
  let texel = 2.0 / (side * length(vec3<f32>(to_map[0].x, to_map[1].x, to_map[2].x)));
  // The filter reads 2 texels to each side. On a face at a slant to the sun these are at other
  // depths, so the point moves out of the face.
  let facing = dot(normal, lit.sun.xyz);
  let slant = sqrt(max(1.0 - facing * facing, 0.0));
  let p = to_map * vec4<f32>(from_eye + normal * (texel * 2.0 * slant), 1.0);

  let at = clamp(vec2<f32>(0.5 + 0.5 * p.x, 0.5 - 0.5 * p.y) * side, vec2<f32>(2.0), vec2<f32>(side - 2.0));
  let base = floor(at + 0.5);
  let part = at + 0.5 - base;
  let low_weight = 3.0 - 2.0 * part;
  let high_weight = 1.0 + 2.0 * part;
  let low = base - 0.5 + (2.0 - part) / low_weight - 1.0;
  let high = base - 0.5 + part / high_weight + 1.0;
  let origin = vec2<f32>(f32(i) * side, 0.0);
  let size = vec2<f32>(textureDimensions(shadow_atlas));
  return (low_weight.x * low_weight.y * textureSampleCompareLevel(shadow_atlas, shadow_sampler, (origin + low) / size, p.z)
    + high_weight.x * low_weight.y * textureSampleCompareLevel(shadow_atlas, shadow_sampler, (origin + vec2<f32>(high.x, low.y)) / size, p.z)
    + low_weight.x * high_weight.y * textureSampleCompareLevel(shadow_atlas, shadow_sampler, (origin + vec2<f32>(low.x, high.y)) / size, p.z)
    + high_weight.x * high_weight.y * textureSampleCompareLevel(shadow_atlas, shadow_sampler, (origin + high) / size, p.z)) / 16.0;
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

fn mask_at(i : u32) -> u32 {
  return lamp_words[lit.lamps_at + i / 4u][i % 4u];
}

// The light of all lamps on a surface. `to_eye` has length 1. A lamp counts for a pixel when it has
// a bit in the masks of its column, its row and its slice in depth.
fn light_lamps(s : Surface, to_eye : vec3<f32>) -> vec3<f32> {
  if (lit.lamp_count == 0u) {
    return vec3<f32>(0.0);
  }
  let from_eye = s.at - view.eye.xyz;
  let depth = select(1.0, dot(from_eye, view.forward.xyz), view.forward.w > 0.5);
  let place = vec2<f32>(dot(from_eye, view.right.xyz) / lit.tan_x, -dot(from_eye, view.up.xyz) / lit.tan_y) / depth;
  let grid = vec2<f32>(f32(COLUMNS), f32(ROWS));
  let tile = vec2<u32>(clamp((place * 0.5 + 0.5) * grid, vec2<f32>(0.0), grid - 1.0));
  // As `slice_of` in Lamps.roc: four slices for each doubling of the distance, from 1 on.
  let slice = u32(clamp(i32(bitcast<u32>(depth) >> 21u) - 508, 0, i32(SLICES) - 1));
  let words = (lit.lamp_count + 31u) / 32u;
  let ends = (COLUMNS + ROWS + SLICES) * words;
  let lamps = lit.lamps_at + (ends + SLICES + 3u) / 4u;
  // The first and the last word with a lamp of this slice.
  let used = mask_at(ends + slice);
  var sum = vec3<f32>(0.0);
  for (var w = used & 0xffffu; w <= used >> 16u; w++) {
    var mask = mask_at(tile.x * words + w) & mask_at((COLUMNS + tile.y) * words + w) & mask_at((COLUMNS + ROWS + slice) * words + w);
    while (mask != 0u) {
      let i = lamps + 3u * (32u * w + firstTrailingBit(mask));
      mask &= mask - 1u;
      // Relative to the eye, and the range.
      let at = bitcast<vec4<f32>>(lamp_words[i]);
      // The colour, and the cosine of the outer angle, -2 for a lamp that shines in all directions.
      let colour = bitcast<vec4<f32>>(lamp_words[i + 1u]);
      // The direction, and the cosine of the inner angle.
      let toward = bitcast<vec4<f32>>(lamp_words[i + 2u]);
      let away = at.xyz - from_eye;
      let distance2 = max(dot(away, away), 0.0001);
      // The inverse square, brought to 0 at the range.
      let far = distance2 / (at.w * at.w);
      let fade = clamp(1.0 - far * far, 0.0, 1.0);
      let to_light = away * inverseSqrt(distance2);
      let cone = clamp((dot(-to_light, toward.xyz) - colour.w) / max(toward.w - colour.w, 0.0001), 0.0, 1.0);
      let strength = fade * fade * cone * cone / max(distance2, 0.01);
      if (strength > 0.0) {
        sum += light_from(s, to_eye, to_light, colour.rgb * strength);
      }
    }
  }
  return sum;
}

