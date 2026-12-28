# Mutants of the copy check for the cases of `core` (tests/copies/mutants.py).
MUTANTS = [
    (
        "Cues.fold is a `for` loop, so the list is in use when `sent` changes it",
        "packages/core/Cues.roc",
        """		n = q.items.len()
		var $acc = init
		var $i = 0.U64
		while $i < n {
			match q.items.get($i) {
""",
        """		var $acc = init
		var $i = 0.U64
		for item in q.items {
			match Ok(item) {
""",
    ),
    (
        "Store.fold is a `for` loop, so a store as the start value is copied",
        "packages/core/Store.roc",
        "items.fold_with_index(init, |acc, item, i| f(acc, id_of(slot_of, gens, i), item))",
        "{\n\t\t\tvar $acc = init\n\t\t\tvar $i = 0.U64\n\t\t\tfor item in items {\n\t\t\t\t$acc = f($acc, id_of(slot_of, gens, $i), item)\n\t\t\t\t$i = $i + 1\n\t\t\t}\n\t\t\t$acc\n\t\t}",
    ),
    (
        "Store.copy_from gives the lists of the source",
        "packages/core/Store.roc",
        "			items: refill(items, src.items),",
        "			items: src.items,",
    ),
    (
        "Events.drop_first gives a slice",
        "packages/core/Events.roc",
        "		have = list.len()\n		if n >= have {",
        "		have = list.len()\n		if n > 0 {\n			return { list: list.drop_first(n) }\n		}\n		if n >= have {",
    ),
    (
        "Near.fill makes a new list of rows",
        "packages/core/Near.roc",
        "var $l = rows.clear()",
        "var $l = List.with_capacity(rows.len())",
    ),
    (
        "the copy function of the game forgets a store",
        "tests/copies/cases/core/Field.roc",
        "{ ..from, rocks: into.rocks.copy_from(from.rocks), shots:",
        "{ ..from, shots:",
    ),
]
