import assets.Look
import math.Math
import math.Pose
import math.Quat
import math.Vec3
import phys.Phys
import phys.Sim
import rb.Game
import Jam
import Part
import Ref
import Rope

## Parts that joints move: a crane, a door, a windmill, a drawbridge. The parts are a tree: each one
## moves with the part that owns it. Make the rig a top-level constant, so that a mistake is a compile error:
##
##     State : { slew : F32, luff : F32 }
##
##     crane : Rig.Built(State)
##     crane = Rig.new({}).parts([
##         Part.box(2, 0.3, 2).parts([
##             Part.box(0.3, 3, 0.3).on(0, 0.3, 0).hinge(Y, slew).speed(0.5).centre(0, 3, 0).parts([
##                 Part.box(0.2, 0.2, 4).on(0, 3, 0).hinge(X, luff).limits(-1.2, 0.1).speed(0.3).centre(0, 0, 4).named(names.boom),
##             ]),
##         ]),
##     ]).build()
##
## The world of the game holds a `State`, which the game changes, and a `Rig.Moving`, which the rig
## changes. `Rig.phase` moves the parts in each step:
##
##     crane : crane.start(place, { slew: 0, luff: 0 })              # in the new world
##     Rig.phase("crane", crane, moving, sim, |w| w.crane_to)        # in `phases`
##     g.edit(|w| { ..w, crane_to: { ..w.crane_to, slew: 1.5 } })    # a new target
##     .models_with(w.crane, |models, m, alpha| crane.scenery(m, alpha, models, Models.one))
##
## Each part has a body in the physics world, `Kinematic` when a joint is above it and `Static`
## when none is. A body that moves pushes props and characters, and carries a character that stands on it.
##
## A joint with a `speed` stops when a body is wedged between the part and something else. It goes
## back a little, waits half a second and tries again, so a door does not crush a player.
## A rig goes through walls: give its joints `limits`.
Rig(s) :: { parts : List(Part(s)), ropes : List(Rope) }.{

	## One part. `key`: its name when only this part has it, else its path in the tree. `owner`:
	## the number of the part that owns it, always a lower one. `at`: its pose when each joint is 0,
	## or at its nearest limit.
	Row : { number : U64, key : Str, name : Str, line : U32, owner : [Rig, Row(U64)], at : Phys.Pose, body : [NoBody, Body(Phys.Spec)], look : [NoLook, Show(Look)], moves : Bool }

	## What each step needs of a part. Its joints are the `count` ones from `first`.
	Link : { owner : [Rig, Row(U64)], joint_at : Vec3.Vec3, first : U64, count : U64, centre : Vec3.Vec3, moves : Bool }

	Line : { a : U64, b : U64, length : F32, radius : F32, colour : U32 }

	new : {} -> Rig(s)
	new = |_| { parts: [], ropes: [] }

	parts : Rig(s), List(Part(s)) -> Rig(s)
	parts = |rig, more| { ..rig, parts: rig.parts.concat(more) }

	ropes : Rig(s), List(Rope) -> Rig(s)
	ropes = |rig, more| { ..rig, ropes: rig.ropes.concat(more) }

	## For a `.rocl` file: add an item of the source line `line`.
	own : Rig(s), U32, c -> Rig(s) where [c.to_rig_part : c -> [PartPart(Part(s)), RopePart(Rope)]]
	own = |rig, line, c| match c.to_rig_part() {
		PartPart(p) => { ..rig, parts: rig.parts.append(p.on_line(line)) }
		RopePart(r) => { ..rig, ropes: rig.ropes.append(r.on_line(line)) }
	}

	## The rig as lists, each part before the parts that it owns.
	build : Rig(s) -> Rig.Built(s)
	build = |rig| {
		tree = rig.parts.fold({ rows: [], links: [], joints: [], paths: [], keys: [] }, |t, p| add(t, p, Rig))
		bare = { rows: tree.rows, links: tree.links, joints: tree.joints, paths: tree.paths, keys: [], ropes: [], print: 0 }
		names = tree.rows.map(|row| row.name)
		keys = tree.rows.map_with_index(|row, i| if (row.name != "" and names.count_if(|n| n == row.name) == 1) row.name else tree.keys.get(i) ?? "")
		drives = at_rest(tree.joints)
		placed = poses_of(bare, drives, Phys.identity)
		rows = tree.rows.map_with_index(
			|row, i| {
				at = placed.get(i) ?? Phys.identity
				body = match row.body {
					Body(spec) => Body(spec_at({ ..spec, kind: if (row.moves) Kinematic else Static, report: spec.report or row.moves }, at))
					NoBody => NoBody
				}
				{ ..row, key: keys.get(i) ?? "", at, body }
			},
		)
		built = { ..bare, rows, keys: tree.links.map_with_index(|link, i| joint_keys(tree.joints, link, keys.get(i) ?? "")).fold([], List.concat) }
		lines = rig.ropes.map(
			|rope| {
				{ a, b, length, radius, colour } = rope.parts()
				end = |r| found(built, r, rope.text())
				{ a: end(a), b: end(b), length, radius, colour }
			},
		)
		{ ..built, ropes: lines, print: print_of(built) }
	}

	## A joint. `rest`: the steps since it moved last. `dir`: which way it moved then. `wait`: the
	## steps until it tries again after a stop. `back`: go back in this step.
	Drive : { value : F32, dir : F32, rest : U32, wait : U32, back : Bool }

	## A body that touches the part `row`, and where it was when the touch began. `ask`: the ray
	## that looks for what is behind it. `jammed`: it cannot move away from the part.
	Touch : { row : U64, slot : U32, gen : U32, x : F32, y : F32, z : F32, ask : U32, jammed : Bool }

	## A rig in the world of the game: where it stands, the values of its joints now, the poses of
	## its parts and their bodies. A save holds it.
	##
	## `last`, `older`: the poses that the last two steps asked of the physics world. `shown`,
	## `before`: the poses in the view of the last step and of the step before it.
	Moving := {
		at : Phys.Pose,
		print : U64,
		keys : List(Str),
		drives : List(Rig.Drive),
		last : List(Phys.Pose),
		older : List(Phys.Pose),
		shown : List(Phys.Pose),
		before : List(Phys.Pose),
		tie : [Waits, Saved, Has],
		bodies : List(Phys.Body),
		touches : List(Rig.Touch),
	}.{
		# Written out, because a derived codec has two faults here: a handle has none, and
		# nightly-2026-12-28 crashes on two derived codecs with a `Phys.Pose`, one in the other.
		encoder_for = |encoding| {
			Shape : Kept
			encode = Shape.encoder_for(encoding)
			|m, state| encode(kept_of(m), state)
		}

		parser_for = |encoding| {
			Shape : Kept
			parse = Shape.parser_for(encoding)
			|state|
				match parse(state) {
					Ok({ value, rest }) => Ok({ value: of_kept(value), rest })
					Err(e) => Err(e)
				}
		}
	}

	## The phase of one rig: it moves the joints to what `to` reads from the world, and drives the
	## bodies of the parts. Put it after the phases that set the targets, among the `rules` of
	## `Bodies.phases` or before `Loop.seal`.
	phase : Str, Rig.Built(s), Game.Lens(w, Rig.Moving, Rig.Moving, Rig.Moving), Game.Lens(w, Sim(b), Rig.Moving, Rig.Moving), (w -> s) -> Game.Phase(w, i, ev, c, x)
	phase = |name, rig, moving, sim, to| Game.run(
		name,
		|g, ctx| {
			target = g.read(to)
			(g1, m) = g.through(moving, nothing, |held, empty| (empty, held))
			(g2, m2) = g1.through(sim, m, |s, held| swapped(rig.step(held, s, target, ctx.dt)))
			g2.through(moving, m2, |empty, held| (held, empty)).0
		},
	)

	## The phase of many copies of one rig, such as all doors of a level. Copy `i` has the target
	## `i` of the list that `to` reads. A copy with no target stands still.
	phase_all : Str, Rig.Built(s), Game.Lens(w, List(Rig.Moving), List(Rig.Moving), List(Rig.Moving)), Game.Lens(w, Sim(b), List(Rig.Moving), List(Rig.Moving)), (w -> List(s)) -> Game.Phase(w, i, ev, c, x)
	phase_all = |name, rig, movings, sim, to| Game.run(
		name,
		|g, ctx| {
			targets = g.read(to)
			(g1, all) = g.through(movings, [], |held, empty| (empty, held))
			(g2, all2) = g1.through(sim, all, |s, held| step_each(rig, held, s, targets, ctx.dt, 0))
			g2.through(movings, all2, |empty, held| (held, empty)).0
		},
	)

	Built(s) :: { rows : List(Rig.Row), links : List(Rig.Link), joints : List(Part.Joint(s)), paths : List(List(Str)), keys : List(Str), ropes : List(Rig.Line), print : U64 }.{

		rows : Rig.Built(s) -> List(Rig.Row)
		rows = |rig| rig.rows

		## The rig at a place of the world, with its joints at the values of `state`. Its bodies come
		## in the first step.
		start : Rig.Built(s), Phys.Pose, s -> Rig.Moving
		start = |rig, at, state| still(rig, at, rig.joints.map(|j| resting(limited(j, number_or(0, (j.read)(state))))), [])

		## The same name with its number, for a constant. The functions here then do not search for
		## it, and a wrong name is a compile error:
		##
		##     hook : Ref
		##     hook = crane.known(names.hook)
		known : Rig.Built(s), Ref -> Ref
		known = |rig, r| r.found(slot(rig, r))

		## Where a part is, in the view of the last step that ran, as `Body.at`.
		pose : Rig.Built(s), Rig.Moving, Ref -> Phys.Pose
		pose = |rig, m, r| fitted(rig, m).shown.get(slot(rig, r)) ?? m.at

		## Where a part is in the picture, between the last two steps, such as for a light on it.
		drawn : Rig.Built(s), Rig.Moving, F32, Ref -> Phys.Pose
		drawn = |rig, m, alpha, r| drawn_at(fitted(rig, m), slot(rig, r), alpha)

		## The body of a part, for contacts and joints. `Waits`: the rig is not in the physics world
		## yet, because no step ran or the world is full, or the part has no shape.
		body : Rig.Built(s), Rig.Moving, Ref -> Try(Phys.Body, [Waits])
		body = |rig, m, r| match (m.tie, m.bodies.get(slot(rig, r))) {
			(Has, Ok(id)) if id != no_body and m.print == rig.print => Ok(id)
			_ => Err(Waits)
		}

		## `state` with the values that the joints have now. The game reads from it how far a joint is,
		## by the name of its field: `crane.reached(w.crane, w.crane_to).luff`.
		reached : Rig.Built(s), Rig.Moving, s -> s
		reached = |rig, m, state| {
			drives = fitted(rig, m).drives
			rig.joints.fold_with_index(
				state,
				|s, j, i| match drives.get(i) {
					Ok(d) => (j.write)(s, d.value)
					Err(_) => s
				},
			)
		}

		## True when each joint is at its target, or at the limit nearest to it.
		arrived : Rig.Built(s), Rig.Moving, s -> Bool
		arrived = |rig, m, state| {
			drives = fitted(rig, m).drives
			rig.joints.fold_with_index(
				True,
				|all, j, i| match drives.get(i) {
					Ok(d) => all and d.value == limited(j, number_or(d.value, (j.read)(state)))
					Err(_) => all
				},
			)
		}

		## True when a body is wedged between this part and something else, in the view of the last
		## step.
		is_jammed : Rig.Built(s), Rig.Moving, Ref -> Bool
		is_jammed = |rig, m, r| {
			row = slot(rig, r)
			m.print == rig.print and m.touches.any(|t| t.row == row and t.jammed)
		}

		## `f` for the look and the place of each part, and for each piece of a rope:
		##
		##     show.models_with(w.crane, |models, m, alpha| crane.scenery(m, alpha, models, Models.one))
		scenery : Rig.Built(s), Rig.Moving, F32, a, (a, Look, Phys.Pose -> a) -> a
		scenery = |rig, held, alpha, out, f| {
			m = fitted(rig, held)
			draw_ropes(rig, m, alpha, draw_parts(rig, m, alpha, out, 0, f), 0, f)
		}

		## `scenery` for many copies.
		scenery_all : Rig.Built(s), List(Rig.Moving), F32, a, (a, Look, Phys.Pose -> a) -> a
		scenery_all = |rig, all, alpha, out, f| all.fold(out, |acc, m| rig.scenery(m, alpha, acc, f))

		## One step, for a game without `Rig.phase`. Call it before `Sim.seal`. `dt`: the length of
		## the step in seconds.
		step : Rig.Built(s), Rig.Moving, Sim(b), s, F32 -> (Rig.Moving, Sim(b))
		step = |rig, held, sim0, state, dt| {
			(m0, sim1) = if (held.print == rig.print) (held, sim0) else changed(rig, held, sim0, state)
			({ at, print, keys, drives, last, older, shown, before, tie, bodies, touches }, sim2) = embodied(rig, m0, sim1)
			# The view is one or two steps old. After a lost result it stays where it was.
			age = sim2.now() - sim2.view_step()
			shown2 = if (age == 1) copied(before, last, 0) else if (age == 2) copied(before, older, 0) else copied(before, shown, 0)
			touches2 = looked(rig, shown, shown2, touching(touches, bodies, sim2), sim2, 0)
			drives2 = stopped(rig, drives, touches2, 0)
			drives3 = driven(rig.joints, drives2, state, dt, 0)
			(next, sim3) = moved(rig, at, drives3, last, bodies, older, sim2, 0)
			(touches3, sim4) = looking(rig, last, next, shown2, touches2, sim3, 0)
			({ at, print, keys, drives: drives3, last: next, older: last, shown: shown2, before: shown, tie, bodies, touches: touches3 }, sim4)
		}
	}
}

