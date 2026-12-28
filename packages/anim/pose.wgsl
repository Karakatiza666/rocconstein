// Generated from Pose.pose by scripts/kernels.sh. Do not edit.
struct Id {
	index : u32,
}
struct Actor {
	base_a : u32,
	base_b : u32,
	base_extent : f32,
	base_t : f32,
	first : u32,
	first_joint : u32,
	from_a : u32,
	from_b : u32,
	from_extent : f32,
	from_t : f32,
	from_weight : f32,
	joints : u32,
	mask : u32,
	over_a : u32,
	over_b : u32,
	over_extent : f32,
	over_t : f32,
	over_weight : f32,
	shrink : f32,
}
struct Matrix {
	m00 : f32,
	m01 : f32,
	m02 : f32,
	m03 : f32,
	m10 : f32,
	m11 : f32,
	m12 : f32,
	m13 : f32,
	m20 : f32,
	m21 : f32,
	m22 : f32,
	m23 : f32,
}
struct Joint {
	groups_ : u32,
	parent : u32,
	qw : f32,
	qx : f32,
	qy : f32,
	qz : f32,
	s : f32,
	x : f32,
	y : f32,
	z : f32,
	zero0 : u32,
	zero1 : u32,
	zero2 : u32,
	zero3 : u32,
	zero4 : u32,
	zero5 : u32,
}
struct Key {
	qxy : u32,
	qzw : u32,
	txy : u32,
	tzs : u32,
}
struct S_affc1fc9 {
	qw : f32,
	qx : f32,
	qy : f32,
	qz : f32,
	s : f32,
	x : f32,
	y : f32,
	z : f32,
}

@group(0) @binding(0) var<storage, read> in_actors : array<Actor>;
@group(0) @binding(1) var<storage, read> in_joints : array<Joint>;
@group(0) @binding(2) var<storage, read> in_keys : array<Key>;
@group(0) @binding(3) var<storage, read> in_owners : array<u32>;
@group(0) @binding(4) var<storage, read_write> result : array<Matrix>;

fn r1(p0 : Key, p1 : f32) -> S_affc1fc9 {
	let n0 = p0;
	let n1 = n0.qzw;
	let n2 = r2(n1);
	let n3 = n0.qxy;
	let n4 = r3(n3);
	let n5 = r2(n3);
	let n6 = r3(n1);
	let n7 = n0.tzs;
	let n8 = 16u;
	let n9 = (n7 >> u32(n8));
	let n10 = f32(n9);
	let n11 = 8192f;
	let n12 = (n10 / n11);
	let n13 = n0.txy;
	let n14 = r3(n13);
	let n15 = (n14 * p1);
	let n16 = r2(n13);
	let n17 = (n16 * p1);
	let n18 = r3(n7);
	let n19 = (n18 * p1);
	let n20 = S_affc1fc9(n2, n4, n5, n6, n12, n15, n17, n19);
	return n20;
}

fn r2(p0 : u32) -> f32 {
	let n0 = 16u;
	let n1 = (p0 >> u32(n0));
	let n2 = 32768u;
	let n3 = (n1 < n2);
	let n4 = f32(n1);
	var n7_0 : f32;
	if (n3) {
		let n7_t0 = n4;
		n7_0 = n7_t0;
	} else {
		let n5 = 65536f;
		let n6 = (n4 - n5);
		let n7_t0 = n6;
		n7_0 = n7_t0;
	}
	let n8 = 32767f;
	let n9 = (n7_0 / n8);
	let n10 = (-1f);
	let n11 = max(n9, n10);
	return n11;
}

fn r3(p0 : u32) -> f32 {
	let n0 = 16u;
	let n1 = (p0 << u32(n0));
	let n2 = r2(n1);
	return n2;
}

