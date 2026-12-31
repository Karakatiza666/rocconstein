import areas.Area
import areas.Areas
import core.Editor
import dvui.Color
import dvui.Dvui
import rocl.Doc
import rocl.Forms
import rocl.Words
import session.Session
import Spot

## The map of the active file, a constant `Areas(..)`, seen from above: x goes to the right and z goes down, as in the
## picture of `Areas`. The numbers of the text give the areas, so the panel needs no run of `roc` for them.
##
## A drag changes only the panel. At its end one edit goes into the text, and it is one step of undo. The
## file is written then too, so that a running game takes the change, but only when it has no other
## unsaved text and the area has no fault.
##
## | Field | Meaning |
## |---|---|
## | `path`, `seen` | the file, and the revision of the text that `areas` has |
## | `is_on` | the active file has a map and no level |
## | `side` | of the map in metres |
## | `areas` | what the text says, from the lowest to the top one |
## | `others` | the areas from code, such as a `for`: roc gives them after a pause |
## | `middle`, `scale` | the point of the map in the middle of the panel, and the pixels of a metre |
## | `point` | the chosen point of the selected area |
## | `given` | the texts of the file that a game had or that this panel made, the newest last |
## | `saves`, `saved` | how often the file had to be written, and this number at the start of the last write that ended |
Plan := {
	path : Str,
	seen : U64,
	is_on : Bool,
	side : F32,
	areas : List(Shape),
	others : List(Shape),
	needs_run : Bool,
	middle : P,
	scale : F32,
	point : [NoPoint, Point(U64)],
	pointer : Pointer,
	given : List(Str),
	saves : U64,
	saved : U64,
	trouble : [NoTrouble, Trouble(Note)],
}.{

	P : { x : F32, z : F32 }

	Pixel : { x : F32, y : F32 }

	Size : { width : F32, height : F32 }

	## `rings`: the outline as the game cuts it, in metres. `at`: the numbers of `form`.
	Shape : { form : Forms.Form, at : Geometry, rings : List(List(P)), fault : [Fine, Fault(Str)] }

	## The numbers of an area. A circle has its middle as the one point. `size`: the width of a line or the radius.
	Geometry : { points : List(P), size : F32, round : F32, soft : F32 }

	## A handle of the selected area. `Between(i)`: the small one between the points i and i + 1, which adds a point.
	Handle : [Corner(U64), Between(U64), Radius, Whole]

	Pointer : [
		Free([Over(Handle), None]),
		Pan({ from : Pixel, last : Pixel, picks : Bool, has_moved : Bool }),
		Drag({ handle : Handle, item : U64, from : Pixel, start : Shape, now : Shape, has_moved : Bool }),
	]

	Note : { text : Str, path : Str, at : U64 }

	## An area that roc gave: `kind` is the text of its value.
	Row : { line : U64, kind : Str, rings : List(List(P)) }

	new : {} -> Plan
	new = |{}| {
		path: "",
		seen: 0,
		is_on: False,
		side: 0,
		areas: [],
		others: [],
		needs_run: False,
		middle: { x: 0, z: 0 },
		scale: 0,
		point: NoPoint,
		pointer: Free(None),
		given: [],
		saves: 0,
		saved: 0,
		trouble: NoTrouble,
	}

	# ------------------------------------------------------------ the text

	## The map of the text. Call it after each change of the session.
	follow : Plan, Session -> Plan
	follow = |plan, session|
		match session.active() {
			Ok({ path, items: Items(doc), revision, text, .. }) =>
				if Forms.map_name(doc).is_err() {
					# A file with neither a map nor a level leaves the panel as it is.
					{ ..plan, is_on: plan.is_on and !has_level(doc) }
				} else {
					is_same = path == plan.path
					base = if (is_same) plan else { ..Plan.new({}), path, given: [text], saves: plan.saves, saved: plan.saved }
					if is_same and revision == plan.seen {
						{ ..base, is_on: True }
					} else {
						next = read(base, doc, revision)
						# An undo brings a text back that the game had.
						is_back = is_same and is_unsaved(session, path) and next.given.contains(text) and !next.areas.any(|a| a.fault != Fine)
						{ ..next, is_on: True, point: NoPoint, pointer: Free(None), saves: if (is_back) next.saves + 1 else next.saves }
					}
				}
			_ => plan
		}

	## Whether the text must go to the file.
	is_waiting : Plan -> Bool
	is_waiting = |plan| plan.saves != plan.saved

	## The write that began at the number `saves` has ended.
	ended : Plan, U64 -> Plan
	ended = |plan, saves| { ..plan, saved: saves }

	## The areas that roc gave for the text with the revision `revision`.
	arrived : Plan, { path : Str, revision : U64, rows : List(Row) } -> Plan
	arrived = |plan, news|
		if news.path != plan.path or news.revision != plan.seen {
			plan
		} else {
			known = plan.areas.map(|a| a.form.line)
			others = news.rows.drop_if(|r| known.contains(r.line)).map(
				|r| {
					form = { item: 0, line: r.line, kind: r.kind, shape: Outline([]), round: None, soft: None, is_once: False }
					{ form, at: { points: [], size: 0, round: 0, soft: 0 }, rings: r.rings, fault: Fine }
				},
			)
			{ ..plan, others, trouble: NoTrouble }
		}

	## The rows of `arrived` from the map that roc gave.
	rows_of : Areas.Rows(Str), Areas.Built(Str) -> List(Row)
	rows_of = |{ areas, .. }, built| {
		lines = built.outlines(0)
		all = rings_of(lines)
		List.map2(areas, lines.shapes, |a, s| { line: a.line.to_u64(), kind: a.kind, rings: all.sublist({ start: s.ring.to_u64(), len: s.rings.to_u64() }) })
	}

	failed : Plan, { path : Str, note : Note } -> Plan
	failed = |plan, news| if (news.path == plan.path) { ..plan, trouble: Trouble(news.note) } else plan

	# ------------------------------------------------------------ the view

	## The whole map in the picture, or the selected area.
	fit : Plan, Session, Size -> Plan
	fit = |plan, session, size| {
		(low, high) = match chosen(plan, session) {
			Ok(s) => bounds(s.rings.join())
			Err(NoArea) => ({ x: 0, z: 0 }, { x: plan.side, z: plan.side })
		}
		long = (high.x - low.x).max(high.z - low.z).max(1)
		{ ..plan, middle: { x: (low.x + high.x) / 2, z: (low.z + high.z) / 2 }, scale: 0.9 * size.width.min(size.height) / long }
	}

	zoomed : Plan, F32, Size -> Plan
	zoomed = |plan, steps, size| { ..plan, scale: scale_of(plan, size) / (1 + 0.12 * steps.max(-4).min(4)) }

	is_dragging : Plan -> Bool
	is_dragging = |plan|
		match plan.pointer {
			Drag(_) => True
			_ => False
		}

	# ------------------------------------------------------------ the pointer

	pressed : Plan, Session, [Primary, Secondary, Middle], Bool, Pixel, Size -> Plan
	pressed = |plan, session, button, is_shift, px, size| {
		pan = |picks| { ..plan, pointer: Pan({ from: px, last: px, picks, has_moved: False }) }
		if button != Primary or is_shift {
			pan(False)
		} else {
			match (chosen(plan, session), hit(plan, session, px, size)) {
				(Ok(start), Ok(handle)) => {
					point = match handle {
						Corner(i) => Point(i)
						Between(i) => Point(i + 1)
						_ => plan.point
					}
					{ ..plan, point, pointer: Drag({ handle, item: start.form.item, from: px, start, now: start, has_moved: False }) }
				}
				_ => pan(True)
			}
		}
	}

	## The pointer moves. In a drag the picture follows and the text stays.
	pointed : Plan, Session, Pixel, F64, Size -> Plan
	pointed = |plan, session, px, snap, size|
		match plan.pointer {
			Free(over) => {
				now = hit(plan, session, px, size).map_ok(|h| Over(h)) ?? None
				if (now == over) plan else { ..plan, pointer: Free(now) }
			}
			Pan(p) =>
				if p.has_moved or is_far(p.from, px) {
					scale = scale_of(plan, size)
					middle = middle_of(plan)
					{ ..plan, scale, middle: { x: middle.x - (px.x - p.last.x) / scale, z: middle.z - (px.y - p.last.y) / scale }, pointer: Pan({ ..p, last: px, has_moved: True }) }
				} else {
					plan
				}
			Drag(d) =>
				if d.has_moved or is_far(d.from, px) {
					scale = scale_of(plan, size)
					by = { x: snapped((px.x - d.from.x) / scale, snap), z: snapped((px.y - d.from.y) / scale, snap) }
					at = moved(d.start, d.handle, by, to_map(plan, px, size), snap)
					{ ..plan, pointer: Drag({ ..d, now: with_rings(d.start.form, at, plan.side), has_moved: True }) }
				} else {
					plan
				}
		}

	## The end of a click or a drag. A click selects an area, and a drag writes its numbers.
	released : Plan, Session, Pixel, Size -> (Plan, Session)
	released = |plan, session, px, size| {
		free = { ..plan, pointer: Free(None) }
		match plan.pointer {
			Pan({ picks: True, has_moved: False, .. }) =>
				match on_top(plan, to_map(plan, px, size)) {
					Ok(s) => ({ ..free, point: NoPoint }, session.select_item(plan.path, item_of(session, plan.path, s)))
					Err(NoArea) => (free, session)
				}
			Drag({ handle, has_moved, now, .. }) =>
				if has_moved or is_new(handle) {
					written(free, session, |doc, form| edit_of(doc, form, handle, now.at), if (is_new(handle)) "added a point to" else "moved")
				} else {
					(free, session)
				}
			_ => (free, session)
		}
	}

	## The pointer is lost: the drag did not happen.
	canceled : Plan -> Plan
	canceled = |plan| { ..plan, point: NoPoint, pointer: Free(None) }

	## Takes the chosen point away.
	without_point : Plan, Session -> (Plan, Session)
	without_point = |plan, session|
		match plan.point {
			Point(i) => written(plan, session, |doc, form| Forms.without_point(doc, form, i).map_err(|_| NoEdit), "took a point from")
			NoPoint => (plan, session)
		}

	# ------------------------------------------------------------ what the panel shows

	shapes : Plan, Session, Bool, Size -> List(Dvui.Shape)
	shapes = |plan, session, are_marks_on, size| {
		px = |p| to_pixel(plan, p, size)
		held = match plan.pointer {
			Free(Over(h)) => Held(h)
			Drag({ handle, .. }) => Held(handle)
			_ => None
		}
		picked = shown_choice(plan, session)
		others = plan.areas.drop_if(|s| picked.map_ok(|c| c.form.item) == Ok(s.form.item))
		back = [Rect({ x: 0, y: 0, w: size.width.to_f64(), h: size.height.to_f64(), fill: Rgb(38, 41, 46) })]
		areas = others.concat(plan.others).join_map(|s| outline(s.rings, px, 2, if (s.fault == Fine) colour_of(s.form.kind) else red))
		labels = if are_marks_on {
			others.concat(plan.others).join_map(
				|s| match s.rings.first().map_ok(|r| r.first()) {
					Ok(Ok(p)) => {
						at = px(p)
						[Label({ x: tenths(at.x + 6), y: tenths(at.y + 2), text: s.form.kind, color: colour_of(s.form.kind) })]
					}
					_ => []
				},
			)
		} else {
			[]
		}
		top = match picked {
			Ok(s) => outline(s.rings, px, 3, if (s.fault == Fine) Rgb(255, 140, 0) else red).concat(handles(s, px, held, plan.point))
			Err(NoArea) => []
		}
		back.concat(grid(plan, size)).concat(areas).concat(labels).concat(top)
	}

	## A sentence about the selected area, or about the fault of the map, with its place in the text.
	note : Plan, Session -> { text : Str, path : Str, at : [NoPlace, At(U64)] }
	note = |plan, session| {
		says = |text, at| { text, path: plan.path, at }
		doc = document(plan, session)
		name_of = |form| match doc.map_ok(|d| Doc.items(d.doc).get(form.item)) {
			Ok(Ok(item)) if item.piece.name != "" => "`${item.piece.name}`"
			_ => "This area"
		}
		place = |line| match doc.map_ok(|d| Doc.items(d.doc).find_first(|i| i.line == line)) {
			Ok(Ok(item)) => At(item.at + item.piece.head)
			_ => NoPlace
		}
		fault = (shown_choice(plan, session).map_ok(|s| [s]) ?? []).concat(plan.areas).find_first(|s| s.fault != Fine)
		match (fault, plan.trouble, shown_choice(plan, session), selected_code(plan, session)) {
			(Ok({ fault: Fault(why), form, .. }), _, _, _) => says("${why}. The game keeps the last good map.", place(form.line))
			(_, Trouble(n), _, _) => says(n.text, At(n.at))
			(_, _, Ok(s), _) => says("${name_of(s.form)}: ${words(s)}", NoPlace)
			(_, _, _, Ok(form)) => says("${name_of(form)} has code for a number, or is in a `for` or an `if`. Change line ${form.line.to_str()} to move it.", place(form.line))
			_ => says("Click an area to change it.", NoPlace)
		}
	}
}

