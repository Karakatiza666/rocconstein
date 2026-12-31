# prophunt3d

Two programs in one hall-and-props theme:

| Program | What it is |
| --- | --- |
| `app.roc` (web), `dvui.roc` (desktop), `blitz.roc`, `android.roc` | the match: hunters and hiders over the net with `packages/snapshots`, 2 to 16 players, or alone with the computer |
| `effects.roc` (web) | the hunt alone or as two peers in lockstep, with an effects world on the GPU, debris and curtains |

## The match

Hiders look like the crates and barrels of the hall. A hunter gets 3 points for a found hider and loses 1 for a shot at a real prop. A hider gets a point for each 10 s and hides again at another place when it is found.

A player starts the relay, which also gives the page:

```sh
relay/build.sh .tmp/relay
(cd examples/prophunt3d && boink build)
.tmp/relay/relay --site examples/prophunt3d/dist
```

It prints the addresses. Open the first one in two windows, make a room in one, start it, and join it in the other. For two machines in one network, add `--lan` (`relay/README.md` says what the browser then asks). The first argument of `dvui.roc` is the address of the relay, such as `wss://192.168.1.20:8787/relay`.

| What happens | What the players see |
| --- | --- |
| A player joins while the match runs | they get a figure at once, and the others see them |
| A player leaves | their figure goes away. They can come back |
| A line breaks | the page says for how long there is no word, and the match goes on when the line is back |
| The player who made the room leaves | the match is over for all, and the page says why: it ran on their machine |
| Hiders or hunters are missing | the computer plays them |

| Input | Action |
| --- | --- |
| W, A, S, D | walk |
| mouse with the secondary button held, or the arrows | look |
| Space | jump |
| primary button or F | a shot of a hunter |
| Shift, or the shot | a hider holds its crate still |
| V | first person or third person |

A hunter gets a hider only as a prop, and only when no wall is between them. The bytes do not say that it is a player (`tests/prophunt3d/match`). A program that reads them can still see that a crate moves.

| File | What it has |
| --- | --- |
| `round/` | the rules: a package with no picture and no input. `Hall` moves a figure and says what a wall hides, `Round` has the match and the phase of `snapshots` |
| `Hunt.roc` | the `Kit.Spec`: the pad, the picture, the sounds and the field `net` |
| `Page.roc`, `Phone.boink`, `Words.roc` | the lobby, the points and the state of the line |

`tests/prophunt3d/match` plays whole matches of the rules over slow lines that lose packets. `tests/prophunt3d/match.sh` plays the pages in browsers over the real relay, and with `DVUI=1` also the app for the desktop.

## effects.roc

A prop hunt in 3D. The hunter (you) looks for the hider among the props of a room and shoots a
hitscan ray along the look. A hit on the hider counts as found and puts the hider at a new
place. A hit on a real prop costs one point of the hunter's 10. A bot plays the hider: it walks,
hops and locks in place (a locked hider stops). It looks like a large crate.

The rules are in the package `examples/prophunt3d/hunt3` (`Hunt3`); the loopback channel is
`Net` of `examples/prophunt/hunt`. The game runs on `Kit` (`Kit.loop`), and uses `game`
(`Link`, `Mirror`), `phys`, `phys-cpu` (the 3D worlds), `phys-worker` (`Port`), `phys-auto`,
`phys-gpu`, `cloth`, `stage`, `draw` (`Streams`), `assets` (`Look`), `input` and `math`
(`Camera`).

| Part | Content |
| --- | --- |
| Room | 11 static boxes: the floor, four walls, a lamp, a divider, two tables, two pillars |
| Props | 36 dynamic bodies: boxes, spheres and capsules in three sizes, on the floor and on the tables |
| Hunter | a character capsule; the camera is at its eye (first person) or 3.5 m behind it (third person) |
| Hider | a dynamic box that a bot drives with kicks and hops; `Place` locks it |
| Shot | a ray from the eye along the look (`Sim.ray_at`), 40 m, through the hunter; a sphere marks the hit (yellow: found, red: wrong) |
| HUD | HTML over the canvas: a crosshair and the numbers of the game |

