# herd

A match in lockstep (`packages/lockstep`) for up to 4 players: each one sends 50 to 200 sheep over a meadow. The sheep keep apart, so a small difference between two machines grows fast.

## Start it

A player starts the relay, which also gives the page:

```sh
relay/build.sh .tmp/relay
(cd examples/herd && boink build)
.tmp/relay/relay --site examples/herd/dist
```

It prints the addresses. Open the first one in two windows, make a room in one, and join it in the other. For two machines in one network, add `--lan` (`relay/README.md` says what the browser then asks). `dvui.roc` is the same game as an app for the desktop. Its first argument is the address of the relay, such as `wss://192.168.1.20:8787/relay`.

A left click sends your sheep. The buttons pause the match for all, leave it, or show the replay after it. "Alone" is a match against the computer, at 1 to 3 times the speed.

## The view answers at once

An order runs on all machines about 130 ms after the click in a home network, and later on a longer line. The page shows the time. A player must not wait for that, so the game answers in the view, which no rule reads:

- a mark appears on the ground in the frame of the click, with a sound;
- the own sheep turn their heads to it in the same frame, and walk when the order runs.

The state of this answer is in `World.view` (`flock/Herd.roc`), whose type the rules do not know. The compiler refuses a rule that reads it, so the marks of one player cannot change the match. `Meadow.roc` writes it.

## Files

| File | What it has |
| --- | --- |
| `flock/` | the rules and the world: a package with no picture and no input |
| `Meadow.roc` | the `Kit.Spec`: orders from the mouse, the picture, marks, sounds, and the field `net` |
| `Page.roc`, `Phone.boink` | the lobby, the state of the line, pause, speed and the replay |
| `Words.roc` | what both pages say |
| `app.roc`, `dvui.roc`, `blitz.roc`, `android.roc` | the platforms and their `WebSocket` |

`tests/lockstep` plays whole matches of the rules with lost lines, players who leave, pauses and replays. `tests/herd/run.sh` plays the pages in browsers over the real relay on slow lines.