swapped : (a, b) -> (b, a)
swapped = |(a, b)| (b, a)

nothing : Rig.Moving
nothing = { at: Phys.identity, print: 0, keys: [], drives: [], last: [], older: [], shown: [], before: [], tie: Waits, bodies: [], touches: [] }

no_body : Phys.Body
no_body = Phys.Body.make(0xFFFF_FFFF, 0xFFFF_FFFF)

# ---- the rig as lists

Tree(s) : { rows : List(Rig.Row), links : List(Rig.Link), joints : List(Part.Joint(s)), paths : List(List(Str)), keys : List(Str) }

# `paths`: the names of the owners and of the part. `keys`: the same with the place of each part
# among the parts of its owner that have the same name, so that unnamed parts have a key too.
add : Tree(s), Part(s), [Rig, Row(U64)] -> Tree(s)
add = |t, p, owner| {
	{ name, line, body, look, joint_at, joints, centre, parts: owned } = p.fields()
	me = t.rows.len()
	(outer_path, outer_key, owner_moves) = match owner {
		Rig => ([], "", False)
		Row(o) => (t.paths.get(o) ?? [], t.keys.get(o) ?? "", (t.links.get(o).map_ok(|l| l.moves)) ?? False)
	}
	twins = t.rows.count_if(|row| row.name == name and row.owner == owner)
	moves = owner_moves or joints.any(|j| j.kind != Turn)
	next = {
		rows: t.rows.append({ number: me, key: "", name, line, owner, at: Phys.identity, body, look, moves }),
		links: t.links.append({ owner, joint_at, first: t.joints.len(), count: joints.len(), centre, moves }),
		joints: t.joints.concat(joints),
		paths: t.paths.append(if (name == "") outer_path else outer_path.append(name)),
		keys: t.keys.append("${outer_key}/${name}#${twins.to_str()}"),
	}
	owned.fold(next, |out, inner| add(out, inner, Row(me)))
}

