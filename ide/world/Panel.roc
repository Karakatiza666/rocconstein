import assets.Look
import dvui.Color
import dvui.Dvui
import math.Camera
import math.Pose
import math.Quat
import math.Vec3
import phys.Phys
import rocl.Doc
import rocl.Words
import session.Session
import Eye
import Follow
import Grips
import Shown
import Spot

## The world panel: the level of the active file, a camera, and the handles of the selected item.
## The text is the only thing that a drag changes. The rows of the level come from `roc` some time
## after each edit, and until then `Follow` moves the things.
##
## | Field | Meaning |
## |---|---|
## | `path` | the file of the level, `""` when none was open yet. A file without a level leaves it |
## | `base` | the last good world and the text that it belongs to |
## | `shown` | the things of `base` at the places of the text with the revision `seen` |
## | `eyes` | the cameras of the other levels |
## | `size` | of the panel, in the pixels of the pointer |
## | `snap` | the step of the grid, 0 for none |
## | `are_marks_on` | shows the markers, the hidden bodies and the labels |
## | `jumps` | how often the author went from a sentence of the panel to its place in the text |
## | `trouble` | why `base` is older than the text |
Panel := {
	path : Str,
	base : [NoBase, Base({ doc : Doc, rows : List(Shown.Row), shown : List(Shown) })],
	seen : U64,
	pairs : List([Now(U64), Gone]),
	shown : List(Shown),
	eye : Eye,
	eyes : List({ path : Str, eye : Eye }),
	flight : [Still, Flying({ from : Eye, to : Eye, part : F32 })],
	size : Eye.Size,
	snap : F64,
	are_marks_on : Bool,
	pointer : Pointer,
	jumps : U64,
	trouble : [NoTrouble, Trouble(Note)],
}.{

	Point : Grips.Point

	Button : [Primary, Secondary, Middle]

	## What the button that is down does. `Free`: no button, and the handle under the pointer.
	Pointer : [
		Free([Over(Grips.Grip), None]),
		Look({ from : Point, last : Point, picks : Bool, has_moved : Bool }),
		Pan(Point),
		Drag(Drag),
	]

	## A drag of a handle. `grips` and `numbers` are those of its start, so that no error grows.
	## `revision`: the text after the last edit of the drag.
	Drag : { grip : Grips.Grip, grips : Grips, from : Point, reach : Vec3.Vec3, spot : Spot, item : U64, revision : U64, key : Str, has_moved : Bool }

	## A sentence for the author, and the byte of the file that it is about.
	Note : { text : Str, path : Str, at : U64 }

	new : {} -> Panel
	new = |{}| {
		path: "",
		base: NoBase,
		seen: 0,
		pairs: [],
		shown: [],
		eye: Eye.start,
		eyes: [],
		flight: Still,
		size: { width: 0, height: 0 },
		snap: 0.5,
		are_marks_on: True,
		pointer: Free(None),
		jumps: 0,
		trouble: NoTrouble,
	}

	# ------------------------------------------------------------ the text and the rows

	## The name of the level of a file: an expression that gives a `Level.Built`.
	level_of : Doc -> Try(Str, [NoLevel])
	level_of = |doc| {
		types = level_types(doc)
		built = types.find_first(|t| t.is_built)
		match built {
			Ok(t) => Ok(t.name)
			Err(_) => types.first().map_ok(|t| "${t.name}.build()").map_err(|_| NoLevel)
		}
	}

	## The world with the level of the active file and with the things at the places of the text.
	## Call it after each change of the session.
	follow : Panel, Session -> Panel
	follow = |world, session| {
		w = match session.active() {
			Ok({ path, items: Items(doc), .. }) if path != world.path and level_of(doc).is_ok() => opened(world, path)
			_ => world
		}
		match (w.base, document(w, session)) {
			(Base({ doc, shown, .. }), Ok(d)) if d.revision != w.seen => { ..w, seen: d.revision, pairs: Follow.pairs(doc, d.doc), shown: Follow.moved({ doc, shown }, d.doc) }
			_ => w
		}
	}

	## The rows that roc gave for the text `doc` of the file `path`.
	arrived : Panel, Session, { path : Str, doc : Doc, rows : List(Shown.Row) }, Shown.Known -> Panel
	arrived = |world, session, news, known|
		if news.path != world.path {
			world
		} else {
			shown = Shown.of_rows(news.rows, news.doc, known)
			eye = match world.base {
				NoBase => if (world.eyes.any(|e| e.path == world.path)) world.eye else world.eye.fit(shown)
				Base(_) => world.eye
			}
			next = { ..world, base: Base({ doc: news.doc, rows: news.rows, shown }), shown, eye, trouble: NoTrouble }
			match document(next, session) {
				Ok(d) => { ..next, seen: d.revision, pairs: Follow.pairs(news.doc, d.doc), shown: Follow.moved({ doc: news.doc, shown }, d.doc) }
				Err(NoDocument) => next
			}
		}

	## Other packs are loaded now, so models take the place of boxes, or boxes that of models.
	loaded : Panel, Session, Shown.Known -> Panel
	loaded = |world, session, known|
		match world.base {
			Base({ doc, rows, .. }) => {
				shown = Shown.of_rows(rows, doc, known)
				moved = document(world, session).map_ok(|d| Follow.moved({ doc, shown }, d.doc)) ?? shown
				{ ..world, base: Base({ doc, rows, shown }), shown: moved }
			}
			NoBase => world
		}

	## roc has no rows for the text. The last good world stays.
	failed : Panel, { path : Str, note : Note } -> Panel
	failed = |world, news| if (news.path == world.path) { ..world, trouble: Trouble(news.note) } else world

	# ------------------------------------------------------------ the camera

	resized : Panel, Eye.Size -> Panel
	resized = |world, size| { ..world, size }

	## Moves the camera of a flight. `seconds`: since the last frame.
	step : Panel, F32 -> Panel
	step = |world, seconds|
		match world.flight {
			Still => world
			Flying({ from, to, part }) => {
				next = part + seconds / flight_seconds
				if (next >= 1) { ..world, eye: to, flight: Still } else { ..world, eye: Eye.between(from, to, next), flight: Flying({ from, to, part: next }) }
			}
		}

	is_flying : Panel -> Bool
	is_flying = |world|
		match world.flight {
			Flying(_) => True
			Still => False
		}

	## Whether the pointer holds a handle, so that `pointed` can change the text.
	is_dragging : Panel -> Bool
	is_dragging = |world|
		match world.pointer {
			Drag(_) => True
			_ => False
		}

	look : Panel, [Front, Side, Top] -> Panel
	look = |world, way|
		world.fly(
			match way {
				Front => goal(world).front()
				Side => goal(world).side()
				Top => goal(world).top()
			},
		)

	## Flies to the selected item, or to the whole level when none is selected.
	fly_to : Panel, Session -> Panel
	fly_to = |world, session| {
		rows = target(world, session).map_ok(|t| t.rows) ?? []
		to = goal(world).fit(if (rows.is_empty()) world.shown else rows)
		world.fly(if (rows.is_empty()) to else { ..to, away: to.away.max(4) })
	}

	fly : Panel, Eye -> Panel
	fly = |world, to| { ..world, flight: Flying({ from: world.eye, to, part: 0 }) }

	zoomed : Panel, F32 -> Panel
	zoomed = |world, steps| { ..world, eye: world.eye.zoom(steps), flight: Still }

	with_snap : Panel, F64 -> Panel
	with_snap = |world, snap| { ..world, snap }

	with_marks : Panel, Bool -> Panel
	with_marks = |world, are_marks_on| { ..world, are_marks_on }

	jumped : Panel -> Panel
	jumped = |world| { ..world, jumps: world.jumps + 1 }

	# ------------------------------------------------------------ the pointer

	pressed : Panel, Session, Panel.Button, Bool, Point -> Panel
	pressed = |world, session, button, is_shift, at| {
		w = { ..world, flight: Still }
		look_from = |picks| { ..w, pointer: Look({ from: at, last: at, picks, has_moved: False }) }
		match (button, is_shift) {
			(Middle, _) => { ..w, pointer: Pan(at) }
			(_, True) => { ..w, pointer: Pan(at) }
			(Secondary, _) => look_from(False)
			(Primary, _) =>
				match grabbed(w, session, at) {
					Ok(drag) => { ..w, pointer: Drag(drag) }
					Err(OnGrey) => { ..w, pointer: Free(None) }
					Err(NoGrip) => look_from(True)
				}
		}
	}

	pointed : Panel, Session, Point -> (Panel, Session)
	pointed = |world, session, at|
		match world.pointer {
			Free(over) => {
				now = match target(world, session) {
					Ok({ grips: Grips(g), .. }) => g.hit(at).map_ok(|grip| Over(grip)) ?? None
					_ => None
				}
				(if (now == over) world else { ..world, pointer: Free(now) }, session)
			}
			Pan(last) => ({ ..world, eye: world.eye.pan({ x: at.x - last.x, y: at.y - last.y }, world.size), pointer: Pan(at) }, session)
			Look(l) =>
				if l.has_moved or is_far(l.from, at) {
					({ ..world, eye: world.eye.turn({ x: at.x - l.last.x, y: at.y - l.last.y }), pointer: Look({ ..l, last: at, has_moved: True }) }, session)
				} else {
					(world, session)
				}
			Drag(d) => if (d.has_moved or is_far(d.from, at)) dragged(world, session, { ..d, has_moved: True }, at) else (world, session)
		}

	released : Panel, Session, Point -> (Panel, Session)
	released = |world, session, at| {
		w = { ..world, pointer: Free(None) }
		match world.pointer {
			Look({ picks: True, has_moved: False, .. }) => (w, picked(w, session, at))
			Drag(_) => (w, session.pause())
			_ => (w, session)
		}
	}

	# ------------------------------------------------------------ what the panel shows

	## The models of the picture.
	models : Panel -> List({ look : Look, at : Pose.Flat })
	models = |world|
		world.shown.fold(
			List.with_capacity(world.shown.len()),
			|out, s|
				match s.drawn {
					Model(l) => out.append({ look: l, at: s.at })
					_ => out
				},
		)

	## The lines and labels over the picture.
	shapes : Panel, Session -> List(Dvui.Shape)
	shapes = |world, session| {
		camera = world.eye.camera()
		found = target(world, session)
		held = match world.pointer {
			Free(Over(grip)) => Held(grip)
			Drag({ grip, .. }) => Held(grip)
			_ => None
		}
		outline = match found {
			Ok(t) => t.rows.join_map(|s| edges(camera, world.size, s, 2.5, Rgb(255, 140, 0)))
			Err(NoTarget) => []
		}
		handles = match found {
			Ok({ grips: Grips(g), .. }) => g.shapes(held)
			_ => []
		}
		(if (world.are_marks_on) marks(camera, world) else []).concat(outline).concat(handles)
	}

	## What the author can do with the selected item, when a drag cannot do it.
	note : Panel, Session -> Try(Note, [NoNote])
	note = |world, session|
		match target(world, session) {
			Ok({ note: Says(n), .. }) => Ok(n)
			_ => Err(NoNote)
		}

	## Where the text has the error that keeps the world old.
	trouble_note : Panel -> Try(Note, [NoNote])
	trouble_note = |world|
		match world.trouble {
			Trouble(n) => Ok(n)
			NoTrouble => Err(NoNote)
		}

	## The state of the world in one sentence, `""` when it is the one of the text.
	status : Panel -> Str
	status = |world|
		match (world.trouble, world.base) {
			(Trouble(n), Base(_)) => "${n.text} This is the last good world."
			(Trouble(n), NoBase) => n.text
			(NoTrouble, NoBase) => if (world.path == "") "Open a .rocl file with a level." else "The level is read."
			(NoTrouble, Base({ shown, .. })) => if (shown.is_empty()) "The level has no things yet." else ""
		}
}

