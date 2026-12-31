// The ground of an `areas` map for a fragment shader: `paint_ground` gives the colour at a point
// from the bytes of `Areas.Built.picture`, which the user binds as `paint : array<u32>`. The
// layout is described in Picture.roc.

fn paint_f(i : u32) -> f32 {
  return bitcast<f32>(paint[i]);
}

fn paint_hash(x : i32, z : i32) -> f32 {
  var h = (bitcast<u32>(x) * 0x8da6b343u) ^ (bitcast<u32>(z) * 0xd8163841u);
  h = (h ^ (h >> 13u)) * 0x5bd1e995u;
  return f32(h >> 8u) / 16777216.0;
}

// Smooth noise from 0 to 1 with cells of 1.
fn paint_noise(p : vec2<f32>) -> f32 {
  let i = vec2<i32>(floor(p));
  let f = fract(p);
  let s = f * f * (3.0 - 2.0 * f);
  return mix(mix(paint_hash(i.x, i.y), paint_hash(i.x + 1, i.y), s.x),
             mix(paint_hash(i.x, i.y + 1), paint_hash(i.x + 1, i.y + 1), s.x), s.y);
}

fn paint_side(at : u32, p : vec2<f32>) -> f32 {
  let a = vec2<f32>(paint_f(at), paint_f(at + 1u));
  let s = vec2<f32>(paint_f(at + 2u), paint_f(at + 3u)) - a;
  let t = clamp(dot(p - a, s) / max(dot(s, s), 1e-6), 0.0, 1.0);
  return distance(p, a + t * s);
}

// The distance in metres from `p` to the edge of the entry at `at`, above 0 inside. `c` is the
// middle of the cell.
fn paint_distance(at : u32, p : vec2<f32>, c : vec2<f32>) -> f32 {
  let near = paint[at + 5u];
  let border = paint[at + 6u];
  if (near + border == 0u) {
    return 1e5;
  }
  var far = 1e5;
  if ((paint[at] >> 31u) == 1u) {
    for (var i = 0u; i < near; i += 1u) {
      far = min(far, paint_side(at + 7u + 4u * i, p));
    }
    return paint_f(at + 3u) - far;
  }
  // The winding number at the middle of the cell, changed by each side that the way from there
  // to the point crosses: 1 more from the right of a side to its left.
  var winding = bitcast<i32>(paint[at + 1u]);
  for (var i = 0u; i < near + border; i += 1u) {
    let s = at + 7u + 4u * i;
    let a = vec2<f32>(paint_f(s), paint_f(s + 1u));
    let b = vec2<f32>(paint_f(s + 2u), paint_f(s + 3u));
    let ab = b - a;
    let before = ab.x * (c.y - a.y) - ab.y * (c.x - a.x) > 0.0;
    let after = ab.x * (p.y - a.y) - ab.y * (p.x - a.x) > 0.0;
    if (before != after) {
      let way = p - c;
      let one = way.x * (a.y - c.y) - way.y * (a.x - c.x) > 0.0;
      let other = way.x * (b.y - c.y) - way.y * (b.x - c.x) > 0.0;
      if (one != other) {
        winding += select(-1, 1, after);
      }
    }
    if (i < near) {
      far = min(far, paint_side(s, p));
    }
  }
  return select(-far, far, winding != 0);
}

// The colour and roughness of the style at `style`. A style with no alpha keeps `keep`.
fn paint_style(style : u32, keep : vec4<f32>) -> vec4<f32> {
  let c = linear_of(paint[style]);
  return select(keep, vec4<f32>(c.rgb, paint_f(style + 1u)), c.a > 0.0);
}

fn paint_amount(first_byte : u32, wide : u32, x : u32, z : u32) -> f32 {
  let i = z * wide + x;
  return f32((paint[first_byte + i / 4u] >> (8u * (i % 4u))) & 255u) / 255.0;
}

