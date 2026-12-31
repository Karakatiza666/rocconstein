# Changelog

## Unreleased

The engine for complete 2D and 3D games: one game spec with phases, events and cues, one frame
for a picture, and packages for content, sound, saves and large worlds. roc-boink's adapter
`rocco` runs a game from one spec (`Kit`).

### Packages

| Package | What changed |
| --- | --- |
| `stage` | new: the frame buffer, phases, camera, lights, shadows, haze, bloom and tone curve. The default curve keeps the hue (`KeepHue`). `Config.veil` (`veil_over`) darkens the ground in cells, and `Config.haze` (`haze_over`) fades land and models into the sky. `Config.shine` (`sky_shine`) gives metal and smooth surfaces a reflection of the sky and the ground. `Config.through` (`light_through`) lets light through leaves, wax and skin. A game without them has no code of them. `Stage.above` is the config for a camera above the land, with a shadow cascade that follows the picture (`Ground`), and `Stage.light_above` is the same for phones. `write_texture` writes a texture of the app `Stage.sky_map` with `Stage.sky` lights the world with the map of a real sky. A picture has up to 256 lamps, and a pixel visits only those near it. |
| `text` | new: images, fonts and texts in a book, kerning, numbers with no new `Str`. A book with no picture takes no page of 4 MB for pictures |
| `assets` | new: asset packs, handles and the library that says what to load. Packs have format 4, so bake older ones again |
| `gltf` | new: packs and a module of handles from `.glb`, PNG and sound files. The plugin `plugins/assets` runs it in a build. Nodes whose names end with "_lod1" to "_lod3" are levels of detail, and the option `crowd` makes the figures of `troops`. The vertex attributes `_TEAM`, `_OCCLUSION` and `_WIND` give the share of the team colour, the light of the sky and the wind. A map of one colour becomes a number of its material. Small textures share pages, and all models of a pack share them. `materials` gives a material the type `Leaf`, `Solid` or `Skin` for the light through it, and `set` with the plugin option `sets` names a set of textures and its kind. A `.hdr` panorama becomes the light of a sky for `stage` |
| `anim` | new: clips with fades, an overlay, markers, paced walking and a pose kernel |
| `sound` | new: cues, voices in 2D and 3D, music, buses and effects |
| `scene` | new: levels, things, prefabs, scripted actions, rigs and tables of game data (`Table`) |
| `save` | new: a save file of named sections, with the physics state of a world, and `difference` to name the first section that two worlds write otherwise |
| `stream` | new: worlds in cells near the camera and the players, and large worlds from files. `Cells.renew` changes the look of a world, such as snow, and no cell leaves the picture. `renew_in` does so in a few places |
| `terrain` | new: land with levels of detail and its colliders. `painted` draws the ground with exact edges from a paint function, such as the areas of `areas`, with `repaint`. `Water` is lakes, rivers and the sea, and gives rules the height and the depth of the water. `reground` makes only the tiles again where the heights changed, and `height_drawn` is the height that the picture shows |
| `areas` | new: maps as areas of free shape in layers (outlines, lines with a width, circles) with kinds of the game, written in `.rocl`. `at`, `each_at` and `edge`, an index of cells, `set`, `lay`, scatter, saves and outlines as polygons. `picture` draws them in a ground shader with exact and soft edges, patches of light and dark, and a layer from amounts such as snow. A game without it has no byte of it. `level`, `flat`, `cut` and `raise` shape the ground at an outline, and `heights` gives the result to the picture and to the rules. `examples/depot` |
| `navgrid` | new: paths for crowds on the CPU, flow fields that are computed a limit of cells at a time, islands and stamps, layers of ground (kinds, steepness, areas, amounts) that give both the path cost and the pace of each class of unit, and what each side sees (`Sight`). For games in turns: cells (neighbours, distance, ring, disc, line), steps over sides only, the cells in reach and the path to one. `saved` and `restored` give a grid to a save |
| `navmesh` | new: ways and speed for crowds on a map of free shapes. The polygons of `areas` become triangles, and houses of any shape are cut in and taken out while the game runs. Layers, snow, units of several widths, `step` along walls, fields for many goals that mend after a change, `path` for one unit, saves. For maps of cells take `navgrid` |
| `ranks` | new: formations on a `navgrid` grid, blocks and hollow squares that march and pass gates. `step_up` closes the gap of one lost unit in place. `Desk` says who takes which place |
| `troops` | new: crowds of thousands of animated figures with team colours, and a field that keeps the fallen |
| `net` | new: rooms with seats, rooms with an owner for up to 16 players, lines that come back, the clock, hashes by entity, a start value of the game's own type, a player who goes on alone at his seat and the bytes of a replay |
| `lockstep` | new: matches that send only orders, with a pause, replays and a report when two worlds differ. The program `relay` connects the players |
| `snapshots` | new: matches that one machine runs, for up to 16 players. A state has only what changed and only what its player may see. The own figure moves at once, a shot counts by what the shooter saw, and players join while the match runs |
| `debug` | new: a panel with allocations by phase, probes, knobs and groups. `Survey` shows the speed of the ground under the pointer, the layer that gives it, the triangles and a way |
| `core` | breaking: `Game.Spec` has named `phases` in place of systems and `react`. Events, cues, `Out`, `Rewind`, `Timer`, `Near` (`Near.within` for a world with edges, with marks, nearest-first queries and the first entity on a straight way), `Store.jumps`, `Store.drop_if`, the number of the step in a hook (`Game.World.at_tick`) and loads of a save. Write `phases: [..]` in `Game.Spec`: `Game.each(name, lens, f)` for a system over one store and `Game.run(name, f)` for what `react` did |
| `draw` | breaking: `Draw` and `Pen` work on a `stage`. `Field`, `Sprites` and `Solid` are gone. New `Models`, `Streams`, `Gizmo`, labels over heads. `Marks` for rings and frames on the ground, `Canvas` for a picture that the game writes, such as a minimap. `Buckets`, the sort of `Models` and `troops`. In place of `Sprites` write `Draw` with a `Book` of `text`. In place of `Solid` write `Models`, or `Streams` for draws from buffers of the GPU. In place of `Field` draw on a `Field` view of a `stage`, as `Dye.draw` of `fluid` does. `Kit.objects` of `rocco` makes its marks, pictures of the game, streams and lines, and `no_handles` draws nothing until then. `Floor` draws a 2D ground with a paint function |
| `input` | `Gesture`: taps, a box, a pan and a pinch of a mouse or fingers. breaking: a bindings table (`Binding`), gamepads, touch areas, rebinding, menus, rumble. A map that leaves an action of its list without a binding is an error: bind the action, or bind it to `Unbound` until the player chooses a key. A phone starts with touch before any input (`Controls.touch_first`) |
| `game` | physics worlds as phases (`Bodies`, `Body`, `Owners`, `Loop`), `Chase`, `Overhead` (a camera over the land, with picking), `Stride`, `Reload`, `Replay` |
| `phys`, `phys-cpu` | velocity at spawn, the grounded flag, walking rules, joints `Ball`, `Hinge` and `Rope`, geometry loaded in a step, the state of a world in a save, `Sim.kind` |
| `math` | `Random`, the random number of a key. `Math.sqrt` takes a fifth of the time, with the same bits. `Camera.viewport` and `Camera.unproject`, `Camera.project_with` for many points, `Pose.flat` and `Pose.of_flat` |
| `gpu` | `Gfx`, the render types as data, and `Gen`, kernels from Roc functions |
| `particles`, `cloth`, `fluid`, `crowd`, `cull` | they draw on a `stage`, and take the types of `gpu` |
| `lint` | `lint.py`, a check of the source for the forms that copy the lists of a game |