has_level : Doc -> Bool
has_level = |doc| Doc.items(doc).any(|i| i.piece.kind == Annotation and i.depth == 0 and (Words.whole(doc, i).contains(": Level(") or Words.whole(doc, i).contains(": Level.")))

document : Plan, Session -> Try({ doc : Doc, revision : U64 }, [NoDocument])
document = |plan, session|
	match session.document(plan.path) {
		Ok({ items: Items(doc), revision, .. }) => Ok({ doc, revision })
		_ => Err(NoDocument)
	}

is_unsaved : Session, Str -> Bool
is_unsaved = |session, path| session.document(path).map_ok(|d| d.is_unsaved()) ?? False

read : Plan, Doc, U64 -> Plan
read = |plan, doc, revision| {
	side = (Forms.side(doc) ?? 0).to_f32_wrap()
	forms = Forms.read(doc)
	good = forms.keep_if(|f| f.is_once and Forms.is_literal(f))
	# An area that did not change keeps its rings.
	areas = good.map(
		|form| {
			at = geometry(form)
			match plan.areas.find_first(|s| s.at == at and s.form.line == form.line and is_kind(s.form.shape, form.shape)) {
				Ok(s) if plan.side == side => { ..s, form }
				_ => with_rings(form, at, side)
			}
		},
	)
	needs_run = good.len() < forms.len() or side == 0 or Doc.items(doc).any(|i| i.piece.kind == For or i.piece.kind == If)
	{ ..plan, seen: revision, side, areas, needs_run, others: if (needs_run) plan.others else [], trouble: NoTrouble }
}