// Linear colour and roughness of the ground at `p` (x and z in metres). `base` and `rough` are
// what shows where no area paints, `foot` the metres that a pixel covers, and `flatness` the y
// of the normal.
fn paint_ground(p : vec2<f32>, base : vec3<f32>, rough : f32, foot : f32, flatness : f32) -> vec4<f32> {
  let keep = vec4<f32>(base, rough);
  let side = paint_f(3u);
  if (any(p < vec2<f32>(0.0)) || any(p > vec2<f32>(side))) {
    return keep;
  }
  let count = paint[0];
  let size = paint_f(1u);
  let styles = paint[2];
  let cell = min(vec2<u32>(p / size), vec2<u32>(count - 1u));
  // The point of the winding numbers: the middle of the cell, moved off the lattice of the
  // points, so that no side passes through it.
  let c = (vec2<f32>(cell) + 0.5) * size + vec2<f32>(0.0217, 0.0331);
  var colour = paint_style(styles, keep);
  var vary = paint_f(styles + 2u);
  var hold = paint_f(styles + 3u);
  var at = paint[16u + cell.y * count + cell.x];
  if (at != 0u) {
    let entries = paint[at];
    at += 1u;
    for (var i = 0u; i < entries; i += 1u) {
      var d = paint_distance(at, p, c);
      // An owned area lies only inside of its owners.
      var owner = paint[at + 4u];
      for (var up = 0u; up < 4u && owner != 0u; up += 1u) {
        d = min(d, paint_distance(owner, p, c));
        owner = paint[owner + 4u];
      }
      let soft = paint_f(at + 2u);
      var width = max(foot, 0.02);
      if (soft > foot) {
        // A wide soft edge is ragged, not only blurred. One of 0.25 m or less stays smooth.
        d += (paint_noise(p * 1.7) - 0.5) * max(soft - 0.25, 0.0) * 0.9;
        width = soft;
      }
      var cover = clamp(d / min(width, max(soft, 1.5)) + 0.5, 0.0, 1.0);
      if (soft > foot) {
        cover = cover * cover * (3.0 - 2.0 * cover);
      }
      if (cover > 0.0) {
        let style = styles + 4u * (paint[at] & 0x7fffffffu);
        colour = mix(colour, paint_style(style, keep), cover);
        vary = mix(vary, paint_f(style + 2u), cover);
        hold = mix(hold, paint_f(style + 3u), cover);
      }
      at += 7u + 4u * (paint[at + 5u] + paint[at + 6u]);
    }
  }
  // Patches of 9 m and of 2 m, and grain of 40 cm where a pixel can show it.
  let grain = 1.0 - smoothstep(0.1, 0.3, foot);
  let n = paint_noise(p / 9.0) * 0.5 + paint_noise(p / 2.1) * 0.3 + mix(0.5, paint_noise(p / 0.4), grain) * 0.2;
  var rgb = colour.rgb * (1.0 + vary * (n - 0.5) * 3.0);
  var shine = colour.a;
  // A layer from amounts, such as snow: bytes on a grid, between the middles of its cells.
  let amounts = paint[4];
  if (amounts != 0u) {
    let wide = paint[5];
    let q = clamp(p / paint_f(6u) - 0.5, vec2<f32>(0.0), vec2<f32>(f32(wide - 1u)));
    let low = vec2<u32>(q);
    let high = min(low + 1u, vec2<u32>(wide - 1u));
    let f = q - vec2<f32>(low);
    let amount = mix(
      mix(paint_amount(amounts, wide, low.x, low.y), paint_amount(amounts, wide, high.x, low.y), f.x),
      mix(paint_amount(amounts, wide, low.x, high.y), paint_amount(amounts, wide, high.x, high.y), f.x), f.y)
      * hold * smoothstep(0.6, 0.9, flatness);
    if (amount > 0.0) {
      let edge = (paint_noise(p / 1.3) * 0.6 + paint_noise(p / 0.45) * 0.4 - 0.5) * 0.7;
      let cover = smoothstep(0.3, 0.7, amount + edge * min(1.0, amount * (1.0 - amount) * 8.0));
      rgb = mix(rgb, linear_of(paint[7]).rgb * (0.94 + 0.12 * n), cover);
      shine = mix(shine, paint_f(8u), cover);
    }
  }
  return vec4<f32>(rgb, shine);
}