### Examples

| Example | What changed |
| --- | --- |
| `dots` | new: a 2D game on `Kit` with sounds, texts in three languages, a gamepad and a touch screen |
| `cove` | new: a 3D game on `Kit` with an animated knight, a raft, ropes, a level, saves, a town and a phone page |
| `muster` | new: two armies with 10,000 figures of `troops` |
| `banners` | new: a war of two towns against the computer, seen from above. Peasants, 13 buildings of two nations, training, lessons, a market and capture, squads with pikes and muskets, cannons and howitzers, 2 to 4 seats in teams, saves, and a war over `lockstep` in which a computer takes the seat of a player who left (in the tests, not yet in the program), a small map and a panel, in the browser and in a DVUI window. `battle.roc` is only a battle, with up to 10,000 men. The rules are tables in `.rocl` |
| `herd` | new: a match in lockstep for up to 4 players |
| `trek` | new: a walk over land that streams in |
| `drove` | new: 10,000 sheep in 8 flocks on hills with a pass, a ford, a bridge, a swamp and snow. A dog, a wolf, thunder, rocks, a broken bridge, snow and new goals interrupt them |
| `strait` | new: men, ships and hovercraft on one `navmesh`, with orders over the shore, a landing, a bridge and ice |
| `crane` | new: rigs of `scene` |
| `overhead` | new: a camera over 2,000 bodies with selection, a ghost of a building and a minimap |
| `prophunt3d` | a match over the net with `snapshots`, in the browser, on the desktop and on phones. `effects.roc` is the program with the effects world. Its server mode is gone: the match takes its place |
| `pile`, `prophunt`, `solid`, `sparks` | on `Kit` |
| `rocks`, `fluid`, `smoke`, `cloth`, `crowd`, `rays`, `cull` | draw on `stage` |

