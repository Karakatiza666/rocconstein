# Mutants of the package packages/troops: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/troops"

MUTANTS = [
    # Troop.roc
    ("play starts the current clip again", "Troop.roc", "if (clip.id == t.now.clip) t else change", "if (False) t else change"),
    ("another speed moves the clip", "Troop.roc", "since = now - at_time(t.now, now) / rate", "since = t.now.since"),
    ("a paced clip starts at its start", "Troop.roc", "layer(clip, now - part * clip.seconds / rate, rate)", "layer(clip, now, rate)"),
    ("a loop ends", "Troop.roc", "ended = |t, now| !t.now.loops and", "ended = |t, now|"),
    ("a moment counts in each step", "Troop.roc", "turns(end) > turns(start_)", "turns(end) >= turns(start_)"),
    ("a moment counts twice at the edge of a step", "Troop.roc", "start_ < at and at <= end", "start_ <= at and at <= end"),
    # Row.roc
    ("the sign of a turn is lost", "Row.roc", "sign = if (at.qw < 0) -1 else 1", "sign = 1"),
    ("the speeds change places", "Row.roc", "speed(p.now.rate).bitwise_or(speed(p.was.rate).shl_wrap(8))", "speed(p.was.rate).bitwise_or(speed(p.now.rate).shl_wrap(8))"),
    ("a fall loops", "Row.roc", "if (p.once) 0x8000 else 0", "0"),
    ("the numbers of the clips change places", "Row.roc", "r.lean.bitwise_or(clip).bitwise_or(from.shl_wrap(8))", "r.lean.bitwise_or(from).bitwise_or(clip.shl_wrap(8))"),
    ("the alpha of the team is the fade", "Row.roc", "p.colour.bitwise_and(0xFF_FFFF)", "p.colour"),
    # Fallen.roc
    ("a full list drops the new body", "Fallen.roc", "rows.set((added % most).to_u64(), body)", "rows.set((added % most).to_u64(), rows.get((added % most).to_u64()) ?? body)"),
    ("a list without a limit", "Fallen.roc", "next = if rows.len() < most.to_u64()", "next = if True"),
    # Blocks.roc
    ("an old body stays in its square", "Blocks.roc", "{ ..block, first: after }", "block"),
    ("the bodies of a square are not linked", "Blocks.roc", "put(next, old.last.to_u64(), i)", "next"),
    ("all squares are in the picture", "Blocks.roc", "seen = Stage.sees(view, middle, radius)", "seen = True"),
    ("two squares share a place in the table", "Blocks.roc", "block.x == x and block.z == z", "block.x == x"),
    ("a larger table loses the squares", "Blocks.roc", "(grown, 0.U32),\n\t\t\t|(list, n), block| (list.set(", "(grown, 0.U32),\n\t\t\t|(list, n), block| (grown.set("),
    # Troops.roc
    ("a figure outside of the picture is in it", "Troops.roc", "main: main.append(if (seen) Buckets.steps * bucket + Buckets.step_of(distance2) else no_bucket),\n\t\t\t\t\tcast: cast.append(if (casts) coarser(row, bucket, level) else no_bucket),\n\t\t\t\t\tclips: c2", "main: main.append(Buckets.steps * bucket + Buckets.step_of(distance2)),\n\t\t\t\t\tcast: cast.append(if (casts) coarser(row, bucket, level) else no_bucket),\n\t\t\t\t\tclips: c2"),
    ("the figures have no order", "Troops.roc", "main: main.append(if (seen) Buckets.steps * bucket + Buckets.step_of(distance2) else no_bucket),\n\t\t\t\t\tcast: cast.append(if (casts) c", "main: main.append(if (seen) Buckets.steps * bucket else no_bucket),\n\t\t\t\t\tcast: cast.append(if (casts) c"),
    ("the bodies have no order", "Troops.roc", "main: main.append(if (seen) Buckets.steps * bucket + Buckets.step_of(distance2) else no_bucket),\n\t\t\t\t\t\tcast", "main: main.append(if (seen) Buckets.steps * bucket else no_bucket),\n\t\t\t\t\t\tcast"),
    ("the casters are around the eye", "Troops.roc", "Vec3.sub(here, view.shadow_at)", "Vec3.sub(here, view.eye)"),
    ("the bodies that cast are around the eye", "Blocks.roc", "Vec3.sub(middle, view.shadow_at)", "Vec3.sub(middle, view.eye)"),
    ("the bodies cast in all of the reach", "Troops.roc", "if (view.shadow_at == view.eye) view.shadow_far / 2 else view.shadow_far", "view.shadow_far"),
    ("a far figure casts a shadow", "Troops.roc", "Vec3.dot(away, away) < reach * reach", "True"),
    ("a shadow is as fine as the picture", "Troops.roc", "if (level + 1 < row.lods) bucket + 1 else bucket", "bucket"),
    ("the coarsest level is never drawn", "Troops.roc", "if (row.lods > 2 and fits(row.e2)) 2 else", "if (False) 2 else"),
    ("a model without a skeleton is a figure", "Troops.roc", "Ok(row) if row.live and row.skinned => {\n\t\t\there", "Ok(row) if row.live => {\n\t\t\there"),
    ("a clip has two numbers", "Troops.roc", "Ok(c) if c != id => place_in", "Ok(_) => place_in"),
    ("a frame has 256 clips", "Troops.roc", "else if at < no_clip.to_u64()", "else if at < 256"),
    ("each new body writes all bodies", "Troops.roc", "first = if (is_same) seen else", "first = if (False) seen else"),
    ("a loaded list is taken for the old one", "Troops.roc", "list.row(seen - 1) == Ok(row)", "True"),
    ("the ring does not wrap", "Troops.roc", "(Row.bytes * (room - at).to_u64()).min(fresh.len())", "fresh.len()"),
    ("the buffer of a lost device keeps the bodies", "Troops.roc", "blocks: field.blocks.clear(), seen: 0, last: None }", "blocks: field.blocks }"),
    ("the records of the frame start at 0", "Troops.roc", "if (own >= fallen_bit) own else own + at.first", "own"),
    ("a unit has the time of no frame", "Troops.roc", "b.two(row.extent.to_bits(), now.to_bits())", "b.two(row.extent.to_bits(), 0)"),
    ("the far pipeline is the near one", "Troops.roc", "if (level < 2) parts.near else parts.far", "parts.near"),
    ("the oldest body is the first place", "Fallen.roc", "match rows.get((added % most).to_u64()) {", "match rows.get(0) {"),
    ("a list with room has an oldest body", "Fallen.roc", "if rows.len() < most.to_u64() {\n\t\t\tErr(Room)", "if rows.len() < 1 {\n\t\t\tErr(Room)"),
]
