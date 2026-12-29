#!/usr/bin/env python3
"""naga on the WGSL that a game compiles: each module that tests/shaders/Shaders.roc prints.
A committed .wgsl file whose code is in no such module fails the check by name.
Usage: python3 -I tests/shaders/run.py [--roc PATH] [--naga PATH]"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / ".tmp" / "shaders"


def code(text):
    """The lines of code: packages drop comments (`Gfx.wgsl`) from some files and not from others."""
    lines = (line.split("//", 1)[0].rstrip() for line in text.split("\n"))
    return "\n" + "".join(line + "\n" for line in lines if line)


def modules(roc):
    """The printed modules, {source: first name}."""
    run = subprocess.run([ROOT / "scripts/roc-ok.sh", roc, "test", "--no-cache", "tests/shaders/main.roc"], cwd=ROOT, capture_output=True, text=True, timeout=900)
    out = run.stdout + run.stderr
    # A module that does not compile or an `expect` that crashes must not pass as fewer shaders.
    if run.returncode != 0:
        sys.exit("\n".join(x for x in out.split("\n") if "SHADER " not in x)[-4000:] + f"\nshaders: roc test failed ({run.returncode})")
    found = {}
    for match in re.finditer(r'"SHADER ([^|"]+)\|((?:[^"\\]|\\.)*)"', out):
        # Undo the quoting of `dbg`, then the line breaks of `line`.
        text = re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m[1], m[1]), match[2])
        found.setdefault(text.replace("\\n", "\n"), match[1])
    if not found:
        sys.exit("shaders: roc test printed no module")
    return found


def main():
    args = argparse.ArgumentParser()
    args.add_argument("--roc", default=str(ROOT / "tools/roc/roc"))
    args.add_argument("--naga", default="naga")
    a = args.parse_args()
    files = subprocess.run(["git", "ls-files", "*.wgsl"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.split()
    found = modules(str(Path(a.roc).resolve()))
    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.iterdir():
        old.unlink()
    failed = 0
    checked = [code(source) for source in found]
    for name in files:
        part = code((ROOT / name).read_text())
        if not any(part in module for module in checked):
            print(f"shaders: {name} is in no checked module (add its pipeline to tests/shaders/Shaders.roc)", file=sys.stderr)
            failed += 1
    for source, name in found.items():
        path = OUT / f"{name}.wgsl"
        path.write_text(source)
        run = subprocess.run([a.naga, str(path), str(path.with_suffix(".spv"))], capture_output=True, text=True)
        if run.returncode != 0:
            print(f"shaders: naga refuses {path.relative_to(ROOT)}\n{run.stdout}{run.stderr}", file=sys.stderr)
            failed += 1
    print(f"shaders: {len(files)} files, {len(found)} modules, {failed} failures")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
