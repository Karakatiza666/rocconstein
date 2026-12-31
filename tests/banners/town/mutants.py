#!/usr/bin/env python3
"""The mutants of the town of examples/banners: each changes one place of a copy, and the small
cases of trials.roc must fail. Run tests/banners/town.sh first: it makes .tmp/banners-town.
Usage: python3 -I tests/banners/town/mutants.py [--roc PATH] [N...]"""
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
MADE = ROOT / ".tmp/banners-town"

# (module, the text in it, the text in its place)
MUTANTS = [
    ("Town.roc", "if town.houses.len() >= Town.max_houses or !affords(town.stock, side, row.cost)", "if town.houses.len() >= Town.max_houses"),
    ("Town.roc", "or !free(grid, Town.footprint(x, z, half))", ""),
    ("Town.roc", "Ok(r) if r.what == IsHouse and mine.stats.can(kind) => r", "Ok(r) if r.what == IsHouse => r"),
    ("Town.roc", "Err(_) => return (town, grid)\n\t\t\t}\n\t\t} else {", "Err(_) => 0\n\t\t\t}\n\t\t} else {"),
    ("Town.roc", "(use_house(next, side, who, id), grid.stamp(Town.footprint(x, z, half), Wall))", "(use_house(next, side, who, id), grid)"),
    ("Town.roc", "Ok(site) if (site.what == 1 or site.what == 2) and site.left > 0 =>", "Ok(site) if site.left > 0 =>"),
    ("Town.roc", "if mine.people < mine.room and", "if"),
    ("Town.roc", "stock: paid(owned, h.side, row.cost)", "stock: owned"),
    ("Town.roc", "left = if (h.left == Deed.endless) h.left else h.left - 1", "left = h.left"),
    ("Town.roc", "} else if h.paid + Town.period < row.ticks {", "} else if h.paid + Town.period < 1 {"),
    ("Town.roc", "taught = town.houses.fold(False,", "taught = False and town.houses.fold(False,"),
    ("Town.roc", "got = (amount.to_u64() * from.to_u64() * 9 // (to.to_u64() * 10))", "got = (amount.to_u64() * from.to_u64() // to.to_u64())"),
    ("Town.roc", "(Ok(from), Ok(to)) if trades and", "(Ok(from), Ok(to)) if"),
    ("Town.roc", "moved = (amount / 100).min(50)", "moved = 0"),
    ("Town.roc", "if around.tick % 100 < Town.period and $sides.any(|s| s.hungry)", "if around.tick % 100 < Town.period and False"),
    ("Town.roc", "due = owed / 240", "due = owed / 120"),
    ("Town.roc", "if !at(others) or at(own) {", "if !at(others) {"),
    ("Town.roc", "Ok(side) if p.held + Town.period >= Town.capture_ticks", "Ok(side) if p.held + Town.period >= 0"),
    ("Town.roc", "grid.stamp(footprint(h.x, h.z, h.half), Land)", "grid"),
    ("Town.roc", "Ok(p) if p.side == side => all.update", "Ok(_) => all.update"),
    ("Town.roc", "all.set(n.to_u64(), { ..site, left: if (site.left > Work.load) site.left - Work.load else 0 }) ?? []", "all"),
    ("Town.roc", "stats: mine.stats.finish(h.kind.to_u64()) }) ?? []", "stats: mine.stats }) ?? []"),
    ("Work.roc", "carry = Work.load * (100 + (around.yields.get((p.side * 6 + what).to_u64()) ?? 0)) // 100", "carry = 0"),
    ("Work.roc", "Ok(site) if site.left > 0 => (brought(p, key, site.what, around), flows, { ..done, taken: done.taken.append(n) })", "Ok(site) if site.left > 0 => (brought(p, key, site.what, around), flows, done)"),
    ("Work.roc", "dug = { ..p, until: around.tick + dig_time(p.side, around.yields) }", "dug = p"),
    ("Work.roc", "if around.tick < p.until {\n\t\t\t\t(p, flows, done)\n\t\t\t} else {\n\t\t\t\tmatch around.sites", "if False {\n\t\t\t\t(p, flows, done)\n\t\t\t} else {\n\t\t\t\tmatch around.sites"),
    ("Work.roc", "Ok(spot) if spot.side == p.side and !spot.done => (p, flows, { ..done, raised: done.raised.append(house) })", "Ok(spot) if spot.side == p.side and !spot.done => (p, flows, done)"),
    ("Work.roc", "doorstep = |half| half + Land.cell / 2 + 0.6", "doorstep = |half| half"),
    ("Work.roc", "led = far or !around.grid.open(at, p.to)", "led = far"),
]


def main():
    args = sys.argv[1:]
    roc = str(ROOT / "tools/roc/roc")
    if args[:1] == ["--roc"]:
        roc, args = args[1], args[2:]
    work = ROOT / ".tmp/banners-town-mutant"
    left = 0
    for n in map(int, args) if args else range(len(MUTANTS)):
        module, old, new = MUTANTS[n]
        shutil.rmtree(work, ignore_errors=True)
        shutil.copytree(MADE, work, ignore=shutil.ignore_patterns("cases", "rocl"))
        text = (work / module).read_text()
        if text.count(old) != 1:
            sys.exit(f"mutant {n}: {module} has {text.count(old)} times: {old}")
        (work / module).write_text(text.replace(old, new))
        run = subprocess.run([roc, "test", "--no-cache", str(work / "trials.roc")], capture_output=True, text=True)
        out = run.stdout + run.stderr
        killed = "✗ fail" in out or "crash" in out.lower()
        if not killed:
            left += 1
        print(f"{'killed' if killed else 'SURVIVED'} {n} {module}: {new.strip()[:90]}", flush=True)
        if not killed and "tests passed" not in out:
            print(out[-1500:])
    shutil.rmtree(work, ignore_errors=True)
    print(f"mutants of the town of banners: {left} survived")
    sys.exit(1 if left else 0)


main()
