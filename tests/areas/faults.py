#!/usr/bin/env python3
# A wrong area in a constant is a compile error that names the line of the area. Each case is a
# program that owns one area with the line 7, as a `.rocl` file does. Run by tests/areas/run.sh:
# python3 -I faults.py <roc>
import os, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CASES = [
    ("Areas.outline(1, [(0, 0), (4, 0)])", "line 7: an outline has at least 3 points"),
    ("Areas.outline(1, [(0, 0), (4, 4), (4, 0), (0, 4)])", "line 7: the outline crosses itself"),
    ("Areas.line(1, 1, [(0, 0)])", "line 7: a line has at least 2 points"),
    ("Areas.line(1, 0, [(0, 0), (4, 4)])", "line 7: the width of a line"),
    ("Areas.circle(1, 4, 4, 0)", "line 7: the radius of a circle"),
    ("Areas.circle(1, 4, 4, 2).round(-1)", "line 7: `round` needs"),
    ("Areas.circle(1, 90, 4, 2)", "line 7: the area is outside of the map"),
    ("Areas.circle(1, 4, 4, 2).named(Ref.of(\"a\")).add([Areas.circle(1, 4, 4, 1).named(Ref.of(\"a\"))])", "the name `a` is used twice"),
]
PROGRAM = """module []

import areas.Areas
import scene.Ref

built : Areas.Built(U64)
built = Areas.new({{ side: 64, below: 0 }}).own(7, {area}).build()

expect built.len() > 0
"""

roc = sys.argv[1]
failed = 0
with tempfile.TemporaryDirectory(dir=os.path.join(ROOT, ".tmp")) as work:
    for area, message in CASES:
        app = 'app [main!] {{ areas: "{p}/areas/main.roc", scene: "{p}/scene/main.roc", pf: platform "{r}/tests/determinism/platform/main.roc", roc: "nightly-2026-12-28-23ebd0a" }}\n'.format(p=os.path.relpath(ROOT + "/packages", work), r=os.path.relpath(ROOT, work))
        body = PROGRAM.format(area=area).replace("module []\n\n", "").replace("expect built.len() > 0\n", "main! : U32 => {}\nmain! = |_| {\n\t_ = built.len()\n}\n")
        path = os.path.join(work, "app.roc")
        with open(path, "w") as f:
            f.write(app + "\n" + body)
        got = subprocess.run([roc, "check", path], capture_output=True, text=True, timeout=300)
        text = got.stdout + got.stderr
        if message in " ".join(text.split()) or message in text:
            print(f"PASS faults: {message}")
        else:
            failed += 1
            print(f"FAIL faults: {area}: no `{message}` in:\n{text[:1500]}")
sys.exit(1 if failed else 0)
