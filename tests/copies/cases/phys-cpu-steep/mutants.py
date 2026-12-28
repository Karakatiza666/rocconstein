# See tests/copies/mutants.py.
N = "packages/phys-cpu/Narrow.roc"
MUTANTS = [
    ("the planes of a slide are a new list", "packages/phys-cpu/Walker.roc", "\t\t0 => { ..planes, a: v, n: 1 }", "\t\t0 => { ..planes, a: [].append(v).get(0) ?? v, n: 1 }"),
    ("a spare list is cleared while spare holds it", N, "(b, rest) = Narrow.take_whole(spare, spare.len() - 1)", "(b, rest) = (spare.last() ?? [], spare)"),
    ("the triangles of a part are a new list", N, "var $tris = tris0.clear()", "var $tris = []"),
]
