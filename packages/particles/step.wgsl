// Generated from Steps.step by scripts/kernels.sh. Do not edit.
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
struct Class {
	bounce : f32,
	drag : f32,
	gravity : f32,
}
struct S_99466ed7 {
	vx : f32,
	vy : f32,
	vz : f32,
	x : f32,
	y : f32,
	z : f32,
}
struct Mirror {
	r : f32,
	vx : f32,
	vy : f32,
	vz : f32,
	x : f32,
	y : f32,
	z : f32,
}
struct S_9aa0c21f {
	at : f32,
	speed : f32,
}

@group(0) @binding(0) var<storage, read> in_mirrors : array<Mirror>;
@group(0) @binding(1) var<storage, read> in_params : array<Params_s>;
@group(0) @binding(2) var<storage, read> in_params_classes : array<Class>;
@group(0) @binding(3) var<storage, read> in_particles : array<Particle>;
@group(0) @binding(4) var<storage, read_write> result : array<Particle>;

fn r1(p0 : f32, p1 : f32, p2 : f32, p3 : f32, p4 : f32) -> S_9aa0c21f {
	let n0 = (p0 < p1);
	var n12_0 : S_9aa0c21f;
	if (n0) {
		let n9 = abs(p3);
		let n10 = (n9 * p4);
		let n11 = S_9aa0c21f(p1, n10);
		let n12_t0 = n11;
		n12_0 = n12_t0;
	} else {
		let n1 = (p2 < p0);
		var n8_0 : S_9aa0c21f;
		if (n1) {
			let n3 = 0f;
			let n4 = abs(p3);
			let n5 = (n4 * p4);
			let n6 = (n3 - n5);
			let n7 = S_9aa0c21f(p2, n6);
			let n8_t0 = n7;
			n8_0 = n8_t0;
		} else {
			let n2 = S_9aa0c21f(p0, p3);
			let n8_t0 = n2;
			n8_0 = n8_t0;
		}
		let n12_t0 = n8_0;
		n12_0 = n12_t0;
	}
	return n12_0;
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
	var n157_0 : Particle;
	if (n7) {
		let n157_t0 = n3;
		n157_0 = n157_t0;
	} else {
		let n9 = 0u;
		let n10 = Params_load(in_params[n9]);
		let n11 = n10;
		let n12 = n11.dt;
		let n13 = (n5 - n12);
		let n14 = n4.look;
		let n15 = n11.walls;
		let n16 = n11.mirrors;
		let n17 = n4.vx;
		let n18 = n11.gx;
		let n20 = 15u;
		let n21 = (n14 & n20);
		let n22 = in_params_classes[n21];
		let n23 = n22;
		let n24 = n23.gravity;
		let n25 = (n24 * n12);
		let n26 = (n18 * n25);
		let n27 = (n17 + n26);
		let n28 = 1f;
		let n29 = n23.drag;
		let n30 = (n29 * n12);
		let n31 = (n28 - n30);
		let n32 = (n6 < n31);
		var n33_0 : f32;
		if (n32) {
			let n33_t0 = n31;
			n33_0 = n33_t0;
		} else {
			let n33_t0 = n6;
			n33_0 = n33_t0;
		}
		let n34 = (n27 * n33_0);
		let n35 = n4.vy;
		let n36 = n11.gy;
		let n37 = (n36 * n25);
		let n38 = (n35 + n37);
		let n39 = (n38 * n33_0);
		let n40 = n4.vz;
		let n41 = n11.gz;
		let n42 = (n41 * n25);
		let n43 = (n40 + n42);
		let n44 = (n43 * n33_0);
		let n45 = n4.x;
		let n46 = (n34 * n12);
		let n47 = (n45 + n46);
		let n48 = n4.y;
		let n49 = (n39 * n12);
		let n50 = (n48 + n49);
		let n51 = n4.z;
		let n52 = (n44 * n12);
		let n53 = (n51 + n52);
		let n54 = S_99466ed7(n34, n39, n44, n47, n50, n53);
		let n73 = n11.radius;
		let n88 = (-1f);
		let n101 = n23.bounce;
		let n102 = (n28 + n101);
		var a119_0 : u32 = n9;
		var a119_1 : S_99466ed7 = n54;
		var n119_0 : S_99466ed7;
		loop {
			if (!(a119_0 < n16)) {
				n119_0 = a119_1;
				break;
			}
			let n55 = a119_1.x;
			let n57 = in_mirrors[a119_0];
			let n58 = n57;
			let n59 = n58.x;
			let n60 = (n55 - n59);
			let n61 = (n60 * n60);
			let n62 = a119_1.y;
			let n63 = n58.y;
			let n64 = (n62 - n63);
			let n65 = (n64 * n64);
			let n66 = (n61 + n65);
			let n67 = a119_1.z;
			let n68 = n58.z;
			let n69 = (n67 - n68);
			let n70 = (n69 * n69);
			let n71 = (n66 + n70);
			let n72 = n58.r;
			let n74 = (n72 + n73);
			let n75 = (n74 * n74);
			let n76 = (n71 < n75);
			var n118_0 : S_99466ed7;
			if (n76) {
				let n77 = a119_1.vx;
				let n78 = n58.vx;
				let n79 = (n77 - n78);
				let n80 = sqrt(n71);
				let n81 = (n6 < n80);
				var n83_0 : f32;
				if (n81) {
					let n82 = (n60 / n80);
					let n83_t0 = n82;
					n83_0 = n83_t0;
				} else {
					let n83_t0 = n6;
					n83_0 = n83_t0;
				}
				let n84 = (n79 * n83_0);
				let n85 = a119_1.vy;
				let n86 = n58.vy;
				let n87 = (n85 - n86);
				var n90_0 : f32;
				if (n81) {
					let n89 = (n64 / n80);
					let n90_t0 = n89;
					n90_0 = n90_t0;
				} else {
					let n90_t0 = n88;
					n90_0 = n90_t0;
				}
				let n91 = (n87 * n90_0);
				let n92 = (n84 + n91);
				let n93 = a119_1.vz;
				let n94 = n58.vz;
				let n95 = (n93 - n94);
				var n97_0 : f32;
				if (n81) {
					let n96 = (n69 / n80);
					let n97_t0 = n96;
					n97_0 = n97_t0;
				} else {
					let n97_t0 = n6;
					n97_0 = n97_t0;
				}
				let n98 = (n95 * n97_0);
				let n99 = (n92 + n98);
				let n100 = (n99 < n6);
				var n104_0 : f32;
				if (n100) {
					let n103 = (n102 * n99);
					let n104_t0 = n103;
					n104_0 = n104_t0;
				} else {
					let n104_t0 = n6;
					n104_0 = n104_t0;
				}
				let n105 = (n104_0 * n83_0);
				let n106 = (n77 - n105);
				let n107 = (n104_0 * n90_0);
				let n108 = (n85 - n107);
				let n109 = (n104_0 * n97_0);
				let n110 = (n93 - n109);
				let n111 = (n83_0 * n74);
				let n112 = (n59 + n111);
				let n113 = (n90_0 * n74);
				let n114 = (n63 + n113);
				let n115 = (n97_0 * n74);
				let n116 = (n68 + n115);
				let n117 = S_99466ed7(n106, n108, n110, n112, n114, n116);
				let n118_t0 = n117;
				n118_0 = n118_t0;
			} else {
				let n118_t0 = a119_1;
				n118_0 = n118_t0;
			}
			let a119_t0 = n118_0;
			a119_1 = a119_t0;
			a119_0 = a119_0 + 1;
			continue;
		}
		var n148_0 : S_99466ed7;
		if (n15) {
			let n120 = n119_0.x;
			let n121 = n11.low_x;
			let n122 = (n121 + n73);
			let n123 = n11.high_x;
			let n124 = (n123 - n73);
			let n125 = n119_0.vx;
			let n126 = r1(n120, n122, n124, n125, n101);
			let n127 = n126.speed;
			let n128 = n119_0.y;
			let n129 = n11.low_y;
			let n130 = (n129 + n73);
			let n131 = n11.high_y;
			let n132 = (n131 - n73);
			let n133 = n119_0.vy;
			let n134 = r1(n128, n130, n132, n133, n101);
			let n135 = n134.speed;
			let n136 = n119_0.z;
			let n137 = n11.low_z;
			let n138 = (n137 + n73);
			let n139 = n11.high_z;
			let n140 = (n139 - n73);
			let n141 = n119_0.vz;
			let n142 = r1(n136, n138, n140, n141, n101);
			let n143 = n142.speed;
			let n144 = n126.at;
			let n145 = n134.at;
			let n146 = n142.at;
			let n147 = S_99466ed7(n127, n135, n143, n144, n145, n146);
			let n148_t0 = n147;
			n148_0 = n148_t0;
		} else {
			let n148_t0 = n119_0;
			n148_0 = n148_t0;
		}
		let n149 = n148_0.vx;
		let n150 = n148_0.vy;
		let n151 = n148_0.vz;
		let n152 = n148_0.x;
		let n153 = n148_0.y;
		let n154 = n148_0.z;
		let n155 = Particle(n13, n14, n149, n150, n151, n152, n153, n154);
		let n156 = n155;
		let n157_t0 = n156;
		n157_0 = n157_t0;
	}
	result[item] = n157_0;
	return;
}