# Where the camera will be: a second command in a flight adds to the first one.
goal : Panel -> Eye
goal = |world|
	match world.flight {
		Flying({ to, .. }) => to
		Still => world.eye
	}

# A flight takes this long.
flight_seconds : F32
flight_seconds = 0.25

# A press that moves less is a click.
is_far : Panel.Point, Panel.Point -> Bool
is_far = |a, b| (a.x - b.x).abs() + (a.y - b.y).abs() > 3

opened : Panel, Str -> Panel
opened = |world, path| {
	eyes = if (world.path == "") world.eyes else world.eyes.drop_if(|e| e.path == world.path).append({ path: world.path, eye: world.eye })
	eye = eyes.find_first(|e| e.path == path).map_ok(|e| e.eye) ?? Eye.start
	{ ..world, path, base: NoBase, seen: 0, pairs: [], shown: [], eye, eyes, flight: Still, pointer: Free(None), trouble: NoTrouble }
}

document : Panel, Session -> Try({ doc : Doc, revision : U64 }, [NoDocument])
document = |world, session|
	match session.document(world.path) {
		Ok({ items: Items(doc), revision, .. }) => Ok({ doc, revision })
		_ => Err(NoDocument)
	}

# The session can be newer than the panel for one frame.
pairs_of : Panel, Doc, { doc : Doc, revision : U64 } -> List([Now(U64), Gone])
pairs_of = |world, old, d| if (d.revision == world.seen) world.pairs else Follow.pairs(old, d.doc)