is_kind : Forms.Shape, Forms.Shape -> Bool
is_kind = |a, b|
	match (a, b) {
		(Outline(_), Outline(_)) | (Line(_, _), Line(_, _)) | (Circle(_, _, _), Circle(_, _, _)) => True
		_ => False
	}

value : Forms.Arg -> F32
value = |arg|
	match arg.value {
		Number(n) => n.to_f32_wrap()
		Code(_) => 0
	}

geometry : Forms.Form -> Plan.Geometry
geometry = |form| {
	option = |given| match given {
		Some(arg) => value(arg)
		None => 0
	}
	points = |list| list.map(|p| { x: value(p.x), z: value(p.z) })
	(list, size) = match form.shape {
		Outline(l) => (points(l), 0)
		Line(width, l) => (points(l), value(width))
		Circle(x, z, radius) => ([{ x: value(x), z: value(z) }], value(radius))
	}
	{ points: list, size, round: option(form.round), soft: option(form.soft) }
}

# The area as the game cuts it, alone on the map. One with a fault shows the lines between its points.
with_rings : Forms.Form, Plan.Geometry, F32 -> Plan.Shape
with_rings = |form, at, side| {
	pairs = at.points.map(|p| (p.x, p.z))
	one : Area(U8)
	one = match form.shape {
		Outline(_) => Areas.outline(0, pairs)
		Line(_, _) => Areas.line(0, at.size, pairs)
		Circle(_, _, _) => {
			p = at.points.first() ?? { x: 0, z: 0 }
			Areas.circle(0, p.x, p.z, at.size)
		}
	}
	area = one.round(at.round).soft(at.soft).at_line(form.line.to_u32_wrap())
	# With no side in the text the largest map finds the other faults.
	map = Areas.new({ side: if (side > 0) side else 8192, below: 1 }).add([area])
	match Areas.of_rows(map.rows()) {
		Ok(built) => { form, at, rings: rings_of(built.outlines(0)), fault: Fine }
		Err(Bad(why)) => { form, at, rings: [at.points], fault: Fault(why) }
	}
}

