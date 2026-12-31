// Draws tiles of the paint into the atlas, one instance for each square. The source of the
// paint comes before this one. A tile has its colour at flatness 1 in full size and at
// flatness 0 in half size, each with the weight of the base colour in alpha, and its roughness
// in quarter size.
@group(0) @binding(1) var<storage, read> bake_squares : array<vec4<f32>>;

// A paint may use `linear_of`, as in the shaders of a stage.
fn to_linear(c : vec3<f32>) -> vec3<f32> {
  return select(pow((c + 0.055) / 1.055, vec3<f32>(2.4)), c / 12.92, c <= vec3<f32>(0.04045));
}

fn linear_of(colour : u32) -> vec4<f32> {
  let c = unpack4x8unorm(colour);
  return vec4<f32>(to_linear(c.rgb), c.a);
}

struct Out {
  @builtin(position) position : vec4<f32>,
  @location(0) @interpolate(flat) square : u32,
};

@vertex fn bake_vertex(@builtin(vertex_index) v : u32, @builtin(instance_index) i : u32) -> Out {
  // The corner of the square in the atlas, its side and its kind.
  let place = bake_squares[3u * i];
  let atlas = bake_squares[3u * i + 2u].xy;
  let corner = vec2<f32>(f32((0x1cu >> v) & 1u), f32((0x32u >> v) & 1u));
  let at = (place.xy + corner * place.z) / atlas;
  return Out(vec4<f32>(at.x * 2.0 - 1.0, 1.0 - at.y * 2.0, 0.0, 1.0), i);
}

@fragment fn bake_fragment(in : Out) -> @location(0) vec4<f32> {
  let place = bake_squares[3u * in.square];
  // The world at the corner of the tile, the metres of a texel and the texels of the border.
  let world = bake_squares[3u * in.square + 1u];
  let p = world.xy + (in.position.xy - place.xy - world.w) * world.z;
  let foot = world.z * 0.7;
  let flatness = select(1.0, 0.0, place.w == 1.0);
  let none = paint_ground(p, vec3<f32>(0.0), 0.0, foot, flatness);
  let white = paint_ground(p, vec3<f32>(1.0), 1.0, foot, flatness);
  if (place.w == 2.0) {
    return vec4<f32>(none.a, white.a - none.a, 0.0, 1.0);
  }
  return vec4<f32>(sqrt(none.rgb), (white.r - none.r) / 1.5);
}
