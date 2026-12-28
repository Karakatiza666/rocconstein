# Mutants of the package packages/scene: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/scene"

MUTANTS = [
    # Ref.roc
    ("nth renames the owner", "Ref.roc", "if (at == last)", "if (at == 0)"),
    ("equal names with another row differ", "Ref.roc", "a.path == b.path", "a.path == b.path and a.row == b.row"),
    ("a list of names has no end", "Ref.roc", "names.len() <= 20", "names.len() <= 99"),
    # Thing.roc
    ("a wall falls", "Thing.roc", "shaped(Box({ hx, hy, hz }), Static)", "shaped(Box({ hx, hy, hz }), Dynamic)"),
    ("a mover falls", "Thing.roc", "shaped(shape, Kinematic)", "shaped(shape, Dynamic)"),
    ("at drops the turn", "Thing.roc", "at: { ..t.at, x, y, z } }\n", "at: { ..Phys.identity, x, y, z } }\n"),
    ("turns in the other order", "Thing.roc", "Quat.mul(rot, Quat.from_axis_angle(unit, angle))", "Quat.mul(Quat.from_axis_angle(unit, angle), rot)"),
    ("paint drops the look", "Thing.roc", "Show(l) => { ..t, look: Show(l.tint(colour)) }", "Show(_) => { ..t, look: Painted(colour) }"),
    ("hidden does nothing", "Thing.roc", "hidden = |t| { ..t, look: Hidden }", "hidden = |t| t"),
    ("copies share a name", "Thing.roc", "Name(\"${whole}#${i.to_str()}\")", "Name(whole)"),
    ("copies forget the first place", "Thing.roc", "z: c.at.z + n * z", "z: n * z"),
    ("an edit finds only the first level", "Thing.roc", "_ => edit_in(c, path, f)", "_ => (c, 0)"),
    ("an edit ignores the rest of a path", "Thing.roc", "if (rest.is_empty()) (f(c), 1)", "if Bool.True (f(c), 1)"),
    ("an owned thing has no line", "Thing.roc", "t.things.append(inner.on_line(line))", "t.things.append(inner)"),
    ("a flat box", "Thing.roc", "hx > 0 and hy > 0 and hz > 0", "hx > 0 and hz > 0"),
    ("a capsule needs a straight part", "Thing.roc", "r > 0 and half >= 0", "r > 0 and half > 0"),
    # Level.roc
    ("the turn of an owner is lost", "Level.roc", "Pose.compose(outer, Pose.of_flat(p.at))", "Pose.compose({ ..outer, rot: Pose.identity.rot }, Pose.of_flat(p.at))"),
    ("a body stays at its local pose", "Level.roc", "Body(spec) => Body(placed_spec(spec, at))\n\t\tNoBody => NoBody\n\t}\n\tme =", "Body(spec) => Body(spec)\n\t\tNoBody => NoBody\n\t}\n\tme ="),
    ("the first row owns all things", "Level.roc", "add(out, inner, pose, Row(me))", "add(out, inner, pose, Row(0))"),
    ("a path ignores its owners", "Level.roc", "row.name == name and owners_fit(rows, row.owner, outer)", "row.name == name"),
    ("a path needs direct owners", "Level.roc", "if (row.name == name) outer else path)", "if (row.name == name) outer else [\"\", \"\"])"),
    ("the row of another level counts", "Level.roc", "Row(i) if fits(built.rows, i, r.path()) => Ok(i)", "Row(i) => Ok(i)"),
    ("several things of a name are one", "Level.roc", "Ok(_) => Err(Several(2))", "Ok(first) => Ok(first)"),
    ("resolve forgets the row", "Level.roc", "Ok(i) => r.found(i)\n\t\tErr(_) =>", "Ok(_) => r\n\t\tErr(_) =>"),
    ("enter forgets the origin", "Level.roc", "f(w, moved(row, built.origin), built)", "f(w, row, built)"),
    ("enter runs one row more", "Level.roc", "enter_rows = |built, w, i, end, f| if i >= end {", "enter_rows = |built, w, i, end, f| if i > end {"),
    ("spec forgets the origin", "Level.roc", "placed_spec(s, compose(built.origin, s.at))", "placed_spec(s, s.at)"),
    ("pose forgets the origin", "Level.roc", "Ok(row) => compose(built.origin, row.at)", "Ok(row) => row.at"),
    ("an entity gets a second body", "Level.roc", "Ok({ kind: Plain, body: Body(_), .. })", "Ok({ body: Body(_), .. })"),
    ("a full world is no error", "Level.roc", "Err(Full) => (sim2, Err(Full))", "Err(Full) => (sim2, Ok({}))"),
    ("an owned thing of a level has no line", "Level.roc", "level.things.append(t.on_line(line))", "level.things.append(t)"),
    # Do.roc
    ("an action never gets older", "Do.roc", "Busy => (e2, o2, { ..cursor, t0: cursor.t0 + 1 })", "Busy => (e2, o2, cursor)"),
    ("the count of steps goes on in the next action", "Do.roc", "Done => hop(plan, { ..cursor, r0: next, t0: 0 }", "Done => hop(plan, { ..cursor, r0: next, t0: cursor.t0 }"),
    ("a failure goes on", "Do.roc", "Failed => hop(plan, { ..cursor, r0: fail,", "Failed => hop(plan, { ..cursor, r0: next,"),
    ("a wait is one step longer", "Do.roc", "cursor.t0 >= steps_of", "cursor.t0 > steps_of"),
    ("a wait is not rounded", "Do.roc", "(seconds / dt + 0.5)", "(seconds / dt)"),
    ("9 actions in one step", "Do.roc", "act_of, 8)", "act_of, 9)"),
    ("an unknown row stops the entity", "Do.roc", "Err(_) => (e, o, plan.start())", "Err(_) => (e, o, cursor)"),
    ("a loop fails into itself", "Do.roc", "l, here, fail)", "l, here, here)"),
    ("first runs all of its steps", "Do.roc", "made = put(rows, last, next, fail)\n\t\tput_first(made.rows, before, next, made.entry)", "made = put(rows, last, next, fail)\n\t\tput_first(made.rows, before, made.entry, made.entry)"),
    ("first gives up at once", "Do.roc", "put_first(made.rows, before, next, made.entry)", "put_first(made.rows, before, next, fail)"),
    ("a failed plan has ended", "Do.roc", "1 => Failed", "1 => Ended"),
    ("map drops the first of a choice", "Do.roc", "First(l) => First(l.map(|s| s.map(f)))", "First(l) => First(l.drop_first(1).map(|s| s.map(f)))"),
]
