# Mutants of the copy check: each edit puts a copy of game state into a turn, and
# tests/copies/run.sh must fail on it with a FAIL line of compare.py (not a build error).
# cases/PACKAGE/mutants.py defines MUTANTS for the cases of its package. An entry is
# (name, file, old, new), or (name, file, [(old, new), ...]), or (name, [(file, old, new), ...]).
# Each old must occur exactly once in its file when its edit applies.
# Run: python3 -I tests/copies/mutants.py [--roc PATH] [--zig PATH] [--target x64|wasm32] [PACKAGE] [NUMBER...]
# Exits 1 when a mutant survives, does not apply or does not build.
import glob, os, shutil, subprocess, sys, tempfile


def edits_of(entry):
    """The edits of an entry as (file, old, new)."""
    name, *rest = entry
    if len(rest) == 1:
        return name, rest[0]
    if len(rest) == 2:
        return name, [(rest[0], old, new) for old, new in rest[1]]
    return name, [tuple(rest)]


def load(here):
    packages = {}
    for path in sorted(glob.glob(os.path.join(here, "cases", "*", "mutants.py"))):
        ns = {}
        with open(path) as f:
            exec(compile(f.read(), path, "exec"), ns)
        packages[os.path.basename(os.path.dirname(path))] = ns["MUTANTS"]
    return packages


def apply(work, edits):
    """None, or why an edit does not apply."""
    for file, old, new in edits:
        path = os.path.join(work, file)
        with open(path) as f:
            text = f.read()
        if text.count(old) != 1:
            return f"old text found {text.count(old)} times in {file}: {old[:60]!r}"
        with open(path, "w") as f:
            f.write(text.replace(old, new, 1))
    return None


def run(root, env, target, package, edits):
    with tempfile.TemporaryDirectory() as tmp:
        work = os.path.join(tmp, "repo")
        shutil.copytree(root, work, ignore=shutil.ignore_patterns(".git", ".tmp", "tools"))
        why = apply(work, edits)
        if why:
            return "NOT APPLIED", why
        r = subprocess.run([os.path.join(work, "tests/copies/run.sh"), target, package], env=env, capture_output=True, text=True, timeout=590)
    fails = [l for l in r.stdout.splitlines() if l.startswith("FAIL copies") and "does not build" not in l]
    if r.returncode == 0:
        return "SURVIVED", ""
    if fails:
        return "killed", fails[0]
    return "BAD MUTANT", (r.stdout + r.stderr)[-1500:]


def main():
    args = sys.argv[1:]
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.dirname(os.path.dirname(here))
    packages = load(here)
    env = dict(os.environ)
    for key, tool in (("ROC", "tools/roc/roc"), ("ZIG", "tools/zig/zig"), ("NODE", "tools/node/bin/node")):
        path = os.path.join(root, tool)
        if key not in env and os.path.exists(path):
            env[key] = path
    target, only, numbers = "x64", None, []
    while args:
        key = args.pop(0)
        if key == "--roc":
            env["ROC"] = os.path.abspath(args.pop(0))
        elif key == "--zig":
            env["ZIG"] = os.path.abspath(args.pop(0))
        elif key == "--target":
            target = args.pop(0)
        elif key.isdigit():
            numbers.append(int(key))
        elif key in packages:
            only = key
        else:
            sys.exit(f"unknown argument or package {key}; packages: {', '.join(packages)}")
    todo = [(p, m) for p, ms in packages.items() if only in (None, p) for i, m in enumerate(ms) if not numbers or i in numbers]
    bad = 0
    for package, entry in todo:
        name, edits = edits_of(entry)
        verdict, why = run(root, env, target, package, edits)
        bad += verdict != "killed"
        print(f"{verdict:11} {package}: {name}{' | ' + why if why else ''}", flush=True)
    print(f"copy mutants: {len(todo) - bad} of {len(todo)} killed")
    sys.exit(1 if bad or not todo else 0)


main()
