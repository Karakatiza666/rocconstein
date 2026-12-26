# Mutants of the copy check (T8 of the perf-010 review): each edit puts a copy of game state
# into a turn, and tests/copies/run.sh must fail on it with a FAIL line of compare.py (not a
# build error). An entry is (name, file, old, new); old must occur exactly once in the file.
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
        "every step of a frame by the recursion of steps_from (P21: steps past 4)",
        "packages/core/Game.roc",
        "\t\t\t(w2, s2) = fixed_step(spec, w1, s1, { dt: at.dt, tick: at.done + 1, input: at.first }, hooks)\n\t\t\tstep_2(spec, w2, s2, hooks, at)",
        "\t\t\t(w2, s2) = fixed_step(spec, w1, s1, { dt: at.dt, tick: at.done + 1, input: at.first }, hooks)\n\t\t\tsteps_from(spec, w2, s2, hooks, at, 1)",
    ),
    (
        "Inline.take reads the result bytes after the clear of its writer",
        "packages/phys-cpu/Inline.roc",
        "({ world, out: out.clear(), arrivals: arrivals.clear() }, acc2)",
        "cleared = out.clear()\n\t\t({ world, out: cleared, arrivals: if (src.u32_at(0) == 0xFFFF_FFFF) arrivals else arrivals.clear() }, acc2)",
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
    for name, file, old, new in todo:
        with tempfile.TemporaryDirectory() as tmp:
            work = os.path.join(tmp, "repo")
            shutil.copytree(root, work, ignore=shutil.ignore_patterns(".git", ".tmp", "tools", "targets"))
            path = os.path.join(work, file)
            text = open(path).read()
            if text.count(old) != 1:
                print(f"NOT APPLIED {name} | old text found {text.count(old)} times in {file}", flush=True)
                bad += 1
                continue
            open(path, "w").write(text.replace(old, new, 1))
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