rings_of : Areas.Outlines(k) -> List(List(Plan.P))
rings_of = |o| o.rings.map(|r| o.points.sublist({ start: r.first.to_u64(), len: r.count.to_u64() }).map(|p| { x: p.x.to_f32() / 16, z: p.z.to_f32() / 16 }))

# ---------------------------------------------------------------- the selected area

chosen : Plan, Session -> Try(Plan.Shape, [NoArea])
chosen = |plan, session|
	match session.selected() {
		Ok({ path, item }) if path == plan.path => plan.areas.find_first(|s| s.form.item == item).map_err(|_| NoArea)
		_ => Err(NoArea)
	}

# The selected area as a drag shows it.
shown_choice : Plan, Session -> Try(Plan.Shape, [NoArea])
shown_choice = |plan, session|
	match plan.pointer {
		Drag({ now, .. }) => Ok(now)
		_ => chosen(plan, session)
	}

# The selected item when it is an area with code in it.
selected_code : Plan, Session -> Try(Forms.Form, [NoArea])
selected_code = |plan, session|
	match (session.selected(), document(plan, session)) {
		(Ok({ path, item }), Ok({ doc, .. })) if path == plan.path => Forms.read(doc).find_first(|f| f.item == item).map_err(|_| NoArea)
		_ => Err(NoArea)
	}

item_of : Session, Str, Plan.Shape -> U64
item_of = |session, path, shape|
	match session.document(path) {
		Ok({ items: Items(doc), .. }) => Doc.items(doc).find_first_index(|i| i.line == shape.form.line and i.piece.kind != Annotation) ?? 0
		_ => 0
	}

words : Plan.Shape -> Str
words = |{ form, at, .. }| {
	n = |v| Spot.number(v.to_f64())
	count = at.points.len().to_str()
	first = match form.shape {
		Outline(_) => "${count} points"
		Line(_, _) => "a line ${n(at.size)} m wide with ${count} points"
		Circle(_, _, _) => "a circle with the radius ${n(at.size)} m"
	}
	round = if (at.round > 0) ", round ${n(at.round)}" else ""
	soft = if (at.soft > 0) ", soft ${n(at.soft)}" else ""
	"${form.kind}, ${first}${round}${soft}, line ${form.line.to_str()}"
}

# ---------------------------------------------------------------- the handles

is_new : Plan.Handle -> Bool
is_new = |handle|
	match handle {
		Between(_) => True
		_ => False
	}

is_closed : Forms.Shape -> Bool
is_closed = |shape|
	match shape {
		Outline(_) => True
		_ => False
	}

# The small handles, with the number of the point before each one.
between : Plan.Shape -> List((U64, Plan.P))
between = |{ form, at: { points, .. }, .. }| {
	n = points.len()
	count = if (is_closed(form.shape)) n else n - U64.min(n, 1)
	points.take_first(count).map_with_index(
		|a, i| {
			b = points.get((i + 1) % n) ?? a
			(i, { x: (a.x + b.x) / 2, z: (a.z + b.z) / 2 })
		},
	)
}

radius_at : Plan.Shape -> [NoRadius, At(Plan.P)]
radius_at = |{ form, at, .. }|
	match (form.shape, at.points) {
		(Circle(_, _, _), [p]) => At({ x: p.x + at.size, z: p.z })
		_ => NoRadius
	}