### Tools

- `ide/`: a desktop app for the files of a game, built with roc-boink on DVUI: files, a code editor, an outline, problems, one history, the world of a `.rocl` level with handles, an inspector, a table view of the items of a `.rocl` file and a preview of assets. Run and Stop start and end the game under `boink dev`, with its errors and crashes in the list of problems ([README](ide/README.md)).
- `ide/`: the world panel shows a map of `areas` from above. A drag moves an area or a point, and changes only those numbers of the file. The running game takes the file (`Live.areas`): `Areas.Built.changed`, `Terrain.repaint_in`, `Grid.relayer` and `Ground.taking` make again what changed.

### Other changes

- `phys-worker`: a `Port` that the game kept takes no late answer of an old world. A closed or lost service reads `Lost`.
- `scene`: rigs. `Rig`, `Part` and `Rope` declare a crane, a door or a windmill as a tree of parts with hinges and slides. `Rig.phase` moves the parts to the values that the game sets, drives their kinematic bodies, and stops a joint that would crush a body. `scene` depends on `core` for this. `examples/crane` shows them.
- `plugins/assets`, `gltf`, `stream`: the option `lands` bakes a PNG with 16 bits, or a folder of tiles, into the cells of a large world at each level, as `Packed` files that load by distance. `Kit.land` of the adapter takes the constant that it makes. The largest error of a height is 1/32 of `spacing`, or the `error` of the land. A land of real terrain at 1 m has 250 to 520 KB for each square kilometre at level 0. `stream` has `Land` for the index of such a world, and `Cells` has `has_next`, `has_only` and `edge`.
- `gltf`, `plugins/assets`: the sounds of a pack are Opus, made by the tool `boink-sound` of roc-boink. WAV, FLAC, MP3 and Ogg files keep their exact length and their loop points. The encoder chooses the size of each sound with a measure of its quality, and the option `sounds` sets the quality of a single one. `Bake.pack` needs the output of a run for each sound.
- `assets`, `draw`, `troops`: `Library.unwanted`, `Models.absent` and `Troops.absent` find a model that is drawn while nothing loads its pack. The kit of roc-boink names it in `boink dev`, with the new file `packs.names` of `plugins/assets`.
- `assets`: a pack is ready with the small levels of its textures. `Library.next_detail` gives the large levels after that, a set of maps at a time, with `begin_detail`, `finish_detail` and `retry_detail`. A loader now gives the textures to `finish` (`Loaded.textures`), `Freed` has textures in place of sheet slots, and `NewSheet` and `Upload.Layer` have the `first` level. `Library.restart` starts a new library in which jobs of the old one end in the trash.
- `assets`: a pack that changes in `boink dev` stays in the picture until the new one is complete, so no box shows.
- `draw`: `Models.sheet_kit` takes a `blur`, and `Models.sheet_group` gives the group of a slot. `gpu`: `Gfx.Sampler` has an optional `lod_min`.
- `gltf`, `plugins/assets`, `text`: the textures of a pack are `Packed` too, and the device makes the blocks of its GPU from them (BC7, BC5, ASTC, EAC). The textures of examples/cove have 79,192 bytes and had 208,200. Images for sprites have no loss. The bake reads JPEG and interlaced PNG files also where it scales textures or joins channels. `Bake.pack` needs the output of a run for each picture.
- `gltf`, `plugins/assets`: the vertices, indices and keys of a pack are `Packed` sections, made by the encoders in the plugin runner of roc-boink. The packs of examples/cove with meshes and animations have 22,948 bytes and had 117,316. `Bake.pack` takes the outputs of the encoders for `Bake.runs` as its second argument. The `extent` of a model is 32,767 steps of a power of two.
- Roc pin: nightly-2026-12-28-23ebd0a (was nightly-2026-12-16-0107675). A lambda cannot read a `var` of the function around it, and `x->f()` only updates a `var`: write `x |> f()`. `roc check` gives a warning `type shadowed` for each type with the name of its module (`Vec3.Vec3`); it changes nothing, and `boink` does not show it.
- `tests/mutants`: the cloth and fluid mutants that the dispatch changes left stale make the same kinds of fault in the new code. All 55 and 116 apply and are killed. In `Sph`, `side` is always `A`, so its mutant names the other buffer (perf-010).
- examples/prophunt: the effects world is gated before the mirrors are placed, and a step where it holds (a late GPU result) places no mirror. Before, the places of each held step stayed in its batch, and a long hold grew the batch past its 4 KB room: the local and lockstep browser checks failed in some runs with a turn of 3 allocations and a request of 9,220 bytes (perf-010).
- `phys-cpu`: the lists of pairs and solver points of a step (pair keys, contacts, touches, the cache of points, island roots) get room for 8 points a slot of the world, not 4. With 4, the debris of the effects world of examples/prophunt (96 slots, on the CPU with no WebGPU) made steps of about 400 points: the cache of points grew in a late turn, and the `nogpu` browser check failed in some runs with 2 turns of 3 allocations and a request of 23,048 bytes. The results are the same. `tests/copies` has a case `fxcpu` (that effects world with the key script of the browser check), 0 allocations a turn (perf-010).
- `tests/mutants/packages-phys-cpu.py`: the mutants that the stage 1 edits left stale make the same faults in the new code (Bodies, Narrow, Solve, Keys, Broad); "a Place stops the Kick before it" compiles again. All 83 apply and are killed.
- `phys-cpu`: the bodies are lists by field (`Bodies`), loops go over the live slots, and the drives of a step are rows sorted by slot (no 13 drive fields to clear on each body). The results are the same (perf-010 W12 S1).
- `phys-cpu`: characters, bullets, asks and the wake of a placed body find their bodies in a hashed grid of the moving bodies and a tree of the static bodies (`Broad`), not by a walk over all bodies. The results are the same (perf-010 W12 S2).
- `phys-cpu`: a world with a history keeps a copy of each batch, so `Sim` can clear its batch in place again (no allocation a step; the copy check rows `physh` and `fxh` are 0).
- `phys-cpu`: a mesh has a tree over its triangles, 4 to a leaf (`Mesh.Data.nodes`). Contacts, rays and overlaps with a mesh test only the leaves that their box meets, in index order, so the results are the same (perf-010 W12 S3).
- `phys-cpu`: the broad phase takes its pairs from the grid of the moving bodies and the tree of the static bodies, sorted by key (lower slot, then higher slot), not from a sweep by low x. The contacts come in key order, so the results change (perf-010 W12 S4; the golden file changes once, in S9).
- `phys-cpu`: contact points have an id (`Collide.Contact.id`), and a cache keeps the impulses of each point for the next step (warm start). A point with a character is not kept. The snapshot private block holds the cache; `CpuWorld.version` is 2 (perf-010 W12 S5).
- `phys-cpu`: a pair keeps at most 4 contact points: the deepest, the one furthest from it, the one that makes the largest triangle with them, and the one furthest out of that triangle (perf-010 W12 S6).
- `phys-cpu`: islands (`Islands`): the awake dynamic bodies joined by their contacts. The solver walks the points island by island (the same bits), and an island sleeps as one when all its bodies have been slow for 60 steps, so a body that touches a moving body of its island stays awake (perf-010 W12 S7).
- `phys-cpu`: the solver makes 6 passes, not 8: with the warm start every conformance claim passes with 6 (with 4, `rigid_on_gpu(Stack3)` fails) (perf-010 W12 S8).
- `tests/determinism/golden.txt`: words 433 to 822 (the small and large scenes) change once, for phys-cpu 2 (perf-010 W12 stage 1): contacts in pair key order, warm start, at most 4 points a pair, islands, sleep by island, `passes` 6. Words 1 to 432 (math) are the same; x64, arm64 and wasm32 agree (perf-010 W12 S9).
- `phys-cpu`: the work lists of a step (cells and buckets of the grid, query results, sort lists, the index lists, drive rows, kicks, cuts, asks, touches) get their room from the capacity of the world once, so a later step with more bodies, pairs or drives grows no list. Before, the cell list grew at each new body, and the browser checks of examples/pile and examples/prophunt found late turns with 3 or 4 allocations (perf-010 W12).
- `tests/copies`: a case `pile` (the examples/pile form: balls that drop over time, kicks, a cosmetic world with mirrors) counts the turns after the pile is full.
- `phys-cpu`: the step runs through `CpuWorld.split_step` and `CpuWorld.join_step`. The narrow phase (`Narrow`) and the solve (`Solve`, island by island) can run in parts of bytes (`CpuWorld.run_part`), for a pool of workers later; `run` and `Inline` use `CpuWorld.serial` (no part), so the results and the golden file are the same (perf-010 W12 S11).
- `phys`: `Bodies.remove` changes its lists in place. Before, each `Sim.remove` in a native build copied the slot table and the removal ring of the world (perf-010).
- `tests/copies`: a case `pilerm` (`pile` with a removal and a new body at each drop) has 0 allocations a turn.
- `phys-worker`: the physics service can run a large step in parts on the pool of a host with `Worker.forking` (roc-boink after 0.0.9): `Service.begin`, `Service.resume`, `Service.ended`, `Service.answer`, and the kernel `Service.kernel`, `Service.lane`, `Service.work`, `Service.consts`. The narrow phase and the solve (island by island) are the parts, with the first bounds of a pool (`CpuWorld.pooled`: 512 pairs, 1,024 points); a small step makes no part. The answers are the bits of `Service.step` for any pool size and any order of the end of the parts. `Service.step` stays (`Worker.service`, roc-boink 0.0.9) (perf-010 W13 S12).
- `phys-cpu`: `CpuWorld.begin`, `CpuWorld.resume`, `CpuWorld.ended` (a batch for a host with a pool), `CpuWorld.lane` and `CpuWorld.run_parts`. `CpuWorld.run_part` takes a lane (work lists kept from part to part) and writes the answer into the list of the part; the parts of a step are written into the answers of the last fork, so a step in parts allocates nothing after the first steps. `CpuWorld.Forks` has `shuffle`: the serial runner runs the parts in a shuffled order, with the answers in part order. The results and the golden file are the same (perf-010 W13 S12, S13).
- `tests/determinism`: the small scene in small parts (in part order and 5 shuffled orders) and the large scene with the bounds of a pool (in part order and a shuffled order) give the words of golden.txt; golden.txt is the same (perf-010 W13 S13).
- `tests/copies`: a case `physf`: the stacks of `physi` on the service of phys-worker with each step in parts (both phases); 0 allocations a turn (perf-010 W13 S13).
- `phys-conformance`: `same_in_parts`: every scene with each step in parts, in a shuffled order, gives the bits of the CPU world (perf-010 W13 S13).
- `gpu`: indirect dispatch. A pass with `items: Indirect({ window, most })` takes its workgroups from params window `window` (`DispatchIndirect`), so its work follows a live count. `Store.groups` writes the words from the CPU, and a pass of `Rg.groups_kernel` (`Rg.groups_pass`) writes them on the GPU from a count word. With `Limits.indirect` false, the pass runs as `Count(most)`. `Rg.new!` gives the params buffer the `Indirect` usage. New problem `IndirectArgs`. Breaking for a pen of its own: `Rg.GpuPen` needs `dispatch_indirect` (`core.Encoder` of roc-boink 0.0.9 and `Cpu` have it); a `where` clause over `Rg.step` adds it.
- `gpu`: `Cpu.dispatch_indirect`, and `Rg.cpu_limits` has `indirect`.
- `crowd`: the agent passes of `Steer` run for the agents in use (`Steer.params` `count`), not for all of `agents`. The store has a fifth params window.
- `gpu`: `Rg.compile` encodes the `bind_at` entries of each pass once for each parity, and `Rg.step` appends them with one `padded` call a dispatch. The command bytes are the same. Breaking for a pen of its own: `Rg.GpuPen` needs `padded` (`core.Encoder` and `Cpu` have it); a `where` clause over `Rg.step` adds it.
- `draw`: `Pen.append` and `Pen.post` copy their bytes with one `concat`, and a word and each pair of words of a `Solid` instance take one bulk append. The command bytes are the same.
- `examples/cull`: the counts are read back with `WhenReady`, so a step does not wait for them.
- `examples/crowd`: the walls and goals are written into their own buffer when the maze changes, and `Solid.from_buffer` draws them.

