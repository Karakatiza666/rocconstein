# debug

What a developer sees and changes in a running game: the counters of a turn, the phase of a step that allocates, numbers of the world, knobs and groups of debug drawing.

| Module | Use |
| --- | --- |
| `Debug` | the panel |
| `Setting` | a number with a name and limits, for a knob of the panel or a setting of a menu |
| `Survey` | the ground under the pointer for the author of a map: its speed, the layer that gives it, the triangles or cells, and a way between two clicks |

## Use

```roc
tools : Debug.Spec(W)
tools = {
    probes: [Debug.entities("rocks", |w| w.rocks), Debug.number("wave", |w| w.wave.to_f32())],
    knobs: [Debug.knob(Setting.new("gravity", 0, 20), gravity)],
    groups: ["colliders"],
}
```

A game on `Kit` of `rocco` writes `debug: Kit.debug(tools, ink)` in its spec, and `Kit` does the rest. In a game with no `Kit`, the model keeps a `Debug.State`, made by `Debug.new(spec)`. In each turn that steps the game:

```roc
# The counters of the turn before, from the frame input
facts = i.reports.fold(
    { gap_ns: i.gap_ns, stats: NoStats },
    |f, r| match r {
        FrameStats(s) => { ..f, stats: Stats({ allocs: s.allocs, bytes: s.bytes, largest: s.largest, cpu_ns: s.cpu_ns }) }
        _ => f
    },
)
(debug, game) = Debug.turn(model.debug, model.game, facts)
# .. Game.step(spec, game, ..)
# In the drawing, with `ink` of a book that has `Book.tiny`
s2 = Draw.paint(s1, art, Screen, { lines: Debug.lines(debug, tools, game), ink }, Debug.paint)
```

The game binds its own keys or buttons to these calls:

| Call | Effect |
| --- | --- |
| `toggle(debug, game)` | open or close the panel |
| `profile(debug, rounds, after)` | measure `rounds` steps, then set the mode `after` |
| `select(debug, tools, 1)`, `nudge(debug, tools, game, 1)` | choose a knob and change it by steps of its setting |
| `set(tools, game, name, value)` | set a knob by its name |
| `show_entity(debug, probe, index)` | the text of one entity |
| `toggle_group(debug, i)`, `shows(debug, i)` | debug drawing that the game does with `Gizmo` |

Pause, one step and slow motion are `Game.set_mode`.

## The ground under the pointer

`Survey` asks the game for the facts, so it works with `navmesh`, `navgrid` or an own grid. The game keeps a `Survey`, calls `look` once in a frame (in `view` of `Kit`) and `paint` in the picture. Both go behind `DevMode.only` of `devmode`, so a release build has no byte of them. The game of `tests/live/field` in Boink shows all of it.

| Color of a triangle | Speed |
| --- | --- |
| red | 0 % |
| yellow | below 100 % |
| green | 100 % |
| blue | above 100 % |

## The phase that allocates

A check host of roc-boink reports the allocations of each turn. It does not count them for a phase. So a profile steps the game one entry of a step in each turn (`Game.Phases(1)`), with a turn that runs nothing before each step. The turn that runs nothing is the base: it holds what the frame allocates without a step, such as the drawing. `worst` names the entry with the largest request above the base, which is what a copy of a store looks like. The panel shows the same as `allocates most: NAME`.

The game runs slowly while it measures: a step takes one turn for each entry and one more. While a profile runs the panel has one constant line, so that it does not change what it measures. A release host reports no counters, and then the panel names nothing.

## Cost

A release game that does not call the package has nothing of it. A closed panel costs one test of a flag in `turn` and in `lines`, with no allocation. A profile allocates nothing of its own. Both are cases of `tests/copies/cases/debug`. An open panel builds its lines, and so allocates, in each turn that draws.

## Limits

| Limit | Value |
| --- | --- |
| Groups of debug drawing | 64 |
| Text | ASCII only, drawn with `Pen.dangerous_str` |
| Knobs | `F32` |
| Profile of a game that is not ready | it waits until a step runs. `toggle` ends it |
| Counts of a profile | those of the whole turn above the base, so code of the frame that runs only in turns with a step counts for every entry |

## Determinism

A knob changes the world, and a profile changes how many steps run in a turn. Neither belongs in a game that must give the same state on every machine or in a replay. A closed panel changes nothing.
