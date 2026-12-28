// Generated from Steps.push by scripts/kernels.sh. Do not edit.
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
struct S_787756a4 {
	x : f32,
	y : f32,
}

@group(0) @binding(0) var<storage, read> in_params : array<Params_s>;
@group(0) @binding(1) var<storage, read> in_particles : array<Particle>;
@group(0) @binding(2) var<storage, read> in_sorted : array<u32>;
@group(0) @binding(3) var<storage, read> in_starts : array<u32>;
@group(0) @binding(4) var<storage, read_write> result : array<Particle>;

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
	var n101_0 : Particle;
	if (n7) {
		let n101_t0 = n3;
		n101_0 = n101_t0;
	} else {
		let n8 = n4.look;
		let n9 = n4.vx;
		let n10 = n4.y;
		let n12 = 0u;
		let n13 = Params_load(in_params[n12]);
		let n14 = n13;
		let n15 = n14.low_y;
		let n16 = (n10 - n15);
		let n17 = n14.cell;
		let n18 = n14.rows;
		let n19 = r1(n16, n17, n18);
		let n20 = 1u;
		let n21 = max(n19, n20);
		let n22 = (n21 - n20);
		let n23 = 2u;
		let n24 = (n19 + n23);
		let n25 = min(n24, n18);
		let n26 = S_787756a4(n6, n6);
		let n27 = n4.x;
		let n28 = n14.low_x;
		let n29 = (n27 - n28);
		let n30 = n14.cols;
		let n31 = r1(n29, n17, n30);
		let n42 = 32u;
		let n57 = 2f;
		let n58 = n14.radius;
		let n59 = (n57 * n58);
		let n60 = (n59 * n59);
		let n66 = 1f;
		let n67 = (-1f);
		let n72 = 0.5f;
		var a86_0 : u32 = n22;
		var a86_1 : S_787756a4 = n26;
		var n86_0 : S_787756a4;
		loop {
			if (!(a86_0 < n25)) {
				n86_0 = a86_1;
				break;
			}
			let n32 = max(n31, n20);
			let n33 = (n32 - n20);
			let n34 = (n31 + n23);
			let n35 = min(n34, n30);
			var a85_0 : u32 = n33;
			var a85_1 : S_787756a4 = a86_1;
			var n85_0 : S_787756a4;
			loop {
				if (!(a85_0 < n35)) {
					n85_0 = a85_1;
					break;
				}
				let n37 = (a86_0 * n30);
				let n38 = (n37 + a85_0);
				let n39 = in_starts[n38];
				let n40 = (n38 + n20);
				let n41 = in_starts[n40];
				let n43 = (n39 + n42);
				let n44 = min(n41, n43);
				var a84_0 : u32 = n39;
				var a84_1 : S_787756a4 = a85_1;
				var n84_0 : S_787756a4;
				loop {
					if (!(a84_0 < n44)) {
						n84_0 = a84_1;
						break;
					}
					let n46 = in_sorted[a84_0];
					let n47 = (n46 == n2);
					var n83_0 : S_787756a4;
					if (n47) {
						let n83_t0 = a84_1;
						n83_0 = n83_t0;
					} else {
						let n48 = in_particles[n46];
						let n49 = n48;
						let n50 = n49.x;
						let n51 = (n27 - n50);
						let n52 = (n51 * n51);
						let n53 = n49.y;
						let n54 = (n10 - n53);
						let n55 = (n54 * n54);
						let n56 = (n52 + n55);
						let n61 = (n56 < n60);
						var n82_0 : S_787756a4;
						if (n61) {
							let n62 = a84_1.x;
							let n63 = sqrt(n56);
							let n64 = (n6 < n63);
							var n70_0 : f32;
							if (n64) {
								let n69 = (n51 / n63);
								let n70_t0 = n69;
								n70_0 = n70_t0;
							} else {
								let n65 = (n2 < n46);
								var n68_0 : f32;
								if (n65) {
									let n68_t0 = n67;
									n68_0 = n68_t0;
								} else {
									let n68_t0 = n66;
									n68_0 = n68_t0;
								}
								let n70_t0 = n68_0;
								n70_0 = n70_t0;
							}
							let n71 = (n59 - n63);
							let n73 = (n71 * n72);
							let n74 = (n70_0 * n73);
							let n75 = (n62 + n74);
							let n76 = a84_1.y;
							var n78_0 : f32;
							if (n64) {
								let n77 = (n54 / n63);
								let n78_t0 = n77;
								n78_0 = n78_t0;
							} else {
								let n78_t0 = n6;
								n78_0 = n78_t0;
							}
							let n79 = (n78_0 * n73);
							let n80 = (n76 + n79);
							let n81 = S_787756a4(n75, n80);
							let n82_t0 = n81;
							n82_0 = n82_t0;
						} else {
							let n82_t0 = a84_1;
							n82_0 = n82_t0;
						}
						let n83_t0 = n82_0;
						n83_0 = n83_t0;
					}
					let a84_t0 = n83_0;
					a84_1 = a84_t0;
					a84_0 = a84_0 + 1;
					continue;
				}
				let a85_t0 = n84_0;
				a85_1 = a85_t0;
				a85_0 = a85_0 + 1;
				continue;
			}
			let a86_t0 = n85_0;
			a86_1 = a86_t0;
			a86_0 = a86_0 + 1;
			continue;
		}
		let n87 = n86_0.x;
		let n88 = n14.kick;
		let n89 = (n87 * n88);
		let n90 = (n9 + n89);
		let n91 = n4.vy;
		let n92 = n86_0.y;
		let n93 = (n92 * n88);
		let n94 = (n91 + n93);
		let n95 = n4.vz;
		let n96 = (n27 + n87);
		let n97 = (n10 + n92);
		let n98 = n4.z;
		let n99 = Particle(n5, n8, n90, n94, n95, n96, n97, n98);
		let n100 = n99;
		let n101_t0 = n100;
		n101_0 = n101_t0;
	}
	result[item] = n101_0;
	return;
}
