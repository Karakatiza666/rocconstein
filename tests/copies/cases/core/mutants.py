# Mutants of the copy check for the cases of `core` (tests/copies/mutants.py).
MUTANTS = [
    (
        "Cues.sent makes a new list of cues",
        "packages/core/Cues.roc",
        "\t\t\t{ items: truncate($items, $kept), tick, next, window, room, doubts: $doubts, seek: 0, lost }",
        "\t\t\t{ items: truncate($items, $kept).fold(List.with_capacity(room), |l, c| l.append(c)), tick, next, window, room, doubts: $doubts, seek: 0, lost }",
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