# The key of a joint is that of its part, its kind, and its place among the joints of that kind.
joint_keys : List(Part.Joint(s)), Rig.Link, Str -> List(Str)
joint_keys = |joints, { first, count, .. }, key| {
	mine = joints.sublist({ start: first, len: count })
	mine.map_with_index(
		|j, i| {
			nth = mine.take_first(i).count_if(|k| k.kind == j.kind)
			"${key} ${Str.inspect(j.kind)} ${nth.to_str()}"
		},
	)
}

# A number that differs for rigs with other parts, joints or shapes (FNV-1a of their text).
print_of : Rig.Built(s) -> U64
print_of = |rig| {
	joints = rig.joints.map(|{ kind, axis, limits, speed, crushes, .. }| (kind, axis, limits, speed, crushes))
	bodies = rig.rows.map(|row| row.body)
	[Str.inspect(rig.links), Str.inspect(rig.keys), Str.inspect(joints), Str.inspect(bodies)].fold(
		0xCBF2_9CE4_8422_2325,
		|sum, text| text.to_utf8().fold(sum, |h, byte| h.bitwise_xor(byte.to_u64()).times_wrap(0x100_0000_01B3)),
	)
}

# The number of a part. An unknown name stops the game, and in a constant it is a compile error.
slot : Rig.Built(s), Ref -> U64
slot = |rig, r| match r.row() {
	Row(i) if fits(rig, i, r.path()) => i
	_ => found(rig, r, "")
}

found : Rig.Built(s), Ref, Str -> U64
found = |rig, r, user| {
	path = r.path()
	hits = rig.rows.map(|row| row.number).keep_if(|i| fits(rig, i, path))
	from = if (user == "") "" else "${user}: "
	match hits {
		[i] => i
		[] => crash "${from}no part of the rig has the name ${r.text()}. ${Ref.listed(rig.rows.map(|row| row.name).keep_if(|n| n != ""))}"
		_ => crash "${from}${hits.len().to_str()} parts of the rig have the name ${r.text()}. Say which one with `inner`"
	}
}

# The part has the last name of the path, and its owners have the others, in their order.
fits : Rig.Built(s), U64, List(Str) -> Bool
fits = |rig, i, path| match rig.rows.get(i) {
	Ok({ name, .. }) => path.last() == Ok(name) and holds(rig.paths.get(i) ?? [], path)
	Err(_) => False
}

holds : List(Str), List(Str) -> Bool
holds = |all, path| match (all, path) {
	(_, []) => True
	([.. as outer, name], [.. as rest, wanted]) => holds(outer, if (name == wanted) rest else path)
	_ => False
}

spec_at : Phys.Spec, Phys.Pose -> Phys.Spec
spec_at = |spec, at| { ..spec, at }

# ---- the start, and a rig that changed

at_rest : List(Part.Joint(s)) -> List(Rig.Drive)
at_rest = |joints| joints.map(|j| resting(limited(j, 0)))

resting : F32 -> Rig.Drive
resting = |value| { value, dir: 0, rest: 1000, wait: 0, back: False }

# A rig that has stood with these joints, and is not in the physics world.
still : Rig.Built(s), Phys.Pose, List(Rig.Drive), List(Rig.Touch) -> Rig.Moving
still = |rig, at, drives, touches| {
	poses = poses_of(rig, drives, at)
	{ at, print: rig.print, keys: rig.keys, drives, last: poses, older: poses.map(|p| p), shown: poses.map(|p| p), before: poses.map(|p| p), tie: Waits, bodies: [], touches }
}

poses_of : Rig.Built(s), List(Rig.Drive), Phys.Pose -> List(Phys.Pose)
poses_of = |rig, drives, at| rig.links.fold(List.with_capacity(rig.links.len()), |out, link| out.append(placed_part(rig, link, at, drives, out)))

# The rig of an old save, or one whose constant changed while the game ran. Each joint keeps the
# value of the joint with the same key. A new one starts at `value`.
rematched : Rig.Built(s), Rig.Moving, (Part.Joint(s) -> F32) -> Rig.Moving
rematched = |rig, m, value| {
	drives = rig.joints.map_with_index(
		|j, i| {
			key = rig.keys.get(i) ?? ""
			old = match m.keys.find_first_index(|k| k == key) {
				Ok(at) => m.drives.get(at).map_ok(|d| d.value).ok_or(value(j))
				Err(_) => value(j)
			}
			resting(limited(j, number_or(value(j), old)))
		},
	)
	still(rig, m.at, drives, [])
}

