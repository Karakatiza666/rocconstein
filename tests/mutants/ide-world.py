# Mutants of the world panel of the IDE: each edit must make an expect of ide/world fail.
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "ide/world"

MUTANTS = [
    # The level and its rows
    ("`Level.Built` does not win", "Panel.roc", "built = types.find_first(|t| t.is_built)", "built = types.find_first(|t| !t.is_built)"),
    ("a file with no level empties the panel", "Panel.roc", "if path != world.path and level_of(doc).is_ok() =>", "if path != world.path =>"),
    ("rows of an older text win", "Panel.roc", "Ok(d) => { ..next, seen: d.revision, pairs: Follow.pairs(news.doc, d.doc), shown: Follow.moved({ doc: news.doc, shown }, d.doc) }", "Ok(_) => next"),
    ("rows of another file are taken", "Panel.roc", "if news.path != world.path {", "if Bool.False {"),
    ("an error of another file is told", "Panel.roc", "if (news.path == world.path) { ..world, trouble: Trouble(news.note) } else world", "{ ..world, trouble: Trouble(news.note) }"),
    ("a level forgets its camera", "Panel.roc", "eye = eyes.find_first(|e| e.path == path).map_ok(|e| e.eye) ?? Eye.start", "eye = Eye.start"),
    ("the last good world is not told", "Panel.roc", "\"${n.text} This is the last good world.\"", "n.text"),
    # A click
    ("the far thing is hit", "Panel.roc", "Ok(far) if far < best => (far, s.line)", "Ok(far) if far > best or best == 1000000 => (far, s.line)"),
    ("a hidden marker is hit", "Panel.roc", "_ => world.are_marks_on\n", "_ => True\n"),
    ("a turn of the camera selects", "Panel.roc", "Look({ picks: True, has_moved: False, .. }) =>", "Look({ picks: True, .. }) =>"),
    ("a shaken click is a drag", "Panel.roc", "(a.y - b.y).abs() > 3", "(a.y - b.y).abs() > 0"),
    ("the level has an outline", "Panel.roc", "Ok(old) if !is_level =>", "Ok(old) if !is_level or is_level =>"),
    # A drag
    ("a gray handle moves", "Panel.roc", "if !grips.is_free(grip) {", "if Bool.False {"),
    ("an item of a `for` has free handles", "Panel.roc", "(Loop(for_line), _) => target_of(grips_of(world, rows, spot, False),", "(Loop(for_line), _) => target_of(grips_of(world, rows, spot, True),"),
    ("a part of a prefab has free handles", "Panel.roc", "(Prefab(owner), _) => target_of(grips_of(world, rows, spot, False),", "(Prefab(owner), _) => target_of(grips_of(world, rows, spot, True),"),
    ("the text changed and the drag goes on", "Panel.roc", "Ok(now) if now.revision == d.revision =>", "Ok(now) =>"),
    ("each move of a drag is a step", "Panel.roc", "Drag(d.key))) {", "Alone)) {"),
    ("the thing moves only after `eval`", "Panel.roc", "(Panel.follow({ ..world, pointer: Drag({ ..d, revision }) }, changed), changed)", "({ ..world, pointer: Drag({ ..d, revision }) }, changed)"),
    ("no grid", "Panel.roc", "step = if (snap > 0) snap else 0.01", "step = 0.01"),
    ("a grid of its own when it is off", "Panel.roc", "step = if (snap > 0) snap else 0.01", "step = 0.5"),
    ("the ground moves x only", "Panel.roc", "_ => to(start.x, p.x, way.x, step).concat(to(start.z, p.z, way.z, step))", "_ => to(start.x, p.x, way.x, step)"),
    ("a turn on the grid of the places", "Panel.roc", "unit = if (snap > 0) 0.26179938779914946 else 0.01", "unit = if (snap > 0) snap else 0.01"),
    ("nearest is below", "Panel.roc", "(if (steps < 0) steps - 0.5 else steps + 0.5)", "steps"),
    ("a turn is told as a move", "Panel.roc", "if (d.grip == Turn) \"turned\" else \"moved\"", "\"moved\""),
    # The camera
    ("the middle button turns", "Panel.roc", "(Middle, _) => { ..w, pointer: Pan(at) }", "(Middle, _) => look_from(False)"),
    ("a second command starts from the middle of the flight", "Panel.roc", "Flying({ to, .. }) => to\n\t\tStill => world.eye", "Flying(_) => world.eye\n\t\tStill => world.eye"),
    ("a turn of the camera can write the text", "Panel.roc", "Drag(_) => True\n\t\t\t_ => False", "Drag(_) => True\n\t\t\t_ => True"),
    ("the pairs of an older text stay", "Panel.roc", "if (d.revision == world.seen) world.pairs else", "if (d.revision >= world.seen) world.pairs else"),
    ("an edit keeps the old pairs", "Panel.roc", "pairs: Follow.pairs(doc, d.doc), ", ""),
    ("a flight never ends", "Panel.roc", "if (next >= 1) { ..world, eye: to, flight: Still } else", "if (next >= 100) { ..world, eye: to, flight: Still } else"),
    ("the names stay without markers", "Panel.roc", "(if (world.are_marks_on) marks(camera, world) else [])", "marks(camera, world)"),
    # The text and the things
    ("items after an edit are lost", "Follow.roc", "if (after.get(n).map_ok(code) == Ok(at)) Now(n) else Gone", "Gone"),
    ("the count of new items does not matter", "Follow.roc", "first_back = after.len() - U64.min(back, after.len())", "first_back = front + touched"),
    ("a thing stays when its owner moves", "Follow.roc", "_ => if (owners.0 == owners.1) out.append(s) else", "_ => if (owners.0 == owners.1 or Bool.True) out.append(s) else"),
    ("a thing of Roc code moves twice", "Follow.roc", "Ok(m) if is_own =>", "Ok(m) if is_own or !is_own =>"),
    ("the way is in the space of the level", "Follow.roc", "Pose.compose(owners.1, move(Pose.relative(owners.0, Pose.of_flat(s.at)), m))", "move(Pose.of_flat(s.at), m)"),
    ("a turn after `.at` is about the item", "Follow.roc", "Point(p) => p\n", "Point(_) => place\n"),
    # The numbers of a line
    ("an equal number is written again", "Spot.roc", "changed = numbers.keep_if(|n| n.arg.value != Number(n.to))", "changed = numbers"),
    ("the text between two numbers is lost", "Spot.roc", "\"${out}${text(from, n.arg.at)}${number(n.to)}\"", "\"${out}${number(n.to)}\""),
    ("a minus is lost", "Spot.roc", "if (value < 0 and parts > 0) \"-\" else \"\"", "\"\""),
    ("0 has a minus", "Spot.roc", "if (value < 0 and parts > 0)", "if (value < 0)"),
    ("the first `.at` counts", "Spot.roc", "last = list.find_last_index(is_at)", "last = list.find_first_index(is_at)"),
    ("a number after `copies` is ignored", "Spot.roc", "group = all.find_last_index(|c| c.name == \"copies\").map_ok(|i| i + 1) ?? 0", "group = 0"),
]
