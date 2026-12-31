# Mutants of the package packages/save: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/save"

MUTANTS = [
    ("a difference looks at the first piece only", "Save.roc", "while $found == Same and $i < n.max(m).max(1) {", "while $found == Same and $i < 1 {"),
    ('the state of a world is not written', 'Save.roc', 'got.fold(out, |acc, bytes| acc.concat(bytes))', 'out'),
    ('the state of a world is not read', 'Save.roc', 'Ok(resumed) => (resumed, [])', 'Ok(_) => (sim, [])'),
    ("the checksum is not compared", "Save.roc", "if hash_range(file, hash_seed, 0, end).to_u64() != get_le(file, end, 4) {", "if Bool.False {"),
    ("another version is read", "Save.roc", "if file.get(4) != Ok(1) {", "if Bool.False {"),
    ("a section may pass the end", "Save.roc", "if len > end - payload_at {", "if Bool.False {"),
    ("a section may come twice", "Save.roc", "if $parts.any(|p| p.name == name) {", "if Bool.False {"),
    ("a count may pass the end", "Save.roc", "if (count > (len - at - 4) // size) Err", "if (count > (len - at - 4) // size + 1) Err"),
    ("any generation is taken", "Save.roc", "} else if gens.words.any(|g| g > max_gen) {", "} else if Bool.False {"),
    ("bytes after the tables are taken", "Save.roc", "if free.rest != payload.len() {", "if Bool.False {"),
    ("any tick is taken", "Save.roc", "tick <= max_tick) Ok(tick)", "tick <= 0xFFFF_FFFF_FFFF_FFFF) Ok(tick)"),
    ("bytes after a value are taken", "Save.roc", "if (rest == payload.len()) Ok(value) else", "if (rest <= payload.len()) Ok(value) else"),
    ("a list of any length", "Save.roc", "if (n > max_items) Err(OutOfLimits) else Ok(n)", "Ok(n)"),
    ("any depth", "Save.roc", "(inside > 0 and depth >= max_depth)", "(inside > 0 and depth >= 1000)"),
    ("a value is not checked before it is read", "Save.roc", "_ = value_end(bytes, at, 0) ? |_| InvalidMsgPack(at)", "_ = 0"),
    ("a map has half its values", "Save.roc", "(3, 0, 2 * items_at(bytes, at, 2)?)", "(3, 0, items_at(bytes, at, 2)?)"),
    ("a long string has no body", "Save.roc", "(3, size_at(bytes, at, 2)?, 0)", "(3, 0, 0)"),
    ("a missing section is not skipped", "Save.roc", "Err(_) => {}\n\t\t}\n\t}\n\tOk($world)", "Err(_) => return Err(Damaged(\"gone\"))\n\t\t}\n\t}\n\tOk($world)"),
    ("the events are lost", "Save.roc", "Ok(items.fold(Events.with_capacity(items.len()), |q, ev| q.emit(ev)))", "Ok(items.fold(Events.with_capacity(items.len()), |q, ev| if (items.is_empty()) q.emit(ev) else q))"),
    ("the tick is not loaded", "Save.roc", "{ user, events }, tick)", "{ user, events }, 0)"),
    ("a store of one piece writes no tables", "Save.roc", "if (to == items.len()) put_words", "if (to == 0) put_words"),
    ("a piece starts again at the head", "Save.roc", "var $out = if (from == 0) put_le(out, items.len(), 4) else out", "var $out = put_le(out, items.len(), 4)"),
    ("the checksum is made in one piece only", "Save.roc", "hash: next, hashed: to }", "hash, hashed: to }"),
]
