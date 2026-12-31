# `war.sh matches`: run one match of war/app.roc and write what came of it, or judge all of them.
# A process with n arguments plays the match n.
import re
import subprocess
import sys

KINDS = ["hard-hard", "hard-easy", "easy-hard", "normal-normal"]
NATIONS = ["veldany", "karsk"]


def one(program, n):
    out = subprocess.run([program] + ["x"] * n, capture_output=True, text=True)
    if out.returncode != 0:
        print(f"match {n} failed: {out.stderr[-300:]!r}")
        return
    words = [int(w, 16) for w in out.stdout.split()]
    winner, step = words[-6], words[-5]
    print(f"match {n} {KINDS[n % 4]} seed {n // 4} winner {winner} step {step}")


def judge(path):
    lines = open(path).read().splitlines()
    matches = [re.match(r"match \d+ (\S+) seed (\d+) winner (\d+) step (\d+)", line) for line in lines]
    failed = [line for line, m in zip(lines, matches) if not m]
    done = [(m[1], int(m[2]), int(m[3]), int(m[4])) for m in matches if m]
    unfinished = sum(1 for d in done if d[2] > 1)
    between = [d for d in done if d[0] in ("hard-easy", "easy-hard")]
    hard = sum(1 for kind, _, winner, _ in between if winner == (0 if kind == "hard-easy" else 1))
    # A side of the map and a nation win among matches of equal levels. The nations change their
    # places with every other seed.
    equal = [d for d in done if d[0] in ("hard-hard", "normal-normal") and d[2] <= 1]
    sides = [sum(1 for d in equal if d[2] == side) for side in (0, 1)]
    nations = [sum(1 for d in equal if (d[2] + d[1]) % 2 == nation) for nation in (0, 1)]
    for line in failed:
        print(line)
    print(f"{len(done)} matches, the longest {max(d[3] for d in done) / 1200:.1f} min, {unfinished} with no winner")
    print(f"hard beats easy in {hard} of {len(between)}")
    print(f"between equals: side 0 wins {sides[0]}, side 1 wins {sides[1]}")
    print("between equals: " + ", ".join(f"{name} wins {nations[i]}" for i, name in enumerate(NATIONS)))
    share = max(sides + nations) / max(len(equal), 1)
    good = not failed and not unfinished and hard * 10 >= len(between) * 9 and share <= 0.65
    sys.exit(0 if good else 1)


if sys.argv[1] == "one":
    one(sys.argv[2], int(sys.argv[3]))
else:
    judge(sys.argv[2])
