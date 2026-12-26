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
| `CpuWorld.run_part` | the answer of one part (narrow phase or solve, by its first word): a pure function of its bytes and the meshes |
| `CpuWorld.serial`, `CpuWorld.pooled` | fork bounds: `serial` never forks (`run`, `Inline`); `pooled` is the first guess for a pool, to set from a measure |

## Determinism

`Exact`: the same bits on x86_64, aarch64 and wasm32 (`tests/determinism`; CI runs x86_64 and wasm32).