# For a picture or a question before the first step after a change.
fitted : Rig.Built(s), Rig.Moving -> Rig.Moving
fitted = |rig, m| if (m.print == rig.print) m else rematched(rig, m, |_| 0)

# The first step after a change. The old bodies leave this physics world if it is theirs.
changed : Rig.Built(s), Rig.Moving, Sim(b), s -> (Rig.Moving, Sim(b))
changed = |rig, m, sim, state| {
	are_here = m.tie == Has or (m.tie == Saved and sim.resumed())
	(rematched(rig, m, |j| number_or(0, (j.read)(state))), if (are_here) without(sim, m.bodies, 0) else sim)
}

without : Sim(b), List(Phys.Body), U64 -> Sim(b)
without = |sim, bodies, i| match bodies.get(i) {
	Ok(id) => without(if (id == no_body) sim else sim.remove(id), bodies, i + 1)
	Err(_) => sim
}

# ---- the bodies

# The rig with a body for each part. When the world is full, it waits with none.
embodied : Rig.Built(s), Rig.Moving, Sim(b) -> (Rig.Moving, Sim(b))
embodied = |rig, m, sim| match m.tie {
	Has => (m, sim)
	Saved if sim.resumed() => ({ ..m, tie: Has }, sim)
	_ => {
		(sim2, bodies, room) = add_bodies(rig, m.last, sim, List.with_capacity(rig.rows.len()), 0)
		if room {
			({ ..m, tie: Has, bodies, touches: [], older: copied(m.older, m.last, 0) }, sim2)
		} else {
			(m, without(sim2, bodies, 0))
		}
	}
}

add_bodies : Rig.Built(s), List(Phys.Pose), Sim(b), List(Phys.Body), U64 -> (Sim(b), List(Phys.Body), Bool)
add_bodies = |rig, poses, sim, out, i| match rig.rows.get(i) {
	Err(_) => (sim, out, True)
	Ok({ body: NoBody, .. }) => add_bodies(rig, poses, sim, out.append(no_body), i + 1)
	Ok({ body: Body(spec), key, .. }) => {
		(sim2, added) = sim.add(spec_at(spec, poses.get(i) ?? spec.at))
		match added {
			Ok(id) => add_bodies(rig, poses, sim2, out.append(id), i + 1)
			Err(Full) => (sim2, out, False)
			Err(Unsupported(why)) => crash "the physics world cannot hold the part ${key} of a rig: ${why}"
		}
	}
}

# ---- one step

# `from` in the room of `to`. A recursion, because a loop can copy the list that it carries.
copied : List(Phys.Pose), List(Phys.Pose), U64 -> List(Phys.Pose)
copied = |to, from, i| match from.get(i) {
	Ok(p) => copied(to.set(i, p) ?? [], from, i + 1)
	Err(_) => to
}

# The joints to what the state asks.
driven : List(Part.Joint(s)), List(Rig.Drive), s, F32, U64 -> List(Rig.Drive)
driven = |joints, drives, state, dt, i| match joints.get(i) {
	Err(_) => drives
	Ok(j) => {
		d = drives.get(i) ?? resting(0)
		driven(joints, drives.set(i, driven_one(j, d, (j.read)(state), dt)) ?? [], state, dt, i + 1)
	}
}

# A target that is not a number leaves the joint where it is.
driven_one : Part.Joint(s), Rig.Drive, F32, F32 -> Rig.Drive
driven_one = |j, d, target, dt| {
	goal = limited(j, number_or(d.value, target))
	stride = j.speed * dt
	if j.speed == 0 {
		{ ..d, value: goal }
	} else if d.wait > 0 {
		{ ..d, value: if (d.back) limited(j, d.value - d.dir * stride) else d.value, wait: d.wait - 1, back: False }
	} else {
		way = way_to(j, d.value, goal)
		if way == 0 {
			{ ..d, value: goal, rest: d.rest.plus_saturated(1) }
		} else {
			dir = if (way > 0) 1 else -1
			{ ..d, value: if (way.abs() <= stride) goal else d.value + dir * stride, dir, rest: 0 }
		}
	}
}

number_or : F32, F32 -> F32
number_or = |other, x| if (x.is_finite()) x else other

# `x` inside the limits.
limited : Part.Joint(s), F32 -> F32
limited = |j, x| match j.limits {
	Within({ lo, hi }) => x.max(lo).min(hi)
	Free => x
}

# The way from one value to another: the short way round for a hinge with no limits.
way_to : Part.Joint(s), F32, F32 -> F32
way_to = |j, from, to| {
	way = to - from
	if j.kind == Hinge and j.limits == Free {
		turns = way / tau
		way - tau * (turns + (if (turns < 0) -0.5 else 0.5)).to_i64_wrap().to_f32()
	} else {
		way
	}
}

tau : F32
tau = 6.2831855

# The poses of this step into `out`, and a drive for each body whose part moves. `out` has the
# owner of a part before the part. A part that stands still gets no drive, so what lies on it
# can sleep.
moved : Rig.Built(s), Phys.Pose, List(Rig.Drive), List(Phys.Pose), List(Phys.Body), List(Phys.Pose), Sim(b), U64 -> (List(Phys.Pose), Sim(b))
moved = |rig, at, drives, last, bodies, out, sim, i| match rig.links.get(i) {
	Err(_) => (out, sim)
	Ok(link) => {
		was = last.get(i) ?? at
		now = if (link.moves) placed_part(rig, link, at, drives, out) else was
		id = bodies.get(i) ?? no_body
		sim2 = if (now == was or id == no_body) sim else sim.drive(id, Place(now))
		moved(rig, at, drives, last, bodies, out.set(i, now) ?? [], sim2, i + 1)
	}
}

# `owner * on * joints * centre`, with the pose of the owner in `poses`.
placed_part : Rig.Built(s), Rig.Link, Phys.Pose, List(Rig.Drive), List(Phys.Pose) -> Phys.Pose
placed_part = |rig, { owner, joint_at, first, count, centre, .. }, at, drives, poses| {
	outer = Pose.of_flat(
		match owner {
			Rig => at
			Row(o) => poses.get(o) ?? at
		},
	)
	joint = joints_from(rig, drives, first, first + count, { pos: Vec3.add(outer.pos, Quat.rotate(joint_at, outer.rot)), rot: outer.rot })
	# The length of the rotation would drift along a chain of many parts.
	rot = if (count == 0) joint.rot else Quat.normalize(joint.rot)
	Pose.flat({ pos: Vec3.add(joint.pos, Quat.rotate(centre, rot)), rot })
}