# The names with the type `Level(..)` or `Level.Built(..)`.
level_types : Doc -> List({ name : Str, is_built : Bool })
level_types = |doc|
	Doc.items(doc).fold(
		[],
		|out, item|
			if item.piece.kind == Annotation and item.depth == 0 {
				match Words.whole(doc, item).split_on(":").drop_first(1).map(|t| t.trim()) {
					[kind] if kind.starts_with("Level.Built(") => out.append({ name: item.piece.name, is_built: True })
					[kind] if kind.starts_with("Level(") or kind.starts_with("Level.Level(") => out.append({ name: item.piece.name, is_built: False })
					_ => out
				}
			} else {
				out
			},
	)

# ---------------------------------------------------------------- the selected item

# `rows`: its things. `spot`: its numbers. The item is that of the text now.
Target : { item : U64, doc : Doc, revision : U64, name : Str, rows : List(Shown), spot : Spot, grips : [Grips(Grips), NoGrips], note : [Says(Panel.Note), Silent] }

target : Panel, Session -> Try(Target, [NoTarget])
target = |world, session| {
	at = session.selected().map_err(|_| NoTarget)?
	d = document(world, session).map_err(|_| NoTarget)?
	base = match world.base {
		Base(b) if at.path == world.path => b
		_ => return Err(NoTarget)
	}
	item = Doc.items(d.doc).get(at.item).map_err(|_| NoTarget)?
	name = if (item.piece.name == "") "this item" else "`${item.piece.name}`"
	subject = if (item.piece.name == "") "This item" else name
	spot = Spot.read(d.doc, at.item)
	is_level = item.depth == 0 and level_types(d.doc).any(|t| t.name == item.piece.name)
	rows = match pairs_of(world, base.doc, d).find_first_index(|p| p == Now(at.item)) {
		Ok(old) if !is_level => rows_of(world, base.doc, old)
		_ => []
	}
	says = |text, byte| Says({ text, path: at.path, at: byte })
	line = |byte| (item.line + Doc.bytes(d.doc).sublist({ start: item.at + item.piece.head, len: byte - item.at - item.piece.head }).count_if(|b| b == '\n')).to_str()
	code = item.at + item.piece.head
	spot_at = match spot.place {
		Place(p) => p.x.at
		NoPlace => code
	}
	target_of = |grips, note| { item: at.item, doc: d.doc, revision: d.revision, name, rows, spot, grips, note }
	Ok(
		match (held_by(d.doc, item), spot.place) {
			(Level, _) if rows.is_empty() => target_of(NoGrips, Silent)
			(Itself, _) => target_of(NoGrips, Silent)
			(Loop(for_line), _) => target_of(grips_of(world, rows, spot, False), says("${subject} is in the `for` of line ${for_line.to_str()}. Change line ${line(spot_at)} to move it.", spot_at))
			(Prefab(owner), _) => target_of(grips_of(world, rows, spot, False), says("${subject} is a part of `${owner}`. Change line ${line(spot_at)} to move it in each `${owner}`.", spot_at))
			(Level, NoPlace) => target_of(grips_of(world, rows, spot, False), says("${subject} has no `.at(x, y, z)`. Add it in line ${line(code)} to move it here.", item.at + item.piece.end))
			(Level, Place(p)) => {
				grips = grips_of(world, rows, spot, True)
				names = List.map2(["x", "y", "z"], Spot.args(p), |n, a| (n, a))
				fixed = names.find_first(
					|(_, a)|
						match a.value {
							Code(_) => True
							Number(_) => False
						},
				)
				note = match (fixed, spot.turn) {
					(Ok((n, { at: byte, value: Code(text), .. })), _) => says("The ${n} of ${name} is `${text}`, not a number. Change it in line ${line(byte)}.", byte)
					(_, NoTurn) => says("Add `.turn(Y, 0)` in line ${line(item.at + item.piece.end)} to turn ${name} here.", item.at + item.piece.end)
					(_, Turn({ angle: { value: Code(text), at: byte, .. }, .. })) => says("The turn of ${name} is `${text}`, not a number. Change it in line ${line(byte)}.", byte)
					_ => Silent
				}
				target_of(grips, note)
			}
		},
	)
}

# What decides the place of an item besides its own numbers. `Itself`: it is no thing of a level.
held_by : Doc, Doc.Item -> [Level, Itself, Loop(U64), Prefab(Str)]
held_by = |doc, item| {
	items = Doc.items(doc)
	levels = level_types(doc).map(|t| t.name)
	match (item.owner, item.loop) {
		(Top, _) => Itself
		_ if item.piece.kind == For or item.piece.kind == If or item.piece.kind == ElseIf or item.piece.kind == Else => Itself
		(_, Loop(i)) => Loop(items.get(i).map_ok(|f| f.line) ?? item.line)
		_ => {
			var $top = item
			var $steps = 0
			while $top.depth > 0 and $steps < items.len() {
				match $top.owner {
					Owner(i) => {
						$top = items.get(i) ?? $top
					}
					Top => {}
				}
				$steps = $steps + 1
			}
			if (levels.contains($top.piece.name)) Level else Prefab($top.piece.name)
		}
	}
}

# The things of an item, or those of the items in it when it makes none itself.
rows_of : Panel, Doc, U64 -> List(Shown)
rows_of = |world, doc, index| {
	items = Doc.items(doc)
	match items.get(index) {
		Ok(item) => {
			own = world.shown.keep_if(|s| s.line == item.line)
			if own.is_empty() {
				lines = items.take_first(item.next).drop_first(index + 1).map(|i| i.line)
				world.shown.keep_if(|s| lines.contains(s.line))
			} else {
				own
			}
		}
		Err(_) => []
	}
}

