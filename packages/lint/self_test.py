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

PREFAB = """app [main] {}
hut : F32 -> Thing(Kind)
hut = |h| Thing.wall(h, h, h).at(0, h, 0)
tower : Thing(Kind)
tower = Thing.wall(1, 3, 1).at(0, 3, 2)
"""

# A function of one man, and the step that calls it.
LIVE = """app [main] {}
Part : { l : List(U32) }
Eyes : { seed : U32, tick : U32, arms : List(U32), near : List(U32), n : Str }
live : Man, Eyes -> Man
live = |m, eyes| {
	%s
	%s
}
step = |men, eyes| men.map(|m| live(m, eyes))
"""

# Between two files of one source.
OTHER = "# ---- the next file\n"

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
    ("app.roc", LIVE % ("dice = |salt| mix(eyes.seed, salt)", "{ ..m, x: dice(1) }"), ["L10"]),
    # The lists of a record in the record count too.
    ("app.roc", LIVE.replace("near : List(U32), ", "") % ("dice = |salt| mix(eyes.seed, salt)", "{ ..m, x: dice(1) }"), []),
    ("app.roc", LIVE.replace("near : List(U32), ", "part : Part, ") % ("dice = |salt| mix(eyes.seed, salt)", "{ ..m, x: dice(1) }"), ["L10"]),
    ("app.roc", LIVE % ("dice = |salt| mix(eyes.seed, salt)", "acted(m, dice, eyes)"), ["L10"]),
    ("app.roc", LIVE % ("dice = |salt| mix(eyes.seed, salt)", "{ ..m, x: dice(1), arms: eyes.arms }"), ["L10"]),
    # Another file has a type with the same name.
    ("app.roc", LIVE % ("dice = |salt| mix(eyes.seed, salt)", "{ ..m, x: dice(1) }") + OTHER + "Eyes : { near : List(U32) }\n", ["L10"]),
    # Numbers in names, and a function that a call gets directly.
    ("app.roc", LIVE % ("seed = eyes.seed\n\tdice = |salt| mix(seed, salt)", "acted(m, dice, eyes)"), []),
    ("app.roc", LIVE % ("x = drawn(|salt| mix(eyes.seed, salt))", "{ ..m, x }"), []),
    ("app.roc", LIVE % ("# lint: ok, once a match\n\tdice = |salt| mix(eyes.seed, salt)", "{ ..m, x: dice(1) }"), []),
    # The closure needs a list of the record.
    ("app.roc", LIVE % ("dice = |i| eyes.arms.get(i) ?? 0", "{ ..m, x: dice(1) }"), []),
    # Not for each item.
    ("app.roc", (LIVE % ("dice = |salt| mix(eyes.seed, salt)", "{ ..m, x: dice(1) }")).replace("men.map(|m| live(m, eyes))", "live(men, eyes)"), []),
    ("app.roc", (LIVE % ("dice = |salt| mix(eyes.seed, salt)", "{ ..m, x: dice(1) }")).replace("men.map(|m| live(m, eyes))", "{\n\tfor m in men {\n\t\tdbg live(m, eyes)\n\t}\n}"), ["L10"]),
    ("app.roc", PREFAB + "a = hut(3).turn(Y, 1).at(12, 0, 0)\n", ["L8"]),
    ("app.roc", PREFAB + "a = tower.turn(Y, 1).paint(7).at(12, 0, 0)\nb = Props.hut(2).turn(Y, 1).at(1, 0, 0)\n", ["L8", "L8"]),
    ("app.roc", "Yard :: [].{\n\thut : F32 -> Thing(Kind)\n\thut = |h| {\n\t\tvar $p = Thing.wall(h, h, h).at(0, h, 0)\n\t\t$p\n\t}\n\n"
                "\tyard = Level.new({}).own(3, hut(4)\n\t\t.turn(Y, 1)\n\t\t.at(0, 0, 1))\n}\n", ["L8"]),
    # `at` first, a turn alone, and one thing that no prefab made.
    ("app.roc", PREFAB + "a = hut(3).at(12, 0, 0).turn(Y, 1)\nb = tower.turn(Y, 1)\n"
                "c = Thing.wall(1, 1, 1).turn(Y, 1).at(4, 5, 6)\n", []),
    # A prefab of a prefab keeps its place.
    ("app.roc", PREFAB + "big : Thing(Kind)\nbig = hut(9).paint(1)\na = big.turn(Y, 1).at(1, 0, 0)\n", ["L8"]),
    # No place in the definition, so the order makes no difference.
    ("app.roc", "app [main] {}\nwall : Thing(Kind)\nwall = Thing.wall(2, 1, 1).paint(7)\n"
                "row : Thing(Kind)\nrow = Thing.wall(1, 1, 1).at(0, 1, 0).copies(4, (2, 0, 0))\n"
                "group : Thing(Kind)\ngroup = Thing.new({}).things([Thing.wall(1, 1, 1).at(0, 1, 0)])\n"
                "a = wall.turn(Y, 1).at(1, 0, 0)\nb = row.turn(Y, 1).at(1, 0, 0)\nc = group.turn(Y, 1).at(1, 0, 0)\n", []),
    # `Thing.wall` is not the prefab `wall`.
    ("app.roc", "app [main] {}\nwall : Thing(Kind)\nwall = Thing.wall(2, 1, 1).at(0, 1, 0)\n"
                "a = Thing.wall(1, 1, 1).turn(Y, 1).at(4, 5, 6)\n", []),
    # A parameter and a field with the name of a prefab.
    ("app.roc", PREFAB + "f = |tower| tower.turn(Y, 1).at(1, 0, 0)\ng = |w| w.tower.turn(Y, 1).at(1, 0, 0)\n", []),
    ("app.roc", "go! = |a| {\n\tif a.is_empty() {\n\t\treturn a\n\t}\n\tmatch (a.get(0), a.get(1)) {\n\t\t_ => a\n\t}\n}\n", []),
    ("app.roc", "go = |a, b| {\n\tif a.is_empty() {\n\t\treturn a\n\t}\n\tmatch (a.get(0), b.get(0)) {\n\t\t_ => a\n\t}\n}\n", []),
    ("app.roc", "go = |m| {\n\tif m.a.is_empty() {\n\t\treturn m\n\t}\n\tmatch (m.a.get(0), m.a.get(1)) {\n\t\t_ => m\n\t}\n}\n", ["L9"]),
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
            source, *others = source.split(OTHER)
            files = {file: source} | {os.path.join(tmp, f"{k}.roc"): text for k, text in enumerate(others)}
            for name, text in files.items():
                with open(name, "w", encoding="utf-8") as f:
                    f.write(text)
            found = [rule for _, _, rule, _ in lint.check(list(files))]
        if found != rules:
            failed.append(f"source {n} ({path}): found {found}, not {rules}")
    for text in failed:
        print("self-test failed: " + text)
    print(f"lint self-test: {len(SOURCES) + 1 - len(failed)} of {len(SOURCES) + 1} right")
    return 1 if failed else 0
