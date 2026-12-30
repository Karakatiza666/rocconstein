# phys-cpu

The CPU world of `phys` (`CpuWorld`) and the backend that runs it on the main thread (`Inline`).

## Limits

| Limit | Value |
| --- | --- |
| Bodies | 4,096 |
| Dimensions | 3D and 2D, with spheres, boxes, capsules, static meshes and loaded geometry (`Triangles`, `Heights`) |
| `Hull` | not supported: the backend refuses it |
| History | 64 steps |
| Solver | sequential impulses with a warm start, 6 passes island by island, at most 4 points a pair, friction 0.5, no bounce |
| Joints | `Ball`, `Hinge` and `Rope`, with motors and springs. `Slide` and `Fixed` are refused |
| Mesh and loaded bodies | static only |

## Loaded geometry

| Rule | Value |
| --- | --- |
| `Triangles` | thin: each triangle has two sides |
| `Heights` | solid ground: a body whose centre is below the surface comes up |
| Boxes | only the corners of a box touch triangles, so a ridge that is finer than the box can sink into it |
| `Sim.unload` | wakes the bodies on the geometry. The world keeps it for `history` steps, for corrections and `Past` asks |
| Snapshot | names the geometry and does not hold it. A world without that geometry refuses the snapshot |

## Characters

`Walker` moves a character by the rules of `Phys.Walk`.

| Rule | Value |
| --- | --- |
| Speed | `Move` is the speed over level ground: a slope does not change it |
| Walls | they push a character back level, never up or down |
| Low edges | a capsule of radius r climbs an edge lower than r (1 - cos `slope`) also when `step_up` is less, because its round end meets the edge as walkable ground. This is 0.12 m for r 0.4 and the default slope |
| Bodies that move | a character does not climb dynamic bodies and other characters, but it can stand on them |
| Platforms | a body that moves carries a character that stands on it: sideways, up, down and around its axis. The character does not turn itself, and other bodies stop it |
| Leaving a platform | after a jump or a step over the edge the character keeps the velocity of the platform. `Move` adds to it. A wall or a landing ends it |
| Poses | a character meets a kinematic body at its pose at the end of the step, and a dynamic body at its pose before the step |
| Snapshots | the velocity that a character keeps in the air is in the private block, next to its fall speed |

## Joints

| Rule | Value |
| --- | --- |
| Angles | a `Hinge` turns by the angle of the frame of `b` against that of `a`. Limits that are 2 pi or more apart are no limits |
| Angles of a `Hinge` | taken nearest to the middle of the limits, so a hinge does not count full turns |
| `break_at` | compared with the impulse on the anchors, or with the pull of a rope |
| Chains | a chain that hangs keeps its links together. A chain that whips fast opens gaps for some steps |
| Characters | a joint pulls the body at its other end. It does not hold the character back |
| `collide: False` | a character still stops at a body that it is joined to |

## The step in parts

A step can run in parts for a pool of workers (stage 2 of docs/design/perf/cpu-physics.md). Any fork bounds give the bits of `run`.

| Function | What |
| --- | --- |
| `CpuWorld.split_step` | the records, characters, velocities and the broad phase; then the parts of the narrow phase |
| `CpuWorld.join_step` | the answers in part order: the narrow phase, the contact cache, the islands, then the solve (in place, or its parts), then the end of the step |
| `CpuWorld.run_part` | the answer of one part (narrow phase or solve, by its first word) on a lane (`CpuWorld.lane`: the meshes and work lists): a pure function of its bytes and the meshes with an id, whatever parts the lane ran before; the answer is written into the list of the part |
| `CpuWorld.run_parts` | the serial runner: the answers of the parts on one lane, in part order (with `Forks.shuffle`: in a shuffled order, on new or used lanes) |
| `CpuWorld.begin`, `CpuWorld.resume`, `CpuWorld.ended` | a batch for a host with a pool: the steps of a `Correct` record in place, then the step until its parts; the answers in part order; the end |
| `CpuWorld.serial`, `CpuWorld.pooled` | fork bounds: `serial` never forks (`run`, `Inline`); `pooled` is the first guess for a pool, to set from a measure |

| Rule | Value |
| --- | --- |
| No part | a step with fewer than `pairs` (512) tested pairs keys, or fewer than `points` (1,024) points or 2 parts for the solve, runs that phase in place |
| Part sizes | a narrow part closes at a weight of 256 (a pair weighs 1, 8 with a mesh or loaded geometry); a solve part at 512 points, an island is never cut; at most 64 parts. Never from the core count |
| Loaded geometry | a narrow part holds the triangles near each pair, so a lane needs no `Load` |
| Lists | the parts are written into the answers of the last fork (kept in the world), so a step allocates no new part list after the first steps (`tests/copies/cases/phys-worker`) |
| Replayed steps | the steps of a `Correct` record run in place, with no part |

## Determinism

`Exact`: the same bits on x86_64, aarch64 and wasm32 (`tests/determinism`; CI runs x86_64 and wasm32).