grips_of : Panel, List(Shown), Spot, Bool -> [Grips(Grips), NoGrips]
grips_of = |world, rows, spot, can_move| {
	seen = rows.find_first(Shown.is_drawn)
	match (rows.first(), seen) {
		(Ok(first), Ok(thing)) => {
			frame = match first.owner {
				Row(i) => world.shown.get(i).map_ok(|o| Pose.of_flat(o.at)) ?? Pose.identity
				Level => Pose.identity
			}
			is_free = |a|
				match a.value {
					Number(_) => can_move
					Code(_) => False
				}
			(x, y, z) = match spot.place {
				Place(p) => (is_free(p.x), is_free(p.y), is_free(p.z))
				NoPlace => (False, False, False)
			}
			axis = |way, free| { way: Quat.rotate(way, frame.rot), is_free: free }
			ring = match spot.turn {
				Turn({ about: About(way), angle, .. }) => Ring(axis(way, is_free(angle)))
				_ => NoRing
			}
			Grips({ at: Pose.of_flat(thing.at).pos, x: axis({ x: 1, y: 0, z: 0 }, x), y: axis({ x: 0, y: 1, z: 0 }, y), z: axis({ x: 0, y: 0, z: 1 }, z), ring, camera: world.eye.camera(), size: world.size })
		}
		_ => NoGrips
	}
}

# ---------------------------------------------------------------- a click and a drag

picked : Panel, Session, Panel.Point -> Session
picked = |world, session, at|
	match (Camera.viewport(world.eye.camera(), world.size), world.base, document(world, session)) {
		(Ok(view), Base(base), Ok(d)) => {
			ray = Camera.unproject(view, at)
			can_pick = |s|
				match s.drawn {
					Model(_) => True
					Nothing => False
					_ => world.are_marks_on
				}
			hit = world.shown.fold(
				(1000000, 0),
				|(best, line), s|
					match if (can_pick(s)) s.hit(ray) else Err(Miss) {
						Ok(far) if far < best => (far, s.line)
						_ => (best, line)
					},
			)
			old = Doc.items(base.doc).find_first_index(|i| i.line == hit.1 and i.piece.kind != Annotation)
			match old.map_ok(|i| pairs_of(world, base.doc, d).get(i)) {
				Ok(Ok(Now(item))) => session.select_item(world.path, item)
				_ => session
			}
		}
		_ => session
	}

grabbed : Panel, Session, Panel.Point -> Try(Panel.Drag, [NoGrip, OnGrey])
grabbed = |world, session, at| {
	t = target(world, session).map_err(|_| NoGrip)?
	grips = match t.grips {
		Grips(g) => g
		NoGrips => return Err(NoGrip)
	}
	grip = grips.hit(at)?
	if !grips.is_free(grip) {
		return Err(OnGrey)
	}
	reach = grips.reach(grip, at).map_err(|_| OnGrey)?
	Ok({ grip, grips, from: at, reach, spot: t.spot, item: t.item, revision: t.revision, key: "world ${t.revision.to_str()}", has_moved: False })
}

dragged : Panel, Session, Panel.Drag, Panel.Point -> (Panel, Session)
dragged = |world, session, d, at| {
	stop = |text| ({ ..world, pointer: Free(None), trouble: Trouble({ text, path: world.path, at: 0 }) }, session.pause())
	match document(world, session) {
		Ok(now) if now.revision == d.revision =>
			match d.grips.reach(d.grip, at) {
				Ok(reach) => {
					spot = Spot.read(now.doc, d.item)
					edit = Spot.edit(now.doc, numbers(d, spot, Vec3.sub(reach, d.reach), world.snap))
					name = Doc.items(now.doc).get(d.item).map_ok(|i| Words.label(now.doc, i)) ?? "an item"
					did = if (d.grip == Turn) "turned" else "moved"
					match edit.map_ok(|e| session.edit("${did} `${name}` in ${world.path}", [{ path: world.path, edit: e }], Drag(d.key))) {
						Ok(Ok(changed)) => {
							revision = document(world, changed).map_ok(|n| n.revision) ?? d.revision
							(Panel.follow({ ..world, pointer: Drag({ ..d, revision }) }, changed), changed)
						}
						Ok(Err(_)) => stop("${world.path} is read only.")
						Err(NoChange) => ({ ..world, pointer: Drag(d) }, session)
					}
				}
				# The pointer is over the horizon.
				Err(NoReach) => ({ ..world, pointer: Drag(d) }, session)
			}
		_ => stop("The text changed during the drag, so the drag ended.")
	}
}

# The new numbers: those of the start of the drag plus the way of the pointer, on the grid.
numbers : Panel.Drag, Spot, Vec3.Vec3, F64 -> List({ arg : Spot.Arg, to : F64 })
numbers = |d, now, way, snap| {
	step = if (snap > 0) snap else 0.01
	to = |start, arg, by, unit|
		match start.value {
			Number(n) => [{ arg, to: nearest(n + by.to_f64(), unit) }]
			Code(_) => []
		}
	match (d.grip, d.spot.place, now.place, d.spot.turn, now.turn) {
		(Turn, _, _, Turn(start), Turn(t)) => {
			unit = if (snap > 0) 0.26179938779914946 else 0.01
			to(start.angle, t.angle, way.y, unit).map(|n| { ..n, to: nearest(within_half_turn(n.to), 0.0001) })
		}
		(grip, Place(start), Place(p), _, _) =>
			match grip {
				X => to(start.x, p.x, way.x, step)
				Y => to(start.y, p.y, way.y, step)
				Z => to(start.z, p.z, way.z, step)
				_ => to(start.x, p.x, way.x, step).concat(to(start.z, p.z, way.z, step))
			}
		_ => []
	}
}

nearest : F64, F64 -> F64
nearest = |value, unit| {
	steps = value / unit
	whole = (if (steps < 0) steps - 0.5 else steps + 0.5).to_i64_wrap().to_f64()
	whole * unit
}

within_half_turn : F64 -> F64
within_half_turn = |angle| {
	full = 6.283185307179586
	if (angle > 3.1416) angle - full else if (angle < -3.1416) angle + full else angle
}

# ---------------------------------------------------------------- lines over the picture

# More labels are not readable, and each one costs the host some time.
most_labels : U64
most_labels = 60

label_height : F64
label_height = 17

