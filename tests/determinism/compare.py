"""Compare the words of one target with golden.txt and name the first word that differs. The
words after those of golden.txt are the scenes with each step in parts (app.roc): each run must
give the words of its scene in golden.txt."""
import sys

# The order of the words (app.roc): math results, small scene steps, large scene steps.
MATH, SMALL, LARGE = 432, 90, 300
# The runs in parts after the golden words: (label, scene start in golden, words).
PARTS = [(f"small scene in parts, shuffle {k}", MATH, SMALL) for k in range(6)] + [
    (f"large scene in parts, shuffle {k}", MATH + SMALL, LARGE) for k in (0, 7)
]


def where(i):
    if i < MATH:
        return f"math word {i} (math Golden.words)"
    if i < MATH + SMALL:
        return f"small scene, step {i - MATH + 1}"
    return f"large scene, step {i - MATH - SMALL + 1}"


def main():
    target, golden_path, got_path = sys.argv[1:]
    with open(golden_path) as f:
        golden = f.read().split()
    with open(got_path) as f:
        got = f.read().split()
    if len(golden) != MATH + SMALL + LARGE:
        sys.exit(f"{golden_path}: {len(golden)} words, not {MATH + SMALL + LARGE}")
    for i, (a, b) in enumerate(zip(golden, got)):
        if a != b:
            sys.exit(f"{target}: DIFFERS first at {where(i)}: golden {a}, got {b}")
    want = len(golden) + sum(n for _, _, n in PARTS)
    if len(got) != want:
        sys.exit(f"{target}: {len(got)} words, want {want} (golden {len(golden)} and the runs in parts)")
    at = len(golden)
    for label, start, n in PARTS:
        for i in range(n):
            if got[at + i] != golden[start + i]:
                sys.exit(f"{target}: DIFFERS first in the {label}, step {i + 1}: golden {golden[start + i]}, got {got[at + i]}")
        at += n
    print(f"{target}: {len(golden)} words equal, and {len(PARTS)} runs in parts give the same words")


main()
