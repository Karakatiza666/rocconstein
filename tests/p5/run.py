# The engine token of draw (doc 3 rule P5) across a package boundary: a user package that
# calls an engine method of `Pen` must fail `roc check`, with the expected error; a package that
# only draws must pass. Run: python3 -I tests/p5/run.py [--roc PATH]. Exits 1 on a wrong result.
import os, re, subprocess, sys

root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
args = sys.argv[1:]
roc = os.path.abspath(args[1]) if args[:1] == ["--roc"] else os.path.join(root, "tools/roc/roc")
cases = [
    ("key", "package module is private"),
    ("forge", "type mismatch"),
    ("ok", None),
]
bad = 0
for name, want in cases:
    out = subprocess.run([roc, "check", "--specialize=yes", f"tests/p5/{name}/main.roc"], cwd=root, capture_output=True, text=True, timeout=300)
    text = out.stdout + out.stderr
    if want is None:
        # Each `type shadowed` warning is for a package type with the name of its module.
        found = re.search(r"0 errors and (\d+) warning", text)
        ok = "No errors" in text or bool(found) and int(found[1]) == text.count("\u25cf type shadowed")
    else:
        ok = out.returncode != 0 and want in text
    bad += not ok
    print(f"{'PASS' if ok else 'FAIL'} {name}: {'checks' if want is None else 'refused with ' + repr(want)}")
    if not ok:
        print(text[-1500:])
sys.exit(1 if bad else 0)
