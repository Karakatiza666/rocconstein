# phys-worker

The CPU world in a Worker service: `Port` on the main thread and `Service` in the Worker.

## Limits

| Limit | Value |
| --- | --- |
| Worlds in one service | one at a time: two that run need two ports, and a load takes the port of the running one (`Sim.backend_of`), where the new world starts empty |
| Body count and features | those of `phys-cpu` (4,096 bodies), with its joints, loaded geometry and characters |
| Result delay | an answer arrives in a later turn |
| Lost service | its steps read `Lost` |
| Hosts | `phys-auto` chooses a Worker world only on web, Linux and Windows. A physics service on macOS, iOS and Android is not tested |
| Parts | with `Worker.forking` (roc-boink after 0.0.9, `RoccoWorker.phys`), a step with many pairs or points runs in parts on the host pool; a small step makes no part |

## The step in parts

`Service.step` runs a batch in place: the service of `Worker.service`. On a host with a pool, `Worker.forking` runs the same batch in parts (docs/design/perf/cpu-physics.md 8.2), with the bits of `step` for any pool size and any order of the end of the parts.

| Function | What |
| --- | --- |
| `Service.begin`, `Service.resume`, `Service.ended`, `Service.answer` | the batch until its parts; the answers of the parts in part order; the end; the answer of the batch |
| `Service.kernel`, `Service.lane`, `Service.work`, `Service.consts` | the kernel of the parts: its name, a lane from the constant bytes (the start bytes: the meshes, stamp 1), one part on a lane |
| `Service.here` | the sequential path of the parts on one lane (tests, and hosts with no pool) |
| `Service.with_forks`, `Service.forks` | the fork bounds (first `CpuWorld.pooled`) |

## Determinism

`Exact`: the service runs the CPU world, so the views have the same bits as `Inline`.
