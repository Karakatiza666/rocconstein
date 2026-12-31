#!/usr/bin/env python3
"""The mutants of the tools of a view from above: each changes one line of a copy of packages/ and
the tests of that module must fail. Usage: python3 -I tests/overhead/mutants.py [--roc PATH] [N...]"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GESTURE, OVERHEAD, MARKS, CANVAS, STAGE = "input/Gesture.roc", "game/Overhead.roc", "draw/Marks.roc", "draw/Canvas.roc", "stage/Stage.roc"

# (module, the text in it, the text in its place)
MUTANTS = [
    (GESTURE, "inside and !touched(c)) At(at)", "!touched(c)) At(at)"),
    (GESTURE, "if c.more_word(width_word) != 0 and !flag(c, flags_word, focus_bit) {", "if False {"),
    (GESTURE, "boxed = kind == Box or apart(from, at) > g.tune.slop * unit", "boxed = apart(from, at) > g.tune.slop * unit"),
    (GESTURE, "g.tap_by == by and ", ""),
    (GESTURE, "doublings == 0 or Gesture.pointer(c) == Out", "doublings == 0"),
    (GESTURE, "two_to(doublings.max(-1).min(1))", "two_to(doublings)"),
    (GESTURE, "settled = |c| if (any_down(c)) Wait else Idle", "settled = |_| Idle"),
    (GESTURE, "$down = $down or !(t.ended or t.canceled)", "$down = $down or !t.ended"),
    (GESTURE, 'second = if (one.phase == Boxing) Gone else new_finger(c, Some(one.id))', "second = new_finger(c, Some(one.id))"),
    (GESTURE, "} else if t.age_ms >= g.tune.hold_ms {", "} else if t.age_ms > g.tune.hold_ms {"),
    (GESTURE, "far = apart(one.start, t.at) > g.tune.finger_slop * unit", "far = apart(one.start, t.at) > g.tune.finger_slop"),
    (GESTURE, "event: Pan({ from: one.start, to: t.at })", "event: Pan({ from: one.at, to: t.at })"),
    (GESTURE, "One({ id: rest.id, start: rest.at, at: rest.at, phase: Moving })", "One({ id: rest.id, start: rest.at, at: rest.at, phase: Down })"),
    (GESTURE, "turning = two.turning or twist.abs() > g.tune.turn_slop", "turning = two.turning or twist > g.tune.turn_slop"),
    (GESTURE, "turn: if (two.turning) angle else 0", "turn: angle"),
    (GESTURE, "lined = before > 1 and now > 1", "lined = True"),
    (OVERHEAD, "far: (o.far / input.zoom.max(0.001)).max(o.rules.near).min(o.rules.far)", "far: o.far / input.zoom.max(0.001)"),
    (OVERHEAD, "moved.look_at({ x: moved.x + at.x - origin.x - dir.x * t,", "moved.look_at({ x: moved.x + at.x - origin.x,"),
    (OVERHEAD, "(land - moved.y) * (input.dt * 8).min(1)", "(land - moved.y)"),
    (OVERHEAD, "At(at) if at.x >= 0 and at.y >= 0 and at.x < wide and at.y < high => {", "At(at) => {"),
    (OVERHEAD, "margin = o.rules.edge * size.scale", "margin = o.rules.edge"),
    (OVERHEAD, "right = (scroll.x + edge.x).max(-1).min(1)", "right = scroll.x + edge.x"),
    (OVERHEAD, "if x >= left * w and x <= right * w {", "if x >= left * w {"),
    (OVERHEAD, "if (h >= bottom * w and h <= top * w) found.append(id) else found", "if (h <= top * w) found.append(id) else found"),
    (OVERHEAD, "y = at.y + lift", "y = at.y"),
    (OVERHEAD, "if (square <= best.best) { found: Hit(id), best: square } else best", "{ found: Hit(id), best: square }"),
    (OVERHEAD, "while $j < 20 {", "while $j < 2 {"),
    (OVERHEAD, "held_x = |rules, x| x.max(rules.x).min(rules.x + rules.width)", "held_x = |_, x| x"),
    (MARKS, "band = (0.12 / size).max(0.08).min(1)", "band = (0.12 / size).max(0.08)"),
    (MARKS, "snorm = |x| (x.max(-1).min(1) * 32767)", "snorm = |x| (x * 32767)"),
    (MARKS, "height = height_at(at.x + cos * px + sin * pz, at.z + cos * pz - sin * px)", "height = height_at(at.x + px, at.z + pz)"),
    (MARKS, "s2 = if (set.art == 0) s1 else", "s2 = if (set.art == 99) s1 else"),
    (MARKS, "{ flats: flats.clear(), pictures: pictures.clear(), drapes: drapes.clear() }", "{ flats: flats.clear(), pictures: pictures.clear(), drapes }"),
    (CANVAS, "inside = x <= set.width and width <= set.width - x and y <= set.height and height <= set.height - y", "inside = x + width <= set.width"),
    (CANVAS, "bytes.len() != 4 * width.to_u64() * height.to_u64()", "bytes.len() < 4 * width.to_u64() * height.to_u64()"),
    (CANVAS, "bytes_per_row: 4 * width }, bytes)", "bytes_per_row: 4 * set.width }, bytes)"),
    (STAGE, "|> Put.u32((11 + (count + 3) // 4).to_u32_wrap())", "|> Put.u32((11 + count // 4).to_u32_wrap())"),
    (STAGE, "Put.zeros(head.concat(bytes), (4 - count % 4) % 4)", "head.concat(bytes)"),
]


def main():
    args = sys.argv[1:]
    roc = str(ROOT / "tools/roc/roc")
    if args[:1] == ["--roc"]:
        roc, args = str(Path(args[1]).resolve()), args[2:]
    wanted = [int(a) for a in args] or range(len(MUTANTS))
    survived = []
    with tempfile.TemporaryDirectory() as work:
        shutil.copytree(ROOT / "packages", Path(work) / "packages")
        for n in wanted:
            module, old, new = MUTANTS[n]
            path = Path(work) / "packages" / module
            source = path.read_text()
            if source.count(old) != 1:
                print(f"FAIL mutant {n} {module}: the text is there {source.count(old)} times: {old}")
                survived.append(n)
                continue
            path.write_text(source.replace(old, new))
            run = subprocess.run([roc, "test", "--no-cache", str(path)], cwd=work, capture_output=True, text=True, timeout=600)
            path.write_text(source)
            out = run.stdout + run.stderr
            # A mutant that does not compile proves nothing.
            killed = "── ✗ fail" in out or "── ✗ crash" in out or "crashed" in out
            print(f"{'PASS' if killed else 'FAIL'} mutant {n} {module}: {'killed' if killed else 'survived or did not compile'}: {old} -> {new}", flush=True)
            if not killed:
                survived.append(n)
                print(out[-1500:])
    print(f"mutants: {len(wanted) - len(survived)} of {len(wanted)} killed")
    sys.exit(1 if survived else 0)


if __name__ == "__main__":
    main()