hit : Plan, Session, Plan.Pixel, Plan.Size -> Try(Plan.Handle, [NoHandle])
hit = |plan, session, px, size| {
	s = chosen(plan, session).map_err(|_| NoHandle)?
	is_near = |p, room| {
		q = to_pixel(plan, p, size)
		(q.x - px.x) * (q.x - px.x) + (q.y - px.y) * (q.y - px.y) <= room * room
	}
	# The last one of a closed line lies on the first.
	corner = s.at.points.find_last_index(|p| is_near(p, 8))
	small = between(s).find_first(|(_, p)| is_near(p, 7))
	match (radius_at(s), corner, small) {
		(At(p), _, _) if is_near(p, 8) => Ok(Radius)
		(_, Ok(i), _) if radius_at(s) == NoRadius => Ok(Corner(i))
		(_, _, Ok((i, _))) if radius_at(s) == NoRadius => Ok(Between(i))
		_ => if (is_in(s.rings, to_map(plan, px, size))) Ok(Whole) else Err(NoHandle)
	}
}

moved : Plan.Shape, Plan.Handle, Plan.P, Plan.P, F64 -> Plan.Geometry
moved = |{ at, .. }, handle, by, pointer, snap| {
	shift = |p| { x: p.x + by.x, z: p.z + by.z }
	match handle {
		Corner(i) => { ..at, points: at.points.map_with_index(|p, j| if (j == i) shift(p) else p) }
		Between(i) => {
			a = at.points.get(i) ?? pointer
			b = at.points.get((i + 1) % at.points.len().max(1)) ?? a
			new = shift({ x: snapped((a.x + b.x) / 2, snap), z: snapped((a.z + b.z) / 2, snap) })
			{ ..at, points: at.points.take_first(i + 1).append(new).concat(at.points.drop_first(i + 1)) }
		}
		Whole => { ..at, points: at.points.map(shift) }
		Radius => { ..at, size: (at.size + by.x).max(0.1) }
	}
}

# The smallest change of the text for the numbers of a drag.
edit_of : Doc, Forms.Form, Plan.Handle, Plan.Geometry -> Try(Editor.Edit, [NoEdit])
edit_of = |doc, form, handle, at| {
	list = Forms.points(form.shape)
	of_point = |(p, to)| [{ arg: p.x, to: tidy(to.x) }, { arg: p.z, to: tidy(to.z) }]
	numbers = |changes| Spot.edit(doc, changes).map_err(|_| NoEdit)
	match (handle, form.shape) {
		(Between(i), _) => {
			# With no move the new point is in the middle.
			a = at.points.get(i) ?? { x: 0, z: 0 }
			b = at.points.get((i + 1) % at.points.len().max(1)) ?? a
			new = if (at.points.len() == list.len()) { x: (a.x + b.x) / 2, z: (a.z + b.z) / 2 } else b
			Forms.with_point(doc, form, i, { x: Spot.number(tidy(new.x)), z: Spot.number(tidy(new.z)) }).map_err(|_| NoEdit)
		}
		(Radius, Circle(_, _, radius)) => numbers([{ arg: radius, to: tidy(at.size) }])
		(_, Circle(x, z, _)) => {
			p = at.points.first() ?? { x: 0, z: 0 }
			numbers([{ arg: x, to: tidy(p.x) }, { arg: z, to: tidy(p.z) }])
		}
		(Corner(i), _) => {
			p = list.get(i).map_err(|_| NoEdit)?
			to = at.points.get(i).map_err(|_| NoEdit)?
			numbers(of_point((p, to)))
		}
		_ => numbers(List.map2(list, at.points, |p, to| of_point((p, to))).join())
	}
}

# One step of the history, and the file is written when the game had the text before it.
written : Plan, Session, (Doc, Forms.Form -> Try(Editor.Edit, [NoEdit])), Str -> (Plan, Session)
written = |plan, session, edit, did|
	match (chosen(plan, session), session.document(plan.path)) {
		(Ok(s), Ok({ items: Items(doc), text, .. })) =>
			match edit(doc, s.form) {
				Ok(change) => {
					name = Doc.items(doc).get(s.form.item).map_ok(|i| Words.label(doc, i)) ?? "an area"
					was_given = !is_unsaved(session, plan.path) or plan.given.contains(text)
					match session.edit("${did} `${name}` in ${plan.path}", [{ path: plan.path, edit: change }], Alone) {
						Ok(next) => {
							after = match next.document(plan.path) {
								Ok({ items: Items(d), revision, .. }) => read(plan, d, revision)
								_ => plan
							}
							now = next.document(plan.path).map_ok(|d| d.text) ?? text
							is_good = was_given and !after.areas.any(|a| a.fault != Fine)
							given = if (was_given) plan.given.drop_if(|t| t == text or t == now).append(text).append(now).take_last(most_given) else plan.given
							({ ..after, given, saves: if (is_good) plan.saves + 1 else plan.saves, point: kept_point(plan, after) }, next)
						}
						Err(_) => ({ ..plan, trouble: Trouble({ text: "${plan.path} is read only.", path: plan.path, at: 0 }) }, session)
					}
				}
				Err(NoEdit) => (plan, session)
			}
		_ => (plan, session)
	}

kept_point : Plan, Plan -> [NoPoint, Point(U64)]
kept_point = |before, after| if (before.areas.fold(0, |sum, a| sum + a.at.points.len()) > after.areas.fold(0, |sum, a| sum + a.at.points.len())) NoPoint else before.point

most_given : U64
most_given = 64

