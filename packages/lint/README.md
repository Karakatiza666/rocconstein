# lint

A check of the source for the forms that copy a game's lists in each turn (L1 to L4, L6, L7, L9), and for two forms that give a wrong game with no message (L5, L8). `roc check` accepts them and `roc test` does not show them. It needs Python 3 and no compiler.

```
python3 -I packages/lint/lint.py                 # the folder packages
python3 -I packages/lint/lint.py my-game/        # an app
python3 -I packages/lint/lint.py --self-test
```

A finding names the file, the line, the rule, the cost and the form to write. A comment `# lint: ok, <why>` on that line or on the line above removes it. `expect` blocks are not checked.

[Change lists in place](../../README.md#change-lists-in-place) says how to write a change that copies nothing.

## Rules

| Rule | Form | Cost |
| --- | --- | --- |
| L1 | a `fold` or `for` over a store or list that `read` gave, with the World as the state, that changes any store or list | a copy of a whole list in each step, also when the loop changes another one |
| L2 | a part that `read` gave is still used after that part changes, `over_with` reads the part that it changes, the arguments of a change read it, or `edit` puts it into a second field | the same |
| L3 | in `packages/core` and `packages/game`: `for` over a field of a value other than `spec`, or a `for` loop that changes a store it carries | with `--opt=speed` the next change can copy the list |
| L4 | `concat` onto a list from `clear` or `List.with_capacity` | the result is the other list and the room is lost. A buffer that each turn reuses allocates in every turn, and so does the list it came from |
| L5 | entities with `with_body`, and none of `Bodies.pair`, `Bodies.follow` and `Bodies.drive` | the entities stand still with no message |
| L6 | a method chain that starts with a value, and a later call of the chain reads that value again, such as `s.eye(..).paint(Over, s.alpha(), f)`. `s.alpha()`, `s.size()`, `s.device()` or `s.debugs(..)` after a chain from `s` | the value holds its lists while the chain changes them, and each turn copies them. In a frame of `rocco` these are the buffers of the frame: 34 allocations in place of 1 |
| L7 | `Kit.turn`, `Kit.step` or `Kit.show` of `rocco` with a spec of the top level, in place of `Kit.loop` | the lists of the `Game.Spec` are made again in each turn: 3 allocations (`tests/rocco/kit/bounds.txt` of roc-boink) |
| L8 | `turn` before `at` in a chain on a prefab of the app or package whose definition gives its outer thing a place with `at`, such as `hut(3).turn(Y, 1).at(12, 0, 0)` | a place that the definition gave does not turn with the new place. Write `hut(3).at(12, 0, 0).turn(Y, 1)` |
| L9 | a `match` on two reads of one list, such as `match (cloths.get(0), cloths.get(1))`, in a function that has a `return`. One `match` inside the other is the form to write | the list can stay held to the end of the function, and a later change copies it: the three cloths of `examples/prophunt3d`, 21 allocations a turn. A function with `!` in its name is not reported |

The cases of `tests/copies/cases/lint` hold the forms of L1, L2, L4, L6 and L9 and forms that look like them. `tests/copies/run.sh x64 wasm32 lint` measures that each marked case copies and that no other one does. The self-test checks that the lint reports exactly the marked lines. So a compiler that stops copying a form shows in the copy check, and the rule can go.

These forms are free and are not reported: `read` of a number, a part kept while another part changes, a part last used before the change, and a fold over a read part that only emits, cues or changes numbers.

## Which tool finds which trap

No trap is checked by two tools.

| Trap | Tool |
| --- | --- |
| a function captures a `var` | `roc check`, which refuses it |
| a type parameter that its type does not use, which can crash `--opt=speed` | `tests/roc-hazards.py` |
| the rules L1 to L9 | `lint.py`, which reads the files with the lexer of `roc-hazards.py` |
| a copy that neither text shows | `tests/copies`, and the allocation table of the package `debug` |

## Limits

The check reads text, not types. It finds a form only when the text shows that it costs something, so it misses:

- in L2, a change through a lens that the app or package does not define
- a change in a function that gets the World through a parameter and is not in the app or package
- a buffer that one function clears and another one fills with `concat` while it is empty
- in L6, a read other than `alpha`, `size`, `device`, `debugs`, `read`, `len`, `left` and `stats`, or the value given as it is (`a.append(1).concat(a)`)
- a part with the name of a field that another type declares as a number
- a `for` of the engine over a field that the function first binds to a name (L3 reports `for x in q.items`, not `items = q.items` and then `for x in items`)
- in L8, a prefab with no type annotation, or a thing that a local name holds (`h = hut(3)` and then `h.turn(..).at(..)`)

A lint of systems with the reify compiler (`Lint.system`, later `Lint.gpu`) is Not built yet.
