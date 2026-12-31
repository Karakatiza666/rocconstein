// The vertices of a tile, for terrain.wgsl and water.wgsl. A vertex on a border to a coarser tile
// lies on the line between the two samples that the coarser tile has there, so the two borders are
// the same line.

// x: i, k, the skirt flag and the material. y: the height. z, w: the slope of the level of the
// tile and of the next coarser level.
@group(3) @binding(0) var<storage, read> vertices : array<vec4<u32>>;

const side = 33u;
const grid_vertices = 1089u;
const tile_vertices = 1221u;

// The place `part` of the way from vertex `low` to vertex `high` of the buffer. `coarse`: with the
// slopes of the coarser level.
struct Between {
  low : u32,
  high : u32,
  part : f32,
  coarse : bool,
};

// Where vertex `index` of a tile is. The record `tile` has in xy the sample of its corner, in
// samples of level 0. z: the slot and the level. w: how many levels coarser the neighbours are, 3
// bits for each edge and each corner, and then a bit for each edge that has a skirt.
fn between(tile : vec4<u32>, index : u32) -> Between {
  let base = (tile.z & 0xffffu) * tile_vertices;
  let word = vertices[base + index].x;
  let i = word & 63u;
  let k = (word >> 6u) & 63u;
  let own = base + k * side + i;
  let west = i == 0u;
  let east = i == 32u;
  let north = k == 0u;
  let south = k == 32u;
  if ((west || east) && (north || south)) {
    let which = select(0u, 1u, east) + select(0u, 2u, south);
    return Between(own, own, 0.0, ((tile.w >> (12u + 3u * which)) & 7u) != 0u);
  }
  var coarser = 0u;
  if (west) { coarser = tile.w & 7u; }
  if (east) { coarser = (tile.w >> 3u) & 7u; }
  if (north) { coarser = (tile.w >> 6u) & 7u; }
  if (south) { coarser = (tile.w >> 9u) & 7u; }
  if (coarser == 0u) {
    return Between(own, own, 0.0, false);
  }
  let across = west || east;
  let along = select(i, k, across);
  let step = 1u << coarser;
  let low = along & ~(step - 1u);
  let high = min(low + step, 32u);
  let stride = select(1u, side, across);
  return Between(own - (along - low) * stride, own + (high - along) * stride, f32(along - low) / f32(step), true);
}

// The sample of a vertex, from integers, so tiles that share a sample compute the same place.
fn sample_of(tile : vec4<u32>, word : u32) -> vec2<f32> {
  let at = vec2<u32>(word & 63u, (word >> 6u) & 63u) << vec2<u32>(tile.z >> 16u);
  return vec2<f32>(bitcast<vec2<i32>>(tile.xy) + vec2<i32>(at));
}
