# phys

One physics API for every backend: `Sim`, the wire format, admission, queries, joints, geometry in a step, snapshots and the state hash. It has no backend.

## Limits

| Limit | Value |
| --- | --- |
| Latency | `k` or `max` is 1 or 2 |
| Body count | `capacity` of the config, at most the backend's limit |
| Asks and events in a step | `asks_cap` (default 64) and `events_cap` (default 256) |
| Body slots | 16,777,216, the 24 bits of a pose record |
| Joints and loaded geometry | `joints_cap` and `geometry_cap` (default 0). A slot of unloaded geometry is free again after `history` steps |
| Lost results | their events do not come, so a joint that broke in one keeps its slot until `unjoin` |
| `ray_at` | one of the last `keep` views |
| Main-thread queries | `Hull`, `Mesh` and `Loaded` have no geometry there, so nothing hits them |
| `Lockstep` | a gameplay world needs an `Exact` backend and a `Fixed` latency |
| Snapshots | they name the loaded geometry and do not hold its bytes. The private block is only for a backend of the same name and version |
| `freeze` and `resume` | the state of one world for a save: after `checkpoint`, to a new `Sim` of the same backend, config and geometry. The history of steps before it is not in it |

## Determinism

Each backend states `Exact` (the same bits on every host), `Device` (one adapter and driver) or `Loose`. `Phys.admit` refuses a world that its backend cannot run. The state hash is FNV-1a 64 over the poses and velocities of the live bodies.