fn r4(p0 : f32, p1 : f32, p2 : f32, p3 : f32, p4 : f32, p5 : f32, p6 : f32, p7 : f32, p8 : f32, p9 : f32, p10 : f32, p11 : f32, p12 : f32, p13 : f32, p14 : f32, p15 : f32, p16 : f32) -> S_affc1fc9 {
	let n0 = 1f;
	let n1 = (n0 - p1);
	let n2 = (p0 * n1);
	let n3 = (p3 * p4);
	let n4 = (p5 * p6);
	let n5 = (n3 + n4);
	let n6 = (p7 * p8);
	let n7 = (n5 + n6);
	let n8 = (p0 * p2);
	let n9 = (n7 + n8);
	let n10 = 0f;
	let n11 = (n9 < n10);
	var n13_0 : f32;
	if (n11) {
		let n12 = (n10 - p1);
		let n13_t0 = n12;
		n13_0 = n13_t0;
	} else {
		let n13_t0 = p1;
		n13_0 = n13_t0;
	}
	let n14 = (p2 * n13_0);
	let n15 = (n2 + n14);
	let n16 = (p3 * n1);
	let n17 = (p4 * n13_0);
	let n18 = (n16 + n17);
	let n19 = (p5 * n1);
	let n20 = (p6 * n13_0);
	let n21 = (n19 + n20);
	let n22 = (p7 * n1);
	let n23 = (p8 * n13_0);
	let n24 = (n22 + n23);
	let n25 = (p9 * n1);
	let n26 = (p10 * p1);
	let n27 = (n25 + n26);
	let n28 = (p11 * n1);
	let n29 = (p12 * p1);
	let n30 = (n28 + n29);
	let n31 = (p13 * n1);
	let n32 = (p14 * p1);
	let n33 = (n31 + n32);
	let n34 = (p15 * n1);
	let n35 = (p16 * p1);
	let n36 = (n34 + n35);
	let n37 = S_affc1fc9(n15, n18, n21, n24, n27, n30, n33, n36);
	return n37;
}

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = Id(item);
	let n0 = p0;
	let n1 = n0.index;
	let n4 = 3u;
	let n5 = (n1 >> u32(n4));
	let n6 = in_owners[n5];
	let n7 = in_actors[n6];
	let n8 = n7;
	let n9 = n8.first;
	let n10 = (n1 - n9);
	let n11 = n8.joints;
	let n12 = (n10 < n11);
	let n13 = 1f;
	let n14 = 0f;
	var n299_0 : Matrix;
	if (n12) {
		let n17 = n8.first_joint;
		let n18 = (n17 + n10);
		let n19 = in_joints[n18];
		let n20 = n19;
		let n21 = n20.qw;
		let n22 = n20.qx;
		let n23 = n20.qy;
		let n24 = n20.qz;
		let n25 = n20.s;
		let n26 = n20.x;
		let n27 = n20.y;
		let n28 = n20.z;
		let n32 = n8.over_weight;
		let n33 = (n14 < n32);
		let n35 = n8.mask;
		let n37 = 0u;
		let n41 = n8.from_weight;
		let n42 = (n14 < n41);
		let n44 = n8.base_a;
		let n47 = n8.base_extent;
		let n50 = n8.base_t;
		let n51 = n8.base_b;
		let n72 = n8.from_a;
		let n75 = n8.from_extent;
		let n78 = n8.from_t;
		let n79 = n8.from_b;
		let n117 = n8.over_a;
		let n120 = n8.over_extent;
		let n123 = n8.over_t;
		let n124 = n8.over_b;
		let n211 = 2f;
		var a254_0 : f32 = n21;
		var a254_1 : f32 = n22;
		var a254_2 : f32 = n23;
		var a254_3 : f32 = n24;
		var a254_4 : f32 = n25;
		var a254_5 : f32 = n26;
		var a254_6 : f32 = n27;
		var a254_7 : f32 = n28;
		var a254_8 : Joint = n19;
		var a254_9 : u32 = n10;
		var n254_0 : S_affc1fc9;
		loop {
			let n29 = a254_8;
			let n30 = n29.parent;
			let n31 = (n30 < a254_9);
			var n40_0 : bool = n33;
			if (n40_0) {
				let n34 = n29.groups_;
				let n36 = (n34 & n35);
				let n38 = (n36 == n37);
				let n39 = !(n38);
				let n40_t0 = n39;
				n40_0 = n40_t0;
			}
			let n45 = (n44 + a254_9);
			let n46 = in_keys[n45];
			let n48 = r1(n46, n47);
			let n49 = n48.qw;
			let n52 = (n51 + a254_9);
			let n53 = in_keys[n52];
			let n54 = r1(n53, n47);
			let n55 = n54.qw;
			let n56 = n48.qx;
			let n57 = n54.qx;
			let n58 = n48.qy;
			let n59 = n54.qy;
			let n60 = n48.qz;
			let n61 = n54.qz;
			let n62 = n48.s;
			let n63 = n54.s;
			let n64 = n48.x;
			let n65 = n54.x;
			let n66 = n48.y;
			let n67 = n54.y;
			let n68 = n48.z;
			let n69 = n54.z;
			let n70 = r4(n49, n50, n55, n56, n57, n58, n59, n60, n61, n62, n63, n64, n65, n66, n67, n68, n69);
			var n115_0 : S_affc1fc9;
			if (n42) {
				let n71 = n70.qw;
				let n73 = (n72 + a254_9);
				let n74 = in_keys[n73];
				let n76 = r1(n74, n75);
				let n77 = n76.qw;
				let n80 = (n79 + a254_9);
				let n81 = in_keys[n80];
				let n82 = r1(n81, n75);
				let n83 = n82.qw;
				let n84 = n76.qx;
				let n85 = n82.qx;
				let n86 = n76.qy;
				let n87 = n82.qy;
				let n88 = n76.qz;
				let n89 = n82.qz;
				let n90 = n76.s;
				let n91 = n82.s;
				let n92 = n76.x;
				let n93 = n82.x;
				let n94 = n76.y;
				let n95 = n82.y;
				let n96 = n76.z;
				let n97 = n82.z;
				let n98 = r4(n77, n78, n83, n84, n85, n86, n87, n88, n89, n90, n91, n92, n93, n94, n95, n96, n97);
				let n99 = n98.qw;
				let n100 = n70.qx;
				let n101 = n98.qx;
				let n102 = n70.qy;
				let n103 = n98.qy;
				let n104 = n70.qz;
				let n105 = n98.qz;
				let n106 = n70.s;
				let n107 = n98.s;
				let n108 = n70.x;
				let n109 = n98.x;
				let n110 = n70.y;
				let n111 = n98.y;
				let n112 = n70.z;
				let n113 = n98.z;
				let n114 = r4(n71, n41, n99, n100, n101, n102, n103, n104, n105, n106, n107, n108, n109, n110, n111, n112, n113);
				let n115_t0 = n114;
				n115_0 = n115_t0;
			} else {
				let n115_t0 = n70;
				n115_0 = n115_t0;
			}
			var n160_0 : S_affc1fc9;
			if (n40_0) {
				let n116 = n115_0.qw;
				let n118 = (n117 + a254_9);
				let n119 = in_keys[n118];
				let n121 = r1(n119, n120);
				let n122 = n121.qw;
				let n125 = (n124 + a254_9);
				let n126 = in_keys[n125];
				let n127 = r1(n126, n120);
				let n128 = n127.qw;
				let n129 = n121.qx;
				let n130 = n127.qx;
				let n131 = n121.qy;
				let n132 = n127.qy;
				let n133 = n121.qz;
				let n134 = n127.qz;
				let n135 = n121.s;
				let n136 = n127.s;
				let n137 = n121.x;
				let n138 = n127.x;
				let n139 = n121.y;
				let n140 = n127.y;
				let n141 = n121.z;
				let n142 = n127.z;
				let n143 = r4(n122, n123, n128, n129, n130, n131, n132, n133, n134, n135, n136, n137, n138, n139, n140, n141, n142);
				let n144 = n143.qw;
				let n145 = n115_0.qx;
				let n146 = n143.qx;
				let n147 = n115_0.qy;
				let n148 = n143.qy;
				let n149 = n115_0.qz;
				let n150 = n143.qz;
				let n151 = n115_0.s;
				let n152 = n143.s;
				let n153 = n115_0.x;
				let n154 = n143.x;
				let n155 = n115_0.y;
				let n156 = n143.y;
				let n157 = n115_0.z;
				let n158 = n143.z;
				let n159 = r4(n116, n32, n144, n145, n146, n147, n148, n149, n150, n151, n152, n153, n154, n155, n156, n157, n158);
				let n160_t0 = n159;
				n160_0 = n160_t0;
			} else {
				let n160_t0 = n115_0;
				n160_0 = n160_t0;
			}
			let n161 = n160_0.qw;
			let n162 = n160_0.qx;
			let n163 = (n162 * n162);
			let n164 = n160_0.qy;
			let n165 = (n164 * n164);
			let n166 = (n163 + n165);
			let n167 = n160_0.qz;
			let n168 = (n167 * n167);
			let n169 = (n166 + n168);
			let n170 = (n161 * n161);
			let n171 = (n169 + n170);
			let n172 = sqrt(n171);
			let n173 = (n14 < n172);
			var n175_0 : f32;
			if (n173) {
				let n174 = (n13 / n172);
				let n175_t0 = n174;
				n175_0 = n175_t0;
			} else {
				let n175_t0 = n14;
				n175_0 = n175_t0;
			}
			let n176 = (n161 * n175_0);
			let n177 = (n176 * a254_0);
			let n178 = (n162 * n175_0);
			let n179 = (n178 * a254_1);
			let n180 = (n177 - n179);
			let n181 = (n164 * n175_0);
			let n182 = (n181 * a254_2);
			let n183 = (n180 - n182);
			let n184 = (n167 * n175_0);
			let n185 = (n184 * a254_3);
			let n186 = (n183 - n185);
			let n187 = (n176 * a254_1);
			let n188 = (n178 * a254_0);
			let n189 = (n187 + n188);
			let n190 = (n181 * a254_3);
			let n191 = (n189 + n190);
			let n192 = (n184 * a254_2);
			let n193 = (n191 - n192);
			let n194 = (n176 * a254_2);
			let n195 = (n178 * a254_3);
			let n196 = (n194 - n195);
			let n197 = (n181 * a254_0);
			let n198 = (n196 + n197);
			let n199 = (n184 * a254_1);
			let n200 = (n198 + n199);
			let n201 = (n176 * a254_3);
			let n202 = (n178 * a254_2);
			let n203 = (n201 + n202);
			let n204 = (n181 * a254_1);
			let n205 = (n203 - n204);
			let n206 = (n184 * a254_0);
			let n207 = (n205 + n206);
			let n208 = n160_0.s;
			let n209 = (n208 * a254_4);
			let n210 = n160_0.x;
			let n212 = (n181 * a254_7);
			let n213 = (n184 * a254_6);
			let n214 = (n212 - n213);
			let n215 = (n211 * n214);
			let n216 = (n176 * n215);
			let n217 = (a254_5 + n216);
			let n218 = (n178 * a254_6);
			let n219 = (n181 * a254_5);
			let n220 = (n218 - n219);
			let n221 = (n211 * n220);
			let n222 = (n181 * n221);
			let n223 = (n217 + n222);
			let n224 = (n184 * a254_5);
			let n225 = (n178 * a254_7);
			let n226 = (n224 - n225);
			let n227 = (n211 * n226);
			let n228 = (n184 * n227);
			let n229 = (n223 - n228);
			let n230 = (n208 * n229);
			let n231 = (n210 + n230);
			let n232 = n160_0.y;
			let n233 = (n176 * n227);
			let n234 = (a254_6 + n233);
			let n235 = (n184 * n215);
			let n236 = (n234 + n235);
			let n237 = (n178 * n221);
			let n238 = (n236 - n237);
			let n239 = (n208 * n238);
			let n240 = (n232 + n239);
			let n241 = n160_0.z;
			let n242 = (n176 * n221);
			let n243 = (a254_7 + n242);
			let n244 = (n178 * n227);
			let n245 = (n243 + n244);
			let n246 = (n181 * n215);
			let n247 = (n245 - n246);
			let n248 = (n208 * n247);
			let n249 = (n241 + n248);
			if (n31) {
				let n251 = (n17 + n30);
				let n252 = in_joints[n251];
				let a254_t0 = n186;
				let a254_t1 = n193;
				let a254_t2 = n200;
				let a254_t3 = n207;
				let a254_t4 = n209;
				let a254_t5 = n231;
				let a254_t6 = n240;
				let a254_t7 = n249;
				let a254_t8 = n252;
				let a254_t9 = n30;
				a254_0 = a254_t0;
				a254_1 = a254_t1;
				a254_2 = a254_t2;
				a254_3 = a254_t3;
				a254_4 = a254_t4;
				a254_5 = a254_t5;
				a254_6 = a254_t6;
				a254_7 = a254_t7;
				a254_8 = a254_t8;
				a254_9 = a254_t9;
				continue;
			} else {
				let n250 = S_affc1fc9(n186, n193, n200, n207, n209, n231, n240, n249);
				let n254_t0 = n250;
				n254_0 = n254_t0;
				break;
			}
		}
		let n255 = n254_0.s;
		let n256 = (n211 * n255);
		let n257 = n254_0.qy;
		let n258 = (n257 * n257);
		let n259 = n254_0.qz;
		let n260 = (n259 * n259);
		let n261 = (n258 + n260);
		let n262 = (n256 * n261);
		let n263 = (n255 - n262);
		let n264 = n254_0.qx;
		let n265 = (n264 * n257);
		let n266 = n254_0.qw;
		let n267 = (n266 * n259);
		let n268 = (n265 - n267);
		let n269 = (n256 * n268);
		let n270 = (n264 * n259);
		let n271 = (n266 * n257);
		let n272 = (n270 + n271);
		let n273 = (n256 * n272);
		let n274 = n254_0.x;
		let n275 = n8.shrink;
		let n276 = (n274 * n275);
		let n277 = (n265 + n267);
		let n278 = (n256 * n277);
		let n279 = (n264 * n264);
		let n280 = (n279 + n260);
		let n281 = (n256 * n280);
		let n282 = (n255 - n281);
		let n283 = (n257 * n259);
		let n284 = (n266 * n264);
		let n285 = (n283 - n284);
		let n286 = (n256 * n285);
		let n287 = n254_0.y;
		let n288 = (n287 * n275);
		let n289 = (n270 - n271);
		let n290 = (n256 * n289);
		let n291 = (n283 + n284);
		let n292 = (n256 * n291);
		let n293 = (n279 + n258);
		let n294 = (n256 * n293);
		let n295 = (n255 - n294);
		let n296 = n254_0.z;
		let n297 = (n296 * n275);
		let n298 = Matrix(n263, n269, n273, n276, n278, n282, n286, n288, n290, n292, n295, n297);
		let n299_t0 = n298;
		n299_0 = n299_t0;
	} else {
		let n15 = Matrix(n13, n14, n14, n14, n14, n13, n14, n14, n14, n14, n13, n14);
		let n299_t0 = n15;
		n299_0 = n299_t0;
	}
	let n300 = n299_0;
	result[item] = n300;
	return;
}
