# Mutants of the package packages/stream: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/stream"

MUTANTS = [
    ("a parent rounds towards zero", "Grid.roc", "halve = |v| if (v < 0) (v - 1) // 2 else v // 2", "halve = |v| v // 2"),
    ("a position past the range wraps", "Grid.roc", "index_of = |v, size| clamp((v / size).floor_to_i32_try() ?? 0)", "index_of = |v, size| (v / size).floor_to_i32_try() ?? 0"),
    ("the offset ignores the level of `from`", "Grid.roc", "b.to_i64() * pow2(from.level).to_i64()", "b.to_i64()"),
    ("the sections are not padded", "Lane.roc", "padded = |n| (n.to_u64() + 3) // 4 * 4", "padded = |n| n.to_u64()"),
    ("a length past the end is taken", "Lane.roc", "if solid_at + solid.to_u64() > len {", "if Bool.False {"),
    ("a cell enters before its step", "Zone.roc", "if !s.live and s.due <= tick {", "if !s.live {"),
    ("a due cell does not hold the step", "Zone.roc", "(s.due > tick or here(x, Grid.from_key(s.key))) and", "(s.due > tick or Bool.True) and"),
    ("a live cell is not asked for", "Zone.roc", "(s.due > tick or here(x, Grid.from_key(s.key))) and", "(s.live or s.due > tick or here(x, Grid.from_key(s.key))) and"),
    ("no hysteresis in the zone", "Zone.roc", "reach = radius + keep", "reach = radius"),
    ("more than per_step in a step", "Zone.roc", "} else if at.last_count < at.per_step {", "} else if at.last_count <= at.per_step {"),
    ("new cells in the order of the spots", "Zone.roc", "if b.far < a.far or (b.far == a.far and b.key < a.key) {", "if Bool.False {"),
    ("Enter comes before Leave", "Zone.roc", "entered = enter(left.cells, left.out, tick, to_event, 0)", "entered = enter(left.cells, out, tick, to_event, 0)"),
    ("a copy keeps its own tick of due cells", "Zone.roc", "last_due: src.last_due,", "last_due: 0,"),
    ("an answer with an old stamp is taken", "Cells.roc", "Ok(s) => if (s.state == flight_state and s.stamp == stamp)", "Ok(s) => if (s.state == flight_state)"),
    ("an answer for another cell is taken", "Cells.roc", "if Grid.key(cell) == s.key and d.len", "if d.len"),
    ("more cells in flight than the cap", "Cells.roc", "if book.flying >= conf.in_flight {", "if book.flying > conf.in_flight {"),
    ("an evicted cell keeps its place in flight", "Cells.roc", "flying: if (s.state == flight_state) flying - 1 else flying,", "flying,"),
    ("no hysteresis at a border", "Cells.roc", "!in_view(conf, camera, Grid.from_key(s.key), conf.keep)", "!in_view(conf, camera, Grid.from_key(s.key), 0)"),
    ("a cell that the zone left is not kept", "Cells.roc", "keep_until: tick + window }", "keep_until: tick }"),
    ("a cell of the zone can be evicted", "Cells.roc", "s.pin != pin.looks and s.keep_until", "s.keep_until"),
    ("the zone does not come first", "Cells.roc", "Ok(slot) => Ok(slot)\n\t\t\tErr(_) => first_sendable", "Ok(_) => first_sendable(book.slots, near, now_ns, 0)\n\t\t\tErr(_) => first_sendable"),
    ("a missing cell is not here", "Cells.roc", "is_here = |state| state == ready_state or state == missing_state", "is_here = |state| state == ready_state"),
    ("a cell outside `only` is asked for", "Cells.roc", "These(keys) => has_key(keys, Grid.key(cell), 0, keys.len())", "These(_) => True"),
    ("a failed cell is asked again at once", "Cells.roc", "s.state == waiting_state and now_ns >= s.retry_ns", "s.state == waiting_state"),
    ("the delay does not stop at 4 s", "Cells.roc", "s.attempts.min(3)", "s.attempts.min(4)"),
    ("trouble counts from the last failure", "Cells.roc", "failed_ns: if (s.attempts == 0) now_ns else s.failed_ns", "failed_ns: now_ns"),
    ("a lost answer stays in flight", "Cells.roc", "return { cells: cells.failed(r.stamp, Retry), acc }", "return { cells, acc }"),
    ("a lost lane keeps its cells", "Cells.roc", "!lanes.contains(s.lane)) fail", "Bool.False) fail"),
    ("a parent is drawn over its children", "Cells.roc", "if (covered(cells, cell) or hidden(cells, cell)) acc", "if (hidden(cells, cell)) acc"),
]
