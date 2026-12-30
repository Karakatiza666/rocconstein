import core.Editor
import math.Pose
import math.Quat
import math.Vec3
import rocl.Doc
import Shown
import Spot

## The world between two runs of roc. The rows belong to an older text. The numbers of the new text
## say where the items are now, so a thing moves at once in a drag, at an undo and when the author
## types a number, also while the text has an error.
Follow :: [].{

	## For each item of the old text its number in the new one.
	pairs : Doc, Doc -> List([Now(U64), Gone])
	pairs = |old, new| {
		e = Editor.change(Doc.text(old), Doc.text(new))
		before = Doc.items(old)
		after = Doc.items(new)
		removed_end = e.at + e.removed.count_utf8_bytes()
		is_same = |i| i.at + i.piece.size <= e.at
		code = |i| i.at + i.piece.head
		is_moved = |i| code(i) >= removed_end
		front = before.count_if(is_same)
		touched = before.count_if(|i| !is_same(i) and !is_moved(i))
		# Items that no edit touched are at the end of the new text, each at its place.
		back = before.len() - front - touched
		first_back = after.len() - U64.min(back, after.len())
		in_middle = first_back - U64.min(front, first_back)
		before.map_with_index(
			|item, i|
				if i < front {
					Now(i)
				} else if i >= front + touched {
					n = first_back + (i - front - touched)
					at = code(item) - removed_end + e.at + e.added.count_utf8_bytes()
					if (after.get(n).map_ok(code) == Ok(at)) Now(n) else Gone
				} else if touched == in_middle or (i == front and code(item) < e.at) {
					if (i < after.len()) Now(i) else Gone
				} else {
					Gone
				},
		)
	}

	## The things at the places that the new text gives them.
	moved : { doc : Doc, shown : List(Shown) }, Doc -> List(Shown)
	moved = |old, new| {
		motions = motions_of(old.doc, new)
		if motions.is_empty() {
			old.shown
		} else {
			old.shown.fold(
				List.with_capacity(old.shown.len()),
				|out, s| {
					owners = match s.owner {
						Level => (Pose.identity, Pose.identity)
						Row(i) => (pose_of(old.shown, i), pose_of(out, i))
					}
					found = motions.find_first(|m| m.line == s.line)
					# A row of Roc code has the line of its owner, and moves with it.
					is_own = match s.owner {
						Row(i) => old.shown.get(i).map_ok(|o| o.line) != Ok(s.line)
						Level => True
					}
					match found {
						Ok(m) if is_own => out.append({ ..s, at: Pose.flat(Pose.compose(owners.1, move(Pose.relative(owners.0, Pose.of_flat(s.at)), m))) })
						_ => if (owners.0 == owners.1) out.append(s) else out.append({ ..s, at: Pose.flat(Pose.compose(owners.1, Pose.relative(owners.0, Pose.of_flat(s.at)))) })
					}
				},
			)
		}
	}
}

# What the new numbers of an item do to its pose in the space of its owner.
Motion : { line : U64, shift : Vec3.Vec3, turn : [Same, By({ about : Vec3.Vec3, angle : F32, around : [Point(Vec3.Vec3), Item] })] }

pose_of : List(Shown), U64 -> Pose.Pose
pose_of = |list, i| list.get(i).map_ok(|s| Pose.of_flat(s.at)) ?? Pose.identity

move : Pose.Pose, Motion -> Pose.Pose
move = |{ pos, rot }, m| {
	place = Vec3.add(pos, m.shift)
	match m.turn {
		Same => { pos: place, rot }
		By({ about, angle, around }) => {
			q = Quat.from_axis_angle(about, angle)
			pivot = match around {
				Point(p) => p
				Item => place
			}
			{ pos: Vec3.add(pivot, Quat.rotate(Vec3.sub(place, pivot), q)), rot: Quat.mul(q, rot) }
		}
	}
}

