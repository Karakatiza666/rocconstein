// The tiles of `terrain`. The vertex stage reads vertex `index` of the tile in `slot`. tile.wgsl
// comes before it.

struct Ground {
  // x: the distance between the samples of level 0, as the bits of an f32. The others are free.
  facts : vec4<u32>,
  // x: a colour (sRGB, r in the low byte). y: the roughness, as the bits of an f32.
  materials : array<vec4<u32>, 64>,
};

@group(1) @binding(0) var<uniform> ground : Ground;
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

fn slope_of(packed : u32) -> vec2<f32> {
  let e = unpack2x16snorm(packed);
  return e / (1.0 - min(abs(e), vec2<f32>(0.9999)));
}

// Vertex `at` of the buffer.
fn corner_at(at : u32, coarse : bool) -> Corner {
  let v = vertices[at];
  let material = ground.materials[min(v.x >> 16u, 63u)];
  return Corner(bitcast<f32>(v.y), slope_of(select(v.z, v.w, coarse)), linear_of(material.x).rgb, bitcast<f32>(material.y));
}

@vertex fn terrain_vertex(@builtin(vertex_index) index : u32, @builtin(instance_index) instance : u32) -> Out {
  let tile = records[instance];
  let word = vertices[(tile.z & 0xffffu) * tile_vertices + index].x;
  let edge = between(tile, index);
  var corner = corner_at(edge.low, edge.coarse);
  if (edge.part > 0.0) {
    let b = corner_at(edge.high, edge.coarse);
    corner = Corner(mix(corner.height, b.height, edge.part), mix(corner.slope, b.slope, edge.part), mix(corner.colour, b.colour, edge.part), mix(corner.rough, b.rough, edge.part));
  }

  // A skirt hangs one square down from an edge with no neighbour of the same level: it fills the
  // pixels that rounding can leave open where vertices lie on the longer edges of the other
  // level. Other skirts stay flat and draw nothing. Tiles of one level share their vertices, and
  // a skirt seen almost edge on would show there as dots.
  let spacing = bitcast<f32>(ground.facts.x);
  var drop = 0.0;
  if (((word >> 12u) & 1u) == 1u) {
    // Skirt vertices are in the order north, east, south, west, 33 for each.
    let rim = (index - grid_vertices) / side;
    drop = f32(((tile.w >> (24u + rim)) & 1u) << (tile.z >> 16u)) * spacing;
  }
  let place = sample_of(tile, word) * spacing;
  let at = vec3<f32>(place.x, corner.height, place.y);
  // A skirt has the light of the edge above it.
  return Out(clip_of(at - vec3<f32>(0.0, drop, 0.0)), at, corner.slope, corner.colour, corner.rough);
}

@fragment fn terrain_fragment(in : Out) -> @location(0) vec4<f32> {
  let normal = normalize(vec3<f32>(-in.slope.x, 1.0, -in.slope.y));
  let surface = Surface(in.at, normal, in.base, 0.0, in.rough, 1.0);
  return show_light(light_surface(surface), 1.0);
}
