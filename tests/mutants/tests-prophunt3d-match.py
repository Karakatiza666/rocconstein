# Mutants of the rules of examples/prophunt3d in a match (its package round): each edit must make a test of
# tests/prophunt3d/match fail. Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name,
# file, old, new); old must occur exactly once in the file.
PACKAGE = "tests/prophunt3d/match"

ROUND = "../../../examples/prophunt3d/round/Round.roc"

MUTANTS = [
    ("a hidden player goes to the hunter", ROUND, "|_, t| t.seat != seat and Hall.sees(eye, { x: t.x, y: t.y, z: t.z }, Round.spec_of(t.kind).r)", "|_, t| t.seat != seat"),
    ("the seat of a hider is in its row", ROUND, "row.num(t.kind).real(t.y, height_per)", "row.num(if (t.seat == Round.nobody) t.kind else 15).real(t.y, height_per)"),
    ("the height tells a hider from a crate", ROUND, "height_per : F32\nheight_per = 40", "height_per : F32\nheight_per = 4000000"),
    ("a shot meets the hall of the owner", ROUND, "view = if (now > ago) now - ago else now", "view = if (ago > now) ago else now"),
    ("a wrong shot costs nothing", ROUND, "{ ..b, points: b.points - 1 }", "b"),
    ("a found hider stays where it is", ROUND, "hides_again(g.over(Round.at_board, |s| s.each({}, |b, _| if (b.seat == hunter) { ..b, points: b.points + 3 } else b)), hit.seat)", "g.over(Round.at_board, |s| s.each({}, |b, _| if (b.seat == hunter) { ..b, points: b.points + 3 } else b))"),
    ("a hider comes back in sight", ROUND, "|at| role == Hider and eyes.any(|e| Hall.sees(e, at, size.side))", "|at| role == Hider and Bool.False and eyes.any(|e| Hall.sees(e, at, size.side))"),
    ("the owner moves a figure in another way", ROUND, "at: Hall.moved(f.at, pad, Round.size_of(f.role)) }", "at: Hall.moved(f.at, pad, { ..Round.size_of(f.role), speed: 4.4 }) }"),
    ("the computer does not hide", ROUND, "(Ok(seat), _) if all < Round.least_hiders", "(Ok(seat), _) if Bool.False and all < Round.least_hiders"),
    ("the card does not choose the role", ROUND, "\t\t1 => Hunter\n\t\t2 => Hider\n\t\t_ => {", "\t\t_ => {"),
]
