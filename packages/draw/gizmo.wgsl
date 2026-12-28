// Lines of a width in CSS pixels, a quad for each. `Stage.fit_of` puts the prelude of `stage`
// before this source. A record is 32 bytes: the start and the colour, the end and the width.
struct Out {
  @builtin(position) position : vec4<f32>,
  @location(0) @interpolate(flat) colour : u32,
};

@vertex
fn vertex(@builtin(vertex_index) corner : u32, @builtin(instance_index) i : u32) -> Out {
  let a = records[2u * i];
  let b = records[2u * i + 1u];
  var start = clip_of(bitcast<vec3<f32>>(a.xyz));
  var end = clip_of(bitcast<vec3<f32>>(b.xyz));
  if (view.forward.w > 0.5) {
    // Behind the eye the division by w mirrors a point, so the line ends before the near plane.
    let near = view.right.w * 1.01;
    if (max(start.w, end.w) <= near) {
      return Out(vec4<f32>(0.0, 0.0, 0.0, 1.0), a.w);
    }
    if (start.w < near) {
      start = mix(end, start, (end.w - near) / (end.w - start.w));
    } else if (end.w < near) {
      end = mix(start, end, (start.w - near) / (start.w - end.w));
    }
  }
  let way = (end.xy / end.w - start.xy / start.w) * view.size.xy;
  let span = length(way);
  let along = select(vec2<f32>(1.0, 0.0), way / span, span > 0.0001);
  let across = vec2<f32>(-along.y, along.x);
  let reach = 0.5 * max(bitcast<f32>(b.w) * view.size.z, 1.0);
  let at_end = corner >= 2u;
  var p = select(start, end, at_end);
  // Both ends are longer by half the width, so that the lines of a corner meet.
  let shift = along * select(-reach, reach, at_end) + across * select(-reach, reach, (corner & 1u) == 1u);
  p = vec4<f32>(p.xy + shift * 2.0 / view.size.xy * p.w, p.z, p.w);
  if (view.forward.w > 0.5) {
    // A little nearer to the eye, so that a line on a face is in front of the face.
    p.z *= 1.002;
  }
  return Out(p, a.w);
}

@fragment
fn fragment(in : Out) -> @location(0) vec4<f32> {
  return show_paint(paint_of(in.colour));
}