# ---------------------------------------------------------------- the places on the panel

middle_of : Plan -> Plan.P
middle_of = |plan| if (plan.scale > 0) plan.middle else { x: plan.side / 2, z: plan.side / 2 }

# Before the first move the whole map is in the panel.
scale_of : Plan, Plan.Size -> F32
scale_of = |plan, size| if (plan.scale > 0) plan.scale.max(0.01).min(500) else 0.92 * size.width.min(size.height).max(1) / plan.side.max(1)

to_pixel : Plan, Plan.P, Plan.Size -> Plan.Pixel
to_pixel = |plan, p, size| {
	(scale, middle) = (scale_of(plan, size), middle_of(plan))
	{ x: size.width / 2 + (p.x - middle.x) * scale, y: size.height / 2 + (p.z - middle.z) * scale }
}

to_map : Plan, Plan.Pixel, Plan.Size -> Plan.P
to_map = |plan, px, size| {
	(scale, middle) = (scale_of(plan, size), middle_of(plan))
	{ x: middle.x + (px.x - size.width / 2) / scale, z: middle.z + (px.y - size.height / 2) / scale }
}

is_far : Plan.Pixel, Plan.Pixel -> Bool
is_far = |a, b| (a.x - b.x).abs() + (a.y - b.y).abs() > 3

snapped : F32, F64 -> F32
snapped = |v, snap| {
	step = snap.to_f32_wrap()
	if (step > 0) round_to(v / step) * step else v
}

round_to : F32 -> F32
round_to = |v| (if (v < 0) v - 0.5 else v + 0.5).to_i64_wrap().to_f32()

# An F32 as the author would write it, with at most 2 decimals. 1/16 m is the unit of `areas`.
tidy : F32 -> F64
tidy = |v| {
	wide = v.to_f64() * 100
	(if (wide < 0) wide - 0.5 else wide + 0.5).to_i64_wrap().to_f64() / 100
}

bounds : List(Plan.P) -> (Plan.P, Plan.P)
bounds = |points|
	match points.first() {
		Ok(first) => points.fold((first, first), |(low, high), p| ({ x: low.x.min(p.x), z: low.z.min(p.z) }, { x: high.x.max(p.x), z: high.z.max(p.z) }))
		Err(_) => ({ x: 0, z: 0 }, { x: 1, z: 1 })
	}

on_top : Plan, Plan.P -> Try(Plan.Shape, [NoArea])
on_top = |plan, p| plan.areas.concat(plan.others).keep_if(|s| is_in(s.rings, p)).fold(
	Err(NoArea),
	|best, s| match best {
		Ok(b) if b.form.line > s.form.line => Ok(b)
		_ => Ok(s)
	},
)

# Whether the rings go around the point.
is_in : List(List(Plan.P)), Plan.P -> Bool
is_in = |rings, p|
	rings.fold(
		0.I64,
		|sum, ring|
			ring.fold_with_index(
				sum,
				|turns, a, i| {
					b = ring.get((i + 1) % ring.len()) ?? a
					side = (b.x - a.x) * (p.z - a.z) - (b.z - a.z) * (p.x - a.x)
					if a.z <= p.z and b.z > p.z and side > 0 {
						turns + 1
					} else if a.z > p.z and b.z <= p.z and side < 0 {
						turns - 1
					} else {
						turns
					}
				},
			),
	)
		!= 0

# ---------------------------------------------------------------- the lines

red = Rgb(255, 70, 70)

# Few digits: the shapes go to the host as text.
tenths : F32 -> F64
tenths = |v| (v.to_f64() * 10 + (if (v < 0) -0.5 else 0.5)).to_i64_wrap().to_f64() / 10

# Each kind has its own colour, from the letters of its name.
colour_of : Str -> Color
colour_of = |kind| {
	name = kind.split_on("(").first() ?? kind
	n = name.to_utf8().fold(7.U32, |sum, b| (sum * 31 + b.to_u32()) % 65521)
	match n % 8 {
		0 => Rgb(120, 200, 120)
		1 => Rgb(110, 170, 240)
		2 => Rgb(220, 190, 110)
		3 => Rgb(200, 140, 220)
		4 => Rgb(110, 210, 210)
		5 => Rgb(230, 150, 130)
		6 => Rgb(190, 200, 210)
		_ => Rgb(170, 210, 90)
	}
}

outline : List(List(Plan.P)), (Plan.P -> Plan.Pixel), F64, Color -> List(Dvui.Shape)
outline = |rings, px, width, color|
	rings.map(
		|ring| {
			closed = match ring.first() {
				Ok(p) => ring.append(p)
				Err(_) => ring
			}
			Polyline({ points: closed.map(px).map(|q| (tenths(q.x), tenths(q.y))), width, color })
		},
	)