- `gpu-prims`: fewer compute passes, with the same results. The radix sort takes 8 bits a digit
  (at most 4 digits, not 8). `Lbvh` builds with 33 dispatches, not 45, at 20,000 boxes. A grid
  build has 2 passes fewer (no clear, no cursor). `Sort.table_words` is 16 times as large, and a
  grid counts stream is now 0 after a build.
- `phys-gpu`: `GpuBack.bodies` and `GpuBack.body_layout` give the body buffer for draws. `phys-auto`: `Auto.bodies`. `phys`: `Sim.backend_of`.
- `examples/prophunt3d`: the GPU effects world reads back no pose and draws its debris from the body buffer. One result is 2048 bytes, before 5120.
- cloth: fewer dispatches per step. The colliders are part of the solve pass, and the velocity is part of the next pass. The default config takes 33 dispatches, not 65. The results are the same. The `Kernels` list changes: `collide`, `velocity` and `normals` are gone; `advance` and `finish` are new.
- cloth: the params and colliders are written only when they change.
- fluid `Sph`: fewer dispatches per step. The move is part of the force pass, and it writes the keys of the next substep. The default config takes 41 dispatches (with the new grid build of `gpu-prims`), not 60. `SphKernels.integrate` is gone. After a step, `side` is now always `A`.
- fluid `Smoke`: the pressure stays one Jacobi turn a dispatch (44 dispatches with the default config). A form with two turns a dispatch in 8 by 8 tiles was removed before release: it made `tests/smoke` many times slower on SwiftShader, the GPU of the CI (perf-010).
- fluid: the params and colliders are written only when they change. The results are the same.
- `game` `Loop`: a turn of more than 5 steps no longer copies the worlds (P21). The hooks of `Game.step_with` capture the physics functions, so the state of the steps holds lists only. The copy check case `phys8` is now 0 allocations a turn.
| Change | Detail |
| --- | --- |
| copy check `tests/copies` | a native host (x64 and wasm32) counts the Roc allocations of each turn of the B0 game and of a physics `Loop` with 1,000 and 10,000 entities; a turn must copy no store or world (CI job `copies`) |
| copy mutants | `tests/copies/mutants.py`: 5 forms that copy game state, each must fail the copy check |
| browser checks | the bytes of each turn and the largest request are below a bound of each check (`tests/copies/web.mjs`); `b0`, `pile` and `prophunt` check a catch-up turn |
| known copies | `tests/copies/bounds.txt`: a `Loop` turn of more than 5 steps copies the worlds (P21); a world with `history` above 0 allocates in each step |

