# dots: a 2D game on `Kit`

Rocks fall, the ship shoots them, and a large rock breaks into smaller ones. The example shows how
the parts of a 2D game fit together: sprites and glyphs in one draw, damage numbers, texts in three
languages, sounds, a menu of HTML buttons, the keyboard and a gamepad.

| Action | Keyboard | Gamepad |
| --- | --- | --- |
| Move | arrow keys, or W, A, S and D | D-pad or left stick |
| Shoot | Space | the button that the help line shows, or the right trigger |
| Pause | Escape | Start |
| In the menu | arrow keys and Enter, or the mouse | D-pad, and the button that confirms |

A browser plays sound only after a click or a key. A press on a gamepad does not count.

## The files

| File | What it has |
| --- | --- |
| `app.roc` | the page: the canvas, the menu and the languages |
| `Dots.roc` | the world, the rules, the keys, and what a frame shows |
| `Things.roc` | the entities: ship, shot, rock, spark, damage number, star |
| `Words.roc` | the images, fonts and texts of the book |
| `art/` | the art, made by `art/make.py`. `boink` packs it and writes the module `Art` |
| `www/dots.css` | the style of the page |

## Run it

The game needs a checkout of roc-boink at `.tmp/roc-boink`, as [rocks](../rocks/README.md) explains,
and its adapter: `scripts/rocco-adapter.sh`. Then, in this folder:

```sh
../../.tmp/roc-boink/zig-out/bin/boink dev --roc=../../tools/roc/roc
```

`tests/dots/run.sh` builds the game and plays it in a headless browser.

A checkout has the host with checks, so `boink build` makes a wasm of 778 KB there (307 KB with
gzip). On the released platform the same command makes 686 KB (269 KB with gzip).
