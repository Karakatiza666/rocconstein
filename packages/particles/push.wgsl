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
	var n102_0 : Particle;
	if (n7) {
		let n102_t0 = n3;
		n102_0 = n102_t0;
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
		let n63 = 1e-30f;
		let n66 = 1f;
		let n67 = (-1f);
		let n73 = 0.5f;
		var a87_0 : u32 = n22;
		var a87_1 : S_787756a4 = n26;
		var n87_0 : S_787756a4;
		loop {
			if (!(a87_0 < n25)) {
				n87_0 = a87_1;
				break;
			}
			let n32 = max(n31, n20);
			let n33 = (n32 - n20);
			let n34 = (n31 + n23);
			let n35 = min(n34, n30);
			var a86_0 : u32 = n33;
			var a86_1 : S_787756a4 = a87_1;
			var n86_0 : S_787756a4;
			loop {
				if (!(a86_0 < n35)) {
					n86_0 = a86_1;
					break;
				}
				let n37 = (a87_0 * n30);
				let n38 = (n37 + a86_0);
				let n39 = in_starts[n38];
				let n40 = (n38 + n20);
				let n41 = in_starts[n40];
				let n43 = (n39 + n42);
				let n44 = min(n41, n43);
				var a85_0 : u32 = n39;
				var a85_1 : S_787756a4 = a86_1;
				var n85_0 : S_787756a4;
				loop {
					if (!(a85_0 < n44)) {
						n85_0 = a85_1;
						break;
					}
					let n46 = in_sorted[a85_0];
					let n47 = (n46 == n2);
					var n84_0 : S_787756a4;
					if (n47) {
						let n84_t0 = a85_1;
						n84_0 = n84_t0;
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
						var n83_0 : S_787756a4;
						if (n61) {
							let n62 = a85_1.x;
							let n64 = (n63 < n56);
							let n69 = sqrt(n56);
							var n71_0 : f32;
							if (n64) {
								let n70 = (n51 / n69);
								let n71_t0 = n70;
								n71_0 = n71_t0;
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
								let n71_t0 = n68_0;
								n71_0 = n71_t0;
							}
							let n72 = (n59 - n69);
							let n74 = (n72 * n73);
							let n75 = (n71_0 * n74);
							let n76 = (n62 + n75);
							let n77 = a85_1.y;
							var n79_0 : f32;
							if (n64) {
								let n78 = (n54 / n69);
								let n79_t0 = n78;
								n79_0 = n79_t0;
							} else {
								let n79_t0 = n6;
								n79_0 = n79_t0;
							}
							let n80 = (n79_0 * n74);
							let n81 = (n77 + n80);
							let n82 = S_787756a4(n76, n81);
							let n83_t0 = n82;
							n83_0 = n83_t0;
						} else {
							let n83_t0 = a85_1;
							n83_0 = n83_t0;
						}
						let n84_t0 = n83_0;
						n84_0 = n84_t0;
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
			let a87_t0 = n86_0;
			a87_1 = a87_t0;
			a87_0 = a87_0 + 1;
			continue;
		}
		let n88 = n87_0.x;
		let n89 = n14.kick;
		let n90 = (n88 * n89);
		let n91 = (n9 + n90);
		let n92 = n4.vy;
		let n93 = n87_0.y;
		let n94 = (n93 * n89);
		let n95 = (n92 + n94);
		let n96 = n4.vz;
		let n97 = (n27 + n88);
		let n98 = (n10 + n93);
		let n99 = n4.z;
		let n100 = Particle(n5, n8, n91, n95, n96, n97, n98, n99);
		let n101 = n100;
		let n102_t0 = n101;
		n102_0 = n102_t0;
	}
	result[item] = n102_0;
	return;
}
