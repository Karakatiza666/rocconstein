# pile

Balls drop into a box and pile up. The game runs on `Kit` and shows the physics phases of `game`:
`Loop` (the gameplay and the cosmetic world), `Bodies` (entities with bodies) and `Mirror`
(proxies).

| World | Backend | Holds |
| --- | --- | --- |
| gameplay | `Port`: a Web Worker | the room and at most 40 balls; a new ball takes the place of the oldest |
| reference | `Inline`: the main thread | the same script; each step compares view, hash, events and poses |
| cosmetic | `Inline` | 12 chips, pushed by mirrors of the balls |

The line under the picture counts the compared and the different steps, lost results, contacts,
sparks (cosmetic contacts), holds and late steps of the Worker world, and mirrors.

Check (needs a roc-boink checkout at the commit in `.roc-boink-version`, with its web hosts built):
`tests/pile/run.sh <checkout>`.
