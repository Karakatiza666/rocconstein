import assets.Look
import draw.Pen
import input.Actions
import input.Binding
import input.Bindings
import input.Mapper
import math.Camera
import math.Vec3
import net.Room
import rocco.Kit
import rocco.RoccoNet
import rocco.Show
import round.Hall
import round.Round
import stage.Stage
import text.Book

## The match of `Round` on one machine: its keys, the camera and the picture.
Hunt :: [].{

	## What only this player sees. `third`: the camera is behind the figure. `mark_s`: how long the mark of
	## the last shot shows on, and `shots`: the shots before it.
	View : { third : Bool, mark_s : F32, shots : U32 }

	W : Round.World(Hunt.View)

	# `Walk` and `Look` hold two axes, so their indexes are below 8.
	Act := [Walk, Look, Drag, Jump, Fire, Lock, View].{
		index : Hunt.Act -> U64
		index = |a|
			match a {
				Walk => 0
				Look => 1
				Drag => 8
				Jump => 9
				Fire => 10
				Lock => 11
				View => 12
			}
	}

	HuntKit : Kit(Hunt.W, Hunt.Act, {}, {})

	spec : Kit.Spec(Hunt.W, Hunt.Act, {}, {})
	spec = { ..plain, control }

	## Change the room of this player: enter, start, leave.
	room : Hunt.HuntKit, (Room -> Room) -> Hunt.HuntKit
	room = |k, f| over(k, |w| { ..w, line: w.line.over_room(f) })

	start : Hunt.HuntKit -> Hunt.HuntKit
	start = |k| Hunt.room(k, |r| r.start([]) ?? r)

	alone : Hunt.HuntKit, Str, U32 -> Hunt.HuntKit
	alone = |k, name, pick| Hunt.room(k, |r| r.solo({ name, pick }, []))
}

W : Hunt.W

HuntKit : Hunt.HuntKit

fresh : Hunt.View
fresh = { third: False, mark_s: 0, shots: 0 }

# The spec that `control` gives to `Kit.play`.
plain : Kit.Spec(W, Hunt.Act, {}, {})
plain = {
	canvas: "hunt",
	picture: { ..Stage.light_solid, tone: Clamp, shadows: NoShadows, clear: { r: 0.55, g: 0.7, b: 0.9, a: 1 } },
	keys,
	game: Round.spec(pad),
	start: |_| Round.empty(Round.line({}), fresh),
	show,
	models: Kit.draw_models,
	view: see,
	contexts,
	net: RoccoNet.part({ room: |w| w.line.room(), over_room: |w, f| { ..w, line: w.line.over_room(f) }, frame }),
}

frame : W, U64 -> (W, RoccoNet.Drive)
frame = |w, now| {
	line = w.line.frame(now)
	({ ..w, line }, Speed(100))
}

over : HuntKit, (W -> W) -> HuntKit
over = |k, f| { ..k, game: { ..k.game, user: f(k.game.user) } }

control : HuntKit, Actions(Hunt.Act) -> HuntKit
control = |k, _| {
	w = k.world()
	match w.line.room().started() {
		Ok(_) => k.play(plain, Round.world(w.line.begin(), fresh))
		Err(NotStarted) => k
	}
}

# ------------------------------------------------------------ the keys

