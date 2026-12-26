# phys-cpu

The CPU world of `phys` (`CpuWorld`) and the backend that runs it on the main thread (`Inline`).

## Limits

| Limit | Value |
| --- | --- |
| Bodies | 4,096 |
| Dimensions | 3D, with spheres, boxes, capsules and static meshes |
| `Hull` | not supported: the backend refuses it |
| History | 64 steps |
| Solver | sequential impulses with a warm start, 6 passes island by island, at most 4 points a pair, friction 0.5, no bounce |
| Mesh bodies | static only |

## The step in parts

A step can run in parts for a pool of workers (stage 2 of docs/design/perf/cpu-physics.md). Any fork bounds give the bits of `run`.

| Function | What |
| --- | --- |
| `CpuWorld.split_step` | the records, characters, velocities and the broad phase; then the parts of the narrow phase |
| `CpuWorld.join_step` | the answers in part order: the narrow phase, the contact cache, the islands, then the solve (in place, or its parts), then the end of the step |
| `CpuWorld.run_part` | the answer of one part (narrow phase or solve, by its first word) on a lane (`CpuWorld.lane`: the meshes and work lists): a pure function of its bytes and the meshes, whatever parts the lane ran before; the answer is written into the list of the part |
| `CpuWorld.run_parts` | the serial runner: the answers of the parts on one lane, in part order (with `Forks.shuffle`: in a shuffled order, on new or used lanes) |
| `CpuWorld.begin`, `CpuWorld.resume`, `CpuWorld.ended` | a batch for a host with a pool: the steps of a `Correct` record in place, then the step until its parts; the answers in part order; the end |
| `CpuWorld.serial`, `CpuWorld.pooled` | fork bounds: `serial` never forks (`run`, `Inline`); `pooled` is the first guess for a pool, to set from a measure |

| Rule | Value |
| --- | --- |
| No part | a step with fewer than `pairs` (512) tested pairs keys, or fewer than `points` (1,024) points or 2 parts for the solve, runs that phase in place |
| Part sizes | a narrow part closes at a weight of 256 (a pair weighs 1, 8 with a mesh); a solve part at 512 points, an island is never cut; at most 64 parts. Never from the core count |
| Lists | the parts are written into the answers of the last fork (kept in the world), so a step allocates no new part list after the first steps (`tests/copies` case `physf`) |
| Replayed steps | the steps of a `Correct` record run in place, with no part |

## Determinism

`Exact`: the same bits on x86_64, aarch64 and wasm32 (`tests/determinism`; CI runs x86_64 and wasm32).