joints_from : Rig.Built(s), List(Rig.Drive), U64, U64, Pose.Pose -> Pose.Pose
joints_from = |rig, drives, i, end, { pos, rot }| if i == end {
	{ pos, rot }
} else {
	match (rig.joints.get(i), drives.get(i)) {
		(Ok({ kind: Slide, axis, .. }), Ok({ value, .. })) => joints_from(rig, drives, i + 1, end, { pos: Vec3.add(pos, Quat.rotate(along(axis, value), rot)), rot })
		(Ok({ axis, .. }), Ok({ value, .. })) => {
			q = along(axis, Math.sin(value / 2))
			joints_from(rig, drives, i + 1, end, { pos, rot: Quat.mul(rot, { x: q.x, y: q.y, z: q.z, w: Math.cos(value / 2) }) })
		}
		_ => { pos, rot }
	}
}

along : [X, Y, Z], F32 -> Vec3.Vec3
along = |axis, size| match axis {
	X => { x: size, y: 0, z: 0 }
	Y => { x: 0, y: size, z: 0 }
	Z => { x: 0, y: 0, z: size }
}

step_each : Rig.Built(s), List(Rig.Moving), Sim(b), List(s), F32, U64 -> (Sim(b), List(Rig.Moving))
step_each = |rig, all, sim, targets, dt, i| match targets.get(i) {
	Err(_) => (sim, all)
	# The copy leaves the list while it changes, because a list in a list that both hold is copied.
	Ok(target) => match all.replace(i, nothing) {
		Err(_) => (sim, all)
		Ok({ list, prev }) => {
			(m, sim2) = rig.step(prev, sim, target, dt)
			step_each(rig, list.set(i, m) ?? [], sim2, targets, dt, i + 1)
		}
	}
}

# ---- bodies in the way

# A body counts as wedged when a part or a thing behind it is deeper in it than `least_depth`
# metres and `share` of the way that the part went there in the step. A row of 5 crates that a part
# pushes at 1, 2 and 4 m/s is 0.007, 0.012 and 0.043 deep in the part.
least_depth : F32
least_depth = 0.01

share : F32
share = 0.6

# After a stop, a joint goes back for at most `most_back` steps, and waits `wait_steps` in all.
wait_steps : U32
wait_steps = 30

most_back : U32
most_back = 8

# The bodies that touch parts, from the events of the view.
touching : List(Rig.Touch), List(Phys.Body), Sim(b) -> List(Rig.Touch)
touching = |touches, bodies, sim| sim.fold_events(
	touches,
	|l, ev| match ev {
		Begin({ a, b }) => begun(begun(l, bodies, a, b, sim), bodies, b, a, sim)
		End({ a, b }) => ended(ended(l, bodies, a, b), bodies, b, a)
		_ => l
	},
)

# Parts of one rig may overlap, so a touch between two of them is not kept.
begun : List(Rig.Touch), List(Phys.Body), Phys.Body, Phys.Body, Sim(b) -> List(Rig.Touch)
begun = |l, bodies, part, other, sim| match bodies.find_first_index(|id| id == part) {
	Ok(row) => if bodies.contains(other) {
		l
	} else {
		{ x, y, z, .. } = sim.pose(other) ?? Phys.identity
		l.append({ row, slot: other.slot(), gen: other.gen(), x, y, z, ask: no_ask, jammed: False })
	}
	Err(_) => l
}

ended : List(Rig.Touch), List(Phys.Body), Phys.Body, Phys.Body -> List(Rig.Touch)
ended = |l, bodies, part, other| match bodies.find_first_index(|id| id == part) {
	Ok(row) => match l.find_first_index(|t| t.row == row and t.slot == other.slot() and t.gen == other.gen()) {
		Ok(i) => l.drop_at(i)
		Err(_) => l
	}
	Err(_) => l
}

# Stop the joints that push a body which cannot move away.
stopped : Rig.Built(s), List(Rig.Drive), List(Rig.Touch), U64 -> List(Rig.Drive)
stopped = |rig, drives, touches, i| match touches.get(i) {
	Err(_) => drives
	Ok(t) => stopped(rig, if (t.jammed) stop_chain(rig, drives, Row(t.row)) else drives, touches, i + 1)
}

# Which of the touching bodies are wedged, in the view of this step.
looked : Rig.Built(s), List(Phys.Pose), List(Phys.Pose), List(Rig.Touch), Sim(b), U64 -> List(Rig.Touch)
looked = |rig, before, shown, touches, sim, i| match touches.get(i) {
	Err(_) => touches
	Ok(t) => {
		answer = if (t.ask == no_ask) Gone else sim.answer(t.ask)
		jammed = match (rig.rows.get(t.row), before.get(t.row), shown.get(t.row), sim.shape(body_of(t)), sim.pose(body_of(t))) {
			(Ok({ body: Body({ shape, .. }), .. }), Ok(was), Ok(at), Ok(other), Ok(spot)) =>
				if can_move(sim, t, spot) {
					most = least_depth + share * way_at(was, at, spot)
					behind = match answer {
						Ready(Hit({ x, y, z, .. })) => Jam.inside(other, spot, { x, y, z }) > most
						Pending => t.jammed
						_ => False
					}
					behind or Jam.depth(shape, at, other, spot) > most
				} else {
					False
				}
			_ => False
		}
		looked(rig, before, shown, touches.set(i, { ..t, jammed, ask: if (answer == Pending) t.ask else no_ask }) ?? [], sim, i + 1)
	}
}

# A ray from each body that a part pushes in this step, away from the part. It finds the wall or
# floor that the body is pressed into, of any shape. The world does not take more than its
# `asks_cap` in a step, so one rig sends `most_rays`, for other touches in each step.
looking : Rig.Built(s), List(Phys.Pose), List(Phys.Pose), List(Phys.Pose), List(Rig.Touch), Sim(b), U64 -> (List(Rig.Touch), Sim(b))
looking = |rig, last, next, shown, touches, sim, n| if n == most_rays or n >= touches.len() {
	(touches, sim)
} else {
	i = (sim.now() * most_rays + n) % touches.len()
	(touches2, sim2) = match touches.get(i) {
		Ok(t) => match (rig.rows.get(t.row), shown.get(t.row), sim.pose(body_of(t))) {
			(Ok({ body: Body({ shape, mask, .. }), .. }), Ok(at), Ok(spot)) =>
				if t.ask == no_ask and last.get(t.row) != next.get(t.row) and can_move(sim, t, spot) {
					way = Jam.away(shape, at, spot)
					(asked, got) = sim.ask({ what: Ray({ dx: way.x, dy: way.y, dz: way.z, len: far }), from: spot, mask, at: Now })
					(touches.set(i, { ..t, ask: got ?? no_ask }) ?? [], asked)
				} else {
					(touches, sim)
				}
			_ => (touches, sim)
		}
		Err(_) => (touches, sim)
	}
	looking(rig, last, next, shown, touches2, sim2, n + 1)
}

