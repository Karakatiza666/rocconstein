"""`lint.py --self-test`: the findings of the copy cases, and the forms that have no case there.

The cases of tests/copies/cases/lint are measured: each line with `# finds: RULE` copies, and
no other one does. The sources below are only read.
"""
import os
import re
import tempfile

import lint

CASES = os.path.join(lint.HERE, "../../tests/copies/cases/lint/app.roc")

HEAD = """app [main] {}
W : { a : Store(Dot), ids : List(U64), sum : F32, n : U64 }
a_of = |w, b, f| {
	(a, c) = f(w.a, b)
	({ ..w, a }, c)
}
"""

BODIES = """app [main] {}
Crate := { body : Body }.{
	with_body : Crate, Body -> Crate
	with_body = |c, body| { ..c, body }
}
spec = { phases: [%s] }
"""

# (path, source, the rules that find something)
SOURCES = [
    ("app.roc", BODIES % "Game.run(\"rules\", rules)", ["L5"]),
    ("app.roc", BODIES % "Bodies.follow(\"f\", c, sim), Bodies.drive(\"d\", c, sim)", []),
    ("app.roc", BODIES % "Bodies.drive(\"d\", c, sim)", []),
    ("app.roc", BODIES % "Bodies.pair(\"c\", c, sim)", []),
    # Without both phases the game stops with a message of its own, so this is not the trap.
    ("app.roc", BODIES % "Game.run(\"rules\", rules)" + "go = |w| Link.seal(w)\n", []),
    ("packages/core/A.roc", "f = |q| {\n\tfor x in q.items {\n\t\tdbg x\n\t}\n\tq\n}\n", ["L3"]),
    ("packages/game/A.roc", "f = |s| {\n\tvar $s = s\n\tfor x in [1] {\n\t\t$s = $s.spawn(x)\n\t}\n\t$s\n}\n", ["L3"]),
    ("packages/draw/A.roc", "f = |q| {\n\tfor x in q.items {\n\t\tdbg x\n\t}\n\tq\n}\n", []),
    ("packages/core/A.roc", "f = |spec, items| {\n\tfor p in spec.phases {\n\t\tdbg p\n\t}\n\tfor x in items {\n\t\tdbg x\n\t}\n}\n", []),
    # A loop of a test, also in a function that only tests call.
    ("packages/core/A.roc", "helper = |run| {\n\tfor x in run.flight {\n\t\tdbg x\n\t}\n}\nexpect helper(r) == {}\n", []),
    ("app.roc", HEAD + "f = |b| b.clear().concat([1])\n", ["L4"]),
    ("app.roc", HEAD + "f = |b| {\n\tempty = b.clear()\n\tempty.concat([1])\n}\n", ["L4"]),
    ("app.roc", HEAD + "f = |b| {\n\tbuf = b.clear()\n\tbuf.append(1).concat([1])\n}\n", []),
    ("app.roc", HEAD + "f = |g| {\n\tbefore = g.read(|w| w.a)\n\tif x {\n\t\tg.over(a_of, bump)\n\t} else {\n\t\tg.edit(|w| { ..w, sum: before.len() })\n\t}\n}\n", []),
    ("app.roc", HEAD + "f = |g, e| {\n\tbefore = g.read(|w| w.a)\n\tmatch e {\n\t\tA => g.over(a_of, bump)\n\t\tB => g.cue(0, C(before.len()))\n\t}\n}\n", []),
    ("app.roc", HEAD + "f = |g| {\n\tbefore = g.read(|w| w.a)\n\tg2 = if x g.over(a_of, bump) else g\n\tg2.cue(0, C(before.len()))\n}\n", ["L2"]),
    ("app.roc", HEAD + "f = |g| {\n\t# lint: ok, a test of the copy\n\tg.read(|w| w.a).fold(g, |g2, _, _| g2.over(a_of, bump))\n}\n", []),
    # A number of the user record is not a part that can be copied.
    ("app.roc", HEAD + "f = |g| {\n\tn = g.read(|w| w.n)\n\tg.over(a_of, bump).edit(|w| { ..w, n })\n}\n", []),
    # A fold with a state of its own, over a part that the World keeps.
    ("app.roc", HEAD + "f = |g| g.read(|w| w.a).fold(0, |k, _, d| k + d.x)\n", []),
    ("app.roc", HEAD + "expect {\n\tg.read(|w| w.a).fold(g, |g2, _, _| g2.over(a_of, bump)) == g\n}\n", []),
    ("app.roc", "show = |w, s| s.eye(e).paint(Over, s.alpha(), draw)\n", ["L6"]),
    ("app.roc", "show = |w, s| {\n\tseen = s.eye(e).light(l)\n\tseen.stage(s.alpha(), draw)\n}\n", ["L6"]),
    ("app.roc", "show = |w, s| {\n\talpha = s.alpha()\n\ts.eye(e).paint(Over, alpha, draw)\n}\n", []),
    # One call reads its arguments before it takes the value.
    ("app.roc", "show = |w, s| s.paint(Over, s.alpha(), draw)\n", []),
    ("app.roc", "f = |a| a.append(1).append(a.len())\n", ["L6"]),
    ("app.roc", "f = |a| a.keep_if(p).fold(0, |n, a| n + a.len())\n", []),
    ("app.roc", "go = |k, i| Kit.turn(Dots.spec, k, i)\n", ["L7"]),
    ("app.roc", "spec = { game }\ngo = |k, i| Kit.show(spec, Kit.step(spec, k, i), i)\n", ["L7", "L7"]),
    # A spec that the turn gets as a value.
    ("app.roc", "go = |spec, k, i| Kit.turn(spec, k, i)\n", []),
    ("app.roc", "loop = Kit.loop(Dots.spec, \"kit\", kit)\n", []),
    ("A.boink", "<script>\nf = |b| b.clear().concat([1])\n</script>\n<p>b.clear().concat(x)</p>\n", ["L4"]),
]


def fixture():
    with open(CASES, encoding="utf-8") as f:
        lines = f.read().split("\n")
    marked = sorted((i + 1, m[1]) for i, text in enumerate(lines) if (m := re.search(r"[^`]# finds: (L\d)", text)))
    found = sorted((line, rule) for _, line, rule, _ in lint.check([CASES]))
    if marked == found:
        return []
    return [f"{CASES}: marked and not found {sorted(set(marked) - set(found))}, "
            f"found and not marked {sorted(set(found) - set(marked))}"]


def run():
    failed = fixture()
    for n, (path, source, rules) in enumerate(SOURCES):
        with tempfile.TemporaryDirectory() as tmp:
            file = os.path.join(tmp, path)
            os.makedirs(os.path.dirname(file), exist_ok=True)
            with open(file, "w", encoding="utf-8") as f:
                f.write(source)
            found = [rule for _, _, rule, _ in lint.check([file])]
        if found != rules:
            failed.append(f"source {n} ({path}): found {found}, not {rules}")
    for text in failed:
        print("self-test failed: " + text)
    print(f"lint self-test: {len(SOURCES) + 1 - len(failed)} of {len(SOURCES) + 1} right")
    return 1 if failed else 0