| Input | Action |
| --- | --- |
| W, A, S, D or the arrows | walk along the look and to its sides |
| mouse | look, under the pointer lock (a click on the canvas takes it; Escape gives it back) |
| mouse with the secondary button held | look, with no pointer lock |
| Space | jump, also while the hunter walks downhill |
| primary button or F (hold) | fire, one shot each 20 steps |
| V | first person or third person |

A motion of the mouse to the right lowers the yaw, a motion down lowers the pitch (`math`
`Camera`). A pad holds the absolute yaw and pitch, so the same pads give the same steps on each
peer.

Click a mode button, then click the canvas.

## Modes

| Mode | Worlds | What it shows |
| --- | --- | --- |
| Local | one gameplay world in a Web Worker (`Port`, `Fixed(2)`) | local play |
| Lockstep | two peers, each in its own Worker, with `Lockstep` sync | each peer gets the pads of the other over a loopback 4 steps late; the HUD compares the state hashes of the two peers in each step. The camera turns at once; the pad takes effect in its booked step |
| no WebGPU | Local | the worlds step and the HUD counts; nothing is drawn; the note says why |

## Cosmetic effects

No game rule reads these. They are outside the lockstep hashes.

| Effect | Content |
| --- | --- |
| Effects world | `Cosmetic`, `D3`, on `GpuBack` (else on the CPU, `Auto`): 40 pieces of debris with restitution, the room, mirrors of the props and the hider (`Mirror.update_as`; a capsule becomes a box), and a box that follows the hunter |
| Hit | 8 pieces of debris come out before the hit and fly back toward the shooter |
| Curtains | two `cloth` sheets of 24 by 24 vertices in a wind, which mirror the near bodies (`Cloth.mirror_all`), drawn by `Streams.mesh`; only with WebGPU |

On the GPU the effects world reads back no pose (`NoPoses`): events and answers only. The debris
is drawn from its body buffer, in three `Streams.stream` draws of every third slot (the balls are
one third). On the CPU the debris follows its bodies and is drawn as models.

The mirrors move only in a step that the effects world can seal. A slow GPU holds the world for
some steps, and the game does not wait.

## Run it in a browser

The game runs on the roc-boink web platform. Get the checkout and build it as the README of
`examples/rocks` says, then:

```sh
.tmp/roc-boink/zig-out/bin/boink dev --roc=tools/roc/roc examples/prophunt3d/effects.roc
```

Open the address that boink prints (`http://127.0.0.1:8788/`) in a browser with WebGPU. Click
Local, then click the canvas.

## Check

`tests/prophunt3d/run.sh [checkout] [turns] [runs...]` builds the game with `--opt=speed` and
runs `tests/prophunt3d/prophunt3d_web.mjs` in headless Chromium (WebGPU on SwiftShader) with a
key and mouse script. The runs are `local`, `lockstep` and `nogpu` (no WebGPU; the look by a drag with the secondary button).

| Check | Bar |
| --- | --- |
| Depth probe (WebGPU) | at the start the near lamp hides the divider behind it, which is drawn after it; the divider shows beside the lamp; the sky in a corner |
| Curtains (WebGPU) | both curtain meshes are drawn in each drawing turn (the command lists); a dark red point shows in one of some frames at the start |
| Steps, shots, look | the steps run, the hunter shoots, the mouse turns the look |
| Lost results | 0 |
| Lockstep | the state hashes of the two peers are equal in every compared step |
| Effects world | it steps with mirrors, on the GPU (on the CPU in `nogpu`) |
| Draws (WebGPU) | at most 10 indexed draws in first person, 11 in third person; `stage` draws no mesh that is out of view |
| Allocations | the check asks for at most 2 in each turn (the model box and the reports list of the check host). With curtains, a turn of one step allocates 3 times, so the check fails with WebGPU; without WebGPU it passes |
| Warm-up | 240 steps, and with WebGPU until the effects world runs on the GPU and the curtains are loaded (its load task can end later; its first turn fills it, about 75 allocations once) |
| Command list | it stays in its place (the example gives it 64 KB at the start of the worlds) |
| Page errors | none |
