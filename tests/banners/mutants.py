#!/usr/bin/env python3
"""The mutants of the rules of examples/banners: each changes one place of a copy, and the small fights
of match/trials.roc must fail. Run tests/banners/match.sh first: it makes .tmp/banners-match.
Usage: python3 -I tests/banners/mutants.py [--roc PATH] [N...]"""
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MADE = ROOT / ".tmp/banners-match"

# (module, the text in it, the text in its place)
MUTANTS = [
    ("Orders.roc", "Ok(target) if target.side != side =>", "Ok(target) =>"),
    ("Orders.roc", "if (s.side == side and !s.broken) f(s, id) else s", "f(s, id)"),
    ("Orders.roc", "if (v >= 12 and v <= 500) v else", "if (v >= 12) v else"),
    ("Orders.roc", "Ok(s) if s.side == side and !s.broken => all.append({", "Ok(s) => all.append({"),
    ("Orders.roc", "|s| if s.side == side and !s.broken {", "|s| if True {"),
    ("Orders.roc", "goal: at, front: look, hold", "goal: at, front, hold"),
    ("Fight.roc", "(1 - 0.55 * part.min(1))", "1"),
    ("Fight.roc", "0.85 - 0.6 * part.min(1)", "0.85"),
    ("Fight.roc", "and Things.rank_of(s.shape, m.number) == s.rank {", "{"),
    ("Fight.roc", "duty: Loading, until: tick + wait", "duty: Loading, until: tick"),
    ("Fight.roc", "fallen1 = if (m.fled) fallen else", "fallen1 = if (True) fallen else"),
    ("Fight.roc", "all.update(id, |m| { ..m, number })", "all.update(id, |m| m)"),
    ("Fight.roc", "if (m.role == Officer) 0.12 else", "if (m.role == Officer) 0 else"),
    ("Fight.roc", "fear = if (m.fled) 0 else 1.15 / s.whole.to_f32() + leader", "fear = leader"),
    ("Squads.roc", "s.routs < 2 and morale >= 0.5", "morale >= 0.5"),
    ("Squads.roc", "z: if (s.side == 0) 3 else 509", "z: if (s.side == 0) 509 else 3"),
    ("Squads.roc", "k.broken and k.id != id and k.side == s.side", "k.broken and k.side == s.side"),
    ("Squads.roc", "s.reach <= eyes.arms.far and eyes.tick >= s.next", "eyes.tick >= s.next"),
    ("Squads.roc", "s.reach <= eyes.arms.far and eyes.tick >= s.next", "s.reach <= eyes.arms.far"),
    ("Squads.roc", "dx: s.front.x, dz: s.front.z, moves: False, charges: False }, dress_later(out, id))\n\t\t\t\t} else", "moves: False, charges: False }, dress_later(out, id))\n\t\t\t\t} else"),
    ("Squads.roc", "$men = $men.update(id, |m| { ..m, number })", "{}"),
    ("World.roc", "order: if (s.broken) n.order else n.order + s.men", "order: n.order + s.men"),
    ("World.roc", "sum.order * 10 >= sum.all", "sum.order * 10 >= 0 * sum.all"),
    ("Battle.roc", "shots.fold(g, |g1, shot| g1.cue(0, Shot(shot)))", "if (shots.len() > 9999) g.cue(0, Rallied({ x: 0, y: 0, z: 0 })) else g"),
    ("Tactics.roc", "(w.base.tick + i.to_u32_wrap() // 2 * 7) %", "(w.base.tick + i.to_u32_wrap() * 7) %"),
    ("Squads.roc", "(eyes.tick + s0.number // 2) % look_every", "(eyes.tick + s0.number) % look_every"),
]


def main():
    args = sys.argv[1:]
    roc = str(ROOT / "tools/roc/roc")
    if args[:1] == ["--roc"]:
        roc, args = args[1], args[2:]
    work = ROOT / ".tmp/banners-mutant"
    left = 0
    for n in map(int, args) if args else range(len(MUTANTS)):
        module, old, new = MUTANTS[n]
        shutil.rmtree(work, ignore_errors=True)
        shutil.copytree(MADE, work)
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
    print(f"mutants of banners: {left} survived")
    sys.exit(1 if left else 0)


main()
