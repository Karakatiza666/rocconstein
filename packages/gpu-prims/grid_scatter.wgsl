// Writes each slot into the run of its cell and takes the count of the cell down by one, so
// that the counts are 0 again for the next build. The count of a cell is what is left to place,
// so the run fills from its start. The order inside a run depends on the adapter;
// grid_cell_sort makes it the slot order.
struct Params { n : u32, cells : u32 }

@group(0) @binding(0) var<storage, read> params : Params;
@group(0) @binding(1) var<storage, read> keys : array<u32>;
@group(0) @binding(2) var<storage, read> starts : array<u32>;
@group(0) @binding(3) var<storage, read_write> counts : array<atomic<u32>>;
@group(0) @binding(4) var<storage, read_write> sorted : array<u32>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>) {
	if (gid.x >= params.n) {
		return;
	}
	let key = keys[gid.x];
	if (key < params.cells) {
		let left = atomicSub(&counts[key], 1u);
		sorted[starts[key + 1u] - left] = gid.x;
	}
}
