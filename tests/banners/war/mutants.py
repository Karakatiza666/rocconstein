#!/usr/bin/env python3
"""The mutants of the war of examples/banners: each changes one place of a copy, and the small
cases of war/trials.roc or war/online.roc must fail. Run tests/banners/war.sh first: it makes .tmp/banners-war-test.
Usage: python3 -I tests/banners/war/mutants.py [--roc PATH] [N...]"""
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
MADE = ROOT / ".tmp/banners-war-test"

# (module, the text in it, the text in its place)
MUTANTS = [
    ("Guns.roc", "{ hits: sum.hits.append({ who: id, harm: s.harm.to_i32_wrap() }), left: sum.left - 1 }", "sum"),
    ("Guns.roc", "Ok(man) if man.side != s.side => all.append", "Ok(man) if man.side == s.side => all.append"),
    ("Guns.roc", "Town.spend(town, turned.side, row.shot_iron, row.shot_coal)", "Town.spend(town, turned.side, 0, 0)"),
    ("Guns.roc", "Ok(id) => {\n\t\t\t(t, g) = Town.harm(town, grid, id, (s.harm * Guns.against_walls).to_i32_wrap())", "Ok(id) => {\n\t\t\t(t, g) = Town.harm(town, grid, id, 0)"),
    ("Guns.roc", "owned.crew < 3 and", "owned.crew < 0 and"),
    ("Guns.roc", "man.side == g.side and man.role != Gunner", "man.side == g.side"),
    ("Guns.roc", "after = if (g.rots == rot) crew_down(field, g, 0) else field", "after = field"),
    ("Guns.roc", "side: 1 - walked.side", "side: walked.side"),
    ("Guns.roc", "row.speed * under * under", "row.speed * under"),
    ("War.roc", "kind = if (r.row == rows.cannon) Cannon", "kind = if (r.row == 999999) Cannon"),
    ("War.roc", "(town1, grid1) = Town.obey(town, grid, side, deed)\n\t\t\theard(", "(town1, grid1) = (town, grid)\n\t\t\theard("),
    ("War.roc", "Ok(Pike)\n\t} else if", "Ok(Musket)\n\t} else if"),
    ("War.roc", "town: Town.drained(town), sight", "town, sight"),
    ("War.roc", "(False, True) => Won(0)", "(False, True) => Won(1)"),
    ("War.roc", "sg.disc(s.side, { x: s.x, z: s.z, r: 34 })", "sg.disc(s.side, { x: s.x, z: s.z, r: 0 })"),
    ("War.roc", "battle.base.tick % 200 == 7", "battle.base.tick % 200 == 77"),
    ("War.roc", "if (p.side == 1) all.update", "if (p.side == 9) all.update"),
    ("War.roc", "if (w.rest.war.thinks) War.think(w) else w", "w"),
    ("World.roc", "< squad_men\n", "<= squad_men\n"),
    ("World.roc", "(d > 900 or s.task != Stand)", "(d > 90000 or s.task != Stand)"),
    ("World.roc", "var $number = side\n", "var $number = 0.U32\n"),
    ("World.roc", "i + 1 >= World.room or (seats.get(base + i) ?? Store.Id.none) == Store.Id.none", "True"),
    ("Rival.roc", "h.kind.to_u64() == m.plan.rows.hall and sight.sees(side, { x: h.x, z: h.z })", "h.kind.to_u64() == m.plan.rows.hall"),
    ("Rival.roc", "k.side != side and sight.sees(side, { x: k.x, z: k.z }) => {", "k.side != side => {"),
    ("Rival.roc", "threatened = knobs.defend and", "threatened = !knobs.defend and"),
    ("Rival.roc", "Gathers => if (own >= (if (late) m.army / 2 else m.army)) Attacks else Gathers", "Gathers => Gathers"),
    ("Rival.roc", "s.whole < 48 and", "s.whole < 0 and"),
    ("Rival.roc", "if !free {", "if True {"),
    ("Rival.roc", "ruled(m, eyes, said)\n\t\t\t} else if", "(m, said)\n\t\t\t} else if"),
    ("War.roc", "{ foes: each - friends,", "{ foes: each - 1.U32.shl_wrap(i.to_u8_wrap()),"),
    ("War.roc", "Won(other) if other == team => found", "Won(other) if other == other => found"),
]

# The same, but the cases of war/online.roc must fail.
ONLINE = [
    ("Online.roc", "if (i != seat and s.plays == Person) War.taken_over(acc, i) else acc", "acc"),
    ("Records.roc", 'Save.part("towns", towns_of, with_towns),', ""),
    ("Online.roc", "Left => g.over(whole, |w| War.taken_over(w, seat))", "Left => g"),
    ("War.roc", "seat.start.to_u64() < room and", "seat.start.to_u64() < 4 and"),
]


def main():
    args = sys.argv[1:]
    roc = str(ROOT / "tools/roc/roc")
    if args[:1] == ["--roc"]:
        roc, args = args[1], args[2:]
    work = ROOT / ".tmp/banners-war-mutant"
    left = 0
    every = [("trials.roc", m) for m in MUTANTS] + [("online.roc", m) for m in ONLINE]
    for n in map(int, args) if args else range(len(every)):
        cases, (module, old, new) = every[n]
        shutil.rmtree(work, ignore_errors=True)
        shutil.copytree(MADE, work, ignore=shutil.ignore_patterns("cases"))
        text = (work / module).read_text()
        if text.count(old) != 1:
            sys.exit(f"mutant {n}: {module} has {text.count(old)} times: {old!r}")
        (work / module).write_text(text.replace(old, new))
        run = subprocess.run([roc, "test", "--no-cache", str(work / cases)], capture_output=True, text=True)
        out = run.stdout + run.stderr
        killed = "✗ fail" in out or "crash" in out.lower()
        if not killed:
            left += 1
        print(f"{'killed' if killed else 'SURVIVED'} {n} {module}: {new.strip()[:90]!r}", flush=True)
        if not killed and "tests passed" not in out:
            print(out[-1500:])
    shutil.rmtree(work, ignore_errors=True)
    print(f"mutants of the war: {left} survived")
    sys.exit(1 if left else 0)


main()