marks : Camera.Camera, Panel -> List(Dvui.Shape)
marks = |camera, world| {
	view = Camera.view_proj(camera, world.size.width / world.size.height)
	seen : Vec3.Vec3 -> Try({ x : F32, y : F32, depth : F32 }, [Outside])
	seen = |p|
		match Camera.project_with(view, p, world.size) {
			Screen(s) if s.x > -50 and s.y > -50 and s.x < world.size.width + 50 and s.y < world.size.height + 50 => Ok(s)
			_ => Err(Outside)
		}
	drawn = world.shown.join_map(
		|s|
			match s.drawn {
				Hidden => edges(camera, world.size, s, 1.5, Rgba(110, 90, 150, 200))
				Marker(c) => {
					color = Rgb(c.to_u8_wrap(), c.shr_zf_wrap(8).to_u8_wrap(), c.shr_zf_wrap(16).to_u8_wrap())
					{ pos, rot } = Pose.of_flat(s.at)
					front = Vec3.add(pos, Quat.rotate({ x: 0, y: 0, z: 1 }, rot))
					match (seen(pos), seen(front)) {
						(Ok(a), Ok(b)) => [Line({ x1: tenths(a.x), y1: tenths(a.y), x2: tenths(b.x), y2: tenths(b.y), width: 3, color }), Circle({ x: tenths(a.x), y: tenths(a.y), r: 6, fill: color })]
						(Ok(a), _) => [Circle({ x: tenths(a.x), y: tenths(a.y), r: 6, fill: color })]
						_ => []
					}
				}
				_ => []
			},
	)
	near_first = |a, b| if (a.depth < b.depth) Before else if (a.depth > b.depth) After else Same
	boxes = world.shown.keep_if(|s| s.label != "")
		.map(
			|s| {
				top = seen(Vec3.add(Pose.of_flat(s.at).pos, { x: 0, y: Shown.half_size(s.shape).y, z: 0 }))
				w = 7 * s.label.count_utf8_bytes().to_f64() + 6
				top.map_ok(|p| { depth: p.depth, x: tenths(p.x) - w / 2, y: tenths(p.y) - 24, w, text: s.label })
			},
		)
		.keep_oks(|b| b)
		.sort_with(near_first)
	# A label that would cover a nearer one is left out.
	placed = boxes.fold(
		[],
		|out, b|
			if out.len() >= most_labels or out.any(|o| b.x < o.x + o.w and o.x < b.x + b.w and b.y < o.y + label_height and o.y < b.y + label_height) {
				out
			} else {
				out.append(b)
			},
	)
	labels = placed.join_map(|b| [Rect({ x: b.x, y: b.y, w: b.w, h: label_height, fill: Rgba(255, 255, 255, 190) }), Label({ x: b.x + 3, y: b.y + 1, text: b.text, color: Rgb(30, 30, 40) })])
	drawn.concat(labels)
}

tenths : F32 -> F64
tenths = |v| (v * 10).to_i32_wrap().to_f64() / 10

# The 12 edges of the box around a thing. An edge that goes behind the eye is left out.
edges : Camera.Camera, Eye.Size, Shown, F64, Color -> List(Dvui.Shape)
edges = |camera, size, s, width, color|
	if !s.is_drawn() {
		[]
	} else {
		{ pos, rot } = Pose.of_flat(s.at)
		half = Shown.half_size(s.shape)
		# A little outside, so that the line is not in the edge of the model.
		h = { x: half.x + 0.02, y: half.y + 0.02, z: half.z + 0.02 }
		corner = |x, y, z| Camera.project(camera, Vec3.add(pos, Quat.rotate({ x: x * h.x, y: y * h.y, z: z * h.z }, rot)), size)
		line = |a, b|
			match (a, b) {
				(Screen(p), Screen(q)) => [Line({ x1: tenths(p.x), y1: tenths(p.y), x2: tenths(q.x), y2: tenths(q.y), width, color })]
				_ => []
			}
		(low, high) = ([corner(-1, -1, -1), corner(1, -1, -1), corner(1, -1, 1), corner(-1, -1, 1)], [corner(-1, 1, -1), corner(1, 1, -1), corner(1, 1, 1), corner(-1, 1, 1)])
		turned = |l| l.drop_first(1).concat(l.take_first(1))
		pairs = |a, b| List.map2(a, b, line).fold([], List.concat)
		pairs(low, turned(low)).concat(pairs(high, turned(high))).concat(pairs(low, high))
	}

# ---------------------------------------------------------------- the tests

yard_lines : List(Str)
yard_lines = [
	"yard : Level(Kind)",
	"yard = Level.new({})",
	"\tThing.wall(12, 0.5, 12).at(0, -0.5, 0)", # 3
	"\tbench = Thing.wall(1, 0.5, 1).at(-6, 0.5, 6)",
	"\t\tmug = Thing.wall(0.1, 0.2, 0.1).at(0.4, 0.7, 0).turn(Y, 0)", # 5
	"\tfor i in 0.U64..<2",
	"\t\tpost = Thing.wall(0.1, 1, 0.1).at(4 * i.to_f32(), 1, 3)", # 7
	"\thome = hut(4).at(6, 0, -6)",
	"\thalf = Thing.wall(1, 1, 1).at(0, h, 0)", # 9
	"\tgroup = Thing.new({})",
	"hut : F32 -> Thing(Kind)", # 11
	"hut = |h| Thing.wall(2, h / 2, 2).at(0, h / 2, 0)",
	"\tlamp = Thing.spawn(Kind.Lamp).at(0, 3, 0)", # 13
	"built : Level.Built(Kind)",
	"built = yard.build()", # 15
]

file : List(Str) -> Str
file = |lines| "${Str.join_with(lines, "\n")}\n"

wall_row : U64, [Level, Row(U64)], U32, Vec3.Vec3, Vec3.Vec3 -> Shown.Row
wall_row = |number, owner, line, h, p| {
	{ number, owner, line, at: { ..Phys.identity, x: p.x, y: p.y, z: p.z }, name: "", kind: Plain, body: NoBody, look: Show(Look.box(h.x, h.y, h.z, 0xFF00_00FF)) }
}

at3 : F32, F32, F32 -> Vec3.Vec3
at3 = |x, y, z| { x, y, z }

