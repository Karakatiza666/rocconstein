import assets.Look
import math.Pose
import math.Vec3
import phys.Phys
import rb.Game
import Ref
import Thing

## One part of a rig (`Rig`): a shape, how it is joined to the part that owns it, and the parts
## that it owns.
##
##     boom = Part.box(0.2, 0.2, 4)
##         .on(0, 3, 0)                 # where the joint is, from the middle of the owner
##         .hinge(X, luff)              # the joint, and the field of the state with its value
##         .limits(-1.2, 0.1).speed(0.5)
##         .centre(0, 0, 4)             # the middle of the part, from the joint
##
## `s` is the state of the rig, a record of the game with a number for each joint. The pose of a part
## is `owner * on * joints * centre`. Several joints and turns act in the order of the source. A
## part with no joint is fixed to its owner.
Part(s) :: {
	thing : Thing({}),
	joint_at : Vec3.Vec3,
	joints : List(Part.Joint(s)),
	centre : Vec3.Vec3,
	parts : List(Part(s)),
}.{

	## `Turn`: a fixed turn. Its value never changes. `read` and `write`: the field of the state.
	## `speed`: 0 for a joint that has the value of the state at once.
	Joint(s) : { kind : [Hinge, Slide, Turn], axis : [X, Y, Z], read : s -> F32, write : s, F32 -> s, limits : [Free, Within({ lo : F32, hi : F32 })], speed : F32, crushes : Bool }

	## No shape and no body: a place for other parts, or for a `look`.
	new : {} -> Part(s)
	new = |_| of_thing(Thing.new({}))

	## A box, by its half sizes.
	box : F32, F32, F32 -> Part(s)
	box = |hx, hy, hz| of_thing(Thing.mover(Box({ hx, hy, hz })))

	ball : F32 -> Part(s)
	ball = |r| of_thing(Thing.mover(Sphere({ r: r })))

	## A capsule along y. `half` is half the length of its straight part.
	capsule : F32, F32 -> Part(s)
	capsule = |r, half| of_thing(Thing.mover(Capsule({ r, half })))

	## Where the joint is, from the middle of the owner. A second `on` moves it further, so
	## `leg(2).on(1, 0, 0)` moves a leg that has a place already.
	on : Part(s), F32, F32, F32 -> Part(s)
	on = |p, x, y, z| { ..p, joint_at: Vec3.add(p.joint_at, { x, y, z }) }

	## The middle of the part, from its joint. A second `centre` moves it further.
	centre : Part(s), F32, F32, F32 -> Part(s)
	centre = |p, x, y, z| { ..p, centre: Vec3.add(p.centre, { x, y, z }) }

	## The part turns about the axis by the value of the field, in radians.
	hinge : Part(s), [X, Y, Z], Game.Lens(s, F32, F32, F32) -> Part(s)
	hinge = |p, axis, lens| joined(p, Hinge, axis, lens)

	## The part moves along the axis by the value of the field, in metres.
	slide : Part(s), [X, Y, Z], Game.Lens(s, F32, F32, F32) -> Part(s)
	slide = |p, axis, lens| joined(p, Slide, axis, lens)

	## A fixed turn about the axis, in radians, such as that of each sail of a windmill.
	turn : Part(s), [X, Y, Z], F32 -> Part(s)
	turn = |p, axis, angle| {
		..p,
		joints: p.joints.append({ kind: Turn, axis, read: |_| angle, write: |s, _| s, limits: Free, speed: 0, crushes: False }),
	}

	## The least and the most value of the joint before it. A value outside is moved to the
	## nearest of the two. A hinge with no limits turns the short way round to its target.
	limits : Part(s), F32, F32 -> Part(s)
	limits = |p, lo, hi| if lo <= hi {
		last_joint(p, "limits", |j| { ..j, limits: Within({ lo, hi }) })
	} else {
		crash "${p.text()}: limits(${lo.to_str()}, ${hi.to_str()}) has the least value first"
	}

	## The field of the state is a target, and the joint before it moves there with this speed:
	## radians a second for a hinge, metres a second for a slide. The joint stops for a body that
	## it cannot push out of its way (`Rig`). Without `speed` the joint has the value of the state
	## at once, and stops for nothing.
	speed : Part(s), F32 -> Part(s)
	speed = |p, most| if most > 0 {
		last_joint(p, "speed", |j| { ..j, speed: most })
	} else {
		crash "${p.text()}: speed(${most.to_str()}) is above 0"
	}

	## The joint before it, with a `speed`, does not stop for a body that is in its way, such as
	## the ram of a press. It goes through that body. `Rig.Built.is_jammed` tells the game.
	crushes : Part(s) -> Part(s)
	crushes = |p| last_joint(p, "crushes", |j| if (j.speed > 0) { ..j, crushes: True } else crash "${p.text()}: `crushes` comes after `speed`")

	named : Part(s), Ref -> Part(s)
	named = |p, r| { ..p, thing: p.thing.named(r) }

	## Change the physics spec, such as its layer: `.tune(|s| { ..s, layer: 2 })`. The rig sets
	## its kind and its pose.
	tune : Part(s), (Phys.Spec -> Phys.Spec) -> Part(s)
	tune = |p, f| { ..p, thing: p.thing.tune(f) }

	## How it looks, in place of its shape.
	look : Part(s), Look -> Part(s)
	look = |p, l| { ..p, thing: p.thing.look(l) }

	## The colour (0xAABBGGRR). A part with no colour and no look is grey.
	paint : Part(s), U32 -> Part(s)
	paint = |p, colour| { ..p, thing: p.thing.paint(colour) }

	hidden : Part(s) -> Part(s)
	hidden = |p| { ..p, thing: p.thing.hidden() }

	## Add parts that this one owns.
	parts : Part(s), List(Part(s)) -> Part(s)
	parts = |p, more| { ..p, parts: p.parts.concat(more) }

	## For a `.rocl` file: add an item of the source line `line`.
	own : Part(s), U32, c -> Part(s) where [c.to_part_part : c -> [PartPart(Part(s))]]
	own = |p, line, c| match c.to_part_part() {
		PartPart(inner) => { ..p, parts: p.parts.append(inner.on_line(line)) }
	}

	to_part_part : Part(s) -> [PartPart(Part(s))]
	to_part_part = |p| PartPart(p)

	to_rig_part : Part(s) -> [PartPart(Part(s))]
	to_rig_part = |p| PartPart(p)

	## Engine: the line of the part in its `.rocl` file.
	on_line : Part(s), U32 -> Part(s)
	on_line = |p, line| { ..p, thing: p.thing.on_line(line) }

	## Engine: the part for a message.
	text : Part(s) -> Str
	text = |p| placed(p).text()

	## Engine: the fields, for `Rig.build`.
	fields : Part(s) -> { name : Str, line : U32, body : [NoBody, Body(Phys.Spec)], look : [NoLook, Show(Look)], joint_at : Vec3.Vec3, joints : List(Part.Joint(s)), centre : Vec3.Vec3, parts : List(Part(s)) }
	fields = |p| {
		t = placed(p).parts()
		{ name: t.name, line: t.line, body: t.body, look: t.look, joint_at: p.joint_at, joints: p.joints, centre: p.centre, parts: p.parts }
	}
}

of_thing : Thing({}) -> Part(s)
of_thing = |thing| { thing, joint_at: Vec3.zero, joints: [], centre: Vec3.zero, parts: [] }

# The thing of the part with the numbers of its `on`, which a message shows.
placed : Part(s) -> Thing({})
placed = |p| p.thing.at(p.joint_at.x, p.joint_at.y, p.joint_at.z)

joined : Part(s), [Hinge, Slide, Turn], [X, Y, Z], Game.Lens(s, F32, F32, F32) -> Part(s)
joined = |p, kind, axis, lens| {
	..p,
	joints: p.joints.append({
		kind,
		axis,
		read: |s| lens(s, 0, |value, _| (value, value)).1,
		write: |s, value| lens(s, value, |_, new| (new, new)).0,
		limits: Free,
		speed: 0,
		crushes: False,
	}),
}

last_joint : Part(s), Str, (Part.Joint(s) -> Part.Joint(s)) -> Part(s)
last_joint = |p, what, f| match p.joints {
	[.. as before, last] if last.kind != Turn => { ..p, joints: before.append(f(last)) }
	_ => crash "${p.text()}: `${what}` comes after a `hinge` or a `slide`"
}