motions_of : Doc, Doc -> List(Motion)
motions_of = |old, new| {
	e = Editor.change(Doc.text(old), Doc.text(new))
	removed_end = e.at + e.removed.count_utf8_bytes()
	olds = Doc.items(old)
	Follow.pairs(old, new).fold_with_index(
		[],
		|out, pair, i|
			match (pair, olds.get(i)) {
				(Now(n), Ok(item)) if item.at + item.piece.size > e.at and item.at < removed_end =>
					match motion(item.line, Spot.read(old, i), Spot.read(new, n)) {
						Ok(m) => out.append(m)
						Err(NoMotion) => out
					}
				_ => out
			},
	)
}

motion : U64, Spot, Spot -> Try(Motion, [NoMotion])
motion = |line, old, new| {
	step = |a, b|
		match (a.value, b.value) {
			(Number(x), Number(y)) => (y - x).to_f32_wrap()
			_ => 0
		}
	shift = match (old.place, new.place) {
		(Place(a), Place(b)) => { x: step(a.x, b.x), y: step(a.y, b.y), z: step(a.z, b.z) }
		_ => Vec3.zero
	}
	turn = match (old.turn, new.turn) {
		(Turn(a), Turn(b)) if a.axis == b.axis and step(a.angle, b.angle) != 0 =>
			match b.about {
				About(about) => By({ about, angle: step(a.angle, b.angle), around: middle(new) })
				Unknown => Same
			}
		_ => Same
	}
	if (shift == Vec3.zero and turn == Same) Err(NoMotion) else Ok({ line, shift, turn })
}

middle : Spot -> [Point(Vec3.Vec3), Item]
middle = |spot|
	match (spot.turn, spot.place) {
		(Turn({ around: Place, .. }), Place(p)) =>
			match (p.x.value, p.y.value, p.z.value) {
				(Number(x), Number(y), Number(z)) => Point({ x: x.to_f32_wrap(), y: y.to_f32_wrap(), z: z.to_f32_wrap() })
				_ => Item
			}
		_ => Item
	}

level : List(Str) -> Doc
level = |lines| Doc.read("y : Level({})\ny = Level.new({})\n${Str.join_with(lines.map(|l| "\t${l}\n"), "")}")

walls : List(Str)
walls = ["Thing.wall(1, 1, 1).at(1, 0, 0)", "b = Thing.wall(1, 1, 1).at(2, 0, 0)", "\tc = Thing.wall(1, 1, 1).at(0, 3, 0)", "Thing.wall(1, 1, 1).at(4, 0, 0)"]

replace : List(Str), U64, List(Str) -> List(Str)
replace = |lines, i, new| lines.take_first(i).concat(new).concat(lines.drop_first(i + 1))

# The items are numbered 0 annotation, 1 definition, 2 and on the lines.
expect Follow.pairs(level(walls), level(walls)) == [Now(0), Now(1), Now(2), Now(3), Now(4), Now(5)]
expect Follow.pairs(level(walls), level(replace(walls, 1, ["b = Thing.wall(1, 1, 1).at(2, 9, 0)"]))) == [Now(0), Now(1), Now(2), Now(3), Now(4), Now(5)]
# A new item after the first one, and one that goes.
expect Follow.pairs(level(walls), level(replace(walls, 0, ["Thing.wall(1, 1, 1).at(1, 0, 0)", "new = Thing.new({})"]))) == [Now(0), Now(1), Now(2), Now(4), Now(5), Now(6)]
expect Follow.pairs(level(walls), level(replace(walls, 2, []))).drop_first(4) == [Gone, Now(4)]
# A bracket that is not closed eats the lines below. No item is taken for another one.
expect {
	broken = Follow.pairs(level(walls), level(replace(walls, 1, ["b = Thing.wall(1, 1, 1).at((2, 0, 0)"])))
	broken.take_first(4) == [Now(0), Now(1), Now(2), Now(3)] and broken.drop_first(4).all(|p| p == Gone or p == Now(4) or p == Now(5))
}

# Rows as the level `walls` has them: `c` is on `b`, and a part of Roc code is on `c`.
base : { doc : Doc, shown : List(Shown) }
base = {
	row = |number, owner, line, x, y| { number, owner, line, at: { x, y, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }, drawn: Nothing, shape: Ball(1), label: "" }
	{ doc: level(walls), shown: [row(0, Level, 3, 1, 0), row(1, Level, 4, 2, 0), row(2, Row(1), 5, 2, 3), row(3, Row(2), 5, 2, 4), row(4, Level, 6, 4, 0)] }
}

