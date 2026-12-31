#!/usr/bin/env python3
"""Each mutant breaks one rule of the flocks, and judge.mjs must refuse its run.

    python3 -I tests/drove/mutants.py [--roc PATH] [--node PATH] [--only NAME]
"""
import argparse
import os
import pathlib
import shutil
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parents[2]
CROSS, THUNDER, SLIDE_UNHEARD, CHANGE = 1, 201, 310, 605

# name, text of Drove.roc, its replacement, the run that must fail, and the limit that it breaks
MUTANTS = [
    ("nobody squeezes", "b.waits + dt >= 0.9", "b.waits + dt >= 1.0e9", CROSS, "the longest stand"),
    ("some stop for no reason", "speed = if (fear > 0) run_speed * pace", "speed = if (b.number % 100 == 0) 0 else if (fear > 0) run_speed * pace", CROSS, "beside free ground"),
    ("no lanes in the pass", ".max(0).min(1) * 1.5", ".max(0).min(1) * 0", CROSS, "stood|stand|home"),
    ("nobody keeps apart", "yields.min(0.16) / hard * 0.2", "0", CROSS, "closer than 0.45"),
    ("the push is too strong", "yields.min(0.16) / hard * 0.2", "yields.min(0.9) / hard * 1.4", CROSS, "straight back"),
    ("no fear", "fear = if (is_scared) scare.fear", "fear = if (is_scared) 0", THUNDER, "flee at once"),
    ("rocks bury", "next = if in_wall {", "next = if in_wall and tick == 0 {", SLIDE_UNHEARD, "in a wall"),
    ("those at rest make nobody rest", "(from_goal < fill * 1.15 + flock.radius * 0.7 and front.rest >= rest_count)", "False", CHANGE, "closer than 0.7"),
]


def main() -> int:
    options = argparse.ArgumentParser()
    options.add_argument("--roc", default=str(root / "tools/roc/roc"))
    options.add_argument("--node", default="node")
    options.add_argument("--only")
    chosen = options.parse_args()
    tree = root / ".tmp/drove-mutant"
    shutil.rmtree(tree, ignore_errors=True)
    (tree / "examples/drove").mkdir(parents=True)
    (tree / "tests").mkdir()
    os.symlink(root / "packages", tree / "packages")
    os.symlink(root / "tests/determinism", tree / "tests/determinism")
    shutil.copytree(root / "examples/drove/flocks", tree / "examples/drove/flocks")
    shutil.copytree(root / "tests/drove", tree / "tests/drove")
    source = tree / "examples/drove/flocks/Drove.roc"
    whole = source.read_text()
    failed = 0
    for name, old, new, argument, limits in MUTANTS:
        if chosen.only and chosen.only != name:
            continue
        if whole.count(old) != 1:
            print(f"FAIL mutant {name}: its text is {whole.count(old)} times in Drove.roc")
            failed += 1
            continue
        source.write_text(whole.replace(old, new))
        program = tree / "drove-x64"
        program.unlink(missing_ok=True)
        built = subprocess.run([chosen.roc, "build", "-j1", "--opt=speed", "--target=x64musl", f"--output={program}", str(tree / "tests/drove/app.roc")], capture_output=True, text=True)
        if not program.exists():
            print(f"FAIL mutant {name}: it does not build\n{built.stdout[-2000:]}")
            failed += 1
            continue
        run = subprocess.run([chosen.node, str(root / "tests/drove/judge.mjs"), str(program), "1", str(argument)], capture_output=True, text=True)
        killed = run.returncode == 1 and any(limit in run.stdout for limit in limits.split("|"))
        print(f"{'PASS' if killed else 'FAIL'} mutant {name}: {run.stdout.strip()} {run.stderr.strip()[-300:]}", flush=True)
        failed += not killed
    source.write_text(whole)
    return 1 if failed else 0


sys.exit(main())
