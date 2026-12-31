// The water of `Water`: the tiles of `terrain` once more, flat at the level of the water. The
// vertices of the ground below give the depth, so no pass reads the depth buffer.
struct WaterOut {
  @builtin(position) position : vec4<f32>,
  @location(0) at : vec3<f32>,
  // From the ground to the level. Below 0 where the ground is dry.
  @location(1) depth : f32,
  // Linear colours. w: the depth that hides the ground, and the depth where the foam ends.
  @location(2) @interpolate(flat) shallow : vec4<f32>,
  @location(3) @interpolate(flat) deep : vec4<f32>,
  // The height of the ripples, their size and the roughness.
  @location(4) @interpolate(flat) shape : vec4<f32>,
  @location(5) @interpolate(flat) area : vec4<f32>,
  // How far the two layers of ripples have moved, in widths of the map.
  @location(6) @interpolate(flat) moved : vec4<f32>,
};

// Two records for a tile: the first is that of the ground. x of the second one is the record where
// the 5 records of the water start, which `Water.draw` writes.
@vertex fn water_vertex(@builtin(vertex_index) index : u32, @builtin(instance_index) instance : u32) -> WaterOut {
  let tile = records[2u * instance];
  let body = records[2u * instance + 1u].x;
  let numbers = bitcast<vec4<f32>>(records[body]);
  let edge = between(tile, index);
  let ground = mix(bitcast<f32>(vertices[edge.low].y), bitcast<f32>(vertices[edge.high].y), edge.part);
  let place = sample_of(tile, vertices[(tile.z & 0xffffu) * tile_vertices + index].x) * numbers.y;
  let at = vec3<f32>(place.x, numbers.x, place.y);
  let colours = records[body + 1u];
  return WaterOut(
    clip_of(at),
    at,
    numbers.x - ground,
    vec4<f32>(linear_of(colours.x).rgb, bitcast<f32>(colours.z)),
    vec4<f32>(linear_of(colours.y).rgb, bitcast<f32>(colours.w)),
    bitcast<vec4<f32>>(records[body + 2u]),
    bitcast<vec4<f32>>(records[body + 3u]),
    bitcast<vec4<f32>>(records[body + 4u]),
  );
}

// The ripples of `Water.ripple_map`: the slope in x and y, the height in z, each around 0.5. The map
// has 8 by 8 cells and repeats.
@group(1) @binding(0) var ripple_map : texture_2d<f32>;
@group(1) @binding(1) var ripple_sampler : sampler;

// The slope of the ripples and their height, from two layers that go different ways. The second one
// is turned by a right angle and has another size, so the map does not show as a pattern.
fn ripples(p : vec2<f32>, moved : vec4<f32>) -> vec3<f32> {
  let wide = textureSample(ripple_map, ripple_sampler, p / 8.0 - moved.xy).xyz - 0.5;
  let fine = textureSample(ripple_map, ripple_sampler, vec2<f32>(p.y, -p.x) / 5.3 - moved.zw).xyz - 0.5;
  return vec3<f32>(wide.x - fine.y, wide.y + fine.x, wide.z + fine.z);
}

@fragment fn water_fragment(in : WaterOut) -> @location(0) vec4<f32> {
  let ripple = ripples(in.at.xz / in.shape.y, in.moved);
  let normal = normalize(vec3<f32>(-ripple.x * in.shape.x, 1.0, -ripple.y * in.shape.x));
  let hidden = 1.0 - exp(-in.depth / in.shallow.w);
  var colour = mix(in.shallow.rgb, in.deep.rgb, hidden);
  var cover = hidden;
  let shore = 1.0 - in.depth / in.deep.w;
  if (shore > 0.0) {
    let foam = 0.75 * smoothstep(0.4, 1.0, shore + ripple.z * 0.9);
    colour = mix(colour, vec3<f32>(0.8), foam);
    cover = max(cover, foam);
  }
  // What the water reflects hides the ground too.
  let past = 1.0 - max(dot(normal, normalize(view.eye.xyz - in.at)), 0.0);
  let mirror = 0.02 + 0.98 * past * past * past * past * past;
  // 0 at the edge of the area.
  let inside = min(in.at.xz - in.area.xy, in.area.zw - in.at.xz);
  cover = (1.0 - (1.0 - cover) * (1.0 - mirror)) * smoothstep(0.0, 0.08, min(in.depth, min(inside.x, inside.y)));
  return show_light(light_surface(Surface(in.at, normal, colour, 0.0, in.shape.z, 1.0)), cover);
}
