# drove

10,000 sheep in 8 flocks walk over hills to new pastures. The land has a ridge with a narrow pass, a river with a ford and a bridge, a road, a swamp, groves and snow on the heights. A script interrupts the flocks until the player does.

| Item | Content |
| --- | --- |
| `flocks/Drove.roc` | the flocks: one step of all animals, and the deeds that interrupt them. It has no picture and no host |
| `flocks/Land.roc` | the shape of the land, its kinds of ground with their costs, and the places that change |
| `flocks/Script.roc` | the 7 interruptions, and the pastures of each seed |
| `Pasture.roc` | the game on `Kit`: the camera, the keys, the dog and the picture |
| `Fell.roc` | the ground of `terrain` with its colours, made by workers |
| `make/beasts.py` | makes the models and their animations in `art/` |

## Play

| Key | What happens |
| --- | --- |
| Left button | the dog runs where the button is held, and splits a flock |
| Right button | on a flock: choose it. On the ground: send it there |
| 1 | flocks of both sides cross in the pass |
| 2 | a wolf runs through the flocks |
| 3 | thunder: all flee |
| 4 | rocks close the pass, and the same key opens it |
| 5 | the bridge breaks, and the same key repairs it |
| 6 | snow falls on a third of the map, and the same key melts it |
| 7 | all flocks get other goals in one step |
| P | the script plays again |
| W A S D, Q E, wheel | the camera |

The flags of the page are the number of the interruption (0 to 6), the steps to skip, the place of the camera (x and z) and its distance, as in "3 1700 215 255 190".

## How a flock walks

- Way: Each flock has one flow field of `navgrid` to its goal (`Flows`). Swamp, snow and slopes cost more in it, and the same layers slow the animals down. Rocks and the broken bridge are walls of the layer `blocks`. After a change, `Flows` computes the fields again, a limit of cells in each step.
- Lanes: A grid with cells of 4 m has the number, the speed and the wanted direction of the animals in each cell. An animal that sees many come against it keeps to the right, so two flocks go past each other in the pass.
- Queue: An animal is no faster than a dense crowd ahead that goes the same way, and it goes to the side with more room. The front of a flock waits for its end.
- Distance: `push3` of `Near` (package `rb`) keeps the animals apart. One that does not leave its place for 0.9 s takes less room for 4 s and squeezes through.
- Rest: The pasture fills from its middle. An animal that comes to others at rest stays there or goes around them.

Each animal looks at the crowd in each third step, and moves in each step.

## Run it

It needs the same as `examples/rocks` (see its README): the roc-boink checkout at `.tmp/roc-boink` with its tools and its web hosts built.

```sh
.tmp/roc-boink/zig-out/bin/boink dev --roc=tools/roc/roc examples/drove/app.roc
```

## The checks

`tests/drove/run.sh [SEEDS] [JOBS]` runs each interruption with 10,000 animals and no picture, for one seed or more. `tests/drove/judge.mjs` has the limits: how many come home, how often one turns back, how near they come, and how long one stands. An animal in a queue before the bridge or the pass may stand for 5 s. One that has free ground beside it toward its goal may not. It also compares the places on x86_64 with those on wasm32, and counts the lists that a step makes. `MUTANTS=1` breaks one rule at a time, and a check must fail.

`tests/drove/web.sh [checkout]` plays the page in headless Chromium. `GPU=hw` takes the graphics card and prints the times.
