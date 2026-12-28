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
	var n11_0 : S_9aa0c21f;
	if (n0) {
		let n8 = abs(p3);
		let n9 = (n8 * p4);
		let n10 = S_9aa0c21f(p1, n9);
		let n11_t0 = n10;
		n11_0 = n11_t0;
	} else {
		let n1 = (p2 < p0);
		var n7_0 : S_9aa0c21f;
		if (n1) {
			let n3 = abs(p3);
			let n4 = (n3 * p4);
			let n5 = -(n4);
			let n6 = S_9aa0c21f(p2, n5);
			let n7_t0 = n6;
			n7_0 = n7_t0;
		} else {
			let n2 = S_9aa0c21f(p0, p3);
			let n7_t0 = n2;
			n7_0 = n7_t0;
		}
		let n11_t0 = n7_0;
		n11_0 = n11_t0;
	}
	return n11_0;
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
	var n158_0 : Particle;
	if (n7) {
		let n158_t0 = n3;
		n158_0 = n158_t0;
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
		let n80 = 1e-30f;
		let n89 = (-1f);
		let n102 = n23.bounce;
		let n103 = (n28 + n102);
		var a120_0 : u32 = n9;
		var a120_1 : S_99466ed7 = n54;
		var n120_0 : S_99466ed7;
		loop {
			if (!(a120_0 < n16)) {
				n120_0 = a120_1;
				break;
			}
			let n55 = a120_1.x;
			let n57 = in_mirrors[a120_0];
			let n58 = n57;
			let n59 = n58.x;
			let n60 = (n55 - n59);
			let n61 = (n60 * n60);
			let n62 = a120_1.y;
			let n63 = n58.y;
			let n64 = (n62 - n63);
			let n65 = (n64 * n64);
			let n66 = (n61 + n65);
			let n67 = a120_1.z;
			let n68 = n58.z;
			let n69 = (n67 - n68);
			let n70 = (n69 * n69);
			let n71 = (n66 + n70);
			let n72 = n58.r;
			let n74 = (n72 + n73);
			let n75 = (n74 * n74);
			let n76 = (n71 < n75);
			var n119_0 : S_99466ed7;
			if (n76) {
				let n77 = a120_1.vx;
				let n78 = n58.vx;
				let n79 = (n77 - n78);
				let n81 = (n80 < n71);
				let n82 = sqrt(n71);
				var n84_0 : f32;
				if (n81) {
					let n83 = (n60 / n82);
					let n84_t0 = n83;
					n84_0 = n84_t0;
				} else {
					let n84_t0 = n6;
					n84_0 = n84_t0;
				}
				let n85 = (n79 * n84_0);
				let n86 = a120_1.vy;
				let n87 = n58.vy;
				let n88 = (n86 - n87);
				var n91_0 : f32;
				if (n81) {
					let n90 = (n64 / n82);
					let n91_t0 = n90;
					n91_0 = n91_t0;
				} else {
					let n91_t0 = n89;
					n91_0 = n91_t0;
				}
				let n92 = (n88 * n91_0);
				let n93 = (n85 + n92);
				let n94 = a120_1.vz;
				let n95 = n58.vz;
				let n96 = (n94 - n95);
				var n98_0 : f32;
				if (n81) {
					let n97 = (n69 / n82);
					let n98_t0 = n97;
					n98_0 = n98_t0;
				} else {
					let n98_t0 = n6;
					n98_0 = n98_t0;
				}
				let n99 = (n96 * n98_0);
				let n100 = (n93 + n99);
				let n101 = (n100 < n6);
				var n105_0 : f32;
				if (n101) {
					let n104 = (n103 * n100);
					let n105_t0 = n104;
					n105_0 = n105_t0;
				} else {
					let n105_t0 = n6;
					n105_0 = n105_t0;
				}
				let n106 = (n105_0 * n84_0);
				let n107 = (n77 - n106);
				let n108 = (n105_0 * n91_0);
				let n109 = (n86 - n108);
				let n110 = (n105_0 * n98_0);
				let n111 = (n94 - n110);
				let n112 = (n84_0 * n74);
				let n113 = (n59 + n112);
				let n114 = (n91_0 * n74);
				let n115 = (n63 + n114);
				let n116 = (n98_0 * n74);
				let n117 = (n68 + n116);
				let n118 = S_99466ed7(n107, n109, n111, n113, n115, n117);
				let n119_t0 = n118;
				n119_0 = n119_t0;
			} else {
				let n119_t0 = a120_1;
				n119_0 = n119_t0;
			}
			let a120_t0 = n119_0;
			a120_1 = a120_t0;
			a120_0 = a120_0 + 1;
			continue;
		}
		var n149_0 : S_99466ed7;
		if (n15) {
			let n121 = n120_0.x;
			let n122 = n11.low_x;
			let n123 = (n122 + n73);
			let n124 = n11.high_x;
			let n125 = (n124 - n73);
			let n126 = n120_0.vx;
			let n127 = r1(n121, n123, n125, n126, n102);
			let n128 = n127.speed;
			let n129 = n120_0.y;
			let n130 = n11.low_y;
			let n131 = (n130 + n73);
			let n132 = n11.high_y;
			let n133 = (n132 - n73);
			let n134 = n120_0.vy;
			let n135 = r1(n129, n131, n133, n134, n102);
			let n136 = n135.speed;
			let n137 = n120_0.z;
			let n138 = n11.low_z;
			let n139 = (n138 + n73);
			let n140 = n11.high_z;
			let n141 = (n140 - n73);
			let n142 = n120_0.vz;
			let n143 = r1(n137, n139, n141, n142, n102);
			let n144 = n143.speed;
			let n145 = n127.at;
			let n146 = n135.at;
			let n147 = n143.at;
			let n148 = S_99466ed7(n128, n136, n144, n145, n146, n147);
			let n149_t0 = n148;
			n149_0 = n149_t0;
		} else {
			let n149_t0 = n120_0;
			n149_0 = n149_t0;
		}
		let n150 = n149_0.vx;
		let n151 = n149_0.vy;
		let n152 = n149_0.vz;
		let n153 = n149_0.x;
		let n154 = n149_0.y;
		let n155 = n149_0.z;
		let n156 = Particle(n13, n14, n150, n151, n152, n153, n154, n155);
		let n157 = n156;
		let n158_t0 = n157;
		n158_0 = n158_t0;
	}
	result[item] = n158_0;
	return;
}
