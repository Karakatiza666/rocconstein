# Mutants that only the random changes of tests/navmesh show, because the expects of the package have few
# shapes: with each edit the words must differ from golden.txt on x64. tests/mutants/packages-navmesh.py has the others.
# An entry is (name, file of packages/navmesh, old, new). old must occur exactly once in the file.
# Run: python3 -I tests/navmesh/mutants.py [--roc PATH] [--zig PATH] [--jobs N] [NUMBER...]
# Exits 1 when a mutant survives, does not apply or does not build.
import os, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

MUTANTS = [
    ("a side keeps the points of a house that went", "Cut.roc", "old.drop_if(|stop| gone.contains(stop.id))", "old"),
    ("a side of the mesh does not run through new points", "Cut.roc", "if (Exact.meets(o.side.a, o.side.b, stop.p)) Sides.insert(r, o.side, stop) else r", "r"),
    ("a wall has corners in it", "Net.roc", "shut = is_wall($words, t) or is_wall($words, other) or", "shut = is_wall($words, t) or"),
    ("wide units pass narrow gaps", "Net.roc", "(radius > 0 and narrow($words, tri_words, points, t, k, radius))", "(radius > 99 and narrow($words, tri_words, points, t, k, radius))"),
    ("the way goes over corners only", "Field.roc", "if (between < now) write(s1, v, between, a, b)", "if (between < 0) write(s1, v, between, a, b)"),
    ("a path cuts corners", "Ways.roc", "Open(o) if space <= 0 or (beside(1) and beside(-1)) => Open(o)", "Open(o) => Open(o)"),
    ("a unit stands still at a place on a side", "Ways.roc", "if depth == 0 or aim.t == start {", "if True {"),
]


def run(root, env, mutant):
    name, file, old, new = mutant
    with tempfile.TemporaryDirectory() as tmp:
        work = os.path.join(tmp, "repo")
        shutil.copytree(root, work, ignore=shutil.ignore_patterns(".git", ".tmp", "tools", "dist", ".boink"))
        path = os.path.join(work, "packages/navmesh", file)
        with open(path) as f:
            text = f.read()
        if text.count(old) != 1:
            return name, "NOT APPLIED", f"old text found {text.count(old)} times in {file}"
        with open(path, "w") as f:
            f.write(text.replace(old, new, 1))
        env = {**env, "SCENE": os.path.join(work, "tests/navmesh")}
        try:
            r = subprocess.run([os.path.join(work, "tests/determinism/run.sh"), "x64"], env=env, capture_output=True, text=True, timeout=900)
        except subprocess.TimeoutExpired:
            return name, "killed", "it does not end"
    out = r.stdout + r.stderr
    if r.returncode == 0:
        return name, "SURVIVED", ""
    # "navmesh:" begins the messages with which the package stops on triangles that cannot be.
    if "DIFFERS" in out or out.lstrip().startswith("navmesh:"):
        return name, "killed", ""
    return name, "BAD MUTANT", out[-1500:]


def main():
    args, env, jobs, numbers = sys.argv[1:], dict(os.environ), 2, []
    while args:
        key = args.pop(0)
        if key in ("--roc", "--zig"):
            env[key[2:].upper()] = os.path.abspath(args.pop(0))
        elif key == "--jobs":
            jobs = int(args.pop(0))
        else:
            numbers.append(int(key))
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    chosen = [m for i, m in enumerate(MUTANTS) if not numbers or i in numbers]
    bad = 0
    with ThreadPoolExecutor(jobs) as pool:
        for name, state, why in pool.map(lambda m: run(root, env, m), chosen):
            print(f"{state:<11} tests/navmesh: {name} {why}", flush=True)
            bad += state != "killed"
    print(f"mutants of tests/navmesh: {len(chosen) - bad} of {len(chosen)} killed")
    sys.exit(1 if bad or not chosen else 0)


main()
