// Generated from Steps.keys by scripts/kernels.sh. Do not edit.
struct Id {
	index : u32,
}
struct Particle {
	life : f32,
	look : u32,
	vx : f32,
	vy : f32,
	vz : f32,
	x : f32,
	y : f32,
	z : f32,
}
struct Params_s {
	cell : f32,
	cols : u32,
	dt : f32,
	gx : f32,
	gy : f32,
	gz : f32,
	high_x : f32,
	high_y : f32,
	high_z : f32,
	kick : f32,
	low_x : f32,
	low_y : f32,
	low_z : f32,
	mirrors : u32,
	radius : f32,
	rows : u32,
	walls : u32,
}
struct Params {
	cell : f32,
	cols : u32,
	dt : f32,
	gx : f32,
	gy : f32,
	gz : f32,
	high_x : f32,
	high_y : f32,
	high_z : f32,
	kick : f32,
	low_x : f32,
	low_y : f32,
	low_z : f32,
	mirrors : u32,
	radius : f32,
	rows : u32,
	walls : bool,
}
fn Params_load(s : Params_s) -> Params {
	return Params(s.cell, s.cols, s.dt, s.gx, s.gy, s.gz, s.high_x, s.high_y, s.high_z, s.kick, s.low_x, s.low_y, s.low_z, s.mirrors, s.radius, s.rows, s.walls != 0u);
}
fn Params_store(v : Params) -> Params_s {
	return Params_s(v.cell, v.cols, v.dt, v.gx, v.gy, v.gz, v.high_x, v.high_y, v.high_z, v.kick, v.low_x, v.low_y, v.low_z, v.mirrors, v.radius, v.rows, select(0u, 1u, v.walls));
}

@group(0) @binding(0) var<storage, read> in_params : array<Params_s>;
@group(0) @binding(1) var<storage, read> in_particles : array<Particle>;
@group(0) @binding(2) var<storage, read_write> result : array<u32>;

fn r1(p0 : f32, p1 : f32, p2 : u32) -> u32 {
	let n0 = (p0 / p1);
	let n1 = 0f;
	let n2 = (n0 <= n1);
	var n10_0 : u32;
	if (n2) {
		let n9 = 0u;
		let n10_t0 = n9;
		n10_0 = n10_t0;
	} else {
		let n3 = 1u;
		let n4 = (p2 - n3);
		let n5 = f32(n4);
		let n6 = (n5 <= n0);
		var n8_0 : u32;
		if (n6) {
			let n8_t0 = n4;
			n8_0 = n8_t0;
		} else {
			let n7 = u32(n0);
			let n8_t0 = n7;
			n8_0 = n8_t0;
		}
		let n10_t0 = n8_0;
		n10_0 = n10_t0;
	}
	return n10_0;
}

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = Id(item);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = in_particles[n2];
	let n4 = n3;
	let n5 = n4.life;
	let n6 = 0f;
	let n7 = (n5 <= n6);
	var n26_0 : u32;
	if (n7) {
		let n25 = 4294967295u;
		let n26_t0 = n25;
		n26_0 = n26_t0;
	} else {
		let n8 = n4.y;
		let n10 = 0u;
		let n11 = Params_load(in_params[n10]);
		let n12 = n11;
		let n13 = n12.low_y;
		let n14 = (n8 - n13);
		let n15 = n12.cell;
		let n16 = n12.rows;
		let n17 = r1(n14, n15, n16);
		let n18 = n12.cols;
		let n19 = (n17 * n18);
		let n20 = n4.x;
		let n21 = n12.low_x;
		let n22 = (n20 - n21);
		let n23 = r1(n22, n15, n18);
		let n24 = (n19 + n23);
		let n26_t0 = n24;
		n26_0 = n26_t0;
	}
	result[item] = n26_0;
	return;
}
