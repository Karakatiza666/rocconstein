// The terrain reads the paint that bake.wgsl drew. A pixel takes the level whose texels are near
// its size and reads one sample of it, or of a coarser one where that is not drawn. No search:
// `paint_tiles` has the rectangle of the drawn tiles of each level. Its vectors are: (texels of the
// coarsest level in a metre, levels, 1 / side, side), (1 / atlas width, 1 / atlas height, texels of a level, top of
// the half-size tiles), (the one roughness of the paint or below 0, 0, 0, 0), then (x0, z0, x1,
// z1) in metres for each level.
@group(1) @binding(2) var paint_atlas : texture_2d<f32>;
@group(1) @binding(3) var paint_sampler : sampler;
@group(1) @binding(4) var<storage, read> paint_tiles : array<vec4<f32>>;

fn baked_sample(at : vec2<f32>) -> vec4<f32> {
  return textureSampleLevel(paint_atlas, paint_sampler, at * paint_tiles[1].xy, 0.0);
}

// Linear colour and roughness at `p` in metres, for a pixel that covers `foot` metres.
fn baked_ground(p : vec2<f32>, base : vec3<f32>, base_rough : f32, foot : f32, flatness : f32) -> vec4<f32> {
  let map = paint_tiles[0];
  let count = u32(map.y);
  var k = u32(clamp(log2(foot * map.x) + map.y - 0.5, 0.0, map.y - 1.0));
  var ready = paint_tiles[3u + k];
  while (any(p < ready.xy) || any(p > ready.zw)) {
    k += 1u;
    if (k == count) {
      return vec4<f32>(base, base_rough);
    }
    ready = paint_tiles[3u + k];
  }
  let level = u32(paint_tiles[1].z);
  let tile = level / 8u;
  let content = f32(tile - 4u);
  let n = 8u << (count - 1u - k);
  let at = p * map.z * f32(n);
  let q = min(vec2<u32>(at), vec2<u32>(n - 1u));
  let slot = q % 8u;
  let f = at - vec2<f32>(q);
  let c = baked_sample(vec2<f32>(vec2<u32>(k % 2u, k / 2u) * level + slot * tile) + 2.0 + f * content);
  var colour = c.rgb * c.rgb + base * (c.a * 1.5);
  let cell = level / 2u;
  let aux = vec2<u32>(0u, u32(paint_tiles[1].w));
  // A steep slope shows the paint of flatness 0.
  let slope = 1.0 - smoothstep(0.6, 0.9, flatness);
  if (slope > 0.0) {
    let s = baked_sample(vec2<f32>(vec2<u32>(k % 4u, k / 4u) * cell + aux + slot * (tile / 2u)) + 1.0 + f * (content * 0.5));
    colour = mix(colour, s.rgb * s.rgb + base * (s.a * 1.5), slope);
  }
  // A paint of one roughness needs no sample for it: the share of the base is that of the colour.
  let flat_rough = paint_tiles[2].x;
  if (flat_rough >= 0.0) {
    return vec4<f32>(colour, mix(flat_rough, base_rough, min(c.a * 1.5, 1.0)));
  }
  let square = count + k / 4u;
  let corner = vec2<u32>(square % 4u, square / 4u) * cell + aux + vec2<u32>(k % 2u, (k / 2u) % 2u) * (cell / 2u);
  let r = baked_sample(vec2<f32>(corner + slot * (tile / 4u)) + 0.5 + f * (content * 0.25));
  return vec4<f32>(colour, r.r + r.g * base_rough);
}