handles : Plan.Shape, (Plan.P -> Plan.Pixel), [Held(Plan.Handle), None], [NoPoint, Point(U64)] -> List(Dvui.Shape)
handles = |s, px, held, point| {
	dot = |p, r, fill| {
		q = px(p)
		Circle({ x: tenths(q.x), y: tenths(q.y), r, fill })
	}
	bright = Rgb(255, 214, 64)
	small = if (radius_at(s) == NoRadius) between(s).map(|(i, p)| dot(p, 4, if (held == Held(Between(i))) bright else Rgba(255, 255, 255, 120))) else []
	corners = s.at.points.map_with_index(|p, i| dot(p, if (point == Point(i)) 7 else 6, if (held == Held(Corner(i)) or point == Point(i)) bright else Rgb(255, 255, 255)))
	far = match radius_at(s) {
		At(p) => [dot(p, 6, if (held == Held(Radius)) bright else Rgb(90, 190, 255))]
		NoRadius => []
	}
	# The points as the author wrote them, below the round corners and the width.
	path = if s.fault == Fine and s.at.points.len() > 1 {
		outline([s.at.points], px, 1, Rgba(255, 255, 255, 110)).take_first(if (is_closed(s.form.shape)) 1 else 0)
	} else {
		[]
	}
	path.concat(small).concat(corners).concat(far)
}

# Lines 1, 2, 5, 10.. metres apart, at least 24 pixels, and the border of the map.
grid : Plan, Plan.Size -> List(Dvui.Shape)
grid = |plan, size| {
	scale = scale_of(plan, size)
	step = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000].find_first(|m| m * scale >= 24) ?? 2000
	low = to_pixel(plan, { x: 0, z: 0 }, size)
	high = to_pixel(plan, { x: plan.side, z: plan.side }, size)
	(x1, y1, x2, y2) = (tenths(low.x), tenths(low.y), tenths(high.x), tenths(high.y))
	count = (plan.side / step).floor_to_u64_try() ?? 0
	lines = List.repeat({}, count + 1).map_with_index(|_, i| i).join_map(
		|i| {
			px = to_pixel(plan, { x: i.to_f32() * step, z: i.to_f32() * step }, size)
			color = Rgba(255, 255, 255, 22)
			[Line({ x1: tenths(px.x), y1, x2: tenths(px.x), y2, width: 1, color }), Line({ x1, y1: tenths(px.y), x2, y2: tenths(px.y), width: 1, color })]
		},
	)
	lines.append(Frame({ x: x1, y: y1, w: x2 - x1, h: y2 - y1, width: 1, color: Rgb(140, 145, 150) }))
}

# ------------------------------------------------------------ tests

panel : Plan.Size
panel = { width: 480, height: 480 }

land : Str
land = "# The land\nland : Areas(Zone)\nland = Areas.new({ side: 48, below: Zone.Floor })\n\tmud = Areas.outline(Zone.Mud, [(6, 30), (15, 27.5), (19, 36), (9, 41)]).round(2) # wet\n\tAreas.line(Zone.Road, 3, [(4, 4), (44, 4)])\n\tAreas.circle(Zone.Stone, 24, 14, 3)\n\tfor i in 0.U64..<3\n\t\tAreas.circle(Zone.Tree, 30 + i.to_f32(), 40, 1)\n"

opened : Str -> (Plan, Session)
opened = |text| {
	session = Session.new({}).open("Land.rocl", text, Writable)
	(Plan.new({}).follow(session), session)
}

# The pixel of a point of the map.
pixel : Plan, F32, F32 -> Plan.Pixel
pixel = |plan, x, z| to_pixel(plan, { x, z }, panel)

click : (Plan, Session), F32, F32 -> (Plan, Session)
click = |(plan, session), x, z| plan.pressed(session, Primary, False, pixel(plan, x, z), panel).released(session, pixel(plan, x, z), panel)

drag : (Plan, Session), (F32, F32), (F32, F32) -> (Plan, Session)
drag = |(plan, session), (x, z), (x2, z2)| {
	down = plan.pressed(session, Primary, False, pixel(plan, x, z), panel)
	half = down.pointed(session, pixel(plan, (x + x2) / 2, (z + z2) / 2), 0.5, panel)
	half.pointed(session, pixel(plan, x2, z2), 0.5, panel).released(session, pixel(plan, x2, z2), panel)
}

text_of : (Plan, Session) -> Str
text_of = |(_, session)| session.document("Land.rocl").map_ok(|d| d.text) ?? ""

mud : (Plan, Session)
mud = click(opened(land), 12, 33)

# A click selects the top area, also one in a `for`.
expect {
	(plan, session) = mud
	(road, road_session) = click(mud, 20, 4)
	plan.note(session).text == "`mud`: Zone.Mud, 4 points, round 2, line 4" and road.note(road_session).text == "This area: Zone.Road, a line 3 m wide with 2 points, line 5"
}

# A moved point changes its two numbers and no other byte. The text and the file change once, at the end.
expect {
	(plan, session) = mud
	down = plan.pressed(session, Primary, False, pixel(plan, 15, 27.5), panel).pointed(session, pixel(plan, 16, 25), 0.5, panel)
	done = drag(mud, (15, 27.5), (17, 24.1))
	text_of(done) == land.replace_each("(15, 27.5)", "(17, 24)") and done.0.saves == 1
		and down.saves == 0 and !down.is_waiting()
		# A drop during a write is written after it.
		and done.0.is_waiting() and !done.0.ended(1).is_waiting() and { ..done.0, saves: 2 }.ended(1).is_waiting()
		and down.is_dragging()
		and down.shapes(session, False, panel) != plan.shapes(session, False, panel)
}

