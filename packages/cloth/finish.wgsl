// After the last substep: the velocity of a free vertex, as in `advance.wgsl`, into `motion`;
// then the normal of the vertex from the positions of its grid neighbours: the sum of the cross
// products of the pairs, scaled to length 1. A grid with columns toward +x and rows toward -y
// faces +z. The velocity reads the normal of the step before, then the new one replaces it.

// A squared length up to this counts as 0. It is a normal F32, so a GPU that flushes denormal
// numbers to 0 takes the same branch and does not divide by 0.
const TINY : f32 = 1.0e-30;

struct Params {
  h : f32,
  gx : f32,
  gy : f32,
  gz : f32,
  wx : f32,
  wy : f32,
  wz : f32,
  damp : f32,
  drag : f32,
  omega : f32,
  stretch : f32,
  shear : f32,
  bend : f32,
  rest_u : f32,
  rest_v : f32,
  rest_d1 : f32,
  rest_d2 : f32,
  rest_bu : f32,
  rest_bv : f32,
  ground : f32,
  has_ground : u32,
  thickness : f32,
  cols : u32,
  rows : u32,
  colliders : u32,
  inv_h : f32,
};

// A vertex: its position and its inverse mass (0: pinned).
struct Vertex { x : f32, y : f32, z : f32, w : f32 };

// Also a normal (x, y, z, 0).
struct Motion { x : f32, y : f32, z : f32, pad : f32 };

@group(0) @binding(0) var<storage, read> params : Params;
@group(0) @binding(1) var<storage, read> input : array<Vertex>;
@group(0) @binding(2) var<storage, read_write> motion : array<Motion>;
@group(0) @binding(3) var<storage, read_write> normals : array<Motion>;

// cross(a - p, b - p).
fn face(p : Vertex, a : Vertex, b : Vertex) -> vec3<f32> {
  let ax = a.x - p.x;
  let ay = a.y - p.y;
  let az = a.z - p.z;
  let bx = b.x - p.x;
  let by = b.y - p.y;
  let bz = b.z - p.z;
  return vec3<f32>(ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx);
}

fn add(sum : vec3<f32>, f : vec3<f32>) -> vec3<f32> {
  return vec3<f32>(sum.x + f.x, sum.y + f.y, sum.z + f.z);
}

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>) {
  let i = gid.x;
  if (i >= arrayLength(&input)) {
    return;
  }
  let p = input[i];
  let old = motion[i];
  var vx = 0.0;
  var vy = 0.0;
  var vz = 0.0;
  if (p.w > 0.0) {
    vx = (p.x - old.x) * params.inv_h * params.damp;
    vy = (p.y - old.y) * params.inv_h * params.damp;
    vz = (p.z - old.z) * params.inv_h * params.damp;
    let n = normals[i];
    let into = ((params.wx - vx) * n.x + (params.wy - vy) * n.y + (params.wz - vz) * n.z) * params.drag;
    vx = vx + n.x * into;
    vy = vy + n.y * into;
    vz = vz + n.z * into;
  }
  motion[i] = Motion(vx, vy, vz, 0.0);
  let c = i % params.cols;
  let r = i / params.cols;
  let right = c + 1u < params.cols;
  let down = r + 1u < params.rows;
  let left = c > 0u;
  let up = r > 0u;
  var s = vec3<f32>(0.0, 0.0, 0.0);
  if (right && down) {
    s = add(s, face(p, input[i + params.cols], input[i + 1u]));
  }
  if (down && left) {
    s = add(s, face(p, input[i - 1u], input[i + params.cols]));
  }
  if (left && up) {
    s = add(s, face(p, input[i - params.cols], input[i - 1u]));
  }
  if (up && right) {
    s = add(s, face(p, input[i + 1u], input[i - params.cols]));
  }
  let len2 = s.x * s.x + s.y * s.y + s.z * s.z;
  if (len2 > TINY) {
    let len = sqrt(len2);
    normals[i] = Motion(s.x / len, s.y / len, s.z / len, 0.0);
  } else {
    normals[i] = Motion(0.0, 0.0, 0.0, 0.0);
  }
}
