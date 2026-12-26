// Counts, per block of 256 items, the items of each 8-bit digit. One workgroup per block: each
// invocation adds its item to a count in workgroup memory, then writes the count of its own
// digit. table[digit * blocks + block], with blocks = ceil(n / 256).
struct Params { n : u32, shift : u32 }
struct Pair { key : u32, value : u32 }

@group(0) @binding(0) var<storage, read> params : Params;
@group(0) @binding(1) var<storage, read> in_pairs : array<Pair>;
@group(0) @binding(2) var<storage, read_write> table : array<u32>;

var<workgroup> counts : array<atomic<u32>, 256>;

@compute @workgroup_size(256)
fn main(@builtin(local_invocation_index) lane : u32, @builtin(workgroup_id) group : vec3<u32>) {
	let blocks = (params.n + 255u) / 256u;
	if (group.x >= blocks) {
		return;
	}
	// Workgroup memory starts at zero in each workgroup.
	let i = group.x * 256u + lane;
	if (i < params.n) {
		atomicAdd(&counts[(in_pairs[i].key >> params.shift) & 255u], 1u);
	}
	workgroupBarrier();
	table[lane * blocks + group.x] = atomicLoad(&counts[lane]);
}
