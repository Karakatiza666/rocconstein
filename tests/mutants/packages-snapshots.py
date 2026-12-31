# Mutants of the package packages/snapshots. Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An
# entry is (name, file, old, new); old must occur exactly once in the file.
PACKAGE = "packages/snapshots"

MUTANTS = [
    ("a row that is gone stays", "Sheet.roc", "if c.gone.get($g) == Ok(number) {", "if Bool.False {"),
    ("a row that did not change is sent", "Sheet.roc", "if !is_old or bits != 0 {", "if Bool.True {"),
    ("the rows may need more bytes than there are", "Sheet.roc", "sent = if (size <= most) all else within(all, most, turn)", "sent = all"),
    ("the same rows wait each time", "Sheet.roc", "turn * 7 % count", "0 * turn"),
    ("the one row of a value waits", "Sheet.roc", "if (r.number == 0) 0 else r.bytes.len() + 2", "r.bytes.len() + 2"),
    ("a number that nobody has can go", "Sheet.roc", " and Sheet.row(old, number.to_u32_wrap()).is_ok()", ""),
    ("a number can come twice", "Sheet.roc", "is_right = ($i == 0 or gap > 0) and number < 0xFFFF_FFFF and !$gone", "is_right = number < 0xFFFF_FFFF and !$gone"),
    ("bytes behind the sheet", "Sheet.roc", "$r.bad or $r.left() > 0", "$r.bad"),
    ("rows of another length mix", "Sheet.roc", "if (t.width == width) t else no_table", "t"),
    ("the numbers have the order of the store", "Draft.roc", "new.sort_by(|n| n.by)", "new"),
    ("a thing that comes again has its old number", "Draft.roc", "begin = |d, step| { ..d, step, before: d.names,", "begin = |d, step| { ..d, step, before: if (d.names.is_empty()) d.before else d.names, next: 1,"),
    ("a thing that nobody may see is in a row", "Draft.roc", "if sees(id, e) {", "if Bool.True or sees(id, e) {"),
    ("a turn goes the long way", "Cells.roc", "(if (dot < 0) -alpha else alpha)", "alpha"),
    ("a jump is a flight", "Cells.roc", "alpha = if (jumped) 0 else c.alpha\n\t\tat =", "alpha = c.alpha\n\t\tat ="),
    ("a number that is none is written", "Row.roc", ".round_to_i32_try() ?? 0", ".round_to_i32_try() ?? 1"),
    ("a thing that is gone stays in the store", "Seen.roc", "left = entities.drop_if(|e| Sheet.row(now, number_of(e)).is_err())", "left = entities"),
    ("a new thing does not come", "Seen.roc", "if moved.len() >= now.numbers.len() {", "if Bool.True {"),
]