most_rays : U64
most_rays = 8

# The length of a ray. It only has to leave the body.
far : F32
far = 100

no_ask : U32
no_ask = 0xFFFF_FFFF

body_of : Rig.Touch -> Phys.Body
body_of = |t| Phys.Body.make(t.slot, t.gen)

# A part goes through walls. The physics world does not tell the kind of a body, but a wall stays
# where it was when the touch began, and it does not stand on ground. A prop does move when a part
# pushes it. A character may not: it stands on the ground when a lift comes down on it.
can_move : Sim(b), Rig.Touch, Phys.Pose -> Bool
can_move = |sim, t, spot| spot.x != t.x or spot.y != t.y or spot.z != t.z or sim.grounded(body_of(t)) == Ok(True)

# How far the point of the part that is at `spot` went from the pose `was` to the pose `at`.
way_at : Phys.Pose, Phys.Pose, Phys.Pose -> F32
way_at = |was, at, spot| {
	fixed = Pose.relative(Pose.of_flat(at), Pose.of_flat(spot))
	earlier = Pose.compose(Pose.of_flat(was), fixed)
	Vec3.length(Vec3.sub({ x: spot.x, y: spot.y, z: spot.z }, earlier.pos))
}

# The joints from the part to the root, those that moved lately.
stop_chain : Rig.Built(s), List(Rig.Drive), [Rig, Row(U64)] -> List(Rig.Drive)
stop_chain = |rig, drives, from| match from {
	Rig => drives
	Row(i) => match rig.links.get(i) {
		Ok({ owner, first, count, .. }) => stop_chain(rig, stop_joints(rig, drives, first, first + count), owner)
		Err(_) => drives
	}
}

stop_joints : Rig.Built(s), List(Rig.Drive), U64, U64 -> List(Rig.Drive)
stop_joints = |rig, drives, i, end| if i == end {
	drives
} else {
	drives2 = match (rig.joints.get(i), drives.get(i)) {
		(Ok({ crushes: False, .. }), Ok(d)) => drives.set(i, stop_one(d)) ?? []
		_ => drives
	}
	stop_joints(rig, drives2, i + 1, end)
}

stop_one : Rig.Drive -> Rig.Drive
stop_one = |d| if d.wait == 0 {
	if (d.rest < most_back) { ..d, wait: wait_steps, back: True } else d
} else if d.wait > wait_steps - most_back {
	{ ..d, back: True }
} else {
	d
}

# ---- the picture

drawn_at : Rig.Moving, U64, F32 -> Phys.Pose
drawn_at = |m, i, alpha| {
	now = m.shown.get(i) ?? m.at
	between(m.before.get(i) ?? now, now, alpha)
}

# As `Store.fold_drawn3`, so that a player who stands on a part does not slide on it.
between : Phys.Pose, Phys.Pose, F32 -> Phys.Pose
between = |a, b, t| if a == b {
	b
} else {
	(p, q) = (Pose.of_flat(a), Pose.of_flat(b))
	k = if (Quat.dot(p.rot, q.rot) < 0) -1 else 1
	mix = |x, y| x + (k * y - x) * t
	rot = Quat.normalize({ x: mix(p.rot.x, q.rot.x), y: mix(p.rot.y, q.rot.y), z: mix(p.rot.z, q.rot.z), w: mix(p.rot.w, q.rot.w) })
	Pose.flat({ pos: Vec3.lerp(p.pos, q.pos, t), rot })
}

draw_parts : Rig.Built(s), Rig.Moving, F32, a, U64, (a, Look, Phys.Pose -> a) -> a
draw_parts = |rig, m, alpha, out, i, f| match rig.rows.get(i) {
	Ok({ look: Show(look), .. }) => draw_parts(rig, m, alpha, f(out, look, drawn_at(m, i, alpha)), i + 1, f)
	Ok(_) => draw_parts(rig, m, alpha, out, i + 1, f)
	Err(_) => out
}

draw_ropes : Rig.Built(s), Rig.Moving, F32, a, U64, (a, Look, Phys.Pose -> a) -> a
draw_ropes = |rig, m, alpha, out, i, f| match rig.ropes.get(i) {
	Ok(rope) => {
		(from, to) = (Pose.of_flat(drawn_at(m, rope.a, alpha)).pos, Pose.of_flat(drawn_at(m, rope.b, alpha)).pos)
		draw_ropes(rig, m, alpha, Rope.pieces(rope, from, to, out, f), i + 1, f)
	}
	Err(_) => out
}

# ---- a save

# What a save holds of a `Rig.Moving`. `bodies`: slot and generation in turn.
Kept := { at : Phys.Pose, print : U64, keys : List(Str), drives : List(Rig.Drive), last : List(Phys.Pose), older : List(Phys.Pose), shown : List(Phys.Pose), before : List(Phys.Pose), bodies : List(U32), touches : List(Rig.Touch) }.{
	encoder_for : _
	parser_for : _
}

kept_of : Rig.Moving -> Kept
kept_of = |{ at, print, keys, drives, last, older, shown, before, tie, bodies, touches }| {
	handles = if (tie == Waits) [] else bodies.fold([], |l, id| l.append(id.slot()).append(id.gen()))
	{ at, print, keys, drives, last, older, shown, before, bodies: handles, touches }
}

# The handles count only in a `Sim` that resumed from the same save.
of_kept : Kept -> Rig.Moving
of_kept = |{ at, print, keys, drives, last, older, shown, before, bodies, touches }| {
	at,
	print,
	keys,
	drives,
	last,
	older,
	shown,
	before,
	tie: if (bodies.is_empty()) Waits else Saved,
	bodies: bodies.chunks_of(2).map(|pair| Phys.Body.make(pair.get(0) ?? 0xFFFF_FFFF, pair.get(1) ?? 0xFFFF_FFFF)),
	touches,
}

# ------------------------------------------------------------ tests

State : { slew : F32, arm : { luff : F32, reach : F32 } }

slew : Game.Lens(State, F32, b, c)
slew = |s, b, f| {
	(a, c) = f(s.slew, b)
	({ ..s, slew: a }, c)
}

luff : Game.Lens(State, F32, b, c)
luff = |s, b, f| {
	(a, c) = f(s.arm.luff, b)
	({ ..s, arm: { ..s.arm, luff: a } }, c)
}

