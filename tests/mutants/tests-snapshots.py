# Mutants of the package packages/snapshots: each edit must make a match of tests/snapshots fail.
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "tests/snapshots"

LINE = "../../packages/snapshots/Snapshots.roc"
ARENA = "Arena.roc"

MUTANTS = [
    ("what a seat may not see goes out", ARENA, "f.seat.to_u64() != seat and sees(f.x, f.y)", "f.seat.to_u64() != seat"),
    ("the own figure waits for the owner", LINE, "moved = given.edit(|w| (rules.own)(w, (rules.read)(Cells.of(cells))))", "moved = given"),
    ("the pads do not run again after a state", LINE, "pads.fold(put, |g2, cells| g2.edit(|w| (rules.own)(w, (rules.read)(Cells.of(cells)))))", "put"),
    ("the pads that the owner had run again", LINE, "mine = line.mine.drop_if(|m| m.number <= line.done)", "mine = line.mine"),
    ("a pad is sent once", LINE, "pads_in_word : U64\npads_in_word = 12", "pads_in_word : U64\npads_in_word = 3"),
    ("a pad runs twice", LINE, "read.pads.keep_if(|p| p.number > guest.last)", "read.pads"),
    ("a player runs more pads than there is time", LINE, ".min(guest.credit // step_ns)", ""),
    ("the time of a player that waits has no limit", LINE, "credit: (g.credit + gap).min(credit_ns)", "credit: (g.credit + gap) * 2"),
    ("a player can say that they saw a time long ago", LINE, "(if (tick > p.seen) tick - p.seen else 0).min(oldest)", "(if (tick > p.seen) tick - p.seen else 0)"),
    ("the owner thinks that all see the newest state", LINE, "seen = seen_step(line).to_i32_wrap()", "seen = (line.states.last() ?? Sheet.none).at_step().to_i32_wrap()"),
    ("a state builds on one that the seat did not confirm", LINE, "guest.sent.find_first(|s| s.at_step() == guest.got) ?? Sheet.none", "guest.sent.last() ?? Sheet.none"),
    ("an old state replaces a newer one", LINE, "if kind != 16 or r4.bad or step <= newest or done > line.number {", "if kind != 16 or r4.bad or done > line.number {"),
    ("a player who comes later does not come", LINE, "Came(seat) if line.is_owner() => came(line, seat)", "Came(_) if line.is_owner() => line"),
    ("a player who left stays", LINE, "Left(seat) if line.is_owner() and guest_of(line, seat).is_in =>", "Left(seat) if Bool.False and guest_of(line, seat).is_in =>"),
    ("the bytes of a pad may be cut", LINE, "if read.reader.bad or read.reader.left() > 0 {", "if Bool.False {"),
    ("too many pads in a word", LINE, "count.to_u64() > pads_in_word or ", ""),
]
