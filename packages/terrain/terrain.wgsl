// The tiles of `terrain`. The vertex stage reads vertex `index` of the tile in `slot`. A vertex
// on a border to a coarser tile takes its place, slope and colour from the line between the two
// samples that the coarser tile has there, so the two borders are the same line.

struct Ground {
  // x, y, z are the bits of an f32. x: the distance between the samples of level 0. y, z: where
  // the haze starts and where it covers all, 0 for no haze. w: its colour (sRGB, r in the low byte).
  facts : vec4<u32>,
  // x: a colour (sRGB, r in the low byte). y: the roughness, as the bits of an f32.
  materials : array<vec4<u32>, 64>,
};

@group(1) @binding(0) var<uniform> ground : Ground;
// x: i, k, the skirt flag and the material. y: the height. z, w: the slope of the level of the
// tile and of the next coarser level.
@group(3) @binding(0) var<storage, read> vertices : array<vec4<u32>>;

struct Corner {
  height : f32,
  slope : vec2<f32>,
  colour : vec3<f32>,
  rough : f32,
};

struct Out {
  @builtin(position) position : vec4<f32>,
  @location(0) at : vec3<f32>,
  @location(1) slope : vec2<f32>,
  @location(2) base : vec3<f32>,
  @location(3) rough : f32,
};

const side = 33u;
const grid_vertices = 1089u;
const tile_vertices = 1221u;

fn slope_of(packed : u32) -> vec2<f32> {
  let e = unpack2x16snorm(packed);
  return e / (1.0 - min(abs(e), vec2<f32>(0.9999)));
}

// The vertex (i, k) of the tile that starts at `base`.
fn corner_at(base : u32, i : u32, k : u32, coarse : bool) -> Corner {
  let v = vertices[base + k * side + i];
  let material = ground.materials[min(v.x >> 16u, 63u)];
  return Corner(bitcast<f32>(v.y), slope_of(select(v.z, v.w, coarse)), linear_of(material.x).rgb, bitcast<f32>(material.y));
}

@vertex fn terrain_vertex(@builtin(vertex_index) index : u32, @builtin(instance_index) instance : u32) -> Out {
  // xy: the sample of the corner of the tile, in samples of level 0. z: the slot and the level.
  // w: how many levels coarser the neighbours are, 3 bits for each edge and each corner, and
  // then a bit for each edge that has a skirt.
  let tile = records[instance];
  let base = (tile.z & 0xffffu) * tile_vertices;
  let stride = 1u << (tile.z >> 16u);
  let word = vertices[base + index].x;
  let i = word & 63u;
  let k = (word >> 6u) & 63u;
  let west = i == 0u;
  let east = i == 32u;
  let north = k == 0u;
  let south = k == 32u;

  var corner : Corner;
  if ((west || east) && (north || south)) {
    let which = select(0u, 1u, east) + select(0u, 2u, south);
    corner = corner_at(base, i, k, ((tile.w >> (12u + 3u * which)) & 7u) != 0u);
  } else {
    var coarser = 0u;
    if (west) { coarser = tile.w & 7u; }
    if (east) { coarser = (tile.w >> 3u) & 7u; }
    if (north) { coarser = (tile.w >> 6u) & 7u; }
    if (south) { coarser = (tile.w >> 9u) & 7u; }
    if (coarser == 0u) {
      corner = corner_at(base, i, k, false);
    } else {
      let across = west || east;
      let along = select(i, k, across);
      let step = 1u << coarser;
      let low = along & ~(step - 1u);
      let high = min(low + step, 32u);
      let part = f32(along - low) / f32(step);
      let a = corner_at(base, select(low, i, across), select(k, low, across), true);
      let b = corner_at(base, select(high, i, across), select(k, high, across), true);
      corner = Corner(mix(a.height, b.height, part), mix(a.slope, b.slope, part), mix(a.colour, b.colour, part), mix(a.rough, b.rough, part));
    }
  }

  // A skirt hangs one square down from an edge with no neighbour of the same level: it fills the
  // pixels that rounding can leave open where vertices lie on the longer edges of the other
  // level. Other skirts stay flat and draw nothing. Tiles of one level share their vertices, and
  // a skirt seen almost edge on would show there as dots.
  let spacing = bitcast<f32>(ground.facts.x);
  var drop = 0.0;
  if (((word >> 12u) & 1u) == 1u) {
    // Skirt vertices are in the order north, east, south, west, 33 for each.
    let edge = (index - grid_vertices) / side;
    drop = f32(((tile.w >> (24u + edge)) & 1u) * stride) * spacing;
  }
  // From integer samples, so tiles that share a sample compute the same place.
  let sample = bitcast<vec2<i32>>(tile.xy) + vec2<i32>(vec2<u32>(i, k) * stride);
  let at = vec3<f32>(f32(sample.x) * spacing, corner.height, f32(sample.y) * spacing);
  // A skirt has the light of the edge above it.
  return Out(clip_of(at - vec3<f32>(0.0, drop, 0.0)), at, corner.slope, corner.colour, corner.rough);
}

@fragment fn terrain_fragment(in : Out) -> @location(0) vec4<f32> {
  let normal = normalize(vec3<f32>(-in.slope.x, 1.0, -in.slope.y));
  let surface = Surface(in.at, normal, in.base, 0.0, in.rough, 1.0);
  var light = light_surface(surface);
  let haze = bitcast<vec2<f32>>(ground.facts.yz);
  if (haze.y > 0.0) {
    let part = smoothstep(haze.x, haze.y, distance(in.at, view.eye.xyz));
    light = mix(light, linear_of(ground.facts.w).rgb, part);
  }
  return show_light(light, 1.0);
}
