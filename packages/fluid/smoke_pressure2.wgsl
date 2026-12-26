// Two turns of the pressure iteration of `smoke_pressure.wgsl` in one dispatch, with the same
// bits. A workgroup is a tile of 8 by 8 cells. It loads the tile with a border of two cells,
// does the first turn on the tile with a border of one cell, and the second turn on the tile.
struct Params {
  dt : f32,
  width : u32,
  height : u32,
  splats : u32,
  diffuse : f32,
  damp : f32,
  fade : f32,
  pad : f32,
};

@group(0) @binding(0) var<storage, read> params : Params;
@group(0) @binding(1) var<storage, read> pressure : array<f32>;
@group(0) @binding(2) var<storage, read> divergence : array<f32>;
@group(0) @binding(3) var<storage, read_write> next : array<f32>;

// The tile with its border: 12 by 12. Cell (x, y) of the tile is at 12 (y + 2) + x + 2.
var<workgroup> old : array<f32, 144>;
var<workgroup> div : array<f32, 144>;
var<workgroup> once : array<f32, 144>;

fn inside(x : i32, y : i32) -> bool {
  return x >= 0 && y >= 0 && x < i32(params.width) && y < i32(params.height);
}

// One weighted Jacobi turn of cell (x, y): a wall neighbour is left out.
fn relax(x : i32, y : i32, here : f32, left : f32, right : f32, up : f32, down : f32, d : f32) -> f32 {
  var sum = 0.0;
  var n = 0.0;
  if (x > 0) {
    sum = sum + left;
    n = n + 1.0;
  }
  if (x + 1 < i32(params.width)) {
    sum = sum + right;
    n = n + 1.0;
  }
  if (y > 0) {
    sum = sum + up;
    n = n + 1.0;
  }
  if (y + 1 < i32(params.height)) {
    sum = sum + down;
    n = n + 1.0;
  }
  var p = 0.0;
  if (n > 0.0) {
    p = here + 0.8 * ((sum - d) / n - here);
  }
  return p;
}

@compute @workgroup_size(8, 8)
fn main(
  @builtin(local_invocation_id) lid : vec3<u32>,
  @builtin(local_invocation_index) index : u32,
  @builtin(workgroup_id) wid : vec3<u32>,
) {
  // The cell of the grid at place 0 of the arrays.
  let ox = i32(wid.x) * 8 - 2;
  let oy = i32(wid.y) * 8 - 2;
  for (var k = index; k < 144u; k += 64u) {
    let x = ox + i32(k % 12u);
    let y = oy + i32(k / 12u);
    if (inside(x, y)) {
      let c = u32(y) * params.width + u32(x);
      old[k] = pressure[c];
      div[k] = divergence[c];
    }
  }
  workgroupBarrier();
  for (var m = index; m < 100u; m += 64u) {
    let px = m % 10u + 1u;
    let py = m / 10u + 1u;
    let k = py * 12u + px;
    let x = ox + i32(px);
    let y = oy + i32(py);
    if (inside(x, y)) {
      once[k] = relax(x, y, old[k], old[k - 1u], old[k + 1u], old[k - 12u], old[k + 12u], div[k]);
    }
  }
  workgroupBarrier();
  let k = (lid.y + 2u) * 12u + lid.x + 2u;
  let x = ox + 2 + i32(lid.x);
  let y = oy + 2 + i32(lid.y);
  if (inside(x, y)) {
    next[u32(y) * params.width + u32(x)] = relax(x, y, once[k], once[k - 1u], once[k + 1u], once[k - 12u], once[k + 12u], div[k]);
  }
}
