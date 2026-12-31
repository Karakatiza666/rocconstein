# banners

A war of two towns, seen from above, against the computer. You start with a town hall and 18 peasants, build a town, train soldiers and take the town of the enemy. It is the strategy game of [the design](../../docs/design/rts-demo-design.md) on one map and with no network. All names, figures and sounds are our own.

| Program | What it is |
| --- | --- |
| `app.roc` | the war in the browser: `Page.boink` with the panel of `Panel.boink` |
| `dvui.roc` | the war in a window of DVUI: `Window.roc` |
| `battle.roc` | only a battle of 40 squads, for the browser, with no town |
| `android.roc` | the war on a phone, with its menu and a small panel: `Phone.boink` |
| `android_battle.roc` | the battle on a phone, to measure it: `PhoneBattle.boink` |

| Module | Content |
| --- | --- |
| `World`, `Things` | the state of a battle: men, squads, and the start of a match |
| `Order`, `Orders` | what a player can say, as a value, and what it does. The computers (`Rival`, `Tactics`) use the same values |
| `Squads`, `Fight` | the rules: courage, marches and volleys of a squad; aim, harm and blows of a man |
| `Battle` | the phases of a step, 20 in a second. It needs no picture |
| `Tactics` | the computer of a battle with no towns |
| `War`, `Rival`, `Aim` | a battle and the towns in one world, the computer that rules a side there, and the tags of its levels in `Plans.rocl` |
| `View` | the camera, the selection of squads, the orders of the mouse and the fingers, rings, flags and the small map |
| `Mayor` | the selection of peasants, guns and buildings, their orders, and the place of a new building |
| `Battery` | how the guns look: models, balls and shells in the air, smoke and earth, and what the panel says of them |
| `Menu` | what a player chooses before a war: the nation and the level of the computer |
| `Desk` | the panel as plain values. Each platform draws it with its own elements |
| `Village` | how the towns look: buildings, scaffolds, fields, mines, peasants and their loads, fire and ruins |
| `Banners`, `Realm` | the battle and the war as specs of `Kit` |
| `Meadow`, `Soil`, `Powder`, `Voices` | how the land looks, the smoke, and the sounds. `Heath.rocl` has the areas of the ground with their exact edges |
| `*.rocl` | the numbers of the rules, the nations, the shapes, the maps and the keys |

## Play

| Do this | For |
| --- | --- |
| click, double click, drag | select a squad, all of its kind, or those in the box. Shift adds |
| click a peasant or a building, or a box around peasants | select them. The panel shows what they can do, the price and what is missing |
| a building in the panel, then a click on the land | build it there. Green is a free place. Shift places more than one, Escape or a right click stops |
| right click with peasants | on a wood, a stone or a mine: work there. On a field or a building site: farm or build. On open land: walk there |
| Tear down, in the panel of a building | the building falls at once, and nothing comes back |
| right click with squads | go there. Drag it for the way that the squads look. On an enemy: attack |
| click a gun, or a box around guns | select them. One gun shows how near and how far it can fire |
| right click with guns | go there and set up. On an enemy: fire at it. `Fire at` in the panel, then a click: fire at that place |
| Z, C, V, or the panel | a line, a column, a hollow square |
| X, H, or the panel | stop, hold the place |
| 1 to 4, with Ctrl | select a group, or keep one |
| W, A, S, D, the wheel, Q, E | the camera |
| fingers | tap a squad, then the ground or an enemy. Two fingers move the camera |

Muskets fire by rank and need 8 s to load. A shot does less harm from far, and nothing beyond 20 m. Pikes win at close quarters. A squad that loses many men gets uneven ranks, then runs. It can come back once. In `battle.roc` a side loses when less than a tenth of its men are in squads in order. In the war it loses with its last town hall.

The ground sets the pace: a road is quick, and a wood, a shore, a steep slope or a field of bodies is slow. A squad on its way over slow ground has an arrow at its flag, and the text of the selection says why, such as "slow: wood 65 %" (`Going.why`).

With no flags the war opens with its menu. The flags `easy`, `hard` and `watch` (two computers) start one at once. The flags of the battle: `stress` for 10,000 men, `skirmish` for 600, `watch`.

## Run it

It needs the same as `examples/rocks` (see its README): the roc-boink checkout at `.tmp/roc-boink` with its tools and its web hosts built.

```sh
.tmp/roc-boink/zig-out/bin/boink dev --roc=tools/roc/roc -j1 examples/banners/app.roc
```

The other programs have pages of their own platform, and `boink` compiles each `.boink` file in the folder. `scripts/app-tree.py` makes a copy with only the pages that a program imports, and prints its path:

```sh
.tmp/roc-boink/zig-out/bin/boink build --roc=tools/roc/roc --target=arm64glibc $(scripts/app-tree.py examples/banners/android.roc)
```

`python3 -I make/figures.py`, `python3 -I make/buildings.py` and `python3 -I make/sounds.py` write the art.

## The town

`Work.roc` moves the peasants: fields, woods, stones, mines, the carrying to a store and the building. `Town.roc` owns everything else of a side that is not a soldier: cost, buildings, training without end, lessons and eras, room, food and pay, the market and capture. A player changes it with the values of `Deed.roc`, which `Town.obey` checks. A town hands over the soldiers that it trained (`recruits`), and hears how many there are and what they eat.

The game holds the panel as `Desk.Board` and makes a new one at most 5 times in a second. The pages read it with `Realm.board`.

## The computer of a war

`War.roc` puts the battle and the town into one world: what a barracks trains joins a squad, hunger and pay reach the soldiers, and a side that loses its town hall has lost. `Rival.roc` rules a side with the orders of a person and sees what its soldiers, buildings and peasants see. It does one job in a step. `Plans.rocl` holds the three levels: how fast they think, how large the army is with which they set out, when they go back, what they build first.

## The checks

| Script | What it checks |
| --- | --- |
| `tests/banners/run.sh` | the tables and the faults in their files |
| `tests/banners/town.sh` | the town in small cases, a plan from 18 peasants to the second era with equal words on x64 and wasm32, and a step that makes no list; `bench` times a step |
| `tests/banners/match.sh` | small fights, then a whole battle of two computers: it ends, has the same hashes on x64 and wasm32, and a step makes no list |
| `tests/banners/war.sh` | the join and the computer in small cases, a whole match with the same hashes on x64 and wasm32, and a step that makes no list; `matches` plays 80 matches, `bench` times a step |
| `tests/banners/mutants.py` | each changed rule makes a small fight fail |
| `tests/banners/play.sh` | in the browser, the mouse selects squads and gives orders in the battle, and a person plays the war from 18 peasants to the second era and a fight |
