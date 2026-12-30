app [Model, main] {
	core: "../../../../packages/core/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import core.Game
import core.Store

# The forms that the rules of `packages/lint` are about, and forms that look alike. One function
# is one case of bounds.txt. A line with `# finds: RULE` is a finding of lint.py, and its case
# must copy. Every other case must not. The self-test of the lint checks both sides.

Dot := { x : F32, hits : U32 }.{
	pose : Dot -> Store.Pose
	pose = |d| { x: d.x, y: 0, angle: 0 }

	alive : Dot -> Bool
	alive = |d| d.x >= 0
}

Ev := [Note(Store.Id)]

Cue := [Silence].{
	index : Cue -> U64
	index = |_| 0
}

# A value with a list that a chain of methods changes in place, as a frame of `rocco` is.
Frame := { bytes : List(U64) }.{
	clear : Frame -> Frame
	clear = |{ bytes }| { bytes: bytes.set(0, 1) ?? [] }

	put : Frame, U64 -> Frame
	put = |{ bytes }, x| { bytes: bytes.set(1, x) ?? [] }

	len : Frame -> U64
	len = |f| f.bytes.len()
}

W : { rows : Rows, a : Store(Dot), b : Store(Dot), ids : List(U64), buf : List(U64), frame : Frame, first : Store.Id, sum : F32 }

G : Game.World(W, Ev, Cue)

Rows : { rows : List(List(U64)), pen : List(U64) }

rows_of : Game.Lens(W, Rows, b, c)
rows_of = |w, b, f| {
	(a, c) = f(w.rows, b)
	({ ..w, rows: a }, c)
}

# Item 0 of row 0, with one owner.
first_item : List(List(U64)) -> List(List(U64))
first_item = |rows|
	match rows.replace(0, []) {
		Ok({ list, prev }) => list.set(0, prev.set(0, 7) ?? []) ?? []
		Err(_) => []
	}

pair_then_write : Rows -> Rows
pair_then_write = |{ rows, pen }| {
	if rows.is_empty() {
		return { rows, pen }
	}
	note = match (rows.get(1), rows.get(2)) { # finds: L9
		(Ok(a), Ok(b)) => pen.set(0, a.len() + b.len()) ?? []
		_ => pen
	}
	{ rows: first_item(rows), pen: note }
}

nested_then_write : Rows -> Rows
nested_then_write = |{ rows, pen }| {
	if rows.is_empty() {
		return { rows, pen }
	}
	note = match rows.get(1) {
		Ok(a) => match rows.get(2) {
			Ok(b) => pen.set(0, a.len() + b.len()) ?? []
			_ => pen
		}
		_ => pen
	}
	{ rows: first_item(rows), pen: note }
}

a_of : Game.Lens(W, Store(Dot), b, c)
a_of = |w, b, f| {
	(a, c) = f(w.a, b)
	({ ..w, a }, c)
}

b_of : Game.Lens(W, Store(Dot), b, c)
b_of = |w, b, f| {
	(a, c) = f(w.b, b)
	({ ..w, b: a }, c)
}

frame_of : Game.Lens(W, Frame, b, c)
frame_of = |w, b, f| {
	(a, c) = f(w.frame, b)
	({ ..w, frame: a }, c)
}

ids_of : Game.Lens(W, List(U64), b, c)
ids_of = |w, b, f| {
	(a, c) = f(w.ids, b)
	({ ..w, ids: a }, c)
}

hit : Store(Dot), Store.Id -> Store(Dot)
hit = |s, id| s.update(id, |d| { ..d, hits: d.hits + 1 })

hit_one : G, Store.Id, Dot -> G
hit_one = |g, id, _| g.over(a_of, |s| hit(s, id))

bump : Store(Dot) -> Store(Dot)
bump = |s| s.each({}, |d, _| { ..d, x: d.x + 1 })

first : Store(Dot) -> Store.Id
first = |s| s.find(|_| True) ?? Store.Id.none

fold_world_same : G -> G
fold_world_same = |g| g.read(|w| w.a).fold(g, |g2, id, _| g2.over(a_of, |s| hit(s, id))) # finds: L1

fold_world_other : G -> G
fold_world_other = |g| g.read(|w| w.b).fold(g, |g2, id, _| g2.over(a_of, |s| hit(s, id))) # finds: L1

fold_world_changes_b : G -> G
fold_world_changes_b = |g| g.read(|w| w.a).fold(g, |g2, id, _| g2.over(b_of, |s| hit(s, id))) # finds: L1

fold_world_update : G -> G
fold_world_update = |g| g.read(|w| w.a).fold(g, |g2, id, _| g2.update(a_of, id, |d| { ..d, hits: d.hits + 1 })) # finds: L1

fold_world_helper : G -> G
fold_world_helper = |g| g.read(|w| w.a).fold(g, hit_one) # finds: L1

fold_world_list : G -> G
fold_world_list = |g| g.read(|w| w.ids).fold(g, |g2, _| g2.over(a_of, bump)) # finds: L1

fold_kept : G -> G
fold_kept = |g| {
	b = g.read(|w| w.b)
	b.fold(g, |g2, id, _| g2.over(a_of, |s| hit(s, id))) # finds: L1
}

for_world_list : G -> G
for_world_list = |g| {
	var $g = g
	for _ in g.read(|w| w.ids) { # finds: L1
		$g = $g.over(a_of, bump)
	}
	$g
}

kept_then_changed : G -> G
kept_then_changed = |g| {
	before = g.read(|w| w.a)
	g2 = g.over(a_of, bump) # finds: L2
	g2.edit(|w| { ..w, sum: before.len().to_f32() })
}

kept_then_updated : G -> G
kept_then_updated = |g| {
	before = g.read(|w| w.a)
	g.update(a_of, first(before), |d| { ..d, hits: 1 }).edit(|w| { ..w, sum: before.len().to_f32() }) # finds: L2
}

kept_then_edited : G -> G
kept_then_edited = |g| {
	before = g.read(|w| w.a)
	g.edit(|w| { ..w, a: bump(w.a) }).edit(|w| { ..w, sum: before.len().to_f32() }) # finds: L2
}

kept_list : G -> G
kept_list = |g| {
	ids = g.read(|w| w.ids)
	g2 = g.over(ids_of, |l| l.set(0, 7) ?? []) # finds: L2
	g2.edit(|w| { ..w, sum: ids.len().to_f32() })
}

kept_in_change : G -> G
kept_in_change = |g| {
	before = g.read(|w| w.a)
	g.over(a_of, |a| before.fold(a, |s, id, _| hit(s, id))) # finds: L2
}

kept_record : G -> G
kept_record = |g| {
	user = g.read(|w| w)
	g.over(a_of, bump).edit(|w| { ..w, sum: user.a.len().to_f32() }) # finds: L2
}

kept_pair : G -> G
kept_pair = |g| {
	k = g.read(|w| { a: w.a, sum: w.sum })
	g.over(a_of, bump).edit(|w| { ..w, sum: k.a.len().to_f32() }) # finds: L2
}

kept_into_field : G -> G
kept_into_field = |g| {
	before = g.read(|w| w.a)
	g2 = g.over(a_of, bump) # finds: L2
	g2.edit(|w| { ..w, b: before })
}

second_reference : G -> G
second_reference = |g| g.edit(|w| { ..w, b: w.a }).over(a_of, bump) # finds: L2

over_with_same : G -> G
over_with_same = |g| g.over_with(a_of, |w| w.a, |a, other| other.fold(a, |s, id, _| hit(s, id))) # finds: L2

read_in_change : G -> G
read_in_change = |g| g.over(a_of, |a| g.read(|w| w.a).fold(a, |s, id, _| hit(s, id))) # finds: L2

empty_concat : G -> G
empty_concat = |g| g.edit(|w| { ..w, buf: w.buf.clear().concat(w.ids) }) # finds: L4

room_concat : G -> G
room_concat = |g| g.edit(|w| { ..w, buf: List.with_capacity(w.ids.len() + 8).concat(w.ids) }) # finds: L4

headed_concat : G -> G
headed_concat = |g| g.edit(|w| { ..w, buf: w.buf.clear().append(1).concat(w.ids) })

other_in_change : G -> G
other_in_change = |g| {
	b = g.read(|w| w.b)
	g.over(a_of, |a| b.fold(a, |s, id, _| hit(s, id)))
}

over_with_other : G -> G
over_with_other = |g| g.over_with(a_of, |w| w.b, |a, b| b.fold(a, |s, id, _| hit(s, id)))

last_use_before : G -> G
last_use_before = |g| {
	before = g.read(|w| w.a)
	n = before.len().to_f32()
	g.over(a_of, bump).edit(|w| { ..w, sum: n })
}

other_kept : G -> G
other_kept = |g| {
	before = g.read(|w| w.b)
	g2 = g.over(a_of, bump)
	g2.edit(|w| { ..w, sum: before.len().to_f32() })
}

scalar_edit_kept : G -> G
scalar_edit_kept = |g| {
	before = g.read(|w| w.a)
	g.edit(|w| { ..w, sum: 1 }).edit(|w| { ..w, sum: before.len().to_f32() })
}

numbers_first : G -> G
numbers_first = |g| {
	n = g.read(|w| w.a.len())
	g.over(a_of, bump).edit(|w| { ..w, sum: n.to_f32() })
}

fold_emits : G -> G
fold_emits = |g| g.read(|w| w.a).fold(g, |g2, id, r| if (r.hits == 9999) g2.emit(Note(id)) else g2)

fold_scalars : G -> G
fold_scalars = |g| g.read(|w| w.a).fold(g, |g2, _, r| g2.edit(|w| { ..w, sum: w.sum + r.x }))

fold_literal : G -> G
fold_literal = |g| [1.U64, 2, 3].fold(g, |g2, _| g2.over(a_of, bump))

spawn_loop : G -> G
spawn_loop = |g| {
	var $g = g
	for x in [1.F32, 2] {
		$g = $g.spawn(b_of, { x, hits: 0 })
	}
	$g.over(b_of, |s| s.each({}, |d, _| { ..d, x: -1 })).over(b_of, |s| s.sweep())
}

get_then_update : G -> G
get_then_update = |g| match g.read(|w| w.a.get(w.first)) {
	Ok(d) => g.update(a_of, g.read(|w| w.first), |x| { ..x, hits: d.hits + 1 })
	Err(_) => g
}

reread_in_chain : G -> G
reread_in_chain = |g| g.over(frame_of, |frame| frame.clear().put(frame.len())) # finds: L6

read_before_chain : G -> G
read_before_chain = |g| g.over(frame_of, |frame| {
	n = frame.len()
	frame.clear().put(n)
})

return_pair : G -> G
return_pair = |g| g.over(rows_of, pair_then_write)

return_nested : G -> G
return_nested = |g| g.over(rows_of, nested_then_write)

spec : (G -> G) -> Game.Spec(W, {}, Ev, Cue, {})
spec = |go| { step_ns: 16666667, max_steps: 1, events: 16, cues: { room: 16, window: 0 }, stores: [], phases: [Game.run("go", |g, _| go(g))], huds: [], merge: |a, _| a }

# Top-level constants: a spec that a turn builds allocates.
specs : List(Game.Spec(W, {}, Ev, Cue, {}))
specs = [fold_world_same, fold_world_other, fold_world_changes_b, fold_world_update, fold_world_helper, fold_world_list, fold_kept, for_world_list, kept_then_changed, kept_then_updated, kept_then_edited, kept_list, kept_in_change, kept_record, kept_pair, kept_into_field, second_reference, over_with_same, read_in_change, empty_concat, room_concat, headed_concat, other_in_change, over_with_other, last_use_before, other_kept, scalar_edit_kept, numbers_first, fold_emits, fold_scalars, fold_literal, spawn_loop, get_then_update, reread_in_chain, read_before_chain, return_pair, return_nested].map(spec)

Model : { game : Game.State(W, {}, Ev, Cue), now : U64 }

main : App(Model)
main = App.{ cases: 37, init, turn }

init : U64, U64 -> Model
init = |_, n| {
	make = || {
		var $s = Store.with_capacity(n + 8)
		var $i = 0.U64
		while $i < n {
			$s = $s.spawn(Dot.({ x: $i.to_f32(), hits: 0 })).0
			$i = $i + 1
		}
		$s
	}
	a = make()
	rows = { rows: [List.repeat(1, n), List.repeat(2, n), List.repeat(3, n)], pen: [0] }
	user = { rows, b: make(), ids: List.repeat(1, n), buf: List.with_capacity(n + 8), frame: Frame.({ bytes: List.repeat(0, n) }), first: first(a), a, sum: 0 }
	{ game: Game.start(spec(|g| g), user), now: 1000000000 }
}

turn : Model, U64 -> Model
turn = |{ game, now }, case| {
	next = now + 16666667
	(g, _) = Game.step(specs.get(case) ?? crash "no case", game, { now_ns: next, first: {}, later: {} }, {})
	{ game: g, now: next }
}