places : List(Str) -> List((F32, F32, F32))
places = |lines| Follow.moved(base, level(lines)).map(|s| (round(s.at.x), round(s.at.y), round(s.at.z)))

round : F32 -> F32
round = |v| ((v * 1000 + 100000.5).to_u64_wrap().to_f32() - 100000) / 1000

expect places(walls) == [(1, 0, 0), (2, 0, 0), (2, 3, 0), (2, 4, 0), (4, 0, 0)]
# An owner takes what it owns along. The part of Roc code moves once.
expect places(replace(walls, 1, ["b = Thing.wall(1, 1, 1).at(2, 0, 5)"])) == [(1, 0, 0), (2, 0, 5), (2, 3, 5), (2, 4, 5), (4, 0, 0)]
expect places(replace(walls, 2, ["\tc = Thing.wall(1, 1, 1).at(1, 3, 0)"])) == [(1, 0, 0), (2, 0, 0), (3, 3, 0), (3, 4, 0), (4, 0, 0)]
# Two items at once, with a new line between them.
expect places(["Thing.wall(1, 1, 1).at(1, 1, 0)", "b = Thing.wall(1, 1, 1).at(2, 0, 0)", "\tc = Thing.wall(1, 1, 1).at(0, 3, 0)", "Thing.wall(1, 1, 1).at(4, 1, 0)"]) == [(1, 1, 0), (2, 0, 0), (2, 3, 0), (2, 4, 0), (4, 1, 0)]
# An error in the same line does not stop it.
expect places(replace(walls, 1, ["b = Thing.wall(1, 1, 1).at(2, 0, 5).oops(("])).get(1) == Ok((2, 0, 5))

# A turn of `b` by a quarter about x takes `c` above it to the side.
expect {
	turned = |line| replace(walls, 1, [line])
	old = { ..base, doc: level(turned("b = Thing.wall(1, 1, 1).at(2, 0, 0).turn(X, 0)")) }
	now = Follow.moved(old, level(turned("b = Thing.wall(1, 1, 1).at(2, 0, 0).turn(X, 1.5707964)")))
	now.map(|s| (round(s.at.x), round(s.at.y), round(s.at.z))) == [(1, 0, 0), (2, 0, 0), (2, 0, 3), (2, 0, 4), (4, 0, 0)]
}
# A turn after `.at` goes around the place. A prefab can have its own place above that.
expect {
	turned = |line| replace(walls, 1, [line])
	old = { doc: level(turned("b = hut(4).at(2, 0, 0).turn(X, 0)")), shown: base.shown.map(|s| if (s.number == 1) { ..s, at: { ..s.at, y: 2 } } else s) }
	now = Follow.moved(old, level(turned("b = hut(4).at(2, 0, 0).turn(X, 1.5707964)")))
	now.get(1).map_ok(|s| (round(s.at.x), round(s.at.y), round(s.at.z))) == Ok((2, 0, 2))
}

# A part moves in the space of its owner, also when the owner is turned: +x of the part is -z here.
expect {
	text = |x| "a = Thing.new({}).at(1, 0, 0).turn(Y, 1.5708)\n\tb = Thing.new({}).at(${x}, 0, 0)\n"
	quarter = Quat.from_axis_angle({ x: 0, y: 1, z: 0 }, 1.5707964)
	thing = |number, owner, line, pos| { number, owner, line: line.to_u64(), at: Pose.flat({ pos, rot: quarter }), label: "", drawn: Nothing, shape: Ball(1) }
	old = [thing(0, Level, 1.U32, { x: 1, y: 0, z: 0 }), thing(1, Row(0), 2.U32, { x: 1, y: 0, z: -2 })]
	at = Follow.moved({ doc: Doc.read(text("2")), shown: old }, Doc.read(text("3"))).get(1).map_ok(|s| s.at)
	match at {
		Ok(p) => (p.x - 1).abs() < 0.001 and (p.z + 3).abs() < 0.001
		Err(_) => False
	}
}
