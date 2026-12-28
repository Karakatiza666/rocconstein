// One Jacobi turn of XPBD over the 12 distance constraints of each vertex: stretch (4
// neighbours), shear (4 diagonals) and bend (4 at distance 2). Both ends of a constraint compute
// it with the lower vertex first, so their two copies of its lambda stay equal. The turn of one
// constraint is scaled by `omega` over the larger constraint count of its two ends. Then each free
// vertex is pushed out of the colliders, in their order, and above the ground plane;
// `thickness` is the distance that a vertex keeps.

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

struct Lambdas { v : array<f32, 12> };

// kind 0: a sphere (centre c, radius r). 1: a capsule (axis from c to e, radius r). 2: a box
// (centre c, half sizes e, rotation q).
struct Collider {
  kind : u32,
  cx : f32,
  cy : f32,
  cz : f32,
  ex : f32,
  ey : f32,
  ez : f32,
  r : f32,
  qx : f32,
  qy : f32,
  qz : f32,
  qw : f32,
};

@group(0) @binding(0) var<storage, read> params : Params;
@group(0) @binding(1) var<storage, read> input : array<Vertex>;
@group(0) @binding(2) var<storage, read_write> output : array<Vertex>;
@group(0) @binding(3) var<storage, read> lambda_in : array<Lambdas>;
@group(0) @binding(4) var<storage, read_write> lambda_out : array<Lambdas>;
@group(0) @binding(5) var<storage, read> colliders : array<Collider>;

// The neighbour of slot k. Slot k ^ 1 of the neighbour is the same constraint.
var<private> step_c : array<i32, 12> = array<i32, 12>(-1, 1, 0, 0, -1, 1, 1, -1, -2, 2, 0, 0);
var<private> step_r : array<i32, 12> = array<i32, 12>(0, 0, -1, 1, -1, 1, -1, 1, 0, 0, -2, 2);

fn inside(c : i32, r : i32) -> bool {
  return c >= 0 && r >= 0 && c < i32(params.cols) && r < i32(params.rows);
}

fn degree(c : i32, r : i32) -> u32 {
  var n = 0u;
  for (var k = 0u; k < 12u; k++) {
    if (inside(c + step_c[k], r + step_r[k])) {
      n++;
    }
  }
  return n;
}

fn rest_of(k : u32) -> f32 {
  if (k < 2u) { return params.rest_u; }
  if (k < 4u) { return params.rest_v; }
  if (k < 6u) { return params.rest_d1; }
  if (k < 8u) { return params.rest_d2; }
  if (k < 10u) { return params.rest_bu; }
  return params.rest_bv;
}

fn compliance_of(k : u32) -> f32 {
  if (k < 4u) { return params.stretch; }
  if (k < 8u) { return params.shear; }
  return params.bend;
}

// v turned by the unit quaternion (q, w).
fn turn(v : vec3<f32>, q : vec3<f32>, w : f32) -> vec3<f32> {
  let tx = 2.0 * (q.y * v.z - q.z * v.y);
  let ty = 2.0 * (q.z * v.x - q.x * v.z);
  let tz = 2.0 * (q.x * v.y - q.y * v.x);
  return vec3<f32>(
    v.x + w * tx + (q.y * tz - q.z * ty),
    v.y + w * ty + (q.z * tx - q.x * tz),
    v.z + w * tz + (q.x * ty - q.y * tx),
  );
}

// p pushed to the distance reach from the centre at c; straight up from the centre itself.
fn from_point(p : vec3<f32>, c : vec3<f32>, reach : f32) -> vec3<f32> {
  let dx = p.x - c.x;
  let dy = p.y - c.y;
  let dz = p.z - c.z;
  let d2 = dx * dx + dy * dy + dz * dz;
  if (d2 >= reach * reach) {
    return p;
  }
  let d = sqrt(d2);
  if (d2 > TINY) {
    return vec3<f32>(c.x + dx / d * reach, c.y + dy / d * reach, c.z + dz / d * reach);
  }
  return vec3<f32>(c.x, c.y + reach, c.z);
}

