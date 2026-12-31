#!/usr/bin/env python3
"""The mutants of `areas`: each changes one line of a copy of packages/ and
the tests of that module must fail. Usage: python3 -I tests/areas/mutants.py [--roc PATH] [N...]"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SHAPE, CELLS, AREAS, PICTURE, HEIGHTS = "areas/Shape.roc", "areas/Cells.roc", "areas/Areas.roc", "areas/Picture.roc", "areas/Heights.roc"

# (module, the text in it, the text in its place)
MUTANTS = [
    (SHAPE, '$winding = $winding + Shape.wind(a, b, x, z)', '$winding = $winding + Shape.wind(a, b, x, z).abs()'),
    (SHAPE, 'if az <= z and z < bz {', 'if az <= z and z <= bz {'),
    (SHAPE, 'if x < form.x0.to_i64() or x > form.x1.to_i64()', 'if x <= form.x0.to_i64() or x > form.x1.to_i64()'),
    (SHAPE, 'cut_length = (radius * half_tan).min(u.length / 2).min(v.length / 2)', 'cut_length = radius * half_tan'),
    (SHAPE, '[right_side_closed(loop, half), right_side_closed(backwards(loop), half)]', '[right_side_closed(loop, half)]'),
    (SHAPE, '[cap(second, at(reversed, n - 2), at(reversed, n - 1), half)]', '[second]'),
    (SHAPE, 'if dot > -0.99 and cut_length * 2 <= u.length and cut_length * 2 <= v.length {', 'if dot > -0.99 {'),
    (SHAPE, 'tidy(cut(low_z, limit, Z, Below, limit))', 'tidy(low_z)'),
    (SHAPE, 'if value > $worst_value {', 'if value < $worst_value {'),
    (CELLS, 'i0: column(c, box.x0 - 1),', 'i0: column(c, box.x0) + 1,'),
    (CELLS, 'return shape + 1\n', 'return shape\n'),
    (CELLS, 'and owners_inside(c.blocks, points, forms, start, shape, here)', ''),
    (CELLS, '$winding = $winding + up(a, b, here) + Shape.wind(a, b, here.x, here.z) - Shape.wind(a, b, here.x1, here.z)', '$winding = $winding + Shape.wind(a, b, here.x, here.z) - Shape.wind(a, b, here.x1, here.z)'),
    (CELLS, 'if ax.min(bx) > x or x >= ax.max(bx) {', 'if ax.min(bx) > x or x > ax.max(bx) {'),
    (CELLS, 'if (cross == 0) (dz > 0 and dx > 0) or (dz < 0 and dx < 0) else (cross < 0) == (dx > 0)', 'if (cross == 0) False else (cross < 0) == (dx > 0)'),
    (CELLS, '(p.min(q) - 1, p.max(q) + 1)', '(p.max(q), p.min(q))'),
    (CELLS, 'x: ceiling((floor - az) * (bx - ax), bz - az) + ax', 'x: (floor - az) * (bx - ax) // (bz - az) + ax'),
    (CELLS, 'if (!$closed or $wanted.contains(entry.shape)) and', 'if !$closed and'),
    (CELLS, 'entry.count == 0 and (owner == Shape.none or whole(forms, found, cell, owner))', 'entry.count == 0'),
    (CELLS, 'while $entries > 0 and word(blocks, $at) != owner {', 'while $entries > 9999 and word(blocks, $at) != owner {'),
    (AREAS, 'else In({ x: px.min(far - 1), z: pz.min(far - 1) })', 'else In({ x: px, z: pz })'),
    (AREAS, 'turn = if (out < 0) -1 else 1', 'turn = 1'),
    (AREAS, 'if !on_border(limit, a, c) {', 'if Bool.True {'),
    (AREAS, '{ distance: if (inside) -$near.distance else $near.distance,', '{ distance: $near.distance,'),
    (AREAS, 'other = changes.drop_if(', 'other = changes.keep_if('),
    (AREAS, 'updated = if (Cells.is_on(cells)) Cells.update(cells, points, rings, forms, $box) else cells', 'updated = cells'),
    (AREAS, 'owner = if (flat.owner == Shape.none) Shape.none else flat.owner + base', 'owner = flat.owner'),
    (AREAS, 'Shape.covers(b.points, b.rings, form, x, z) and (form.owner == Shape.none or covered(b, form.owner.to_u64(), x, z))', 'Shape.covers(b.points, b.rings, form, x, z)'),
    (AREAS, 'ok and (flat.owner == Shape.none or flat.owner.to_u64() < i) and', 'ok and'),
    (AREAS, '(half / 4).floor_to_i64_try()', '(half * 4).floor_to_i64_try()'),
    (AREAS, 'if dice(2) * tries.to_f32() < per_100_m2(under).min(most) and (clear <= 0 or b.edge(p, clear) == NoEdge) {', 'if dice(2) * tries.to_f32() < per_100_m2(under).min(most) {'),
    (AREAS, '(Shape.thick(bent, width / 2), width * 8, bent)', '(Shape.thick(bent, width / 2), 0, bent)'),
    (PICTURE, 'winding = $crossings.fold(0.I32, |w, c| if (c.x > x) w + c.turn else w)', 'winding = $crossings.fold(0.I32, |w, c| if (c.x > x) w + 1 else w)'),
    (PICTURE, 'reach = half + soft_margin + corner', 'reach = half + soft_margin'),
    (PICTURE, 'if half > 0 and far + corner + soft_margin <= half {', 'if half > 0 and far <= half {'),
    (PICTURE, 'if owner == none or whole(found, areas, cell, owner) {', 'if Bool.True {'),
    (PICTURE, '$words = $words.set(4, amounts_at.to_u32_wrap()) ?? []', '$words = $words.set(4, 0) ?? []'),
    (AREAS, 'match list.find_first(|x| x.line == info.line) {', 'match list.find_first(|x| x.line == info.line + 1) {'),
    (AREAS, 'Err(_) => copied($next, b, i)', 'Err(_) => copied($next, b, 0)'),
    (AREAS, 'Err(_) => Ok(b.renewed($next))', 'Err(_) => Ok($next)'),
    (AREAS, 'next = if (Cells.is_on(old.cells)) { ..fresh, cells: Cells.make(fresh.points, fresh.rings, fresh.forms, Cells.cell_size(old.cells), fresh.limit.to_i64()) } else fresh', 'next = { ..fresh, cells: old.cells }'),
    (AREAS, 'Ok(Kind((number.to_u64() - before + now).to_u32_wrap(), played))', 'Ok(Kind(number, played))'),
    (AREAS, 'come = if (i < count - $last) seen_box(now, i) else []', 'come = []'),
    (AREAS, 'gone = if (i < old_count - $last) seen_box(old, i) else []', 'gone = []'),
    (AREAS, 'if i >= least - $last or !same_area(old, i, now, i) {', 'if !same_area(old, i, now, i) and i < least - $last {'),
    (AREAS, 'if flat.owner != Shape.none and flat.owner.to_u64() >= b.kinds.len() {', 'if Bool.False {'),
    (HEIGHTS, 'reach: (outside.max(inside) * 16).max(1),', 'reach: outside.max(inside) * 16,'),
    (HEIGHTS, 'grown(box_of(shells), outside * 16)', 'box_of(shells)'),
    (HEIGHTS, 'if holds(groups.get(g) ?? no_box, p, $near.distance) {', 'if holds(groups.get(g) ?? no_box, p, 0) {'),
    (HEIGHTS, 'far.max(distance(owner, p, reach).distance)', 'far'),
    (HEIGHTS, 'height(items, i, ground, { x: p.x + near.dx, z: p.z + near.dz }) + by', 'under + by'),
    (HEIGHTS, 'return edge + above * t * (2 - t)', 'return edge + above * t'),
    (HEIGHTS, '(0 - 2 * above * bank / (outside * up)).max(0).min(3)', '0'),
    (HEIGHTS, 'Ok({ a, b, hidden: False }) => {', 'Ok({ a, b, .. }) => {'),
    (HEIGHTS, '$boxes.concat($boxes.keep_if(|box| line.sides.any(|s| meets(box, wider(wider(no_box, s.a), s.b)))).map(|box| grown(box, more)))', '$boxes'),
    (HEIGHTS, 'old.sublist({ start: $first, len: old_count - $last - $first }).concat(', '[].concat('),
    (AREAS, 'round, soft, does: info.does }', 'round, soft, does: Area.untouched }'),
    (AREAS, '} else if is_flat(flat.does) and !is_line(flat.form) {', '} else if Bool.False {'),
    (AREAS, 'metres.abs() <= side.max(100) and bank >= 0 and bank <= side', 'metres.abs() <= side.max(100) and bank <= side'),
    (AREAS, 'if (form.owner == Shape.none) [own] else [own].concat(shells(b, form.owner.to_u64()))', '[own]'),
]


def main():
    args = sys.argv[1:]
    roc = str(ROOT / "tools/roc/roc")
    if args[:1] == ["--roc"]:
        roc, args = str(Path(args[1]).resolve()), args[2:]
    wanted = [int(a) for a in args] or range(len(MUTANTS))
    survived = []
    with tempfile.TemporaryDirectory() as work:
        shutil.copytree(ROOT / "packages", Path(work) / "packages")
        for n in wanted:
            module, old, new = MUTANTS[n]
            path = Path(work) / "packages" / module
            source = path.read_text()
            if source.count(old) != 1:
                print(f"FAIL mutant {n} {module}: the text is there {source.count(old)} times: {old}")
                survived.append(n)
                continue
            path.write_text(source.replace(old, new))
            run = subprocess.run([roc, "test", "--no-cache", str(Path(work) / "packages/areas/main.roc")], cwd=work, capture_output=True, text=True, timeout=600)
            path.write_text(source)
            out = run.stdout + run.stderr
            # A mutant that does not compile proves nothing.
            killed = "── ✗ fail" in out or "── ✗ crash" in out or "crashed" in out
            print(f"{'PASS' if killed else 'FAIL'} mutant {n} {module}: {'killed' if killed else 'survived or did not compile'}: {old} -> {new}", flush=True)
            if not killed:
                survived.append(n)
                print(out[-1500:])
    print(f"mutants: {len(wanted) - len(survived)} of {len(wanted)} killed")
    sys.exit(1 if survived else 0)


if __name__ == "__main__":
    main()
