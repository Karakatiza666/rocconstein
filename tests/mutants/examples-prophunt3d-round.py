# Mutants of the package examples/prophunt3d/round. Run by tests/mutants.py, which reads PACKAGE and MUTANTS.
# An entry is (name, file, old, new); old must occur exactly once in the file.
PACKAGE = "examples/prophunt3d/round"

MUTANTS = [
    ("a pad makes a figure faster", "Hall.roc", "k = (if (pad.lock) 0 else if (len > 1) size.speed / len else size.speed) * Hall.step_s", "k = (if (pad.lock) 0 else size.speed) * Hall.step_s"),
    ("the numbers of a pad have no limit", "Hall.roc", "pad = checked(raw)", "pad = raw"),
    ("a locked figure walks", "Hall.roc", "(if (pad.lock) 0 else if (len > 1)", "(if (len > 1)"),
    ("walls do not stop a figure along x", "Hall.roc", "m1 = slid_x(m, vx * k, size)", "m1 = { ..m, x: m.x + vx * k }"),
    ("walls do not stop a figure along z", "Hall.roc", "m2 = slid_z(m1, vz * k, size)", "m2 = { ..m1, z: m1.z + vz * k }"),
    ("a figure falls through the floor", "Hall.roc", "m3 = fallen(m2, vy, size)", "m3 = { ..m2, y: m2.y + vy * Hall.step_s, vy }"),
    ("a figure cannot jump", "Hall.roc", "(if (pad.jump and !pad.lock) Hall.jump_speed else 0)", "0"),
    ("a shot has no cooldown", "Hall.roc", "cool = if (Hall.fires(m, pad)) Hall.cooldown else", "cool = if (Hall.fires(m, pad)) 0 else"),
    ("walls hide nothing", "Hall.roc", "is_clear = |a, b| !Hall.inner.any(|k| cuts(k, a, b))", "is_clear = |_, _| True"),
    ("a table is as high as a wall", "Hall.roc", "x0.max(y0).max(z0).max(0) < x1.min(y1).min(z1).min(1)", "x0.max(z0).max(0) < x1.min(z1).min(1)"),
]
