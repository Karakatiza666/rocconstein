# rocconstein

A game engine for [Roc](https://www.roc-lang.org), as a set of pure Roc packages: entity stores,
a fixed-step game spec, deterministic physics, GPU compute, drawing, text, input, sound, asset
packs, streamed worlds and saves. The packages are
engine-neutral: no package imports a host. They match and complement the ecosystem of
[rocco-engine](https://github.com/Pixelsprout/rocco-engine).

## What rocconstein adds

| Area | Packages | What you get |
| --- | --- | --- |
| Deterministic simulation | `core`, `game`, `phys`, `phys-cpu`, `math` | fixed steps, the same result bits from the CPU world on x86_64, aarch64 and wasm32, snapshots and a state hash |
| Lockstep | `phys` | a `Lockstep` sync mode that accepts only an exact backend for a gameplay world |
| Physics backends | `phys-cpu`, `phys-worker`, `phys-gpu`, `phys-auto` | one API, with a conformance suite in `phys-conformance` |
| GPU compute | `gpu`, `gpu-prims` | compute graphs, sort, scan, grid and linear BVH; each WGSL kernel has a Roc twin |
| GPU effects and crowds | `particles`, `cloth`, `fluid`, `crowd`, `cull` | particles, cloth, fluids, flow-field crowds, culling and LOD |
| Drawing | `stage`, `draw`, `text`, `anim` | one frame buffer with lights and shadows, sprites, models with animation, text in any script, a 2D HUD |
| Content | `assets`, `gltf`, `scene` | asset packs from `.glb`, PNG and sound files, levels and prefabs, scripted actions, rigs |
| Large worlds | `stream`, `terrain` | cells that load near the camera, land with levels of detail |
| Input | `input` | actions, contexts, keyboard, mouse, gamepads, touch, rebinding, menus and rumble |
| Sound | `sound` | speakers in 2D and 3D, music, buses |
| Saves and tools | `save`, `debug` | a save file of named sections, a panel with counters and knobs |

## rocco-engine

`math` has the same `Vec3`, `Quat` and `Pose` record shapes as `linalg` of rocco-engine.
The records are structural, so values pass between the two with no conversion.

| rocco-engine package | In rocconstein | Relation |
| --- | --- | --- |
| `linalg` | `math` | same `Vec3`, `Quat` and `Pose` shapes. Adds `Vec2`, `Vec4`, `Mat3`, `Mat4`, std140 packers and `sin`, `cos`, `atan2`, `sqrt` with the same bits on every target |
| `camera` | `math` (`Camera`, `Frustum`) | a perspective camera with culling planes; `look_at`, `orbit_step` and `project` follow the names of rocco |
| `collide` | `phys`, `phys-cpu` | `phys` is a new implementation, not a port of `collide`; the CPU backend adds a 3D world of bodies with contacts |
| `controller` | `phys-cpu` | characters in the physics world |
| `mesh` | `gltf`, `assets`, `draw` | meshes come from `.glb` files into asset packs |
| `stream` | `stream` | cells of a world near the camera and the players |
| `ui` | `draw`, `text` | a 2D HUD and text in the picture, not a widget set |

Limits today:

- `tests/interop` builds rocco-engine v0.18.0 `linalg` and `camera` (by URL) with `math` and `draw` in one app, and CI runs it. Only these two packages are covered.
- rocco-engine v0.18.0 is built with Roc `0.1.0`. rocconstein uses the nightly in `.roc-version`.
- `draw` and `gpu` write GPU commands as words in the format of the Boink command list. The
  rocco-engine platform does not read these words.

## Measured capacity

The item counts that fit 2 ms of GPU compute time per step on one device: an AMD Radeon
integrated GPU (RDNA3, GFX1150, Mesa RADV), Chromium with WebGPU on Vulkan, 60 steps each second.
The time is the median of GPU timestamps around the compute pass. Drawing is not included. The
scenes are those of the examples. A different GPU or driver gives different numbers.

| Package | Items at 2 ms per step | Scene and settings |
| --- | --- | --- |
| `cloth` | about 12,000 vertices | 8 substeps of 1 iteration |
| `fluid` `Sph` | about 5,000 particles | the dam break of `examples/fluid` in a larger tank |
| `fluid` `Smoke` | about 90,000 cells | 30 pressure iterations |
| `crowd` | 8,192 agents (the limit): 0.5 ms with a settled field, 1.2 ms with the field relaxed each step | `examples/crowd`: a grid of 192 by 144 cells, 8 relax passes |
| `cull` | 262,144 instances (the limit) | 3 levels of detail |
| `particles` | about 700,000 particles, about 40,000 with contacts | radius 3, bounds that grow with the count |
| `Lbvh` of `gpu-prims`, refit and 4,096 rays | about 65,000 boxes | the moving boxes of `examples/rays` |
| `Lbvh` of `gpu-prims`, build and 4,096 rays | about 20,000 boxes | the same |
| `phys-gpu`, 3D | none: 4.6 ms at 64 bodies, 6 to 9 ms from 250 to 4,000, 16 ms at 10,000 | boxes and spheres that fall between walls, 8 substeps |

Each value is the median of 3 runs. Single runs differ by up to about 40 percent, so the counts
are rounded.

## Hosts

A host runs the app: the window or page, the frame loop, input, workers and the GPU. A host for
rocconstein must give the values that the packages ask for in their `where` clauses and record
shapes, and must read the GPU command words.

[roc-boink](https://github.com/Karakatiza666/roc-boink) is the one host that runs rocconstein
today. Games on its adapter run on the web, DVUI and Blitz (Linux and macOS), macOS, iOS and
Android. iOS was tested only in a simulator. The parts of a game that live in a host:

| Part | Role |
| --- | --- |
| `roc-boink/rocco` | the adapter from the packages to the Boink `Frame`, GPU, `Render`, `Audio`, `Asset` and `Worker` APIs. Its `Kit` runs a whole game from one spec |
| `plugins/assets` of this repository | a build plugin of roc-boink that makes asset packs and a module of handles from files |
| `plugins/rocl` of roc-boink | a build plugin that makes a Roc module from a level file `.rocl` |

The examples and browser checks of this repository run on Boink, through a pinned roc-boink
checkout. This checkout is for tests only. A design document in
[docs/design](https://github.com/Karakatiza666/roc-boink/tree/master/docs/design) of roc-boink describes the design of the engine and of this connection.

## Packages

Each package is a folder of `packages/`; the names below are the folder names.

| Package | Contents |
| --- | --- |
| `core` | entity stores (`Store`), the fixed-step game spec with phases, events and cues (`Game`), rollback (`Rewind`), and the latency rules (`Late`) |
| `math` | vectors, quaternions, poses, matrices, a camera with its culling planes and pointer rays, std140 packers, and `sin`, `cos`, `atan2`, `sqrt` with the same bits on every target |
| `input` | actions, bindings in contexts, keyboard, mouse, gamepads and touch (`Mapper`, `Actions`, `Binding`), rebinding (`Rebind`), menu navigation (`Menu`), rumble and input buffers |
| `game` | physics worlds as phases of a step (`Loop`, `Bodies`, `Body`), a camera that walls do not hide (`Chase`), walking (`Stride`), mirrors of bodies, reload after a save, and replay notes |
| `phys` | one physics API for every backend: `Sim`, the wire format, admission, queries, joints, loaded geometry, snapshots and the state hash (no backend) |
| `phys-cpu` | the CPU backend of `phys`: spheres, boxes, capsules, static meshes and height grids, characters, joints, history and corrections, and the `Inline` backend |
| `phys-worker` | `Port`, which runs the CPU world in a Worker service, and `Service`, the code of that service |
| `phys-gpu` | the GPU backend of `phys`: a 2D world of circles and boxes, or a 3D world of spheres and boxes that turn |
| `phys-auto` | the backend of a world, chosen at run time: the Worker port, the GPU world or the inline CPU world |
| `phys-conformance` | the suite that a backend of `phys` passes to be a drop-in. For tests only |
| `stage` | the frame of a picture: one frame buffer, one command list, phases, camera, sun, sky, lamps, shadows, fog, bloom and tone |
| `draw` | what draws on a stage: sprites and HUD (`Draw`, `Pen`), models from packs (`Models`), GPU buffers as instances or meshes (`Streams`), lines and shapes (`Gizmo`) |
| `text` | a book of images, fonts and texts in any script, with numbers that change with no new `Str` |
| `assets` | the handles and the library of asset packs: which packs are loaded, and what a load needs next |
| `gltf` | makes the files of a pack and a module of handles from `.glb`, PNG and sound files |
| `anim` | animation clips with fades, an overlay, markers and a pose kernel for the GPU |
| `sound` | the sounds of a game: cues, voices in 2D and 3D, music, buses and effects |
| `scene` | levels, things and prefabs as constants, scripted actions (`Do`) and rigs of moving parts |
| `save` | a save file of named sections of a game, with the physics state of a world |
| `stream` | worlds in cells: which cells live (`Zone`), their data (`Cells`, `Lane`) and large worlds from files (`Land`) |
| `terrain` | land of a streamed world: height tiles with levels of detail, the draw and the colliders |
| `debug` | the panel of a running game: allocations by phase, numbers of the world, knobs and groups |
| `gpu` | GPU stores of streams, compute graphs walked into a command list, their checks, answers through `Late`, and a CPU executor of every graph |
| `gpu-prims` | reduce, sums, compaction, uniform grid, sorts and a linear BVH (`Lbvh`), each with a WGSL kernel and a Roc twin |
| `particles` | cosmetic particle populations on the GPU |
| `cloth` | XPBD cloth on the GPU |
| `fluid` | particle fluids (`Sph`) and a 2D grid fluid with dye (`Smoke`, `Dye`) on the GPU |
| `crowd` | flow fields and steering of up to 8,192 agents on the GPU |
| `cull` | frustum culling and levels of detail of instances on the GPU |
| `lint` | Not built yet as a Roc package (`Lint.system`). The folder has `lint.py`, a check of the source for the forms that copy the lists of a game |

Each folder holds one package with its entry point `main.roc` and a `README.md` with its limits
and determinism notes. `lint` has no `main.roc`.

## Examples

Each example is a folder of `examples/` with a `README.md` that says how to run it.

| Example | What it shows |
| --- | --- |
| `dots` | a 2D game on `Kit`: sprites, texts in three languages, sounds, a menu and a gamepad |
| `cove` | a 3D game on `Kit`: a knight, a raft, ropes, a level, sounds and saves. `cove/town` has a guard with a plan and names over heads |
| `trek` | a walk over land that `stream` and `terrain` load as the player walks |
| `rocks` | the first game: 10,000 rocks and 1,000 shots |
| `pile` | a game with physics: the glue of `game` |
| `phys` | a physics world in a Worker, compared with one on the main thread |
| `prophunt` | a prop hunt with local play, lockstep peers, a server and a client, and an effects world on the GPU |
| `prophunt3d` | a prop hunt in 3D: the same three modes, mouse look, `Solid`, a `D3` effects world on the GPU and cloth curtains |
| `solid` | the 3D meshes of `Solid` |
| `sparks` | `particles` |
| `fluid` | the dam break of `fluid` `Sph` |
| `smoke` | the grid fluid of `fluid` |
| `cloth` | a curtain of `cloth` |
| `crowd` | `crowd`: two crowds that cross a maze |
| `rays` | rays through a linear BVH (`Lbvh`) on the GPU |
| `crane` | rigs of `scene`: a crane that carries a walker, a windmill and doors |
| `cull` | 262,144 shapes culled on the GPU with `cull` and drawn with indirect draws |

## Use

Each package is one release bundle, `<name>-<hash>.tar.zst`. `<name>` is the folder name in
`packages/`. The packages are pure Roc and need the Roc compiler named in `.roc-version`.

With [Talon](https://github.com/roc-talon/talon), add each package that your app uses. Talon adds
the packages that it depends on.

```sh
tln add Karakatiza666/rocconstein/core@0.1.0
tln add Karakatiza666/rocconstein/draw@0.1.0
```

Without Talon, name each package by its URL in the app header. The release has all URLs in
`urls.txt` and a header in `header.roc`.

```roc
app [Model, main] {
	pf: platform "<URL of the platform of your host>",
	rb: "https://github.com/Karakatiza666/rocconstein/releases/download/0.1.0/core-<hash>.tar.zst",
	draw: "https://github.com/Karakatiza666/rocconstein/releases/download/0.1.0/draw-<hash>.tar.zst",
}
```

The adapter of the packages to Boink is `roc-boink/rocco`. It is in the roc-boink
0.0.9 release, as the artifact `rocco`. An app on Boink adds it beside the packages. The
packages, the `Kit` features and the plugins that came after 0.1.0 and 0.0.9 are not in a release
yet ([CHANGELOG.md](CHANGELOG.md), "Unreleased").

```sh
tln add Karakatiza666/roc-boink/rocco@0.0.9
```

Without Talon, name it by its URL:
`https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/rocco-<hash>.tar.zst`.

| Release script | What it does |
| --- | --- |
| `scripts/release.sh VERSION [BASE_URL] [OUT_DIR]` | makes the bundles, `urls.txt`, `manifest.json`, `header.roc` and `SHA256SUMS` in `dist/VERSION`, then runs the check; it uploads and tags nothing |
| `scripts/release-check.sh DIR` | checks each bundle and runs `roc check` of a package that imports every module by release URL; no platform and no host build |
| `BOINK_DIR=DIR2 scripts/release-check.sh DIR` | also checks the examples; `DIR2` is a release folder of roc-boink that fits these examples |

## Change lists in place

A change writes into a list only when nothing else holds that list, so give each list that you
change one owner at the change. With a second owner, the change copies the whole list, and a game
that does this in a turn allocates in each turn.

This rule is advice. The forms below are facts: a test measures each of them on x64 and wasm32,
on `nightly-2026-12-28-23ebd0a` with `--opt=speed`
(`tests/copies/cases/lists`). Each example changes one item of one row of this record:

```roc
Rows : { rows : List(List(U64)), pen : List(U64) }
```

### Take an item out of its list before you change it

`get` leaves the item in the list, so the item has two owners and `set` copies it. This copies the
row:

```roc
second_owner : Rows -> Rows
second_owner = |{ rows, pen }| {
	row = rows.get(0) ?? []
	{ rows: rows.set(0, row.set(0, 7) ?? []) ?? [], pen }
}
```

`replace` takes the item out and puts another value in its place. This copies nothing:

```roc
one_owner : Rows -> Rows
one_owner = |{ rows, pen }| {
	rows1 = match rows.replace(0, []) {
		Ok({ list, prev }) => list.set(0, prev.set(0, 7) ?? []) ?? []
		Err(_) => []
	}
	{ rows: rows1, pen }
}
```

### Write one `match` in another, not a `match` on a pair

A `match` on a pair of reads can keep the list held after the `match`, and then a later change
copies it. Here the pair and the early `return` together cause a copy of a row:

```roc
pair_after_return : Rows -> Rows
pair_after_return = |{ rows, pen }| {
	if rows.is_empty() {
		return { rows, pen }
	}
	pen1 = match (rows.get(1), rows.get(2)) {
		(Ok(a), Ok(b)) => pen.set(0, a.len() + b.len()) ?? []
		_ => pen
	}
	{ rows: one_owner({ rows, pen: [] }).rows, pen: pen1 }
}
```

Two matches copy nothing:

```roc
nested_after_return : Rows -> Rows
nested_after_return = |{ rows, pen }| {
	if rows.is_empty() {
		return { rows, pen }
	}
	pen1 = match rows.get(1) {
		Ok(a) => match rows.get(2) {
			Ok(b) => pen.set(0, a.len() + b.len()) ?? []
			Err(_) => pen
		}
		Err(_) => pen
	}
	{ rows: one_owner({ rows, pen: [] }).rows, pen: pen1 }
}
```

The early `return` is not needed in every program. The programs of the compiler's issues
[roc#15287](https://github.com/roc-lang/roc/issues/15287) (this form) and
[roc#15269](https://github.com/roc-lang/roc/issues/15269) (a pair of a read and a number) copy
with no `return`. The cause in the compiler is not known, and `nightly-2026-12-16` copies too. Rule
L9 of [`packages/lint`](packages/lint/README.md) reports the pair only in a function with a
`return`.

### Do not change a `var` from a function value

`nightly-2026-12-28` refuses a function that uses a `var` of the function around it:

```roc
	var $rows = [1.U64, 2]
	put = |x| $rows.set(0, x) ?? []
```

Give the function the list as an argument, and assign its result to the `var`.

### A record or a tag that you take apart

A record that a function takes apart in its parameter, and a tag that a `match` takes apart,
cause no copy by themselves. `one_owner` above does the first. This does the second:

```roc
tag_payload : Held -> Held
tag_payload = |held|
	match held {
		Rows({ rows, pen }) => Rows(one_owner({ rows, pen }))
		Off => Off
	}
```

### Find a copy

A copy shows as bytes that grow with the number of items. Two tools show it:

- `tests/copies/run.sh x64 wasm32 <case>` counts the allocations and bytes of one turn with 1,000
  and with 10,000 items.
- In a running game, a profile of the package [`debug`](packages/debug/README.md) names the
  system with the largest request.

The [lint](packages/lint/README.md) finds some of these forms in the text of a program.

## The roc-boink checkout (tests only)

The examples run on the web platform of roc-boink and import its `core` and its adapter `rocco`.
The platform and `core` come from the checkout at `.tmp/roc-boink` of this repository. `.roc-boink-version` pins the commit. No package imports the
`core` of roc-boink: `Mapper.eval` of `input` reads any controls value with the methods of its `where`
clause, such as core's `Controls`.

```sh
scripts/fetch-roc-boink.sh                                  # clone the pinned commit there
ROC_BOINK_DIR=/path/to/roc-boink scripts/fetch-roc-boink.sh # or link a checkout you have
```

The script does nothing when the checkout is at the pin already, and moves it after a new pin.
It does not change a linked checkout; it prints a note when that one is at another commit.

The adapter `packages/rocco` of the checkout names the rocconstein packages of its own checkout
`.tmp/rocconstein`. An app that used both those and `packages/` of this repository would hold two
copies of each type. So the script ends with `scripts/rocco-adapter.sh`, which copies the adapter to
`.tmp/rocco` and writes its header paths again: `core` of the checkout at `.tmp/roc-boink`, and
`packages/<name>` of this repository. The examples import that copy as `rocco`. A second run changes
nothing, and the checkout itself is not changed. The browser checks run the script too, so that the
copy follows a checkout that they link.

### What the examples take from the adapter

The games on `Kit` (`dots`, `cove`, `trek`, `pile`, `prophunt`, `prophunt3d`, `solid`, `sparks`
and `crane`) write their world, keys, phases and picture, and the adapter does the rest. An example
keeps the pipelines and GPU stores that are its own subject. The other examples use the adapter in
parts: `RoccoFrame`, `RoccoGpu` for the device and canvas, `RoccoInput`, `RoccoText` and
`RoccoWorker`.

## Checks

| CI job | What it runs |
| --- | --- |
| `package` | a matrix with one entry per package (the list is made from the folders): `roc check`, `roc test` on the Roc nightly in `.roc-version`, and `python3 -I tests/mutants.py packages/<name>` (each edit listed in `tests/mutants/packages-<name>.py` must fail a test of its package) |
| `repo` | one pin of Roc in every header; `roc test` of the adapter copy `.tmp/rocco` against these packages; `scripts/package-toml.py`; `python3 -I tests/docs.py` (limits of each package, README rows, "Use", `CHANGELOG.md`); `python3 -I tests/p5/run.py` (a user package cannot call the engine methods of `Pen`); `tests/determinism/run.sh x64 wasm32`. |
| `copies` | `tests/copies/run.sh x64 wasm32` (a turn copies no game state) and `python3 -I tests/copies/mutants.py` (each copy it lists must fail it) |
| `gpu-twin` | `tests/gpu/run.sh`: each WGSL kernel of a case gives the buffers of its Roc twin |
| `web` | a matrix with one entry per browser check, on a web host built from the pinned roc-boink checkout: `b0` (the pass criteria of `examples/rocks`), `prophunt`, `prophunt3d`, `solid` (the depth test of `examples/solid`), `phys`, `pile`, `sparks`, `fluid`, `smoke`, `cloth`, `crowd`, `rays`, `cull` (the indirect draws of `cull`) |
| `naga` | `python3 -I tests/shaders/run.py`: `naga` on each WGSL module that the packages give to a game (a render fragment with its prelude, each kernel, and each module that joins them). A committed `.wgsl` file in none of them fails by name |

Each browser check except `phys` also runs the copy checks of `tests/copies/web.mjs`: the bytes of
each turn with at most 2 allocations are below a bound of the check, and so is the largest single
request (on a roc-boink host with the frame counter `largest`, after 0.0.9; else it is skipped).
`b0`, `pile` and `prophunt` also move the time on by 60 to 100 ms once: that turn owes 5 steps or
more, runs `max_steps` and must allocate as a turn of one step.

`tests/dots`, `tests/cove`, `tests/trek`, `tests/save` and `tests/crane` are browser checks of the
later examples. CI does not run them yet, so run them by hand.

`python3 -I tests/names.py` checks that every name in code marks of the docs exists in the code, in
the READMEs here and in the design document of roc-boink. It needs the roc-boink checkout, so CI does
not run it.

Run `scripts/fetch-roc-boink.sh` before the checks on your machine. For the browser checks and
`tests/gpu/run.sh`, run `scripts/fetch-tools.sh` in the checkout first. The browser checks also
need `zig build -Droc=tools/roc/roc host` there. Each runs as `tests/<name>/run.sh .tmp/roc-boink`.

The GPU twin check runs on WebGPU (SwiftShader, headless Chromium). A module
`tests/gpu/<Name>Cases.roc` runs a graph on the CPU executor with the recording pen of
`tests/gpu/Rec.roc` and prints one case per `dbg`. `tests/gpu/run.mjs` replays the commands on the
GPU. On SwiftShader every word of each buffer is equal after each step. On both devices a run also
keeps the rules of its case (`tests/gpu/Holds.roc`), e.g. that no body is below the floor.
`GPU=hw tests/gpu/run.sh` runs the cases on the Vulkan device of the machine, which rounds in its
own way. There each dispatch starts from the CPU state: an integer kernel gives equal words, and an
F32 differs by no more than rounding explains (`tests/gpu/steps.mjs`).
`CONTROL='from=>to' tests/gpu/run.sh` changes that text in each kernel, to see that the check fails.

| To add | Change |
| --- | --- |
| a twin case | one `dbg` line in the module of its package |
| a twin module for a new package | the new `<Name>Cases.roc`, and its name and dependency in `tests/gpu/main.roc` |
| a package | nothing: the `package` matrix finds its folder |
| a shader | nothing, if its package's `kit` or kernel list in `tests/shaders/Shaders.roc` has it; else one `expect` there |
| a browser check of an example | `tests/<name>/run.sh`, and one line in the `web` matrix of `.github/workflows/ci.yml` |

`tests/determinism/run.sh [x64] [arm64] [wasm32]` checks that the CPU world gives the same bits on
x86_64, aarch64 and wasm32: it builds one scene program for each target and compares the state hash
of every step with `tests/determinism/golden.txt`. It needs Zig 0.17.0, Node, and `qemu-aarch64`
for arm64 on another host. CI runs x64 and wasm32.

`tests/copies/run.sh [x64] [wasm32] [PACKAGE...]` checks that game state is updated in place. Its
host (`tests/copies/platform/host/host.zig`) keeps the model in a box and calls one turn at a time,
as a roc-boink host does, and counts the Roc allocations of each turn less the new box. Each folder
of `tests/copies/cases` has a case program (`app.roc`) and its bounds (`bounds.txt`), which run
with two entity counts, 10 times apart. After the warm-up, the counts must be at most the bounds and
the same for both entity counts.

| To add | Change |
| --- | --- |
| a copy case | a case in `app.roc` of the folder of its package in `tests/copies/cases`, and its row in `bounds.txt` |
| a copy mutant | one entry in `mutants.py` of that folder |

## License

Universal Permissive License 1.0, see `LICENSE`. Code from rocco is listed in `NOTICE`.