reach : Game.Lens(State, F32, b, c)
reach = |s, b, f| {
	(a, c) = f(s.arm.reach, b)
	({ ..s, arm: { ..s.arm, reach: a } }, c)
}

mast : Ref
mast = Ref.of("mast")

boom : Ref
boom = Ref.of("boom")

trolley : Ref
trolley = Ref.of("trolley")

# The crane of the README, with a boom that `boom_owner` holds.
crane_of : [Mast, Base] -> Rig.Built(State)
crane_of = |boom_owner| {
	arm = Part.box(0.2, 0.2, 4).on(0, 3, 0).hinge(X, luff).limits(-1.2, 0.1).speed(0.5).centre(0, 0, 4).named(boom).parts([
		Part.box(0.3, 0.1, 0.3).on(0, -0.3, -4).slide(Z, reach).limits(0.5, 7.5).named(trolley),
	])
	post = Part.box(0.3, 3, 0.3).on(0, 0.3, 0).hinge(Y, slew).speed(1).centre(0, 3, 0).named(mast)
	base = Part.box(2, 0.3, 2)
	Rig.new({}).parts([
		match boom_owner {
			Mast => base.parts([post.parts([arm])])
			Base => base.parts([arm, post])
		},
	]).ropes([Rope.between(trolley, mast, 9)]).build()
}

crane : Rig.Built(State)
crane = crane_of(Mast)

near : Phys.Pose, (F32, F32, F32) -> Bool
near = |at, (x, y, z)| (at.x - x).abs() < 0.001 and (at.y - y).abs() < 0.001 and (at.z - z).abs() < 0.001

quarter : F32
quarter = 1.5707964

start_state : State
start_state = { slew: 0, arm: { luff: 0, reach: 2 } }

# The pose of a part when the rig stands at (10, 0, 0) with these joints.
stands : State, Ref -> Phys.Pose
stands = |state, r| crane.pose(crane.start({ ..Phys.identity, x: 10 }, state), r)

# owner * on * joint * centre, by hand: the mast stands on the base, the boom goes to +z from its
# top, and a quarter turn of the mast about y takes +z to +x.
expect near(stands(start_state, mast), (10, 3.3, 0)) and near(stands(start_state, boom), (10, 6.3, 4)) and near(stands(start_state, trolley), (10, 6, 2))
expect near(stands({ ..start_state, slew: quarter }, boom), (14, 6.3, 0)) and near(stands({ ..start_state, slew: quarter }, trolley), (12, 6, 0))

# Luffing by -1 turns the boom up about x. The trolley stays on it.
expect {
	at = stands({ ..start_state, arm: { luff: -1, reach: 2 } }, boom)
	near(at, (10, 6.3 + 4 * 0.841471, 4 * 0.5403023)) and (at.qx + 0.47942555).abs() < 0.001
}

# Values past the limits start at the limits, and a value that is no number at 0.
expect {
	m = crane.start(Phys.identity, { slew: 0.0 / 0.0, arm: { luff: 9, reach: -3 } })
	crane.reached(m, start_state) == { slew: 0, arm: { luff: 0.1, reach: 0.5 } }
}

# The rows: owners before owned, names as keys, and the unnamed base by its place.
expect crane.rows().map(|row| (row.key, row.owner, row.moves)) == [("/#0", Rig, False), ("mast", Row(0), True), ("boom", Row(1), True), ("trolley", Row(2), True)]
expect crane.rows().map(
	|row| match row.body {
		Body(spec) => (spec.kind, spec.report)
		NoBody => (Dynamic, False)
	},
) == [(Static, False), (Kinematic, True), (Kinematic, True), (Kinematic, True)]
expect crane.keys == ["mast Hinge 0", "boom Hinge 0", "trolley Slide 0"]

# Names: a path, an owner that it leaves out, and a number that `known` found.
expect crane.known(trolley).row() == Row(3) and crane.known(mast.inner(trolley)).row() == Row(3) and slot(crane, boom.found(0)) == 2

# Joints act in the order of the source, and a turn between them turns the next one: a sail of a
# windmill.
expect {
	sail = |angle| Rig.new({}).parts([Part.box(0.1, 1, 0.1).hinge(Z, slew).turn(Z, angle).centre(0, 2, 0).named(boom)]).build()
	at = |rig, value| rig.pose(rig.start(Phys.identity, { ..start_state, slew: value }), boom)
	near(at(sail(0), 0), (0, 2, 0)) and near(at(sail(quarter), 0), (-2, 0, 0)) and near(at(sail(quarter), quarter), (0, -2, 0))
}
expect {
	# A quarter turn about y, then a twelfth about the new x: +z is now half up and to +x.
	both = Rig.new({}).parts([Part.box(1, 1, 1).slide(X, reach).hinge(Y, slew).turn(X, -0.5235988).slide(Z, reach).named(boom)]).build()
	near(both.pose(both.start(Phys.identity, { slew: quarter, arm: { luff: 0, reach: 2 } }), boom), (3.7320508, 1, 0))
}

# A second `on` and a second `centre` move the part further.
expect {
	rig : Rig.Built(State)
	rig = Rig.new({}).parts([Part.ball(1).on(1, 0, 0).on(2, 1, 0).centre(0, 0, 1).centre(0, 0, 1).named(boom)]).build()
	near(rig.pose(rig.start(Phys.identity, start_state), boom), (3, 1, 2))
}

# A part with no joint moves with its owner, and a fixed turn alone moves nothing. Two parts with
# one name have the keys of their places.
expect {
	lamp = Ref.of("lamp")
	rig = Rig.new({}).parts([
		Part.ball(1).turn(X, 1).named(mast),
		Part.ball(1).hinge(Y, slew).named(boom).parts([Part.ball(1).named(lamp), Part.ball(1).named(lamp)]),
	]).build()
	rig.rows().map(|row| (row.key, row.moves)) == [("mast", False), ("boom", True), ("/boom#0/lamp#0", True), ("/boom#0/lamp#1", True)]
}

hinge_joint : F32, [Free, Within({ lo : F32, hi : F32 })] -> Part.Joint(F32)
hinge_joint = |speed, limits| { kind: Hinge, axis: X, read: |s| s, write: |_, x| x, limits, speed, crushes: False }

alike : List(F32), List(F32) -> Bool
alike = |a, b| a.len() == b.len() and a.map_with_index(|x, i| (x - (b.get(i) ?? 1000)).abs() < 0.00001).all(|ok| ok)

values : Part.Joint(F32), F32, List(F32) -> List(F32)
values = |j, from, targets| targets.fold(([], resting(from)), |(l, d), target| {
	d2 = driven_one(j, d, target, 0.5)
	(l.append(d2.value), d2)
}).0

