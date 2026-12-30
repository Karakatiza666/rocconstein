RIG = "packages/scene/Rig.roc"

MUTANTS = [
    ("the poses of a step are a new list", RIG, "(next, sim3) = moved(rig, at, drives3, last, bodies, older, sim2, 0)", "(next, sim3) = moved(rig, at, drives3, last, bodies, last.map(|p| p), sim2, 0)"),
    ("the shown poses share the list of the step", RIG, "shown2 = if (age == 1) copied(before, last, 0)", "shown2 = if (age == 1) last"),
    ("the copy stays in its list while it changes", RIG, "match all.replace(i, nothing) {\n\t\tErr(_) => (sim, all)\n\t\tOk({ list, prev }) => {", "match all.get(i).map_ok(|prev| { list: all, prev }) {\n\t\tErr(_) => (sim, all)\n\t\tOk({ list, prev }) => {"),
]