# The picture of a drag has the new place of this point only.
expect {
	(plan, session) = mud
	held = plan.pressed(session, Primary, False, pixel(plan, 15, 27.5), panel).pointed(session, pixel(plan, 17, 24), 0.5, panel)
	match held.pointer {
		Drag({ now, .. }) => now.at.points == [{ x: 6, z: 30 }, { x: 17, z: 24 }, { x: 19, z: 36 }, { x: 9, z: 41 }]
		_ => False
	}
}

# A small move across keeps the other number.
expect text_of(drag(mud, (15, 27.5), (17, 27.6))) == land.replace_each("(15, 27.5)", "(17, 27.5)")

# The whole area, the middle of a circle and its radius.
expect text_of(drag(mud, (12, 33), (14, 32))) == land.replace_each("(6, 30), (15, 27.5), (19, 36), (9, 41)", "(8, 29), (17, 26.5), (21, 35), (11, 40)")

expect {
	stone = click(opened(land), 24, 14)
	text_of(drag(stone, (24, 14), (20, 15))) == land.replace_each("24, 14, 3", "20, 15, 3") and text_of(drag(stone, (27, 14), (29, 14))) == land.replace_each("24, 14, 3", "24, 14, 5")
}

# A new point between two others, with a drag and with a click, and one that goes.
expect {
	more = drag(mud, (10.5, 28.75), (10.5, 25.75))
	(plan, session) = click(mud, 19, 36)
	text_of(more) == land.replace_each("(6, 30), ", "(6, 30), (10.5, 26), ")
		and text_of(click(click(opened(land), 24, 4.5), 24, 4)) == land.replace_each("(4, 4), ", "(4, 4), (24, 4), ")
		and text_of(plan.without_point(session)) == land.replace_each("(19, 36), ", "")
		and text_of(mud.0.without_point(mud.1)) == land
}

# Undo gives the same bytes, and the game gets them.
expect {
	(plan, session) = drag(mud, (15, 27.5), (17, 24))
	saved = session.saved("Land.rocl", text_of((plan, session)))
	back = plan.follow(saved).follow(saved.undo().session)
	text_of((back, saved.undo().session)) == land and back.saves == 2 and plan.follow(saved).saves == 1
}

# An outline that crosses itself is not written. The next good one is.
expect {
	(plan, session) = drag(mud, (15, 27.5), (2, 40))
	(good, _) = drag((plan, session), (2, 40), (15, 27.5))
	plan.saves == 0 and plan.note(session).text.starts_with("line 4: ") and good.saves == 1
}

# With other unsaved text the file waits for the author.
expect {
	(plan, session) = opened(land)
	typed = session.typed("Land.rocl", { at: 0, removed: "", added: "#\n" })
	drag(click((plan.follow(typed), typed), 12, 33), (15, 27.5), (17, 24)).0.saves == 0
}

# The areas of a `for` come from roc, and do not move here.
expect {
	(plan, session) = opened(land)
	ring = [{ x: 29, z: 39 }, { x: 31, z: 39 }, { x: 31, z: 41 }, { x: 29, z: 41 }]
	(full, there) = click((plan.arrived({ path: "Land.rocl", revision: plan.seen, rows: [{ line: 8, kind: "Tree", rings: [ring] }, { line: 5, kind: "Road", rings: [ring] }] }), session), 30, 40)
	plan.needs_run and full.others.len() == 1 and full.note(there).text.contains("Change line 8") and text_of(drag((full, there), (30, 40), (35, 40))) == land
}

# A lost pointer changes nothing, and a drag of the ground moves the view.
expect {
	(plan, session) = mud
	down = plan.pressed(session, Primary, False, pixel(plan, 15, 27.5), panel).pointed(session, pixel(plan, 20, 20), 0.5, panel).canceled()
	view = plan.pressed(session, Secondary, False, { x: 10, y: 10 }, panel).pointed(session, { x: 60, y: 10 }, 0.5, panel)
	down.shapes(session, True, panel) == plan.shapes(session, True, panel) and (pixel(view, 0, 0).x - pixel(plan, 0, 0).x - 50).abs() < 0.1
}

# A random series of edits leaves the numbers that a fresh read of the text gives.
expect {
	edited = List.repeat({}, 60).map_with_index(|_, i| i + 1).fold(
		mud,
		|(plan, session), i| {
			corners = chosen(plan, session).map_ok(|s| s.at.points) ?? []
			dice = |n| ((i * 7919 + n * 104729) % 97).to_f32()
			from = corners.get(i % corners.len().max(1)) ?? { x: 12, z: 33 }
			next = drag((plan, session), (from.x, from.z), (from.x + dice(1) / 24 - 2, from.z + dice(2) / 24 - 2))
			if i % 5 == 0 {
				undone = next.1.undo().session
				(next.0.follow(undone), undone)
			} else {
				next
			}
		},
	)
	(fresh, _) = opened(text_of(edited))
	edited.0.areas.map(|s| (s.at, s.rings, s.fault)) == fresh.areas.map(|s| (s.at, s.rings, s.fault)) and text_of(edited) != land
}
