#!/usr/bin/env python3
# What the author of a `.rocl` file sees for a wrong area: examples/depot is built with one
# thing broken at a time, and the error must name the line of the area in `Depot.rocl`. Run by
# tests/areas/run.sh: python3 -I rocl.py <boink> <roc>
import os, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
MUD = "Areas.outline(Zone.Mud, [(6, 30), (15, 27), (19, 36), (9, 41)])"
CASES = [
    ("a crossing outline", "Areas.outline(Zone.Mud, [(6, 30), (19, 36), (15, 27), (9, 41)])", ["Depot.rocl:{line}:2", "line {line}: the outline crosses itself"]),
    ("an unknown kind", MUD.replace("Zone.Mud", "Zone.Lava"), ["Depot.rocl:{line}:16", "Lava"]),
]

boink, roc = sys.argv[1:3]
failed = 0
for name, wrong, wanted in CASES:
    with tempfile.TemporaryDirectory(dir=os.path.join(ROOT, "examples")) as work:
        for file in ("app.roc", "Build.roc", "Depot.rocl", "Walk.roc", "Zone.roc"):
            shutil.copy(os.path.join(ROOT, "examples/depot", file), work)
        path = os.path.join(work, "Depot.rocl")
        with open(path) as f:
            text = f.read()
        assert text.count(MUD) == 1, "Depot.rocl has no mud outline as written here"
        line = text[: text.index(MUD)].count("\n") + 1
        with open(path, "w") as f:
            f.write(text.replace(MUD, wrong))
        got = subprocess.run([boink, "build", "--roc=" + roc], cwd=work, capture_output=True, text=True, timeout=600)
        out = got.stdout + got.stderr
        missing = [w.format(line=line) for w in wanted if w.format(line=line) not in out]
        if missing:
            failed += 1
            print(f"FAIL rocl: {name}: no {missing} in:\n{out[-2000:]}")
        else:
            print(f"PASS rocl: {name} is reported at Depot.rocl line {line}")
sys.exit(1 if failed else 0)