# The mouse looks while the page holds the pointer, or with the secondary button. On a touch screen the
# left half walks, the right half looks, and the buttons are in the corners.
keys : Bindings(Hunt.Act)
keys = Bindings.new(
	[("walk", Walk), ("look", Look), ("drag", Drag), ("jump", Jump), ("fire", Fire), ("lock", Lock), ("view", View)],
	[
		{
			name: "hunt",
			modal: False,
			bindings: [
				Binding.cross(Walk, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
				Binding.on(Walk, Stick(Left)),
				Binding.on(Walk, Area(3)),
				Binding.cross(Look, { up: Key(ArrowUp), left: Key(ArrowLeft), down: Key(ArrowDown), right: Key(ArrowRight) }).rate(700),
				Binding.on(Look, Stick(Right)).rate(900),
				Binding.on(Look, Area(4)),
				Binding.on(Drag, Button(Secondary)),
				Binding.on(Jump, Key(Space)),
				Binding.on(Jump, Pad(South)),
				Binding.on(Jump, Area(1)),
				Binding.on(Fire, Button(Primary)),
				Binding.on(Fire, Key(KeyF)),
				Binding.on(Fire, Trigger(Right)),
				Binding.on(Fire, Area(0)),
				Binding.on(Lock, Key(ShiftLeft)),
				Binding.on(Lock, Trigger(Left)),
				Binding.on(View, Key(KeyV)).pressed(),
				Binding.on(View, Area(2)).pressed(),
			],
		},
		{ name: "drag", modal: False, bindings: [Binding.on(Look, MouseDelta).while_down(Drag)] },
		{ name: "locked", modal: False, bindings: [Binding.on(Look, MouseDelta)] },
	],
).with_areas([
	{ x: 0.8, y: 0.62, width: 0.2, height: 0.38, kind: Press },
	{ x: 0.62, y: 0.78, width: 0.18, height: 0.22, kind: Press },
	{ x: 0.85, y: 0, width: 0.15, height: 0.18, kind: Press },
	{ x: 0, y: 0, width: 0.45, height: 1, kind: Joystick({ radius: 48, floating: True }) },
	{ x: 0.45, y: 0, width: 0.55, height: 1, kind: Look },
])

drag_layer : Bindings.Layer
drag_layer = keys.layer("drag")

locked_layer : Bindings.Layer
locked_layer = keys.layer("locked")

contexts = |m, c| {
	locked = c.pointer_locked()
	Mapper.turn_on(Mapper.turn_on(m, locked_layer, locked), drag_layer, !locked)
}

# The radians of the look for one CSS pixel of the mouse.
sensitivity : F32
sensitivity = 0.0025

pi : F32
pi = 3.1415927

pad : W, Actions(Hunt.Act) -> Hall.Pad
pad = |w, acts| {
	walk = acts.axis2(Walk)
	motion = acts.motion2(Look)
	turned = w.me.at.yaw - motion.x * sensitivity
	yaw = if (turned > pi) turned - 2 * pi else if (turned < -pi) turned + 2 * pi else turned
	pitch = (w.me.at.pitch + motion.y * sensitivity).max(-Hall.max_pitch).min(Hall.max_pitch)
	# A touch screen has no Shift, so a hider can also use the button of the shot.
	lock = acts.down(Lock) or (w.me.role == Hider and acts.down(Fire))
	{ fwd: walk.y, side: walk.x, yaw, pitch, jump: acts.down(Jump), fire: acts.down(Fire), lock }
}

# ------------------------------------------------------------ the picture

mark_most : F32
mark_most = 0.6

see : W, Actions(Hunt.Act), Kit.Eye -> W
see = |w, acts, eye| {
	seconds = eye.frame.gap_ns.to_f32() / 1000000000
	third = if (acts.pressed(View)) !w.view.third else w.view.third
	is_new = w.me.shot.count != w.view.shots and w.me.shot.what != Nothing
	mark_s = if (is_new) mark_most else (w.view.mark_s - seconds).max(0)
	{ ..w, view: { third, mark_s, shots: w.me.shot.count } }
}

camera : W, F32 -> Camera.Camera
camera = |w, alpha| {
	at = w.own.fold_drawn3(alpha, { x: w.me.at.x, y: w.me.at.y, z: w.me.at.z }, |_, _, _, p| { x: p.x, y: p.y, z: p.z })
	eye = Round.eye_of({ ..w.me.at, x: at.x, y: at.y, z: at.z }, w.me.role)
	if is_behind(w) {
		back = Vec3.scale(Camera.forward(w.me.at.yaw, w.me.at.pitch), -3)
		behind = { x: (eye.x + back.x).max(-11.8).min(11.8), y: (eye.y + back.y + 0.7).max(0.2), z: (eye.z + back.z).max(-11.8).min(11.8) }
		Camera.look_at(behind, eye)
	} else {
		Camera.fly(eye, w.me.at.yaw, w.me.at.pitch)
	}
}

# A hider looks at its crate, and a hunter only when they want to.
is_behind : W -> Bool
is_behind = |w| w.view.third != (w.me.role == Hider)

show : W, Show -> Show
show = |w, s| {
	alpha = s.alpha()
	plays = w.line.room().stage() == Playing
	eye = if (plays) camera(w, alpha) else Camera.look_at({ x: 0, y: 14, z: -17 }, { x: 0, y: 0, z: 0 })
	hall = Hall.blocks.fold_with_index(
		s.eye(Deep(eye)).light(sun).light(sky),
		|s1, k, i| if (!plays and i > 0 and i < Hall.shell.len()) s1 else s1.model(Look.box(k.hx, k.hy, k.hz, if (i == 0) 0xFF50_6070 else 0xFFA0_9080), { x: k.x, y: k.y, z: k.z, qx: 0, qy: 0, qz: 0, qw: 1 }),
	)
	if !plays {
		return hall
	}
	me = w.line.room().me().to_u32_wrap()
	is_owner = w.line.is_owner()
	things = w.things.fold_drawn3(alpha, hall, |s1, _, t, p| if (is_owner and t.seat == me) s1 else s1.model(look_of(t.kind), p))
	hunters = (if (is_owner) w.figures else w.hunters).fold_drawn3(alpha, things, |s1, _, f, p| if (f.role != Hunter or (is_owner and f.seat == me)) s1 else s1.model(hunter_look, p))
	own = if (is_behind(w)) w.own.fold_drawn3(alpha, hunters, |s1, _, _, p| s1.model(if (w.me.role == Hunter) hunter_look else look_of(Round.crate), p)) else hunters
	marked = if (w.view.mark_s > 0) own.model(Look.ball(0.12, if (w.me.shot.what == Found) 0xFF40_E040 else 0xFF20_20FF), { x: w.me.shot.x, y: w.me.shot.y, z: w.me.shot.z, qx: 0, qy: 0, qz: 0, qw: 1 }) else own
	size = s.size()
	if (w.me.role == Hunter) marked.hud({ x: size.width.to_f32() / size.scale / 2, y: size.height.to_f32() / size.scale / 2 }, cross) else marked
}

cross : Pen, { x : F32, y : F32 } -> Pen
cross = |pen, { x, y }| {
	at = { x, y, angle: 0 }
	pen.disc({ image: Book.white, w: 8, h: 8, tint: 0xC000_0000 }, at).disc({ image: Book.white, w: 4, h: 4, tint: 0xFFFF_FFFF }, at)
}

hunter_look : Look
hunter_look = Look.capsule(0.35, 0.5, 0xFF30_60E0)

look_of : U32 -> Look
look_of = |kind|
	match Round.spec_of(kind).shape {
		Box({ hx, hy, hz }) => Look.box(hx, hy, hz, 0xFF2B_5A8B)
		Sphere({ r }) => Look.ball(r, 0xFF60_88A0)
		Capsule({ r, half }) => Look.capsule(r, half, 0xFF60_A060)
		_ => Look.box(0.3, 0.3, 0.3, 0xFF2B_5A8B)
	}

sun : Stage.Light
sun = Sun({ toward: { x: 0.3, y: 1.0, z: -0.6 }, colour: { x: 0.77, y: 0.77, z: 0.77 }, casts: False })

sky : Stage.Light
sky = Ambient({ up: { x: 0.12, y: 0.12, z: 0.12 }, down: { x: 0.08, y: 0.08, z: 0.08 } })
