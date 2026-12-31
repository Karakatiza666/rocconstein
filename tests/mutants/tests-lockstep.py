# Mutants of the package packages/lockstep: each edit must make a match of tests/lockstep fail.
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "tests/lockstep"

LINE = "../../packages/lockstep/Lockstep.roc"

MUTANTS = [
    ("a step does not wait for the orders", LINE, "IsReady(asked.seats.all(|s| !is_in(s) or s.heard >= turn))", "IsReady(True)"),
    ("a turn counts twice", LINE, "if t.turn != seat_of(line, i).heard + 1 or", "if"),
    ("a turn from far ahead counts", LINE, " or t.turn > whole + Clock.most or", " or"),
    ("the turns are not said again on a new line", LINE, "line.mine.fold(line, |l, m| say(l, m.payload))", "line"),
    ("the game does not hear that a seat left", LINE, "Gone => (rules.act)(g1, seat, Left)", "Gone => g1"),
    ("a seat that left is waited for", LINE, "Left(seat) => gone(line, seat)", "Left(_) => line"),
    ("a seat that sleeps is never dropped", LINE, "and waited_ms(looked) >= patience_ms) vote_all", "and Bool.False) vote_all"),
    ("one vote is enough", LINE, "if (ones(votes) > others // 2) gone", "if (ones(votes) > 0) gone"),
    ("votes for other turns count", LINE, "or !is_in(seat) or seat.heard != heard {", "or !is_in(seat) {"),
    ("a pause does not hold", LINE, "} else if is_paused(line) or line.hold {", "} else if line.hold {"),
    ("nobody can end the pause of another", LINE, "GoOn(after) => if (after <= seat_of(line, i).heard)", "GoOn(after) => if (Bool.False and after <= seat_of(line, i).heard)"),
    ("the speed does nothing", LINE, "line.clock.pace() else line.percent)", "line.clock.pace() else 100)"),
    ("a jump runs at the normal speed", LINE, "} else if line.is_jumping() {", "} else if Bool.False {"),
    ("a different world is not found", LINE, "} else if first.hash == hash or !line.split.is_none() {", "} else if Bool.True {"),
    ("a different world plays on", LINE, "split_on({ ..line, stop: last, split:", "split_on({ ..line, stop: no_stop, split:"),
    ("a replay does not notice another world", LINE, "if wanted.is_empty() or wanted == hashes {", "if Bool.True {"),
    ("a replay of other rules runs", LINE, "if (head.rules == line.room.rules()) Ok", "if (Bool.True) Ok"),
    ("the replay forgets who left", LINE, "({ ..line, record: Record.left(line.record, turn - line.recorded, seat), recorded: turn }, Gone)", "(line, Gone)"),
    ("the replay forgets the orders", LINE, "record: Record.orders(line.record, turn - line.recorded, seat, prev.orders), recorded: turn }", "record: line.record }"),
    ("bytes that are no order are read again", LINE, "Ok({ value, rest }) if rest > 0 => acted((rules.act)(g, seat, Order(value)), rules, seat, bytes.drop_first(rest), count + 1)", "Ok({ value, rest }) if rest > 0 => acted((rules.act)(g, seat, Order(value)), rules, seat, bytes, count + 1)"),
    ("going alone waits for the others", LINE, "else if (s.is == In) { ..s, is: Gone } else s)\n\t\t\tsay_turns", "else s)\n\t\t\tsay_turns"),
]