yard_rows : List(Shown.Row)
yard_rows = [
	wall_row(0, Level, 3, at3(12, 0.5, 12), at3(0, -0.5, 0)),
	{ ..wall_row(1, Level, 4, at3(1, 0.5, 1), at3(-6, 0.5, 6)), name: "bench" },
	{ ..wall_row(2, Row(1), 5, at3(0.1, 0.2, 0.1), at3(-5.6, 1.2, 6)), name: "mug" },
	{ ..wall_row(3, Level, 7, at3(0.1, 1, 0.1), at3(0, 1, 3)), name: "post#0" },
	{ ..wall_row(4, Level, 7, at3(0.1, 1, 0.1), at3(4, 1, 3)), name: "post#1" },
	{ ..wall_row(5, Level, 8, at3(2, 2, 2), at3(6, 2, -6)), name: "home" },
	{ ..wall_row(6, Row(5), 13, at3(0.2, 0.2, 0.2), at3(6, 5, -6)), look: NoLook, kind: Kind("Lamp") },
	{ ..wall_row(7, Level, 9, at3(1, 1, 1), at3(0, 2, 0)), name: "half" },
]

yard_path : Str
yard_path = "levels/Yard.rocl"

session_of : List(Str) -> Session
session_of = |lines| Session.new({}).open(yard_path, file(lines), Writable).open("Rules.roc", "x = 1\n", Writable).show(yard_path)

panel_of : List(Str), Session -> Panel
panel_of = |lines, session| Panel.new({}).resized({ width: 800, height: 600 }).follow(session).arrived(session, { path: yard_path, doc: Doc.read(file(lines)), rows: yard_rows }, |_| NotLoaded)

# The panel with the rows of `yard_lines`.
yard : (Panel, Session)
yard = {
	session = session_of(yard_lines)
	(panel_of(yard_lines, session), session)
}

# The number of the item on a line.
item_on : Session, U64 -> U64
item_on = |session, line|
	match session.document(yard_path) {
		Ok({ items: Items(doc), .. }) => Doc.items(doc).find_first_index(|i| i.line == line) ?? 999
		_ => 999
	}

selecting : (Panel, Session), U64 -> (Panel, Session)
selecting = |(panel, session), line| (panel, session.select_item(yard_path, item_on(session, line)))

screen : Panel, Vec3.Vec3 -> Panel.Point
screen = |panel, p|
	match Camera.project(panel.eye.camera(), p, panel.size) {
		Screen(s) => { x: s.x, y: s.y }
		Behind => { x: -1, y: -1 }
	}

line_text : Session, U64 -> Str
line_text = |session, line| session.document(yard_path).map_ok(|d| d.text.split_on("\n").get(line - 1) ?? "") ?? ""

place_of : Panel, U64 -> (F64, F64, F64)
place_of = |panel, number| panel.shown.get(number).map_ok(|s| (hundredths(s.at.x), hundredths(s.at.y), hundredths(s.at.z))) ?? (999, 999, 999)

hundredths : F32 -> F64
hundredths = |v| nearest(v.to_f64(), 0.01)

# A click on a point of the world, with a little shake.
clicking : (Panel, Session), Vec3.Vec3 -> (Panel, Session)
clicking = |(panel, session), p| {
	at = screen(panel, p)
	(moved, s) = panel.pressed(session, Primary, False, at).pointed(session, { x: at.x + 1, y: at.y })
	moved.released(s, at)
}

# Holds a handle, and moves it by `way` in the world in `steps` steps.
dragging : (Panel, Session), Grips.Grip, Vec3.Vec3, U64 -> (Panel, Session)
dragging = |(panel, session), grip, way, steps| {
	from = handle(panel, session, grip)
	pressed = panel.pressed(session, Primary, False, screen(panel, from))
	List.repeat({}, steps).fold_with_index(
		(pressed, session),
		|(now, s), _, i| {
			part = (i + 1).to_f32() / steps.to_f32()
			now.pointed(s, screen(panel, Vec3.add(from, Vec3.scale(way, part))))
		},
	)
}

# A point of a handle in the world.
handle : Panel, Session, Grips.Grip -> Vec3.Vec3
handle = |panel, session, grip|
	match target(panel, session) {
		Ok({ grips: Grips(g), .. }) => {
			size = 80 * Eye.pixel_size(Vec3.length(Vec3.sub(g.at, g.camera.eye)), g.size)
			along = |axis, k| Vec3.scale(axis.way, k * size)
			point = match grip {
				X => along(g.x, 0.8)
				Y => along(g.y, 0.8)
				Z => along(g.z, 0.8)
				Ground => Vec3.add(along(g.x, 0.4), along(g.z, 0.4))
				Turn => along(g.x, 1.2)
			}
			Vec3.add(g.at, point)
		}
		_ => Vec3.zero
	}

note_text : (Panel, Session) -> Str
note_text = |(panel, session)| panel.note(session).map_ok(|n| n.text) ?? ""

selected_line : Session -> Try(U64, [NoLine])
selected_line = |session|
	match (session.selected(), session.document(yard_path)) {
		(Ok(at), Ok({ items: Items(doc), .. })) => Doc.items(doc).get(at.item).map_ok(|i| i.line).map_err(|_| NoLine)
		_ => Err(NoLine)
	}

is_line : _ -> Bool
is_line = |shape|
	match shape {
		Line(_) => True
		_ => False
	}

is_label : _ -> Bool
is_label = |shape|
	match shape {
		Label(_) => True
		_ => False
	}

# The name of the level: `Level.Built` wins, and a file without one keeps the last world.
expect Panel.level_of(Doc.read(file(yard_lines))) == Ok("built")
expect Panel.level_of(Doc.read(file(yard_lines.take_first(12)))) == Ok("yard.build()")
expect Panel.level_of(Doc.read("hut : F32 -> Thing(Kind)\nx : LevelOf(a)\n")) == Err(NoLevel)
expect {
	(panel, session) = yard
	away = panel.follow(session.show("Rules.roc"))
	away.path == yard_path and away.shown.len() == 8 and panel.follow(session).shown.len() == 8
}

# The text and the world select each other, through an owner, a `for`, a prefab and an empty place.
expect {
	picks = |p| selected_line(clicking(yard, p).1)
	(picks(at3(-6, 1, 5.8)), picks(at3(-5.6, 1.4, 6)), picks(at3(4, 2, 3)), picks(at3(6, 5.1, -6)), picks(at3(5, 4, -6))) == (Ok(4), Ok(5), Ok(7), Ok(13), Ok(8))
}
expect selected_line(clicking(selecting(yard, 4), at3(0, 300, 900)).1) == Ok(4)
# The markers cannot be picked when they are off: the click goes to what is behind.
expect {
	(panel, session) = yard
	selected_line(clicking((panel.with_marks(False), session), at3(6, 5.1, -6)).1) != Ok(13)
}

