// The ground of `Floor`: a rectangle of the world whose colour a paint function gives. The
// source of the layer comes before this one and reads `paint`. A record is 32 bytes: the
// rectangle in the units of the world and the rectangle of the paint that it shows (x, y,
// width, height of each).
@group(1) @binding(0) var<storage, read> paint : array<u32>;

struct Out {
  @builtin(position) position : vec4<f32>,
  @location(0) at : vec2<f32>,
};

@vertex
fn vertex(@builtin(vertex_index) corner : u32, @builtin(instance_index) i : u32) -> Out {
  let rect = bitcast<vec4<f32>>(records[2u * i]);
  let part = bitcast<vec4<f32>>(records[2u * i + 1u]);
  let uv = vec2<f32>(f32(corner & 1u), f32(corner >> 1u));
  return Out(clip_of(vec3<f32>(rect.xy + uv * rect.zw, 0.0)), part.xy + uv * part.zw);
}

@fragment
fn fragment(in : Out) -> @location(0) vec4<f32> {
  let foot = length(fwidth(in.at)) * 0.7;
  // Black shows where no area paints.
  let ground = paint_ground(in.at, vec3<f32>(0.0), 1.0, foot, 1.0);
  return show_light(ground.rgb, 1.0);
}
