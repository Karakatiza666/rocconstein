# Mutants of the case `snapshots` (tests/copies/mutants.py).
MUTANTS = [
    (
        "a state copies the store that it reads",
        "packages/snapshots/Draft.roc",
        "found = entities.fold(",
        "found = entities.each({}, |e, _| e).fold(",
    ),
]
