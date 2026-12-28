// The dye of `Smoke` as a rectangle, after the prelude of `stage`. One strip of 4 vertices. The
// fragment stage mixes the four cells around its point.

// Dye.roc writes 4 records for a rectangle:
//
// | Record | xyz | w |
// | --- | --- | --- |
// | 0 | the top left corner | columns |
// | 1 | the edge to the right from there | rows |
// | 2 | the edge down from there | gain |
// | 3 | cover, 0, 0 | 0 |

// A cell: red, green, blue and an unused number. Row 0 is at the top.
@group(1) @binding(0) var<storage, read> cells : array<vec4<f32>>;

struct Out {
  @builtin(position) position : vec4<f32>,
  // From (0, 0) at the top left to (cols, rows).
  @location(0) at : vec2<f32>,
  @location(1) @interpolate(flat) size : vec2<u32>,
  @location(2) @interpolate(flat) look : vec2<f32>,
};

@vertex
fn vertex(@builtin(vertex_index) v : u32, @builtin(instance_index) i : u32) -> Out {
  let corner = records[4u * i];
  let right = records[4u * i + 1u];
  let down = records[4u * i + 2u];
  let part = vec2<f32>(f32(v & 1u), f32(v >> 1u));
  var out : Out;
  out.position = clip_of(bitcast<vec3<f32>>(corner.xyz) + bitcast<vec3<f32>>(right.xyz) * part.x + bitcast<vec3<f32>>(down.xyz) * part.y);
  out.size = vec2<u32>(corner.w, right.w);
  out.at = part * vec2<f32>(out.size);
  out.look = vec2<f32>(bitcast<f32>(down.w), bitcast<f32>(records[4u * i + 3u].x));
  return out;
}

@fragment
fn fragment(in : Out) -> @location(0) vec4<f32> {
  let last = in.size - 1u;
  let p = clamp(in.at - 0.5, vec2<f32>(0.0), vec2<f32>(last));
  let a = vec2<u32>(p);
  let b = min(a + 1u, last);
  let part = p - vec2<f32>(a);
  let top = mix(cells[a.y * in.size.x + a.x], cells[a.y * in.size.x + b.x], part.x);
  let bottom = mix(cells[b.y * in.size.x + a.x], cells[b.y * in.size.x + b.x], part.x);
  let colour = max(mix(top, bottom, part.y).rgb * in.look.x, vec3<f32>(0.0));
  let alpha = min(max(colour.r, max(colour.g, colour.b)) * in.look.y, 1.0);
  return show_paint(vec4<f32>(colour, alpha));
}
