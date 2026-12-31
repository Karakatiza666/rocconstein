# Mutants of the copy check for the cases of `stream` (tests/copies/mutants.py).
MUTANTS = [
    (
        "a cell that is put into the hash table makes a new table",
        "packages/stream/Cells.roc",
        "\tplaced = insert(table, key, slot, at)\n\t{ book: {",
        "\tchanged = insert(table, key, slot, at)\n\tplaced = changed.fold(List.with_capacity(changed.len()), |l, e| l.append(e))\n\t{ book: {",
    ),
    (
        "the zone uses the list of new cells after its sort",
        "packages/stream/Zone.roc",
        "fresh: ordered.clear(),",
        "fresh: found.clear(),",
    ),
    (
        "`Cells.data` gives a slice of the store",
        "packages/stream/Cells.roc",
        "Ok((slot, s)) => refill(into.clear(), cells.store, cells.block(slot), s.data_len.to_u64())",
        "Ok((slot, s)) => cells.store.sublist({ start: cells.block(slot), len: s.data_len.to_u64() })",
    ),
    (
        "a copy of the zone takes the list of its source",
        "packages/stream/Zone.roc",
        "cells: src.cells.fold(cells.clear(), |l, s| l.append(s)),",
        "cells: src.cells,",
    ),
]
