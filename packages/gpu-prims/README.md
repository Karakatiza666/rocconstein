# gpu-prims

Reduce, exclusive sum, compaction, uniform grid, sorts and a linear BVH (`Lbvh`), each with a WGSL kernel and a Roc twin.

## Limits

| Limit | Value |
| --- | --- |
| Block size | 64 words |
| Sums | wrap at 32 bits |
| Grid cells | a slot with a key at or above `cells` is in no cell; one long cell is sorted by one invocation |
| Radix sort | stable, 8 bits a digit; the digit table has one word per slot, rounded up to 256 |
| Bitonic sort | orders by key, then value |
| Grid counts | a build leaves them 0; the stream is for the grid only and starts at 0 |
| `Lbvh` inputs | `n`, `rays` and `queries` are not above the capacity; boxes with NaN are not ordered; ray direction components are at most 1e30 in size |
| `Lbvh` queries | at most `cap` slots per box query |

## Determinism

| Compared | What holds |
| --- | --- |
| Two runs on one GPU and driver | the same bits |
| Two different GPUs, or a GPU and the CPU executor | the same bits for integer work and for F32 minimum and maximum. `Lbvh` ray answers have the same bits on a device that does not flush subnormal numbers |

`grid_scatter` writes the slots of one cell in any order, and that order can change between runs. `grid_cell_sort` puts them in rising order, so read the grid after that pass.

## Measured capacity

The count that fits 2 ms of GPU compute time per step on one AMD RDNA3 integrated GPU. See "Measured capacity" in the root README for the method.

| Item | Count | Scene and settings |
| --- | --- | --- |
| `Lbvh` boxes, refit and 4,096 rays | about 65,000 | the moving boxes of `examples/rays` |
| `Lbvh` boxes, build and 4,096 rays | about 20,000 | the same |
