# gpu

GPU streams, compute graphs, their checks, answers through `Late`, and a CPU executor of every graph.

## Render types

`Gfx` describes the GPU objects of an engine package as data, a `Gfx.Kit`. The platform adapter
makes each object of a kit and returns the handles as `Gfx.Made`, in the order of the kit. The
package does not import the platform, so `Gfx` repeats the structure of `Render.Shape` and
`Render.Caps` of roc-boink `core`.

## Kernels from Roc

A kernel can come from a Roc function of one item. The same function then runs on the CPU, so the kernel needs no second version by hand. `Gen` writes the files. `packages/particles` is an example.

1. Write the function in a module of the package, for example `Steps.step`. It takes the index of the item and a record of inputs, reads the inputs with their method `at`, and returns one item. Each record in a buffer has a named type of that module. Its fields are `F32`, `I32`, `U32`, `Bool`, or records and tuples of them.
2. List the kernels in `kernels.roc` beside it, with the bindings as `Wgsl.Buffer` types. `sources` has the text of the module and of each module that it imports. All of them are in the folder of the package: a kernel cannot use `math`, because a bundle holds only its own files.
3. Run `ROC_REIFY=<reify compiler> scripts/kernels.sh PACKAGE` and commit the output: one `.wgsl` for each kernel and the module `StepsGpu`.

Only step 3 needs the reify compiler. The output has a hash of its sources and of itself, and `StepsGpu` has an `expect` that compares them. So `roc test` fails after a change of `Steps.roc` without step 3, and after a change of the output by hand. `scripts/kernels.sh --check` compares the whole output.

| In `StepsGpu` | Content |
| --- | --- |
| `step` | the `Rg.Kernel`: WGSL, bindings and CPU form |
| `step_binds` | the `binds` of a pass from a record of roles. The names are those of the inputs, and `result` |
| `particle_bytes`, `particle_at`, `particle_put` | the size of a `Steps.Particle`, a read and a write in a list of bytes |
| `particle_pen` | the words of a record for `core.Encoder` or `Cpu`, after a write header |
| `particle_wgsl` | the struct for hand-written WGSL that reads the same buffer. A field `at.x` has the name `at_x` there |
| `ParticleView` | bytes as an input of the source functions, to call them on the CPU |

- The inputs have the bindings 0, 1 and so on in the order of their names. The result comes last.
- The fields of a record lie in the order of their names, 4 bytes each, with no gaps. The order in the source does not count.
- An input with the name `params`, or with a name that starts with `params_`, is a params window and can be shorter than 256 bytes.
- A kernel has 64 invocations in a workgroup and stops at the end of its result.
- A read past the end of an input gives 0 on the CPU, and any item of the buffer on a GPU. Do not use such a read.
- Integer `+`, `-` and `*` stop the program on overflow on the CPU and wrap on the GPU. Use `plus_wrap` and the like where a value can wrap.
- Avoid an `if` in a small function that a kernel calls many times. The pose kernel of `packages/anim` had 48 such calls in one loop turn, and SwiftShader, the software GPU of the web tests, did not compile it in 100 seconds. Without the branch it took under 1 second.
- After a loop that changes a record `var`, do not pass the whole record to a function. The translator refuses it. Pass a new record made from its fields, as at the end of `Pose.pose` in `packages/anim`.
- Kernels with atomics, workgroup memory or several outputs stay in WGSL.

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
| Kernels of `Gen` | one result for each item, 8 buffers |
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

The CPU executor runs each pass with the Roc twin of its kernel. The GPU twin check runs the kernels on WebGPU. On SwiftShader every word is equal. On a hardware GPU, integer kernels give equal words, and the F32 results of one dispatch differ by rounding, which can grow over many steps. `AppendSorted` and `PerSlot` event streams keep a fixed order; `Append` does not.