// p out of the box of o, through the face that is nearest.
fn from_box(p : vec3<f32>, o : Collider) -> vec3<f32> {
  let q = vec3<f32>(o.qx, o.qy, o.qz);
  var v = turn(vec3<f32>(p.x - o.cx, p.y - o.cy, p.z - o.cz), vec3<f32>(-o.qx, -o.qy, -o.qz), o.qw);
  let ex = o.ex + params.thickness;
  let ey = o.ey + params.thickness;
  let ez = o.ez + params.thickness;
  let gx = ex - abs(v.x);
  let gy = ey - abs(v.y);
  let gz = ez - abs(v.z);
  if (gx <= 0.0 || gy <= 0.0 || gz <= 0.0) {
    return p;
  }
  if (gx <= gy && gx <= gz) {
    v.x = select(ex, -ex, v.x < 0.0);
  } else if (gy <= gz) {
    v.y = select(ey, -ey, v.y < 0.0);
  } else {
    v.z = select(ez, -ez, v.z < 0.0);
  }
  let back = turn(v, q, o.qw);
  return vec3<f32>(o.cx + back.x, o.cy + back.y, o.cz + back.z);
}

// p pushed out of the colliders, in their order, and then above the ground plane.
fn pushed(start : vec3<f32>) -> vec3<f32> {
  var p = start;
  for (var m = 0u; m < params.colliders; m++) {
    let o = colliders[m];
    if (o.kind == 0u) {
      p = from_point(p, vec3<f32>(o.cx, o.cy, o.cz), o.r + params.thickness);
    } else if (o.kind == 1u) {
      let abx = o.ex - o.cx;
      let aby = o.ey - o.cy;
      let abz = o.ez - o.cz;
      let long = abx * abx + aby * aby + abz * abz;
      var t = 0.0;
      if (long > TINY) {
        t = clamp(((p.x - o.cx) * abx + (p.y - o.cy) * aby + (p.z - o.cz) * abz) / long, 0.0, 1.0);
      }
      p = from_point(p, vec3<f32>(o.cx + abx * t, o.cy + aby * t, o.cz + abz * t), o.r + params.thickness);
    } else {
      p = from_box(p, o);
    }
  }
  if (params.has_ground != 0u && p.y < params.ground + params.thickness) {
    p.y = params.ground + params.thickness;
  }
  return p;
}

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>) {
  let i = gid.x;
  if (i >= arrayLength(&input)) {
    return;
  }
  let p = input[i];
  var lam = lambda_in[i];
  var sx = 0.0;
  var sy = 0.0;
  var sz = 0.0;
  if (p.w > 0.0) {
    let c = i32(i % params.cols);
    let r = i32(i / params.cols);
    let own = degree(c, r);
    for (var k = 0u; k < 12u; k++) {
      let nc = c + step_c[k];
      let nr = r + step_r[k];
      if (inside(nc, nr)) {
        let j = u32(nr) * params.cols + u32(nc);
        let lo = min(i, j);
        let a = input[lo];
        let b = input[max(i, j)];
        let weight = a.w + b.w;
        let dx = b.x - a.x;
        let dy = b.y - a.y;
        let dz = b.z - a.z;
        let len2 = dx * dx + dy * dy + dz * dz;
        let len = sqrt(len2);
        if (len2 > TINY && weight > 0.0) {
          let alpha = compliance_of(k);
          let dl = (-(len - rest_of(k)) - alpha * lam.v[k]) / (weight + alpha);
          let s = params.omega / f32(max(own, degree(nc, nr)));
          lam.v[k] = lam.v[k] + s * dl;
          let t = p.w * (s * dl / len);
          if (i == lo) {
            sx = sx - t * dx;
            sy = sy - t * dy;
            sz = sz - t * dz;
          } else {
            sx = sx + t * dx;
            sy = sy + t * dy;
            sz = sz + t * dz;
          }
        }
      }
    }
  }
  var out = vec3<f32>(p.x + sx, p.y + sy, p.z + sz);
  if (p.w > 0.0) {
    out = pushed(out);
  }
  output[i] = Vertex(out.x, out.y, out.z, p.w);
  lambda_out[i] = lam;
}
