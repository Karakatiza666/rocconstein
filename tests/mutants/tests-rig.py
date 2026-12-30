# Mutants of `scene.Rig` in a physics world: each edit must make an expect of tests/rig fail.
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "tests/rig"
RIG = "../../packages/scene/Rig.roc"
JAM = "../../packages/scene/Jam.roc"

MUTANTS = [
    # Bodies of the parts
    ("no body goes to its new pose", RIG, "if (now == was or id == no_body) sim else sim.drive(id, Place(now))", "sim"),
    ("the picture is a step ahead of the bodies", RIG, "shown2 = if (age == 1) copied(before, last, 0)", "shown2 = if (age == 1) copied(before, older, 0)"),
    ("a view of two steps ago counts as one", RIG, "else if (age == 2) copied(before, older, 0)", "else if (age == 2) copied(before, last, 0)"),
    ("a full world has some of the parts", RIG, "(m, without(sim2, bodies, 0))", "(m, sim2)"),
    ("a full world stops the game", RIG, "Err(Full) => (sim2, out, False)", "Err(Full) => crash \"full\""),
    # Bodies in the way
    ("nothing stops a part", RIG, "if (t.jammed) stop_chain(rig, drives, Row(t.row)) else drives", "drives"),
    ("a press stops too", RIG, "(Ok({ crushes: False, .. }), Ok(d)) =>", "(Ok(_), Ok(d)) =>"),
    ("a wall stops a part", RIG, "Ok(Dynamic) | Ok(Character) =>", "Ok(Dynamic) | Ok(Character) | Ok(Static) =>"),
    ("rigs stop each other", RIG, "Ok(Dynamic) | Ok(Character) =>", "Ok(Dynamic) | Ok(Character) | Ok(Kinematic) =>"),
    ("a crate is a wall", RIG, "Ok(Dynamic) | Ok(Character) =>", "Ok(Character) =>"),
    ("a walker is a wall", RIG, "Ok(Dynamic) | Ok(Character) =>", "Ok(Dynamic) =>"),
    ("what is behind a body does not count", RIG, "behind or Jam.depth(shape, at, other, spot) > most", "Jam.depth(shape, at, other, spot) > most"),
    ("how deep a body is does not count", RIG, "behind or Jam.depth(shape, at, other, spot) > most", "behind"),
    ("each touch is a jam", RIG, "behind or Jam.depth(shape, at, other, spot) > most", "True"),
    ("the ray goes into the part", JAM, "Vec3.normalize(Quat.rotate(out,", "Vec3.neg(Quat.rotate(out,"),
    ("a touch never ends", RIG, "Ok(i) => l.drop_at(i)", "Ok(_) => l"),
    ("a part never tries again", RIG, "wait: d.wait - 1, back: False", "wait: d.wait, back: False"),
    # Many copies
    ("only the first copy moves", RIG, "step_each(rig, list.set(i, m) ?? [], sim2, targets, dt, i + 1)", "(sim2, list.set(i, m) ?? [])"),
    # A save and a changed rig
    ("a save does not find its bodies again", RIG, "Saved if sim.resumed() => ({ ..m, tie: Has }, sim)", "Saved if Bool.False => ({ ..m, tie: Has }, sim)"),
    ("a save takes the bodies of another world", RIG, "Saved if sim.resumed() => ({ ..m, tie: Has }, sim)", "Saved => ({ ..m, tie: Has }, sim)"),
    ("the bodies of the old rig stay", RIG, "if (are_here) without(sim, m.bodies, 0) else sim", "sim"),
    ("an old rig is used as it is", RIG, "if (held.print == rig.print) (held, sim0)", "if Bool.True (held, sim0)"),
    ("a new joint starts at 0", RIG, "|j| number_or(0, (j.read)(state))", "|_| 0"),
]
