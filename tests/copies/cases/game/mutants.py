# Mutants of the copy check for the cases of `game` (tests/copies/mutants.py).
# Two forms that comments name as copies do not copy here on nightly-2026-12-16 (an `if` as
# the argument of a turn, `kept` in the Err arm of CpuWorld keep_batch): they are no mutants.
MUTANTS = [
    (
        "the store from before the step is read after it (kept in the turn)",
        "tests/copies/cases/game/app.roc",
        ".batch(g.user.rocks, alpha, limit)",
        ".batch(game.user.rocks, alpha, limit)",
    ),
    (
        "a branch of react gives back its input (the comment of examples/rocks react)",
        "tests/copies/cases/game/app.roc",
        "\tif w1.rocks.len() > 0 {\n\t\tw1\n",
        "\tw1b = if (c.tick % 2 == 0) Game.spawn(w1, shots_lens, shot_of(0, 0.01)) else w1\n\tif w1b.rocks.len() > 0 {\n\t\tw1b\n",
    ),
    (
        "the spawns of a wave in a `while` over a `var` of the world",
        "tests/copies/cases/game/app.roc",
        "spawn_rocks = |w, i|\n\tif i < w.wave_size {\n\t\twave = w.wave\n\t\tspawn_rocks(Game.spawn(w, rocks_lens, rock_of(wave, i)), i + 1)\n\t} else {\n\t\tw\n\t}\n",
        "spawn_rocks = |w, i| {\n\tvar $w = w\n\tvar $i = i\n\twhile $i < w.wave_size {\n\t\t$w = Game.spawn($w, rocks_lens, rock_of(w.wave, $i))\n\t\t$i = $i + 1\n\t}\n\t$w\n}\n",
    ),
    (
        "Loop carries the physics functions in the state of the steps (P21: steps past the first copy)",
        "packages/game/Loop.roc",
        [
            (
                '\t\t# The hooks capture `physics` and `mail`; the state of the steps holds lists only. A record\n\t\t# of functions in it made each step after the first copy the worlds (P21).\n\t\textra = { draw: draw.begin(size), contacts, effects }\n\t\thooks = {\n\t\t\tready: |w, x| ready(physics, w, x),\n\t\t\tbefore: |w, x, ctx| before(physics, w, x, ctx),\n\t\t\tafter: |w, x, ctx| after(physics, mail, w, x, ctx),\n\t\t}\n\t\t(next, after_steps) = Game.step_with(spec, turned, { now_ns, first, later }, extra, hooks)\n\t\t{ draw: drawn, contacts: c, effects: e } = after_steps\n',
                '\t\textra = { physics, mail, draw: draw.begin(size), contacts, effects }\n\t\t(next, after_steps) = Game.step_with(spec, turned, { now_ns, first, later }, extra, { ready, before, after })\n\t\t{ physics: _, mail: _, draw: drawn, contacts: c, effects: e } = after_steps\n',
            ),
            (
                '# What the steps of a turn carry from hook to hook.\nExtra : {\n\tdraw : Draw,\n\tcontacts : List(Phys.Event),\n\teffects : List(Phys.Event),\n}\n\nready : Loop.Physics(w, i, m), w, Extra -> (w, Extra, Bool)\nready = |physics, w, x| {\n\t(w2, go) = (physics.ready)(w)\n\t(w2, x, go)\n}\n\n# The gate, then `react_contacts` for each event.\nbefore : Loop.Physics(w, i, m), w, Extra, Game.Ctx(i) -> (w, Extra)\nbefore = |physics, w, x, ctx| {\n\t{ draw, contacts, effects } = x\n\t(w2, found) = (physics.gate)(w, contacts.clear())\n\tw3 = react_all(w2, physics.react_contacts, ctx, found, 0)\n\t(w3, { draw, contacts: found, effects })\n}\n\n# Mirrors, the seals and the cosmetic worlds, then `react_fx` for each of their events.\nafter : Loop.Physics(w, i, m), m, w, Extra, Game.Ctx(i) -> (w, Extra)\nafter = |physics, mail, w, x, ctx| {\n\t{ draw, contacts, effects } = x\n\t(w2, drawn, found) = (physics.seal)(w, draw, mail, effects.clear())\n\tw3 = react_all(w2, physics.react_fx, ctx, found, 0)\n\t(w3, { draw: drawn, contacts, effects: found })\n}\n\n',
                '# What the hooks of a turn carry.\nExtra(w, i, m) : {\n\tphysics : Loop.Physics(w, i, m),\n\tmail : m,\n\tdraw : Draw,\n\tcontacts : List(Phys.Event),\n\teffects : List(Phys.Event),\n}\n\nready : w, Extra(w, i, m) -> (w, Extra(w, i, m), Bool)\nready = |w, x| {\n\t(w2, go) = (x.physics.ready)(w)\n\t(w2, x, go)\n}\n\n# The gate, then `react_contacts` for each event.\nbefore : w, Extra(w, i, m), Game.Ctx(i) -> (w, Extra(w, i, m))\nbefore = |w, x, ctx| {\n\t{ physics, mail, draw, contacts, effects } = x\n\t(w2, found) = (physics.gate)(w, contacts.clear())\n\tw3 = react_all(w2, physics.react_contacts, ctx, found, 0)\n\t(w3, { physics, mail, draw, contacts: found, effects })\n}\n\n# Mirrors, the seals and the cosmetic worlds, then `react_fx` for each of their events.\nafter : w, Extra(w, i, m), Game.Ctx(i) -> (w, Extra(w, i, m))\nafter = |w, x, ctx| {\n\t{ physics, mail, draw, contacts, effects } = x\n\t(w2, drawn, found) = (physics.seal)(w, draw, mail, effects.clear())\n\tw3 = react_all(w2, physics.react_fx, ctx, found, 0)\n\t(w3, { physics, mail, draw: drawn, contacts, effects: found })\n}\n\n',
            ),
        ],
    ),
    (
        "Inline.take reads the result bytes after the clear of its writer",
        "packages/phys-cpu/Inline.roc",
        "({ world, out: out.clear(), arrivals: arrivals.clear() }, acc2)",
        "cleared = out.clear()\n\t\t({ world, out: cleared, arrivals: if (src.u32_at(0) == 0xFFFF_FFFF) arrivals else arrivals.clear() }, acc2)",
    ),
    (
        "Bodies.remove tests the whole value first, so each removal copies the lists",
        "packages/phys/Bodies.roc",
        '\tremove = |bodies, body, step| {\n\t\t{ slots, ring, head, count, used, delay } = bodies\n\t\tslot = body.slot().to_u64()\n\t\tmatch slots.get(slot) {\n\t\t\tOk(e) =>\n\t\t\t\tif slot < used and e.gen == body.gen() and e.died == 0 {\n\t\t\t\t\tslots2 = slots.set(slot, { ..e, died: step }) ?? []\n\t\t\t\t\tring2 = ring.set((head + count) % slots2.len(), body.slot()) ?? []\n\t\t\t\t\t({ slots: slots2, ring: ring2, head, count: count + 1, used, delay }, True)\n\t\t\t\t} else {\n\t\t\t\t\t({ slots, ring, head, count, used, delay }, False)\n\t\t\t\t}\n\t\t\tErr(_) => ({ slots, ring, head, count, used, delay }, False)\n\t\t}\n\t}\n',
        '\tremove = |bodies, body, step|\n\t\tif !bodies.live(body) {\n\t\t\t(bodies, False)\n\t\t} else {\n\t\t\t{ slots, ring, head, count, used, delay } = bodies\n\t\t\tslot = body.slot().to_u64()\n\t\t\tmatch slots.get(slot) {\n\t\t\t\tOk(e) => {\n\t\t\t\t\tslots2 = slots.set(slot, { ..e, died: step }) ?? []\n\t\t\t\t\tring2 = ring.set((head + count) % slots2.len(), body.slot()) ?? []\n\t\t\t\t\t({ slots: slots2, ring: ring2, head, count: count + 1, used, delay }, True)\n\t\t\t\t}\n\t\t\t\tErr(_) => ({ slots, ring, head, count, used, delay }, False)\n\t\t\t}\n\t\t}\n',
    ),
]
