// The light through a surface, with `Config.through`. Stage.roc puts this text behind light.wgsl, whose `light_from`
// gets the name `light_front`. So lamps, veil and haze work as without it.
struct Through {
  // 0 none, 1 leaf, 2 solid, 3 skin, 4 hero skin.
  kind : u32,
  // How much light goes through, 0 to 1.
  weight : f32,
  // The base colour is multiplied with it. For skin: the share of `reach` for red, green and blue.
  tint : vec3<f32>,
  // How far light goes in the body, in metres.
  reach : f32,
  // How narrow the light is around the direction from behind.
  power : f32,
  // How far the normal turns the light in a solid body.
  bend : f32,
  // The change of the normal, in radians for each metre.
  curve : f32,
};

// The fragment shader sets it before it calls `light_surface`. A shader that does not set it has no such light.
var<private> through : Through;

// The weight of a material: `maps` says whether it is in its row, in blue of the map of roughness, or in alpha of it.
fn weight_of(maps : u32, tint : u32, orm : vec4<f32>) -> f32 {
  let place = (maps >> 21u) & 3u;
  return select(select(f32(tint >> 24u) / 255.0, orm.b, place == 1u), 1.0 - orm.a, place == 2u);
}

// How fast the normal turns, from the next pixels. Not after a branch.
fn curve_of(at : vec3<f32>, normal : vec3<f32>) -> f32 {
  let turn = max(length(dpdx(normal)), length(dpdy(normal)));
  return turn / max(max(length(dpdx(at)), length(dpdy(at))), 0.000001);
}

// The part of a white matte surface that light at the cosine `mu` reaches: a lobe for each colour in place of the
// cosine (Pettineo, "An Approach to SSS for Skin", 2016, with the fit of Hill). `width` is in radians.
fn skin_light(mu : f32, width : vec3<f32>) -> vec3<f32> {
  let flatness = max(width * width, vec3<f32>(0.0001));
  let e = exp(-1.0 / flatness);
  let scale = 1.0 + 2.0 * e * e - flatness;
  let bias = (e - e * e) * flatness - e * e;
  let x = sqrt(max(1.0 - scale, vec3<f32>(0.0001)));
  let x0 = 0.36 * mu;
  let x1 = x / 1.44;
  let soft = (x0 + x1) * (x0 + x1) / x;
  return max(scale * select(vec3<f32>(clamp(mu, 0.0, 1.0)), soft, vec3<f32>(abs(x0)) <= x1) + bias, vec3<f32>(0.0));
}

// The light that one source sends to the eye, also through the surface.
fn light_from(s : Surface, to_eye : vec3<f32>, to_light : vec3<f32>, colour : vec3<f32>) -> vec3<f32> {
  let front = light_front(s, to_eye, to_light, colour);
  let facing = dot(s.normal, to_light);
  if (through.kind == 0u) {
    return front;
  }
  if (through.kind >= 3u) {
    let width = min(through.tint * (through.reach * through.weight * through.curve), vec3<f32>(1.0));
    return front + s.base * (1.0 - s.metal) * colour * (skin_light(facing, width) - max(facing, 0.0));
  }
  var way = to_light;
  // A leaf that has the light behind it is also bright from the side.
  var side = 0.25 * max(-facing, 0.0);
  if (through.kind == 2u) {
    // Barre-Brisebois and Bouchard, "Approximating Translucency", GDC 2011.
    way = normalize(to_light + s.normal * through.bend);
    side = 0.0;
  }
  return front + s.base * through.tint * colour * (through.weight * (pow(max(dot(to_eye, -way), 0.0), through.power) + side));
}

// The part of the sunlight that reaches a surface or comes through it. Behind a leaf or a solid body the point moves
// toward the sun by `reach`, so the body does not shade itself, but other things do.
fn sun_through(at : vec3<f32>, normal : vec3<f32>) -> f32 {
  if ((through.kind == 1u || through.kind == 2u) && dot(normal, lit.sun.xyz) <= 0.0) {
    return sun_shadow(at + lit.sun.xyz * through.reach, lit.sun.xyz);
  }
  return sun_shadow(at, normal);
}
