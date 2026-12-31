# Mutants of the case `lockstep` (tests/copies/mutants.py).
MUTANTS = [
    (
        "the hashes stay in the line while the new ones are made",
        "packages/lockstep/Lockstep.roc",
        "match books.replace(i, { number, prints: Prints.with_capacity(0) }) {\n\t\t\tOk({ list, prev }) => ({ ..paused, books: list }, WantPrints(prev.prints.clear()))",
        "match books.get(i) {\n\t\t\tOk(prev) => ({ ..paused, books }, WantPrints(prev.prints.clear()))",
    ),
]