# A drag along an axis changes one number of the line, on the grid, and moves the thing at once.
expect {
	(panel, session) = dragging(selecting(yard, 4), X, at3(2.1, 0, 0), 4)
	line_text(session, 4) == "\tbench = Thing.wall(1, 0.5, 1).at(-4, 0.5, 6)" and place_of(panel, 1) == (-4, 0.5, 6) and place_of(panel, 2) == (-3.6, 1.2, 6) and place_of(panel, 0) == (0, -0.5, 0)
}
expect line_text(dragging(selecting(yard, 4), Ground, at3(1.1, 0, -2.4), 4).1, 4) == "\tbench = Thing.wall(1, 0.5, 1).at(-5, 0.5, 3.5)"
expect line_text(dragging(selecting(yard, 4), Y, at3(0, 1.4, 0), 3).1, 4) == "\tbench = Thing.wall(1, 0.5, 1).at(-6, 2, 6)"
expect line_text(dragging(selecting(yard, 4), Z, at3(0, 0, -7), 3).1, 4) == "\tbench = Thing.wall(1, 0.5, 1).at(-6, 0.5, -1)"
expect {
	(panel, session) = selecting(yard, 4)
	line_text(dragging((panel.with_snap(0), session), X, at3(0.33, 0, 0), 1).1, 4) == "\tbench = Thing.wall(1, 0.5, 1).at(-5.67, 0.5, 6)"
}
# A prefab with its own place stays above the ground: only the numbers of the line count.
expect {
	(panel, session) = dragging(selecting(yard, 8), X, at3(-3, 0, 0), 2)
	line_text(session, 8) == "\thome = hut(4).at(3, 0, -6)" and place_of(panel, 5) == (3, 2, -6) and place_of(panel, 6) == (3, 5, -6)
}

# One drag is one step of the history, and undo moves the thing back. The next drag is another step.
expect {
	(panel, session) = dragging(selecting(yard, 4), X, at3(3, 0, 0), 9)
	(up, first) = panel.released(session, { x: 0, y: 0 })
	(again, both) = dragging((up, first), Z, at3(0, 0, 1), 5)
	(_, second) = again.released(both, { x: 0, y: 0 })
	back = second.undo()
	last = back.session.undo()
	moved_bench = Did("moved `bench` in levels/Yard.rocl")
	(back.did, line_text(back.session, 4)) == (moved_bench, "\tbench = Thing.wall(1, 0.5, 1).at(-3, 0.5, 6)")
		and (last.did, line_text(last.session, 4)) == (moved_bench, "\tbench = Thing.wall(1, 0.5, 1).at(-6, 0.5, 6)")
		and place_of(up.follow(last.session), 1) == (-6, 0.5, 6)
		and last.session.undo().did == Nothing
}
# A click on a handle is no drag, also when the number is not on the grid.
expect {
	odd = yard_lines.map(|l| if (l.contains("bench")) "\tbench = Thing.wall(1, 0.5, 1).at(-6.1, 0.5, 6)" else l)
	session = session_of(odd)
	(p, s) = dragging(selecting((panel_of(odd, session), session), 4), X, at3(0.01, 0, 0), 2)
	line_text(s, 4) == "\tbench = Thing.wall(1, 0.5, 1).at(-6.1, 0.5, 6)" and p.released(s, { x: 0, y: 0 }).1.undo().did == Nothing
}

# A turn goes in steps of 15 degrees, and the label of the step says that it was a turn.
expect {
	(panel, session) = selecting(yard, 5)
	from = handle(panel, session, Turn)
	middle = at3(-5.6, 1.2, 6)
	size = Vec3.length(Vec3.sub(from, middle))
	pressed = panel.pressed(session, Primary, False, screen(panel, from))
	# From +x to -z is a quarter turn about y.
	(turned, after) = pressed.pointed(session, screen(panel, Vec3.add(middle, at3(0, 0, -size))))
	(_, done) = turned.released(after, { x: 0, y: 0 })
	q = turned.shown.get(2).map_ok(|s| hundredths(s.at.qy)) ?? 0
	line_text(done, 5) == "\t\tmug = Thing.wall(0.1, 0.2, 0.1).at(0.4, 0.7, 0).turn(Y, 1.5708)" and q == 0.71 and done.undo().did == Did("turned `mug` in levels/Yard.rocl")
}

# What no single number moves: the handles are grey, a drag of them does nothing, and a sentence says
# which line to change.
expect note_text(selecting(yard, 7)) == "`post` is in the `for` of line 6. Change line 7 to move it."
expect note_text(selecting(yard, 13)) == "`lamp` is a part of `hut`. Change line 13 to move it in each `hut`."
expect note_text(selecting(yard, 9)) == "The y of `half` is `h`, not a number. Change it in line 9."
expect note_text(selecting(yard, 4)) == "Add `.turn(Y, 0)` in line 4 to turn `bench` here."
expect note_text(selecting(yard, 3)) == "Add `.turn(Y, 0)` in line 3 to turn this item here."
expect note_text(selecting(yard, 5)) == "" and note_text(selecting(yard, 6)) == "" and note_text(selecting(yard, 2)) == ""
expect {
	(panel, session) = selecting(yard, 9)
	at = panel.note(session).map_ok(|n| n.at) ?? 0
	Str.from_utf8_lossy(file(yard_lines).to_utf8().sublist({ start: at, len: 4 })) == "h, 0"
}
expect [(7, X), (7, Y), (7, Z), (7, Ground), (13, X), (13, Y), (13, Z), (13, Ground)].all(|(line, grip)| dragging(selecting(yard, line), grip, at3(2, 2, 2), 3).1.undo().did == Nothing)
expect dragging(selecting(yard, 9), Y, at3(0, 2, 0), 3).1.undo().did == Nothing and line_text(dragging(selecting(yard, 9), Ground, at3(2, 0, 0), 3).1, 9) == "\thalf = Thing.wall(1, 1, 1).at(2, h, 0)"

