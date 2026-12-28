# phys-gpu

The GPU backend of `phys`: a 2D world of circles and boxes, or a 3D world of spheres and boxes that turn.

## Limits

| Limit | Value |
| --- | --- |
| Bodies | `max_capacity` is 131,072; with `out.poses` `All` or `Reporting`, the readback limit of a frame refuses a smaller world first (about 32,000 at `max_steps` 4) |
| Contacts | 3D: at most 8 points per body, 4 per box pair |
| Events | at most one per slot and step; no `Hit` events; a removed body gives no `End` |
| Not supported | capsules, hulls, meshes, characters, bullets, joints, `Sim.load`, state hash, snapshots, `correct` |
| 2D turn | bodies do not turn |
| Large bodies | a body larger than half a cell is in no cell; every other body tests it |
| Grid | wraps; at least 3 cells each way |
| 3D gyroscopic term | none |
| `Aim` and a spawn `velocity` on kinematic bodies | do not move them |

## Read back less and draw from the GPU

| `out.poses` | Result holds | Readback limit on bodies |
| --- | --- | --- |
| `All` | every pose, events, answers | about 32,000 |
| `Reporting` | the poses of reporting bodies, events, answers; it keeps room for every body | about 32,000 |
| `NoPoses` | events and answers | none below `max_capacity` |

Use `NoPoses` for a world whose game rules read no pose. Then `Sim.pose` gives `NotInView`. Draw the bodies from the body buffer:

| Part | Source |
| --- | --- |
| Buffer | `GpuBack.bodies`, or `Auto.bodies` through `Sim.backend_of`. It changes with each step, so ask for each draw |
| Layout | `GpuBack.body_layout`, the layout for `Streams.stream` of `draw`. It leaves out removed bodies |
| Records | record i is slot i. A slot that never had a body is drawn at the origin, so the count of a draw is the number of slots used so far |
| Before the first sealed step | every record is zero. Do not draw |

A draw from the buffer shows the newest step. It does not interpolate. `examples/prophunt3d` draws its debris this way.

## Determinism

`Device`: the same bits on one adapter and driver, not across devices, so it does not serve a `Lockstep` gameplay world. The CPU executor runs the Roc twin of each kernel. In 3D, it and the CPU world differ within the tolerances of `phys-conformance`.

## Measured capacity

The count that fits 2 ms of GPU compute time per step on one AMD RDNA3 integrated GPU. See "Measured capacity" in the root README for the method.

| Item | Count | Scene and settings |
| --- | --- | --- |
| 3D bodies | none | 4.6 ms at 64 bodies, 6 to 9 ms from 250 to 4,000, 16 ms at 10,000; boxes and spheres that fall between walls, 8 substeps |
