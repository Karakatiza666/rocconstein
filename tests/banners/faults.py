#!/usr/bin/env python3
# Each fault that an author can make in the tables of examples/banners: `rocl check` reports one
# problem, at the line of the fault.
#   python3 -I tests/banners/faults.py ROOT ROCL ROC
import os, shutil, subprocess, sys

ROOT, ROCL, ROC = sys.argv[1:4]
# Two folders below the root, as examples/banners, so that the paths of the headers stay.
WORK = os.path.join(ROOT, ".tmp", "banners-fault")

# (label, file, old, new, a part of the message). The fault is at the line of `old`, or at the line
# that the label names with a last `@TEXT`: the first line with TEXT.
FAULTS = [
    ("wrong field", "Rules", "hp: 100, speed: 1.3", "hp: 100, sped: 1.3", "Maybe sped should be speed?"),
    ("wrong cost field", "Rules", "cost: { food: 40, iron: 5 }", "cost: { food: 40, iorn: 5 }", "type mismatch"),
    ("missing field", "Rules", "hp: 100, speed: 1.3,", "speed: 1.3,", "missing these fields"),
    ("negative cost", "Rules", "cost: { food: 50 }", "cost: { food: -50 }", "invalid number"),
    ("unknown &name", "Rules", "needs: &academy })\n\t\tdrummer", "needs: &academ })\n\t\tdrummer", "No item has the name `academ`"),
    ("name without &", "Rules", "needs: &hall })\n\tmill", "needs: hall })\n\tmill", "Write `&hall`"),
    ("name used twice", "Rules", "home = Rule.house", "hall = Rule.house", "NAME USED TWICE"),
    ("circle of needs", "Rules", "room: 40, gathers", "room: 40, needs: &academy, gathers", "`hall` needs `academy` needs `barracks` needs `hall`"),
    ("needs a unit", "Rules", "needs: &academy })\n\t\tdrummer", "needs: &pikeman })\n\t\tdrummer", "`needs` names a building or a lesson"),
    ("hp of 0", "Rules", "hp: 40, speed: 1.4", "hp: 0, speed: 1.4", "a unit needs `hp` above 0"),
    ("shot that reaches nowhere", "Rules", "near: 3, far: 20", "near: 30, far: 20", "`near` is below `far`@musketeer = Rule.unit"),
    ("gain on a building", "Rules", "Harm(&pikeman, 2)", "Harm(&barracks, 2)", "`Harm` changes a unit"),
    ("row with no name", "Rules", "plough = Rule.lesson", "Rule.lesson", "needs a name"),
    ("unit at the left edge", "Rules", "\tbarracks = Rule.house", "\t\tbarracks = Rule.house", "a building stands at the left edge"),
    ("name of another file", "Nations", "Rules.names.musketeer", "Rules.names.musketer", "maybe musketer should be musketeer?"),
    ("too large a share", "Nations", "Rules.names.pikeman, 15", "Rules.names.pikeman, 95", "from 1 to 90 percent"),
    ("size of no files", "Shapes", "Shape.block(4, 9)", "Shape.block(0, 9)", "1 to 100 files"),
    ("leader that is a building", "Shapes", "Rules.names.drummer, 1.5", "Rules.names.hall, 1.5", "a leader is a unit"),
    ("start beside the map", "Maps", "Start({ x, z })", "Start({ x: x + 1, z })", "between 0 and 1"),
    ("units that are a building", "Maps", "who: Rules.names.peasant, count: 18 }))\n\theath", "who: Rules.names.hall, count: 18 }))\n\theath", "`who` is a unit"),
    ("plan that builds a unit", "Plans", "Aim.build(Rules.names.mill)", "Aim.build(Rules.names.pikeman)", "needs a building"),
    ("unknown key", "Keys", "Key(Digit4)", "Key(Digit44)", "Maybe Digit44 should be Digit4?"),
]


def fresh():
    shutil.rmtree(WORK, ignore_errors=True)
    shutil.copytree(os.path.join(ROOT, "examples", "banners"), WORK, ignore=shutil.ignore_patterns(".boink"))


def line_of(text, part):
    return text[: text.index(part)].count("\n") + 1


def check(label, name, old, new, want):
    fresh()
    path = os.path.join(WORK, name + ".rocl")
    text = open(path, encoding="utf-8").read()
    if text.count(old) < 1:
        return f"the text {old!r} is not in {name}.rocl"
    changed = text.replace(old, new, 1)
    want, _, at = want.partition("@")
    line = line_of(changed, at) if at else line_of(text, old)
    with open(path, "w", encoding="utf-8") as f:
        f.write(changed)
    done = subprocess.run([ROCL, "check", "--roc", ROC, name + ".rocl"], cwd=WORK, capture_output=True, text=True, timeout=300)
    out = done.stdout + done.stderr
    places = [l for l in out.splitlines() if ": error: " in l]
    if len(places) != 1 or not places[0].startswith(f"{name}.rocl:{line}:") or want not in out:
        return f"expected one error at {name}.rocl:{line} with {want!r}, and got\n{out}"
    return ""


failed = 0
for fault in FAULTS:
    why = check(*fault)
    failed += bool(why)
    print(("FAIL " if why else "PASS ") + "banners fault: " + fault[0] + (": " + why if why else ""))
shutil.rmtree(WORK, ignore_errors=True)
sys.exit(1 if failed else 0)