# 1 rad/s and steps of half a second: the last step is shorter, and the joint ends at its target.
expect alike(values(hinge_joint(1, Within({ lo: -9, hi: 9 })), 0, [1.2, 1.2, 1.2, 1.2, -1]), [0.5, 1, 1.2, 1.2, 0.7])

# Limits, a target that is no number, and a joint with no speed.
expect alike(values(hinge_joint(1, Within({ lo: 0, hi: 0.7 })), 0, [5, 5, 0.0 / 0.0, -5, -5]), [0.5, 0.7, 0.7, 0.2, 0])
expect values(hinge_joint(0, Free), 0, [5, 1.0 / 0.0, -5]) == [5, 5, -5]

# A free hinge turns the short way: from 3 to -3 is 0.28 up. A hinge with limits does not.
expect match values(hinge_joint(1, Free), 3, [-3, -3]) {
	[first, second] => first == -3 and second == -3
	_ => False
}
expect values(hinge_joint(1, Within({ lo: -3, hi: 3 })), 3, [-3]) == [2.5]
expect match values(hinge_joint(1, Free), 0, [100]) {
	# 100 is 16 turns less 0.53.
	[value] => value == -0.5
	_ => False
}

# After a stop: back for the steps in which the body is wedged, then still, then on.
expect {
	j = hinge_joint(1, Within({ lo: 0, hi: 9 }))
	step = |d| driven_one(j, d, 9, 0.1)
	near_value = |d, x| (d.value - x).abs() < 0.001
	going = step(step(resting(1)))
	back = step(stop_one(step(stop_one(going))))
	waits = List.repeat({}, 28).fold(back, |d, _| step(d))
	near_value(going, 1.2) and near_value(back, 1) and back.wait == 28 and near_value(waits, 1) and waits.wait == 0 and near_value(step(waits), 1.1)
		# Wedged for good, it goes back for eight steps only.
		and near_value(List.repeat({}, 20).fold(going, |d, _| step(stop_one(d))), 0.4)
		# A joint that has stood for eight steps is not the one that pushes.
		and stop_one({ ..going, rest: 8 }).wait == 0 and stop_one({ ..going, rest: 7 }).wait == 30
}

# The parts of a chain stop: the trolley and what it hangs on, and nothing below it.
expect {
	moving = [1, 1, 1].map(|dir| { ..resting(0), rest: 0, dir })
	waits = |row| stop_chain(crane, moving, Row(row)).map(|d| d.wait)
	waits(3) == [30, 30, 30] and waits(1) == [30, 0, 0] and waits(0) == [0, 0, 0]
}

# A rig that changed keeps the values by name: a new owner of the boom, other limits, and a part
# more. A joint that is new starts at the state.
expect {
	m = crane.start({ ..Phys.identity, x: 4 }, { slew: 0.5, arm: { luff: -1, reach: 6 } })
	other = crane_of(Base)
	other.print != crane.print and near(other.pose(m, mast), (4, 3.3, 0)) and other.reached(m, start_state) == { slew: 0.5, arm: { luff: -1, reach: 6 } }
}
expect {
	short : Rig.Built(State)
	short = Rig.new({}).parts([Part.box(1, 1, 1).slide(Y, luff).limits(0, 1).slide(Z, reach).limits(0, 3).named(trolley), Part.box(1, 1, 1).hinge(Y, slew).named(Ref.of("door"))]).build()
	m = crane.start(Phys.identity, { slew: 0.5, arm: { luff: -1, reach: 6 } })
	fresh = rematched(short, m, |j| (j.read)({ slew: 0.25, arm: { luff: 0.75, reach: 1 } }))
	# The first slide of the trolley has the value of its slide before, at the new limit. Its
	# second slide and the door are new.
	fresh.drives.map(|d| d.value) == [1, 1, 0.25] and fresh.last.len() == 2 and fresh.tie == Waits
}

# The same rig made twice has one print. Each change of a shape or a joint gives another.
expect {
	of = |p| Rig.new({}).parts([p]).build().print
	door = Part.box(1, 2, 0.1).hinge(Y, slew).limits(0, 1)
	prints = [of(door), of(Part.box(1, 2, 0.2).hinge(Y, slew).limits(0, 1)), of(door.on(1, 0, 0)), of(door.speed(1)), of(door.named(boom)), of(Part.box(1, 2, 0.1).hinge(X, slew).limits(0, 1))]
	of(door) == of(door) and prints.map_with_index(|p, i| prints.count_if(|q| q == p) == 1 and i < 6).all(|ok| ok)
}

# The picture: a part between two steps on the short way round, and the rope after the parts.
expect {
	m = crane.start(Phys.identity, start_state)
	turned = crane.start(Phys.identity, { ..start_state, slew: quarter })
	half = crane.drawn({ ..turned, before: m.shown }, 0.5, mast)
	looks = crane.scenery(m, 1, [], |l, look, at| l.append((look, at)))
	(half.qy - 0.38268343).abs() < 0.001 and looks.len() == 4 + 8 and near((looks.get(3) ?? (Look.ball(1, 0), Phys.identity)).1, (0, 6, 2))
		and crane.scenery_all([m, m], 1, 0, |n, _, _| n + 1) == 24
}

# From 3 to -3 radians, half of the way is at pi and not at 0.
expect {
	turned = |angle| crane.start(Phys.identity, { ..start_state, slew: angle })
	half = crane.drawn({ ..turned(-3), before: turned(3).shown }, 0.5, mast)
	(half.qy.abs() - 1).abs() < 0.001 and half.qw.abs() < 0.001
}

# A save holds the numbers. The handles in it wait for a world that resumed.
expect {
	m = { ..crane.start({ ..Phys.identity, y: 2 }, start_state), tie: Has, bodies: [Phys.Body.make(3, 1), no_body], touches: [{ row: 1, slot: 9, gen: 2, x: 1, y: 2, z: 3, ask: 7, jammed: True }] }
	back : Try(Rig.Moving, [InvalidJson(Str)])
	back = Json.parse(Json.to_str_try(m) ?? crash "the rig cannot be saved")
	match back {
		Ok(b) => b.tie == Saved and b.bodies == m.bodies and b.last == m.last and b.touches == m.touches and b.at == m.at and b.print == m.print and b.drives.map(|d| d.value) == [0, 0, 2] and b.keys == m.keys
		Err(_) => False
	}
}

# A quarter turn moves a point 2 m from the axis by 2.83 m, and a point on the axis not at all.
expect {
	turned = { ..Phys.identity, qy: 0.70710677, qw: 0.70710677 }
	(way_at(Phys.identity, turned, { ..Phys.identity, x: 2 }) - 2.828427).abs() < 0.0001 and way_at(Phys.identity, turned, { ..Phys.identity, y: 2 }) == 0
}
