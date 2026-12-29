# pile

Balls drop into a box and pile up. The game runs on `Kit` and shows the physics phases of `game`:
`Loop` (the gameplay and the cosmetic world), `Bodies` (entities with bodies) and `Mirror`
(proxies).

| World | Backend | Holds |
| --- | --- | --- |
| gameplay | `Port`: a Web Worker | the room and at most 40 balls; a new ball takes the place of the oldest |
| cosmetic | `Inline` | 12 chips, pushed by mirrors of the balls |

The line under the picture has a hash of all that the game read from the gameplay world (views, hashes,
events, poses) up to the last full second, and counts lost results, contacts, sparks (cosmetic
contacts), holds and late steps of the Worker world, and mirrors. The hash is the same when the
gameplay world runs on the main thread: the check builds that game too and compares each second.

Check (needs a roc-boink checkout at the commit in `.roc-boink-version`, with its web hosts built):
`tests/pile/run.sh <checkout>`.
