# Mutants of the package packages/terrain: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/terrain"

MUTANTS = [
    ("squares are split along the other diagonal", "Terrain.roc", "list.append(a).append(c).append(b).append(d).append(b).append(c)", "list.append(a).append(d).append(b).append(a).append(c).append(d)"),
    ("height_at uses the other triangle", "Terrain.roc", "if fu + fv <= 1 {", "if fu + fv <= 0.5 {"),
    ("the collider has a wrong step", "Terrain.roc", "step: edge / 32", "step: edge / 33"),
    ("the coarse slope has the fine reach", "Terrain.roc", "slope_word(samples, at_i, at_k, 2, step)", "slope_word(samples, at_i, at_k, 1, step)"),
    ("a corner ignores the diagonal tile", "Terrain.roc", "south_east = east.max(south).max(at(1, 1))", "south_east = east.max(south)"),
    ("only the next level counts as coarser", "Terrain.roc", "at = |dx, dz| coarser_at(table, cell, dx, dz, 5)", "at = |dx, dz| coarser_at(table, cell, dx, dz, 1)"),
    ("the east skirt follows the west neighbour", "Terrain.roc", ".bitwise_or(alone(table, cell, 1, 0).shl_wrap(1))", ".bitwise_or(alone(table, cell, -1, 0).shl_wrap(1))"),
    ("the south skirt is that of the north edge", "Terrain.roc", "2 => 32 * 33 + j", "2 => j"),
    ("the lowest height is not the lowest", "Terrain.roc", "low.min(h), high.max(h)", "low.max(h), high.max(h)"),
    ("tiles out of the picture cast no shadow", "Terrain.roc", "cast_count = ((seen.bytes + unseen.bytes) // 16).to_u32_wrap()", "cast_count = (seen.bytes // 16).to_u32_wrap()"),
    ("upload writes slot 0", "Terrain.roc", "offset: slot.to_u64() * Terrain.mesh_bytes.to_u64()", "offset: 0"),
    ("the haze starts where it ends", "Terrain.roc", "haze.near.to_bits()), haze.far.to_bits(), haze.colour)", "haze.far.to_bits()), haze.near.to_bits(), haze.colour)"),
    ("a land without haze has haze", "Terrain.roc", "conf.?haze ?? { near: 0, far: 0, colour: 0 }", "conf.?haze ?? { near: 0, far: 1, colour: 0 }"),
    ("ground stays when its cell leaves", "Ground.roc", "if zone.live(Grid.from_key(key)) {", "if zone.live(Grid.from_key(key)) or True {"),
    ("a cell is laid again in each step", "Ground.roc", "if zone.live(cell) and !laid_at(acc.plots, Grid.key(cell), 0) {", "if zone.live(cell) {"),
    ("ground is not at its cell", "Ground.roc", "x: cell.x.to_f32() * edge", "x: cell.z.to_f32() * edge"),
    ("the heights of a cell stay loaded", "Ground.roc", "sim.remove(body).unload(geometry)", "sim.remove(body)"),
]