## 0.1.0 (2026-12-26)

The first release of rocconstein: a game engine for Roc as a set of pure packages. It needs the
Roc compiler `nightly-2026-12-16-0107675`. No package imports a host. Each package is one bundle
with its own `package.toml`, and its `README.md` states its limits and determinism notes.

### Packages

| Package | Content |
| --- | --- |
| `core` | entity stores with 3D poses, the fixed-step game spec, the latency rules |
| `math` | vectors, quaternions, poses, matrices, camera, std140 packers, trigonometry with the same bits on every target |
| `draw` | sprites, lit 3D meshes, draws from GPU buffers, debug lines, a 2D HUD, cells as an image |
| `input` | actions, contexts, modifiers, triggers, rebinding |
| `game` | the fixed-step loop with the physics frame order, mirrors, replay notes |
| `phys` | one physics API for all backends: wire format, admission, queries, snapshots, state hash |
| `phys-cpu` | the deterministic 3D CPU world and the main-thread backend |
| `phys-worker` | the CPU world in a Worker service |
| `phys-gpu` | the GPU world, 2D or 3D with rotation |
| `phys-auto` | the backend chosen at run time |
| `phys-conformance` | the suite that a backend passes (tests only) |
| `gpu` | GPU streams, compute graphs and their CPU executor |
| `gpu-prims` | reduce, scan, compaction, grid, sorts, linear BVH |
| `particles` | cosmetic GPU particles with contacts and mirrors |
| `cloth` | XPBD cloth with colliders |
| `fluid` | particle fluids (`Sph`) and a 2D grid fluid with dye (`Smoke`) |
| `crowd` | flow fields and steering of up to 8,192 agents |
| `cull` | GPU frustum culling, distance LOD and indirect draw arguments |

`assets`, `lint` and `sound` are stubs and are not built yet.

### Examples

| Example | Shows |
| --- | --- |
| `rocks` | the first game, 10,000 rocks |
| `pile` | the physics glue of `game` |
| `phys` | physics in a Worker |
| `prophunt` | a 2D prop hunt: local, lockstep and server modes |
| `prophunt3d` | a 3D prop hunt with the same modes, GPU effects and cloth curtains |
| `solid` | lit 3D meshes |
| `sparks` | GPU particles |
| `fluid` | a dam break |
| `smoke` | the grid fluid |
| `cloth` | a curtain in a wind |
| `crowd` | two crowds in a maze |
| `rays` | rays through a linear BVH |
| `cull` | 262,144 shapes with GPU culling and indirect draws |

### Hosts and interop

| Item | State |
| --- | --- |
| Host | roc-boink is the one host that runs rocconstein. The adapter `roc-boink/rocco` and the plugin `roc-boink/plugin-rocco` belong to roc-boink |
| rocco-engine | `math` has the record shapes of rocco-engine `linalg`. CI passes values of v0.18.0 `linalg` and `camera` to `math` and `draw` |
