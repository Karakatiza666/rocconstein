# Mutants of the copy check (T8 of the perf-010 review): each edit puts a copy of game state
# into a turn, and tests/copies/run.sh must fail on it with a FAIL line of compare.py (not a
# build error). An entry is (name, file, old, new) or (name, file, [(old, new), ...]); each old
# must occur exactly once in the file when its edit applies.
# Run: python3 -I tests/copies/mutants.py [--roc PATH] [--zig PATH] [--target x64|wasm32] [NAME...]
# Exits 1 when a mutant survives, does not apply or does not build.
# Two forms that comments name as copies do not copy here on nightly-2026-12-16 (an `if` as
# the argument of a turn, `kept` in the Err arm of CpuWorld keep_batch): they are no mutants.
import os, shutil, subprocess, sys, tempfile

MUTANTS = [
    (
        "the store from before the step is read after it (kept in the turn)",
        "tests/copies/app.roc",
        ".batch(g.user.rocks, alpha, limit)",
        ".batch(game.user.rocks, alpha, limit)",
    ),
    (
        "a branch of react gives back its input (the comment of examples/rocks react)",
        "tests/copies/app.roc",
        "\tif w1.rocks.len() > 0 {\n\t\tw1\n",
        "\tw1b = if (c.tick % 2 == 0) Game.spawn(w1, shots_lens, shot_of(0, 0.01)) else w1\n\tif w1b.rocks.len() > 0 {\n\t\tw1b\n",
    ),
    (
        "the spawns of a wave in a `while` over a `var` of the world",
        "tests/copies/app.roc",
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


def main():
    args = sys.argv[1:]
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    env = dict(os.environ)
    target, only = "x64", []
    while args:
        key = args.pop(0)
        if key == "--roc":
            env["ROC"] = os.path.abspath(args.pop(0))
        elif key == "--zig":
            env["ZIG"] = os.path.abspath(args.pop(0))
        elif key == "--target":
            target = args.pop(0)
        elif key.startswith("--"):
            sys.exit(f"unknown argument {key}")
        else:
            only.append(key)
    bad = 0
    todo = [m for i, m in enumerate(MUTANTS) if not only or str(i) in only]
    for name, file, *edit in todo:
        edits = edit[0] if len(edit) == 1 else [tuple(edit)]
        with tempfile.TemporaryDirectory() as tmp:
            work = os.path.join(tmp, "repo")
            shutil.copytree(root, work, ignore=shutil.ignore_patterns(".git", ".tmp", "tools", "targets"))
            path = os.path.join(work, file)
            text = open(path).read()
            missing = [old for old, _ in edits if text.count(old) != 1]
            if missing:
                print(f"NOT APPLIED {name} | old text found {text.count(missing[0])} times in {file}: {missing[0][:60]!r}", flush=True)
                bad += 1
                continue
            for old, new in edits:
                text = text.replace(old, new, 1)
            open(path, "w").write(text)
            r = subprocess.run([os.path.join(work, "tests/copies/run.sh"), target], env=env, capture_output=True, text=True, timeout=590)
            out = r.stdout + r.stderr
            fails = [l for l in r.stdout.splitlines() if l.startswith("FAIL copies")]
            if r.returncode != 0 and fails:
                verdict = "killed"
            elif r.returncode != 0:
                verdict = "BAD MUTANT"
                bad += 1
            else:
                verdict = "SURVIVED"
                bad += 1
            why = fails[0] if fails else out[-1500:] if verdict == "BAD MUTANT" else ""
            print(f"{verdict:11} {name}{' | ' + why if why else ''}", flush=True)
    print(f"copy mutants: {len(todo) - bad} of {len(todo)} killed")
    sys.exit(1 if bad or not todo else 0)


main()
