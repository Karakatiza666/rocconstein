# gpu

GPU streams, compute graphs, their checks, answers through `Late`, and a CPU executor of every graph.

## Render types

`Gfx` describes the GPU objects of an engine package as data, a `Gfx.Kit`. The platform adapter
makes each object of a kit and returns the handles as `Gfx.Made`, in the order of the kit. The
package does not import the platform, so `Gfx` repeats the structure of `Render.Shape` and
`Render.Caps` of roc-boink `core`.

## Limits

| Limit | Value |
| --- | --- |
| Latency | `Fixed(k)` or `WhenReady` with `k` or `max` at least 1 |
| Params window | 256 bytes; one `put` writes at most 256 bytes |
| Device limits | a graph is checked against the limits of the device (default: the WebGPU defaults) before pipelines are made |
| Event streams | at most `cap` items; more gives `Overflow` |
| Readback tag | below 65536 |
| Textures of a `Gfx.Kit` | 2D and 2D arrays, no cube and no 3D textures |
| Slots of a `Gfx.Shape` | no write access, and no textures of integer texels |
| `Screen` in `Gfx.Format` | only for a texture of size `Follow`. It takes the format of the surface |

## Indirect dispatch

A pass with `items: Indirect({ window, most })` runs as many workgroups as words 0 to 2 of params window `window` say, so its work follows a live count, not the capacity.

| Part | Rule |
| --- | --- |
| Words from the CPU | `Store.groups(pen, window, { count, most, workgroup })` in each step, before `step` |
| Words from the GPU | a pass of `Rg.groups_kernel({ workgroup, most })`, made by `Rg.groups_pass(kernel, Count(e), window)`, after the pass that writes the count |
| Most | the words must be at most those of `Count(most)` |
| No indirect dispatch | when `Limits.indirect` is false, the pass runs as `Count(most)` |
| Kernel | it must stop at its own count, so both forms give the same bytes |
| Checks | the window must exist (`IndirectArgs`), and the pass must not write the params buffer (`IndirectArgs`) |
| Buffers | `Rg.new!` gives the params buffer the `Indirect` usage; a params buffer made elsewhere needs it too |
| CPU executor | `Cpu.dispatch_indirect` reads the words when the record comes; its limits have `indirect` |

## Determinism

The CPU executor runs each pass with the Roc twin of its kernel. The GPU twin check compares the buffers on WebGPU (SwiftShader): a word is equal, or two F32 are within 1e-4. `AppendSorted` and `PerSlot` event streams keep a fixed order; `Append` does not.