# An error in the text: the last good world stays, a drag still works, and the sentence tells it.
expect {
	(panel, session) = yard
	broken = session.edit("typed", [{ path: yard_path, edit: { at: 0, removed: "", added: "oops (\n" } }], Alone) ?? session
	told = panel.follow(broken).failed({ path: yard_path, note: { text: "Line 1: error.", path: yard_path, at: 0 } })
	told.shown.len() == 8 and told.status() == "Line 1: error. This is the last good world." and panel.status() == ""
}
expect {
	(panel, session) = yard
	at = file(yard_lines.take_first(8)).count_utf8_bytes()
	broken = session.edit("typed", [{ path: yard_path, edit: { at, removed: "", added: "\tx = Thing.wall(\n" } }], Alone) ?? session
	(moved, after) = dragging(selecting((panel.follow(broken), broken), 4), X, at3(1, 0, 0), 3)
	line_text(after, 4) == "\tbench = Thing.wall(1, 0.5, 1).at(-5, 0.5, 6)" and place_of(moved, 1) == (-5, 0.5, 6)
}
# Another program changes the file during a drag: the drag ends, and the text of the disk stays whole.
expect {
	(panel, session) = dragging(selecting(yard, 4), X, at3(1, 0, 0), 3)
	damaged = "yard : Level(Kind)\nyard = Level.new({\n"
	other = session.update(yard_path, |d| d.edit({ at: 0, removed: d.text, added: damaged }))
	(ended, after) = panel.follow(other).pointed(other, { x: 10, y: 10 })
	(_, still) = ended.pointed(after, { x: 200, y: 200 })
	(still.document(yard_path).map_ok(|d| d.text), ended.status(), ended.shown.len()) == (Ok(damaged), "The text changed during the drag, so the drag ended. This is the last good world.", 8)
}
expect {
	session = Session.new({}).open(yard_path, file(yard_lines), ReadOnly)
	(ended, after) = dragging(selecting((panel_of(yard_lines, session), session), 4), X, at3(1, 0, 0), 3)
	ended.trouble_note().map_ok(|n| n.text) == Ok("levels/Yard.rocl is read only.") and line_text(after, 4) == line_text(session, 4)
}

# Rows of an older text come after a drag: the thing stays where the text has it.
expect {
	(panel, session) = dragging(selecting(yard, 4), X, at3(2, 0, 0), 3)
	place_of(panel.arrived(session, { path: yard_path, doc: Doc.read(file(yard_lines)), rows: yard_rows }, |_| NotLoaded), 1) == (-4, 0.5, 6)
}
# Rows of another file are dropped.
expect {
	(panel, session) = yard
	panel.arrived(session, { path: "Other.rocl", doc: Doc.read(""), rows: [] }, |_| NotLoaded).shown.len() == 8 and panel.failed({ path: "Other.rocl", note: { text: "x", path: "", at: 0 } }).status() == ""
}

# Prefabs with no level are in a file of their own: the last level stays.
expect {
	(panel, session) = yard
	panel.follow(session.open("Parts.rocl", "hut : Thing({})\nhut = Thing.new({})\n", Writable).show("Parts.rocl")).shown.len() == 8
}
# A drag that turns the camera and ends on a thing does not select it.
expect {
	(panel, session) = selecting(yard, 8)
	end = screen(panel, at3(-6, 1, 5.8))
	turned = panel.pressed(session, Primary, False, { x: 5, y: 5 }).pointed(session, { x: 25, y: 5 })
	back = turned.0.pointed(turned.1, { x: 5, y: 5 })
	selected_line(back.0.released(back.1, end).1) == Ok(8)
}
# A drag beside the things turns the camera and selects nothing. The middle button moves it.
expect {
	(panel, session) = yard
	turned = panel.pressed(session, Primary, False, { x: 5, y: 5 }).pointed(session, { x: 65, y: 5 })
	(up, after) = turned.0.released(turned.1, { x: 65, y: 5 })
	panned = panel.pressed(session, Middle, False, { x: 5, y: 5 }).pointed(session, { x: 65, y: 5 }).0
	up.eye.yaw != panel.eye.yaw and up.eye.target == panel.eye.target and selected_line(after) == selected_line(session) and panned.eye.yaw == panel.eye.yaw and panned.eye.target != panel.eye.target
}
expect {
	(panel, session) = selecting(yard, 4)
	flown = panel.fly_to(session)
	there = flown.step(0.1).step(0.1).step(0.1)
	flown.is_flying() and !there.is_flying() and Vec3.length(Vec3.sub(there.eye.target, at3(-6, 0.5, 6))) < 0.01 and there.eye.away == 4 and panel.look(Top).step(1).eye.pitch == -Camera.max_pitch
}
# `Top` and then `Go to`, both at once, give both.
expect {
	(panel, session) = selecting(yard, 4)
	there = panel.look(Top).step(0.01).fly_to(session).step(1)
	back = panel.fly_to(session).step(0.01).look(Top).step(1)
	there.eye.pitch == -Camera.max_pitch and Vec3.length(Vec3.sub(there.eye.target, at3(-6, 0.5, 6))) < 0.01 and back.eye == there.eye
}
# Only a held handle can change the text.
expect {
	(panel, session) = selecting(yard, 4)
	turning = panel.pressed(session, Primary, False, { x: 5, y: 5 }).pointed(session, { x: 65, y: 5 }).0
	!panel.is_dragging() and !turning.is_dragging() and dragging((panel, session), X, at3(1, 0, 0), 2).0.is_dragging()
}
# A new item above the selected one: the outline stays at its things, before and after `follow`.
expect {
	(panel, session) = yard
	at = Str.count_utf8_bytes("yard : Level(Kind)\nyard = Level.new({})\n")
	more = session.edit("typed", [{ path: yard_path, edit: { at, removed: "", added: "\tThing.wall(1, 1, 1).at(0, 9, 0)\n" } }], Alone) ?? session
	lines = |world| target(world, selecting((world, more), 5).1).map_ok(|t| t.rows.map(|r| r.line)) ?? []
	lines(panel) == [4] and lines(panel.follow(more)) == [4]
}
# Each level keeps its camera.
expect {
	(panel, session) = yard
	both = session.open("Other.rocl", "o : Level({})\no = Level.new({})\n", Writable)
	there = panel.zoomed(3).follow(both.show("Other.rocl"))
	there.path == "Other.rocl" and there.shown.is_empty() and there.follow(both.show(yard_path)).eye == panel.zoomed(3).eye
}

# The labels, and one switch that hides them with the markers.
expect {
	(panel, session) = yard
	labels = panel.shapes(session).count_if(is_label)
	labels > 3 and labels <= 7 and panel.with_marks(False).shapes(session).is_empty()
}
# The 12 edges of both posts of the `for`.
expect {
	(panel, session) = selecting(yard, 7)
	panel.with_marks(False).shapes(session).count_if(is_line) == 24
}
# The caret on the level itself outlines nothing.
expect {
	(panel, session) = selecting(yard, 2)
	panel.with_marks(False).shapes(session).is_empty()
}
