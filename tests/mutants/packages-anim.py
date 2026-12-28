# Mutants of the package packages/anim: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/anim"

MUTANTS = [
    # Anim.roc: the choice of clips
    ("play starts the current clip again", "Anim.roc", "if (clip.id == a.base.clip) a else change(a, layer(clip, 0), seconds)", "change(a, layer(clip, 0), seconds)"),
    ("play_synced starts the current clip again", "Anim.roc", "if clip.id == a.base.clip {", "if Bool.False {"),
    ("play_synced keeps the seconds", "Anim.roc", "first = part * clip.seconds", "first = part * a.base.seconds"),
    ("play_synced starts at 0", "Anim.roc", "part = if (a.base.seconds > 0) a.base.time / a.base.seconds else 0", "part = 0.F32"),
    ("the other clip fades out", "Anim.roc", "if (a.fade.now >= 0.5) a.base else a.from", "if (a.fade.now >= 0.5) a.from else a.base"),
    ("the new clip fades out always", "Anim.roc", "if (a.fade.now >= 0.5) a.base else a.from", "a.base"),
    ("a fade of 0 seconds takes its time", "Anim.roc", "if (w.rate.abs() >= at_once and dt > 0) w.rate else w.rate * dt", "w.rate * dt"),
    ("a fade goes past its end", "Anim.roc", "(w.now + way).min(1).max(0)", "(w.now + way).max(0)"),
    ("the old clip stays", "Anim.roc", "if (a.fade.now >= 1) no_layer else moved_by(a.from, dt)", "moved_by(a.from, dt)"),
    ("the old clip stands still", "Anim.roc", "if (a.fade.now >= 1) no_layer else moved_by(a.from, dt)", "if (a.fade.now >= 1) no_layer else a.from"),
    ("the old clip has the weight of the new one", "Anim.roc", "sample(a.from, alpha, 1 - fade)", "sample(a.from, alpha, fade)"),
    # Anim.roc: the overlay
    ("an overlay starts again in each step", "Anim.roc", "if clip.id == a.over.clip and a.lift.rate > 0 {", "if Bool.False {"),
    ("an overlay that fades out cannot start", "Anim.roc", "if clip.id == a.over.clip and a.lift.rate > 0 {", "if clip.id == a.over.clip {"),
    ("an overlay starts at weight 0", "Anim.roc", "now = a.lift.now", "now = 0.F32"),
    ("an overlay loses its mask", "Anim.roc", "mask: o.mask.groups", "mask: a.mask"),
    ("an overlay never fades out", "Anim.roc", "(over.seconds - over.time) * lift.rate <= over.speed", "Bool.False"),
    ("a looping overlay fades out", "Anim.roc", "over.clip != 0 and !over.loops and", "over.clip != 0 and"),
    ("an overlay never leaves", "Anim.roc", "gone = a.lift.now <= 0 and a.lift.rate < 0", "gone = Bool.False"),
    ("end_overlay goes up", "Anim.roc", "rate: 0 - rate_of(seconds)", "rate: rate_of(seconds)"),
    ("end_overlay without an overlay", "Anim.roc", "if a.over.clip == 0 {", "if Bool.False {"),
    # Anim.roc: time
    ("a clip that ends goes on", "Anim.roc", "(l.time + way).min(l.seconds).max(0)", "(l.time + way).max(0)"),
    ("speed does nothing", "Anim.roc", "way = l.speed * dt", "way = dt"),
    ("a loop loses its rest", "Anim.roc", "rest = time - turns.to_f32() * length", "rest = 0.F32"),
    ("a loop goes below 0", "Anim.roc", "if (rest < 0) rest + length else rest", "rest"),
    ("a loop reaches its length", "Anim.roc", "if (up < length) up else 0", "up"),
    ("a loop ends", "Anim.roc", "!a.base.loops and a.base.time", "a.base.time"),
    ("a draw shows the end of the step", "Anim.roc", "l.moved * (1 - alpha)", "0 * alpha"),
    ("a draw goes past the end of a loop", "Anim.roc", "if (l.loops) wrapped(time, l.seconds) else time, weight", "time, weight"),
    ("the weights jump", "Anim.roc", "w.was + (w.now - w.was) * alpha", "w.now + 0 * alpha"),
    # Anim.roc: markers
    ("markers of the overlay do not count", "Anim.roc", "crossed(base, mark) or crossed(over, mark) or", "crossed(base, mark) or"),
    ("only the first mark counts", "Anim.roc", " or any_passed(base, over, marks, i + 1)", ""),
    ("a mark of another clip counts", "Anim.roc", "if mark.clip != l.clip or l.moved == 0 {", "if l.moved == 0 {"),
    ("a mark at the end of a loop is lost", "Anim.roc", "if (l.loops and mark.at >= l.seconds) 0 else mark.at", "mark.at"),
    ("a mark on a step counts twice", "Anim.roc", "at >= low and (at < high or", "at >= low and (at <= high or"),
    ("a mark at the end of a clip is lost", "Anim.roc", "(!l.loops and high >= l.seconds)", "Bool.False"),
    ("the end of a loop loses marks", "Anim.roc", "at >= low or at < high", "at >= low"),
    ("a long step loses marks", "Anim.roc", "if l.loops and l.moved.abs() >= l.seconds {", "if Bool.False {"),
    ("backwards loses marks", "Anim.roc", "if (l.moved > 0) (l.was, l.time) else (l.time, l.was)", "(l.was, l.time)"),
    # Pose.roc: the rows of the bake
    ("the inverse keeps the scale", "Pose.roc", "s: 1 / rest.s }", "s: rest.s }"),
    ("the scale of a key is halved", "Pose.roc", "(at.s * 8192 + 0.5)", "(at.s * 4096 + 0.5)"),
    ("the extent of a clip does nothing", "Pose.roc", "k = if (extent > 0) 1 / extent else 0", "k = 1.F32"),
    ("-1 is not the lowest snorm16", "Pose.roc", "(v.max(-1).min(1)", "(v.max(0).min(1)"),
    # Pose.roc: the kernel
    ("all actors start at item 0", "Pose.roc", "joint = i.minus_wrap(actor.first)", "joint = i"),
    ("an actor for each 16 items", "Pose.roc", "b.owners.at(i.shr_zf_wrap(3))", "b.owners.at(i.shr_zf_wrap(4))"),
    ("items behind the last joint move", "Pose.roc", "if joint >= actor.joints {", "if joint > actor.joints {"),
    ("the base reads one pose", "Pose.roc", "actor.base_b.plus_wrap($at)", "actor.base_a.plus_wrap($at)"),
    ("a fade reads one pose", "Pose.roc", "actor.from_b.plus_wrap($at)", "actor.from_a.plus_wrap($at)"),
    ("no fade", "Pose.roc", "if actor.from_weight > 0 {", "if Bool.False {"),
    ("no overlay", "Pose.roc", "if actor.over_weight > 0 and", "if Bool.False and"),
    ("the mask does nothing", "Pose.roc", "actor.over_weight > 0 and $row.groups.bitwise_and(actor.mask) != 0", "actor.over_weight > 0"),
    ("the mask of the first joint counts", "Pose.roc", "$row.groups.bitwise_and", "own.groups.bitwise_and"),
    ("the joints do not follow their parents", "Pose.roc", "if parent < $at {", "if Bool.False {"),
    ("the parent comes first", "Pose.roc", "$sum = compose(unit(local), $sum)", "$sum = compose($sum, unit(local))"),
    ("a blended rotation gets shorter", "Pose.roc", "$sum = compose(unit(local), $sum)", "$sum = compose(local, $sum)"),
    ("the matrix keeps the extent", "Pose.roc", "m03: m.x * shrink", "m03: m.x"),
    # Pose.roc: rotations
    ("the long way", "Pose.roc", "v = if (dot < 0) 0 - t else t", "v = t"),
    ("compose turns about x the other way", "Pose.roc", "tx = 2 * (a.qy * b.z - a.qz * b.y)", "tx = 2 * (a.qz * b.y - a.qy * b.z)"),
    ("compose loses a part of qy", "Pose.roc", "qy: a.qw * b.qy - a.qx * b.qz", "qy: a.qw * b.qy + a.qx * b.qz"),
    ("the matrix is transposed in xz", "Pose.roc", "m02: d * (m.qx * m.qz + m.qw * m.qy)", "m02: d * (m.qx * m.qz - m.qw * m.qy)"),
]
