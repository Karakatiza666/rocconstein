# Mutants of the copy check for the cases of `debug` (tests/copies/mutants.py).
MUTANTS = [
    (
        "the table is built anew for each row",
        "packages/debug/Debug.roc",
        "(rows.set(k, with_counts(row, stats)) ?? [], idle,",
        "(rows.sublist({ start: 0, len: k }).append(with_counts(row, stats)).concat(rows.drop_first(k + 1)), idle,",
    ),
    (
        "a closed panel builds its lines",
        "packages/debug/Debug.roc",
        """		if !state.open {
			[]
		} else if""",
        """		if !state.open {
			["closed".concat(tools.groups.len().to_str())].take_first(0)
		} else if""",
    ),
]
