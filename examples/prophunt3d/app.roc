app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	auto: "../../packages/phys-auto/main.roc",
	cloth: "../../packages/cloth/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	gpu: "../../packages/phys-gpu/main.roc",
	hunt: "../prophunt/hunt/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	hunt3: "hunt3/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
	worker: "../../packages/phys-worker/main.roc",
}

import assets.Look
import auto.Auto
import auto.Choose
import cloth.Cloth
import core.App
import core.Controls
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import cpu.Inline
import draw.Models
import draw.Streams
import game.Link
import game.Mirror
import gpu.GpuBack
import html.Html exposing [attr, el, on_click_with, text, text_of]
import hunt.Net
import hunt3.Hunt3
import input.Actions
import input.Binding
import input.Bindings
import input.Mapper
import math.Camera
import math.Math
import phys.Phys
import phys.Sim
import rb.Game
import rb.Store
import worker.Port
import worker.Service
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoGpu
import rocco.RoccoWorker
import rocco.Show
import stage.Stage

# Prop hunt in 3D: a room of static boxes, props, a hunter with mouse look and a hider bot, drawn
# by `Kit`, in three modes: local, lockstep and server. A GPU effects world (debris,
# proxies of the props and of the hunter) and two cloth curtains are cosmetic: no game rule reads
# them (see README.md).

# A body of the gameplay world as a lit mesh.
Thing := { at : Phys.Body, x : F32, y : F32, z : F32, qx : F32, qy : F32, qz : F32, qw : F32, look : Look }.{
	pose3 : Thing -> Store.Pose3
	pose3 = |t| { x: t.x, y: t.y, z: t.z, qx: t.qx, qy: t.qy, qz: t.qz, qw: t.qw }

	alive : Thing -> Bool
	alive = |_t| True

	body : Thing -> Phys.Body
	body = |t| t.at

	look : Thing -> Look
	look = |t| t.look

	follow : Thing, Phys.Pose -> Thing
	follow = |t, p| { ..t, x: p.x, y: p.y, z: p.z, qx: p.qx, qy: p.qy, qz: p.qz, qw: p.qw }
}

# The actions. `Walk` and `Look` hold axis values, so their indexes are below 8. `Drag` (the
# secondary button) is the chord of the look without the pointer lock.
Act := [Walk, Look, Drag, Jump, Fire, View].{
	index : Act -> U64
	index = |a|
		match a {
			Walk => 0
			Look => 1
			Drag => 8
			Jump => 9
			Fire => 10
			View => 11
		}
}

# W, A, S, D or the arrows walk; the mouse looks under the pointer lock (or with the secondary
# button held); Space jumps; the primary button or F (held) fires; V toggles the camera. The mouse
# gives its motion with y up, and a look takes it with y down.
keys : Bindings(Act)
keys = Bindings.new(
	[("walk", Walk), ("look", Look), ("drag", Drag), ("jump", Jump), ("fire", Fire), ("view", View)],
	[
		{
			name: "hunter",
			modal: False,
			bindings: [
				Binding.cross(Walk, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
				Binding.cross(Walk, { up: Key(ArrowUp), left: Key(ArrowLeft), down: Key(ArrowDown), right: Key(ArrowRight) }),
				Binding.on(Drag, Button(Secondary)),
				Binding.on(Jump, Key(Space)).pressed(),
				Binding.on(Fire, Button(Primary)),
				Binding.on(Fire, Key(KeyF)),
				Binding.on(View, Key(KeyV)).pressed(),
			],
		},
		# One of the next two is on: `contexts` picks it by the pointer lock.
		{ name: "drag", modal: False, bindings: [Binding.on(Look, MouseDelta).while_down(Drag).scale2(1, -1)] },
		{ name: "locked", modal: False, bindings: [Binding.on(Look, MouseDelta).scale2(1, -1)] },
	],
)

Mode : [Menu, Local, Lockstep, Server]

Fx : Auto(GpuDevice.Buffer, Encoder.Pipeline)

# The worlds and the mirrors; `serving`: the server world runs in this
# step; `debris`: the next debris slot of a burst.
Worlds : {
	ports : { a : U32, b : U32, open : U64 },
	armed : Bool,
	a : Sim(Port),
	b : Sim(Port),
	fx : Sim(Fx),
	mirror : Mirror,
	filled : Bool,
	serving : Bool,
	debris : U64,
}

# A loopback message: a pad of a step, or the server's view step and hider pose.
Msg : { step : U64, pad : Hunt3.Pad, seen : U64, at : Phys.Pose, found : U64 }

# A snapshot of the server on its way to the client.
Parcel : { on : Bool, at : U64, step : U64, hash : U64, bytes : List(U8) }

# What the client read in a view: its hunter, the hider and the state hash.
Seen : { step : U64, hunter : Phys.Pose, hider : Phys.Pose, hash : U64 }

# The match: the mode, the scores of world a and world b, the look of the hunter, the camera and
# the loopback.
Match : {
	mode : Mode,
	score_a : Hunt3.Score,
	score_b : Hunt3.Score,
	yaw : F32,
	pitch : F32,
	view : [First, Third],
	frame : U64,
	book_a : List(Hunt3.Entry),
	book_b : List(Hunt3.Entry),
	seen_b : List(U64),
	to_a : Net(Msg),
	to_b : Net(Msg),
	parcel : Parcel,
	remote : { step : U64, pose : Phys.Pose },
	predicted : List(Seen),
	last_pad : Hunt3.Pad,
}

# Counts of the HUD. They are `U32`: the model box has its place in each turn.
Stats : {
	compared : U32,
	different : U32,
	net_holds : U32,
	lost : U32,
	contacts : U32,
	looks : U32,
	sparks : U32,
	snapshots : U32,
	corrections : U32,
	err_mm : U32,
	hider_err_mm : U32,
	late_inputs : U32,
	bursts : U32,
	mirrors : U32,
	fx_steps : U32,
}

# The two curtains on the GPU. `placed`: their first positions are written. One variant for both
# states of the load: with a second variant of the same payload the compiler keeps the lists of
# the cloth shared, and each step allocates.
Sheet : Cloth(GpuDevice.Buffer, Encoder.Pipeline)

# The bind groups of the position and normal buffers of a curtain, one for each of its two
# position buffers.
Groups : { a : { positions : U64, normals : U64 }, b : { positions : U64, normals : U64 } }

# `fixed` is in a box: a load writes it once, so a turn does not copy it into the new model.
# `cloths` is the two curtains and a third cloth that stays as it was loaded. A step changes a
# cloth in place only if nothing else holds it, and Roc holds a tag or a record until the end of
# the branch or function that takes it apart. So `apart` takes the `Drape` apart, and `take`
# gives a cloth up from the list.
Drawn : { left_groups : Groups, right_groups : Groups, streams : Streams.Handles, indices : U64, count : U32 }
Drape : { fixed : [Loading, On(Box(Drawn))], cloths : List(Sheet), placed : Bool }

# The draws of the debris from the body buffers of the GPU world. The bodies are in one of two
# buffers: `a` and `b` are their handles.
Debris : [NoDebris, FromGpu(Box({ streams : Streams.Handles, a : U64, group_a : U64, group_b : U64 }))]

# `near`: the bodies a curtain mirrors, refilled in place for each curtain.
W : {
	phys : Worlds,
	game : Match,
	stats : Stats,
	things : Store(Thing),
	me : Store(Thing),
	marks : Store(Thing),
	room : Store(Thing),
	bits : Store(Thing),
	drape : Drape,
	debris_gpu : Debris,
	near : List((Phys.Body, Phys.Shape)),
}

bit_lens : Game.Lens(W, Store(Thing), b, c)
bit_lens = |w, b, f| {
	(a, c) = f(w.bits, b)
	({ ..w, bits: a }, c)
}

things : Game.Lens(W, Store(Thing), b, c)
things = |w, b, f| {
	(a, c) = f(w.things, b)
	({ ..w, things: a }, c)
}

me : Game.Lens(W, Store(Thing), b, c)
me = |w, b, f| {
	(a, c) = f(w.me, b)
	({ ..w, me: a }, c)
}

marks : Game.Lens(W, Store(Thing), b, c)
marks = |w, b, f| {
	(a, c) = f(w.marks, b)
	({ ..w, marks: a }, c)
}

# The whole record, for a phase that works on all of it.
whole : Game.Lens(W, W, b, c)
whole = |w, b, f| f(w, b)

# Lockstep: steps of input delay and frames of the loopback (each 50th message is 6 frames later).
input_delay : U64
input_delay = 4

lock_lag : U64 -> U64
lock_lag = |n| if (n % 50 == 49) 8 else 2

# Server: loopback frames each way, the client's lead in steps, and the steps between snapshots.
net_delay : U64
net_delay = 4

lead : U64
lead = 10

snapshot_every : U64
snapshot_every = 15

# The ring sizes of the books and the client's views.
ring : U64
ring = 128

# The effects world: the debris (its first slots), the room, the hunter's proxy, the props' proxies.
debris_count : U64
debris_count = 40

burst_size : U64
burst_size = 8

# The words that the list of the posts holds from the start: 64 KB. A turn of more steps with a
# burst of debris writes more bytes than any turn before it (36 KB at the peak of a local run); with
# no room it moves the list.
list_words : U64
list_words = 16384

# The gameplay world: every pose and velocity in each result, 32 views for the shots, the hash
# of every step (for the lockstep compare).
base : Phys.Config
base = { ..Phys.config(64), keep: 32, hash_every: 1, events_cap: 128, asks_cap: 8, out: { poses: All, velocities: True } }

# The configs of world a and world b in each mode.
configs : Mode -> (Phys.Config, Phys.Config)
configs = |mode|
	match mode {
		Lockstep => ({ ..base, sync: Lockstep, latency: Fixed(2) }, { ..base, sync: Lockstep, latency: Fixed(2) })
		Server => ({ ..base, sync: Predict, latency: WhenReady({ max: 2 }), history: 64 }, { ..base, sync: Authority, latency: Fixed(2), history: 64 })
		_ => ({ ..base, latency: Fixed(2) }, { ..base, latency: Fixed(2) })
	}

fx_config : Phys.Config
fx_config = { ..Phys.config(96), class: Cosmetic, latency: Fixed(2), events_cap: 64, asks_cap: 4 }

# Cells of 2 m hold every prop (a body with a bounding radius above 1 m is in no cell); the grid
# covers the room. Debris bounces.
fx_options : GpuBack.Options
fx_options = { ..GpuBack.options, substeps: 4, cell: 2.0, grid: { w: 16, h: 8 }, depth: 16, origin: { x: -16.0, y: -4.0 }, origin_z: -16.0, restitution: 0.6, linear_damping: 0.1, angular_damping: 0.3, tag: 0x4855 }

# The effects world on the GPU: no pose comes back, the debris is drawn from its body buffer
# (`draw_bits`). The CPU world keeps every pose.
fx_gpu_config : Phys.Config
fx_gpu_config = { ..fx_config, out: { poses: NoPoses, velocities: False } }

# Debris: small cubes, every third one a ball.
debris_spec : U64 -> Phys.Spec
debris_spec = |i| {
	shape = if (i % 3 == 0) Sphere({ r: 0.08 }) else Box({ hx: 0.07, hy: 0.07, hz: 0.07 })
	{ kind: Dynamic, shape, material: 0, layer: 2, mask: 3, report: True, bullet: False, at: { ..Phys.identity, x: (i % 8).to_f32() * 2.2 - 7.7, y: 0.1, z: (i // 8).to_f32() * 2.2 - 5.0 } }
}

# The proxy of the hunter: a GPU world has no capsules, so a box.
hunter_box : Phys.Spec
hunter_box = { kind: Kinematic, shape: Box({ hx: 0.35, hy: 0.85, hz: 0.35 }), material: 0, layer: 1, mask: 3, report: False, bullet: False, at: { ..Phys.identity, x: 0.0, y: 0.9, z: -8.0 } }

# The handle of the hunter's proxy: after the debris and the room.
hunter_proxy : Phys.Body
hunter_proxy = Phys.Body.make((debris_count + Hunt3.room).to_u32_wrap(), 0)

# What the effects world spawns: debris, the room, proxies.
fx_need : Choose.Need
fx_need = { config: fx_config, bodies: [debris_spec(0), debris_spec(1), hunter_box] }

no_gpu : Try(GpuBack(GpuDevice.Buffer, Encoder.Pipeline), [Unavailable])
no_gpu = Err(Unavailable)

# The effects world on the CPU of the main thread, before the GPU world loads or when none does.
cpu_fx : Sim(Fx)
cpu_fx = start_of(fx_config, Auto.choose(fx_need, Web, no_gpu, Err(Unavailable), Inline.new([])) ?? crash "the CPU takes the effects world")

# Proxies of the props and the hider, not of the room (static in the effects world) or of the
# hunter (`hunter_box`).
mirror_rule : Mirror.Rule
mirror_rule = { layer: 1, mask: 3, report: False, take: mirror_take }

mirror_take : Phys.Body, Phys.Shape -> Bool
mirror_take = |body, _| body.slot().to_u64() >= Hunt3.room and body != Hunt3.roles.hunter

# A capsule as a box.
proxy_shape : Phys.Shape -> Phys.Shape
proxy_shape = |shape|
	match shape {
		Capsule(c) => Box({ hx: c.r, hy: c.half + c.r, hz: c.r })
		_ => shape
	}

# The curtains: each 24 by 24 vertices, 0.1 apart, the top at y = 2.5, held at every fourth top
# vertex and at the last one. From the hunter's start one hangs to the left (+x), past the
# divider, and one to the right. The columns run toward -x, so the normals face the start
# (the lit side).
curtain : F32, F32 -> Cloth.Config
curtain = |x, z| { ..Cloth.config(24, 24), origin: { x: x + 1.15, y: 2.5, z }, right: { x: -0.1, y: 0, z: 0 }, pins: [0, 4, 8, 12, 16, 20, 23], substeps: 8, ground: Ground(0) }

left_at : { x : F32, z : F32 }
left_at = { x: 6.0, z: 3.0 }

right_at : { x : F32, z : F32 }
right_at = { x: -6.0, z: -3.0 }

curtain_colour : U32
curtain_colour = 0xFF30_30A0

empty_msg : Msg
empty_msg = { step: 0, pad: Hunt3.idle, seen: 0, at: Phys.identity, found: 0 }

empty_seen : Seen
empty_seen = { step: 0, hunter: Phys.identity, hider: Phys.identity, hash: 0 }

start_of : Phys.Config, b -> Sim(b) where [b.caps : b -> Phys.Caps]
start_of = |c, backend| Sim.start(c, backend) ?? crash "the world does not take this config"

# A handle that no body has: the hit marker follows no body.
none : Phys.Body
none = Phys.Body.make(0, 0xFFFFFFFF)

# Colours: r + g * 2^8 + b * 2^16 + a * 2^24.
colour_of : U64, Phys.Spec -> U32
colour_of = |slot, sp|
	if slot == 0 {
		0xFF50_6070
	} else if slot < 5 {
		0xFFA0_9080
	} else if slot == 5 {
		0xFF00_FF00
	} else if slot == 6 {
		0xFFFF_00FF
	} else if slot < 9 {
		0xFF30_5070
	} else if slot < Hunt3.room {
		0xFF70_7070
	} else if slot == Hunt3.room + 1 {
		0xFFE8_3838
	} else {
		match sp.shape {
			Sphere(_) => 0xFF60_88A0
			Capsule(_) => 0xFF30_60C0
			_ => 0xFF2B_5A8B
		}
	}

look_of : U64, Phys.Spec -> Look
look_of = |slot, sp| {
	colour = colour_of(slot, sp)
	match sp.shape {
		Sphere(s) => Look.ball(s.r, colour)
		Capsule(c) => Look.capsule(c.r, c.half, colour)
		Box(b) => Look.box(b.hx, b.hy, b.hz, colour)
		_ => Look.box(0.5, 0.5, 0.5, colour)
	}
}

thing_of : U64 -> Thing
thing_of = |slot| {
	sp = Hunt3.specs.get(slot) ?? Hunt3.hider_spec
	p = sp.at
	{ at: Phys.Body.make(slot.to_u32_wrap(), 0), x: p.x, y: p.y, z: p.z, qx: p.qx, qy: p.qy, qz: p.qz, qw: p.qw, look: look_of(slot, sp) }
}

marker : Thing
marker = { at: none, x: 0, y: -50, z: 0, qx: 0, qy: 0, qz: 0, qw: 1, look: Look.ball(0.12, 0xFF20_20FF) }

# The entities of slots `from` up to `to`, except `skip`.
spawn_range : Store(Thing), U64, U64, U64 -> Store(Thing)
spawn_range = |s, slot, to, skip|
	if slot >= to {
		s
	} else if slot == skip {
		spawn_range(s, slot + 1, to, skip)
	} else {
		(s1, _) = s.spawn3(thing_of(slot))
		spawn_range(s1, slot + 1, to, skip)
	}

# A debris piece as a drawn entity; it follows its body of the effects world.
bit_of : U64 -> Thing
bit_of = |slot| {
	sp = debris_spec(slot)
	look = look_of(Hunt3.room + 2, sp)
	{ at: Phys.Body.make(slot.to_u32_wrap(), 0), x: 0, y: -50, z: 0, qx: 0, qy: 0, qz: 0, qw: 1, look: { ..look, colour: 0xFF20_B0F0 } }
}

spawn_bits : Store(Thing), U64 -> Store(Thing)
spawn_bits = |s, slot|
	if slot < debris_count {
		(s1, _) = s.spawn3(bit_of(slot))
		spawn_bits(s1, slot + 1)
	} else {
		s
	}

# The pad of the hunter: the walk keys along the look, the look after this step's mouse motion.
key_pad : Actions(Act), F32, F32 -> Hunt3.Pad
key_pad = |input, yaw0, pitch0| {
	walk = input.axis2(Walk)
	motion = input.motion2(Look)
	(yaw, pitch) = Hunt3.look(yaw0, pitch0, motion.x, motion.y)
	{ fwd: walk.y, side: walk.x, yaw, pitch, jump: input.pressed(Jump), fire: input.down(Fire), lock: False }
}

# Start the worlds of the mode, when the mode is picked and both ports are open.
arm : W -> W
arm = |w| {
	{ phys, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near } = w
	if phys.armed or g.mode == Menu or phys.ports.open < 2 {
		return { phys, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }
	}
	{ ports, armed: _, a: _, b: _, fx, mirror, filled, serving, debris } = phys
	(ca, cb) = configs(g.mode)
	(a, _) = Hunt3.arena(start_of(ca, Port.new(ports.a)))
	(b, _) = Hunt3.arena(start_of(cb, Port.new(ports.b)))
	game1 = { ..g, book_a: prefill(g.book_a, 1), book_b: prefill(g.book_b, 1) }
	{ phys: { ports, armed: True, a, b, fx, mirror, filled, serving, debris }, game: game1, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }
}

# An empty list with room for `words` words and more (`reset` keeps the capacity). It grows the
# list of the running program, so the wasm holds no block of zeros.
roomy : Encoder, U64 -> Encoder
roomy = |list, words| {
	var $out = list
	var $i = 0.U64
	while $i < words {
		$out = $out.u32(0)
		$i = $i + 1
	}
	$out.reset()
}

# The pads of steps 1 to `input_delay` (no one could send them).
prefill : List(Hunt3.Entry), U64 -> List(Hunt3.Entry)
prefill = |b, step|
	if step <= input_delay {
		prefill(Hunt3.put(Hunt3.put(b, step, Hunter, Hunt3.idle), step, Hider, Hunt3.idle), step + 1)
	} else {
		b
	}

set_port : W, [A, B], U32 -> W
set_port = |w, which, id| {
	p = w.phys
	ports = match which {
		A => { ..p.ports, a: id, open: p.ports.open + 1 }
		B => { ..p.ports, b: id, open: p.ports.open + 1 }
	}
	{ ..w, phys: { ..p, ports } }
}

set_mode : W, Mode -> W
set_mode = |w, mode| if (w.game.mode == Menu) arm({ ..w, game: { ..w.game, mode } }) else w

# The effects world that the load task chose.
install_fx : W, Fx -> W
install_fx = |w, chosen| {
	p = w.phys
	config = if (chosen.caps().determinism == Device) fx_gpu_config else fx_config
	{ ..w, phys: { ..p, fx: start_of(config, chosen), mirror: Mirror.new(64), filled: False, debris: 0 } }
}

# ---- the frame order

# The one phase of the step that reads the frame: at each turn the results of the worlds and what
# the loopback brings, then in each step the gate, the rules, and the seals.
match_phase : Game.Phase(W, Actions(Act), {}, [Nothing], RoccoFrame.Lent)
match_phase = Game.custom(
	{
		name: "match",
		turn: |w, x| (turned(fx_turned(w, x.kind, RoccoFrame.readbacks(x)), x.kind, x.mail), x),
		ready: |w, x, _| {
			(w1, ok) = ready(w)
			(w1, x, ok)
		},
		run: |g, x, c| g.through(whole, x, |w, y| play_step(w, y, c)),
	},
)

# One step: the gate with the contact events, the rules, then the seals with the events of the
# effects world.
play_step : W, RoccoFrame.Lent, Game.Ctx(Actions(Act)) -> (W, RoccoFrame.Lent)
play_step = |w, x, c| {
	{ post, mail, kind, cache, events, go, view: seen, lost, step } = x
	(w1, found) = gate(w, events.clear())
	w2 = count_begins(w1, found, Contacts, 0)
	w3 = react(w2, c)
	(w4, post1, sparks) = seal(w3, post, mail, found.clear())
	w5 = count_begins(w4, sparks, Sparks, 0)
	(w5, { post: post1, mail, kind, cache, events: sparks, go, view: seen, lost, step })
}

# Count the events that begin a contact.
count_begins : W, List(Phys.Event), [Contacts, Sparks], U64 -> W
count_begins = |w, events, which, i|
	match events.get(i) {
		Ok(Begin(_)) => {
			stats = match which {
				Contacts => { ..w.stats, contacts: w.stats.contacts + 1 }
				Sparks => { ..w.stats, sparks: w.stats.sparks + 1 }
			}
			count_begins({ ..w, stats }, events, which, i + 1)
		}
		Ok(_) => count_begins(w, events, which, i + 1)
		Err(_) => w
	}

# Start a turn: take the results, then what the loopback brings in this frame.
turned : W, [Vsync, Arrival(U32)], Frame.Arrivals -> W
turned = |w, kind, mail| {
	{ phys, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near } = w
	{ ports, armed, a, b, fx, mirror, filled, serving, debris } = phys
	a1 = Link.turn(a, kind, mail)
	b1 = Link.turn(b, kind, mail)
	{ mode, score_a, score_b, yaw, pitch, view: shown, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad } = g
	now = frame + 1
	match mode {
		Lockstep => {
			(to_a1, book_a1) = drain_pads(to_a, book_a, now, Hider)
			(to_b1, book_b1) = drain_pads(to_b, book_b, now, Hunter)
			{ phys: { ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris }, game: { mode, score_a, score_b, yaw, pitch, view: shown, frame: now, book_a: book_a1, book_b: book_b1, seen_b, to_a: to_a1, to_b: to_b1, parcel, remote, predicted, last_pad }, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }
		}
		Server => {
			(to_b1, book_b1, seen_b1) = drain_inputs(to_b, book_b, seen_b, now)
			(to_a1, remote1) = drain_states(to_a, remote, now)
			(b2, stored) = b1.take_snapshot()
			parcel1 =
				match stored {
					Snapshot(s) => { on: True, at: now + net_delay, step: s.step, hash: b2.hash(s.step) ?? 0, bytes: s.bytes }
					NoSnapshot => parcel
				}
			(a2, parcel2, stats1) = receive(a1, parcel1, predicted, stats, now)
			{ phys: { ports, armed, a: a2, b: b2, fx, mirror, filled, serving, debris }, game: { mode, score_a, score_b, yaw, pitch, view: shown, frame: now, book_a, book_b: book_b1, seen_b: seen_b1, to_a: to_a1, to_b: to_b1, parcel: parcel2, remote: remote1, predicted, last_pad }, stats: stats1, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }
		}
		_ => { phys: { ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris }, game: { mode, score_a, score_b, yaw, pitch, view: shown, frame: now, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad }, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }
	}
}

drain_pads : Net(Msg), List(Hunt3.Entry), U64, [Hunter, Hider] -> (Net(Msg), List(Hunt3.Entry))
drain_pads = |net, book, now, role| {
	(net1, msg, got) = net.recv(now, empty_msg)
	if got {
		drain_pads(net1, Hunt3.put(book, msg.step, role, msg.pad), now, role)
	} else {
		(net1, book)
	}
}

drain_inputs : Net(Msg), List(Hunt3.Entry), List(U64), U64 -> (Net(Msg), List(Hunt3.Entry), List(U64))
drain_inputs = |net, book, seen, now| {
	(net1, msg, got) = net.recv(now, empty_msg)
	if got {
		drain_inputs(net1, Hunt3.put(book, msg.step, Hunter, msg.pad), poke(seen, msg.step % seen.len(), msg.seen), now)
	} else {
		(net1, book, seen)
	}
}

drain_states : Net(Msg), { step : U64, pose : Phys.Pose }, U64 -> (Net(Msg), { step : U64, pose : Phys.Pose })
drain_states = |net, remote, now| {
	(net1, msg, got) = net.recv(now, empty_msg)
	if got {
		drain_states(net1, { step: msg.seen, pose: msg.at }, now)
	} else {
		(net1, remote)
	}
}

# A server snapshot came: the client corrects (`Sim.correct`) and measures the prediction error.
receive : Sim(Port), Parcel, List(Seen), Stats, U64 -> (Sim(Port), Parcel, Stats)
receive = |a, parcel, predicted, stats, now|
	if !parcel.on or parcel.at > now {
		(a, parcel, stats)
	} else {
		n = parcel.step
		mine = predicted.get(n % predicted.len()) ?? empty_seen
		known = mine.step == n
		same = known and parcel.hash != 0 and mine.hash == parcel.hash
		a1 = a.correct(if (same) a.now() else n, parcel.bytes)
		hunter = Hunt3.snapshot_pose(parcel.bytes, Hunt3.roles.hunter) ?? Phys.identity
		hider = Hunt3.snapshot_pose(parcel.bytes, Hunt3.roles.hider) ?? Phys.identity
		e = if (known) Hunt3.distance(hunter, mine.hunter) else 0
		d = if (known) Hunt3.distance(hider, mine.hider) else 0
		mm = (e * 1000).to_u32_wrap()
		dm = (d * 1000).to_u32_wrap()
		next = {
			..stats,
			snapshots: stats.snapshots + 1,
			corrections: if (same) stats.corrections else stats.corrections + 1,
			err_mm: stats.err_mm.max(mm),
			hider_err_mm: stats.hider_err_mm.max(dm),
		}
		(a1, { ..parcel, on: False }, next)
	}

# True when every running gameplay world is ready and, in lockstep, both pads of the step came.
ready : W -> (W, Bool)
ready = |w| {
	{ phys, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near } = w
	if !phys.armed {
		return ({ phys, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }, False)
	}
	{ ports, armed, a, b, fx, mirror, filled, serving, debris } = phys
	(a1, ga) = Link.ready(a)
	match g.mode {
		Lockstep => {
			(b1, gb) = Link.ready(b)
			(_, ia) = Hunt3.entry(g.book_a, a1.now())
			(_, ib) = Hunt3.entry(g.book_b, b1.now())
			waits = ga and gb and !(ia and ib)
			({ phys: { ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris }, game: g, stats: { ..stats, net_holds: if (waits) stats.net_holds + 1 else stats.net_holds }, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }, ga and gb and ia and ib)
		}
		Server => {
			(b1, gb) = Link.ready(b)
			({ phys: { ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris }, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }, ga and gb)
		}
		_ => ({ phys: { ports, armed, a: a1, b, fx, mirror, filled, serving, debris }, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }, ga)
	}
}

# Gate the gameplay worlds: lockstep compares the two view hashes; server mode keeps the client view.
gate : W, List(Phys.Event) -> (W, List(Phys.Event))
gate = |w, events| {
	{ phys, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near } = w
	{ ports, armed, a, b, fx, mirror, filled, serving, debris } = phys
	(a1, found, dropped) = Link.gate(a, events)
	(b1, got_b) = if (g.mode == Local) (b, Ready(0)) else b.gate()
	lost_b =
		match got_b {
			Lost(_) => 1
			_ => 0
		}
	lost = stats.lost + lost_b + (if (dropped) 1 else 0)
	va = a1.view_step()
	vb = b1.view_step()
	pair = g.mode == Lockstep and va == vb and va > 0
	differ = pair and (a1.hash(va) ?? 0) != (b1.hash(vb) ?? 1)
	stats1 = { ..stats, lost, compared: if (pair) stats.compared + 1 else stats.compared, different: if (differ) stats.different + 1 else stats.different }
	{ mode, score_a, score_b, yaw, pitch, view: shown, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad } = g
	predicted1 = if (mode == Server) note_view(predicted, a1) else predicted
	({ phys: { ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris }, game: { mode, score_a, score_b, yaw, pitch, view: shown, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted: predicted1, last_pad }, stats: stats1, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }, found)
}

# `list` with `v` at `i`; past the end it is left out. `list.set(i, v) ?? list` would keep a
# second reference to the list, so that every write copied the whole list.
poke : List(a), U64, a -> List(a)
poke = |list, i, v|
	if i < list.len() {
		list.set(i, v) ?? []
	} else {
		list
	}

note_view : List(Seen), Sim(Port) -> List(Seen)
note_view = |predicted, a| {
	v = a.view_step()
	h = a.pose(Hunt3.roles.hunter) ?? Phys.identity
	d = a.pose(Hunt3.roles.hider) ?? Phys.identity
	poke(predicted, v % predicted.len(), { step: v, hunter: h, hider: d, hash: a.hash(v) ?? 0 })
}

# Once a step: the pads and shots of the mode, the camera toggle, then the entities follow the
# views and the marker goes to a hit.
react : W, Game.Ctx(Actions(Act)) -> W
react = |w, c| {
	{ phys, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near } = w
	(phys1, g1, stats1) =
		match g.mode {
			Local => local_step(phys, g, stats, c)
			Lockstep => lock_step(phys, g, stats, c)
			Server => server_step(phys, g, stats, c)
			Menu => (phys, g, stats)
		}
	shown = if (c.input.pressed(View)) toggle(g1.view) else g1.view
	t1 = Link.follow(t, phys1.a)
	m1 = Link.follow(m, phys1.a)
	bits1 = Link.follow(bits, phys1.fx)
	k1 = if (g1.score_a.burst) k.each(g1.score_a, mark) else k
	{ phys: phys1, game: { ..g1, view: shown }, stats: stats1, things: t1, me: m1, marks: k1, room, bits: bits1, drape, debris_gpu, near }
}

toggle : [First, Third] -> [First, Third]
toggle = |v|
	match v {
		First => Third
		Third => First
	}

mark : Thing, Hunt3.Score -> Thing
mark = |t, sc| {
	colour = if (sc.hit_found) 0xFF00_E0FF else 0xFF20_20FF
	{ ..t, x: sc.hit.x, y: sc.hit.y, z: sc.hit.z, look: { ..t.look, colour } }
}

local_step : Worlds, Match, Stats, Game.Ctx(Actions(Act)) -> (Worlds, Match, Stats)
local_step = |p, g, stats, c| {
	{ ports, armed, a, b, fx, mirror, filled, serving, debris } = p
	{ mode, score_a, score_b, yaw, pitch, view: shown, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad } = g
	pad = key_pad(c.input, yaw, pitch)
	bot = Hunt3.bot(a.now(), a, Hunt3.roles)
	(a1, score_a1) = Hunt3.play(a, Hunt3.roles, score_a, pad, bot)
	({ ports, armed, a: a1, b, fx, mirror, filled, serving, debris }, { mode, score_a: score_a1, score_b, yaw: pad.yaw, pitch: pad.pitch, view: shown, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad }, looked(stats, pad, yaw, pitch))
}

looked : Stats, Hunt3.Pad, F32, F32 -> Stats
looked = |stats, pad, yaw, pitch| if (pad.yaw != yaw or pad.pitch != pitch) { ..stats, looks: stats.looks + 1 } else stats

pad_msg : U64, Hunt3.Pad, U64 -> Msg
pad_msg = |step, pad, seen| { ..empty_msg, step, pad, seen }

# Lockstep: each peer books its pad for `input_delay` steps later, sends it, and plays its book.
# The camera turns at once; the pad of the look takes effect in the booked step.
lock_step : Worlds, Match, Stats, Game.Ctx(Actions(Act)) -> (Worlds, Match, Stats)
lock_step = |p, g, stats, c| {
	{ ports, armed, a, b, fx, mirror, filled, serving, debris } = p
	{ mode, score_a, score_b, yaw, pitch, view: shown, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad } = g
	m = a.now()
	pad = key_pad(c.input, yaw, pitch)
	bot = Hunt3.bot(b.now(), b, Hunt3.roles)
	at = m + input_delay
	book_a1 = Hunt3.put(book_a, at, Hunter, pad)
	book_b1 = Hunt3.put(book_b, b.now() + input_delay, Hider, bot)
	to_b1 = to_b.send(frame + lock_lag(to_b.sends()), pad_msg(at, pad, 0))
	to_a1 = to_a.send(frame + lock_lag(to_a.sends()), pad_msg(b.now() + input_delay, bot, 0))
	(ea, _) = Hunt3.entry(book_a1, m)
	(eb, _) = Hunt3.entry(book_b1, b.now())
	(a1, score_a1) = Hunt3.play(a, Hunt3.roles, score_a, ea.hunter, ea.hider)
	(b1, score_b1) = Hunt3.play(b, Hunt3.roles, score_b, eb.hunter, eb.hider)
	({ ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris }, { mode, score_a: score_a1, score_b: score_b1, yaw: pad.yaw, pitch: pad.pitch, view: shown, frame, book_a: book_a1, book_b: book_b1, seen_b, to_a: to_a1, to_b: to_b1, parcel, remote, predicted, last_pad }, looked(stats, pad, yaw, pitch))
}

# Server mode: the client (a) predicts and sends its pads; the server (b) validates shots and
# sends states and snapshots.
server_step : Worlds, Match, Stats, Game.Ctx(Actions(Act)) -> (Worlds, Match, Stats)
server_step = |p, g, stats, c| {
	{ ports, armed, a, b, fx, mirror, filled, serving: _, debris } = p
	{ mode, score_a, score_b, yaw, pitch, view: shown, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad } = g
	m = a.now()
	pad = key_pad(c.input, yaw, pitch)
	(a1, score_a1) = Hunt3.predict(a, Hunt3.roles, score_a, pad, remote.pose)
	to_b1 = to_b.send(frame + net_delay, pad_msg(m, pad, remote.step))
	serving = m > lead
	n = b.now()
	(e, _) = Hunt3.entry(book_b, n)
	got = e.step == n and e.got_hunter
	pad_s = if (got) e.hunter else { ..last_pad, jump: False }
	seen = seen_b.get(n % seen_b.len()) ?? 0
	newest = b.view_step()
	at = if (seen > 0 and seen <= newest and seen + 30 >= newest) seen else newest
	(b1, score_b1, to_a1) = if (serving) serve(b, at, score_b, pad_s, frame, to_a) else (b, score_b, to_a)
	late = if (serving and !got) stats.late_inputs + 1 else stats.late_inputs
	stats1 = looked({ ..stats, late_inputs: late }, pad, yaw, pitch)
	({ ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris }, { mode, score_a: score_a1, score_b: score_b1, yaw: pad.yaw, pitch: pad.pitch, view: shown, frame, book_a, book_b, seen_b, to_a: to_a1, to_b: to_b1, parcel, remote, predicted, last_pad: pad_s }, stats1)
}

serve : Sim(Port), U64, Hunt3.Score, Hunt3.Pad, U64, Net(Msg) -> (Sim(Port), Hunt3.Score, Net(Msg))
serve = |b, at, score, pad, frame, net| {
	n = b.now()
	d = b.pose(Hunt3.roles.hider) ?? Hunt3.hider_spec.at
	state = { ..empty_msg, step: n, seen: b.view_step(), at: d, found: score.found }
	bot = Hunt3.bot(n, b, Hunt3.roles)
	(b1, score1) = Hunt3.play_at(b, at, Hunt3.roles, score, pad, bot)
	(b2, _) = if (n % snapshot_every == 0) b1.snapshot() else (b1, 0)
	(b2, score1, net.send(frame + net_delay, state))
}

# The effects world (its bodies once, the proxies of the props and the hunter, debris after a
# hit), the gameplay seals, the curtains, then the effects step.
seal : W, Encoder, Frame.Arrivals, List(Phys.Event) -> (W, Encoder, List(Phys.Event))
seal = |w, post, mail, events| {
	{ phys, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near } = w
	{ ports, armed, a, b, fx, mirror, filled, serving, debris } = phys
	fx1 = if (filled) fx else fill(fx)
	(mirror1, fx3) = if (fx1.can_run()) proxies(mirror, a, fx1) else (mirror, fx1)
	hit = g.score_a.burst
	fx4 = burst(fx3, g.score_a, Camera.forward(g.yaw, g.pitch), debris, 0)
	(a1, post1) = Link.seal(a, post, mail)
	(b1, post2) = if (g.mode == Lockstep or serving) Link.seal(b, post1, mail) else (b, post1)
	(drape1, post3, near1) = sway(drape, a1, post2, near)
	# The readbacks of the effects world are in since the start of the turn (`match_phase`).
	(fx5, post4, found) = Link.fx(fx4, post3, mail, events)
	debris1 = if (hit) (debris + burst_size) % debris_count else debris
	stats1 = { ..stats, bursts: if (hit) stats.bursts + 1 else stats.bursts, mirrors: mirror1.count().to_u32_wrap(), fx_steps: fx5.now().to_u32_wrap() }
	({ phys: { ports, armed, a: a1, b: b1, fx: fx5, mirror: mirror1, filled: True, serving, debris: debris1 }, game: g, stats: stats1, things: t, me: m, marks: k, room, bits, drape: drape1, debris_gpu, near: near1 }, post4, found)
}

# Bring the proxies up to the gameplay view. Only in a step that the effects world can seal: the
# drives of held steps would pile up in its batch (a slow GPU holds it for many steps), and the
# batch would grow.
proxies : Mirror, Sim(Port), Sim(Fx) -> (Mirror, Sim(Fx))
proxies = |mirror, a, fx| {
	(mirror1, fx1) = mirror.update_as(a, fx, mirror_rule, proxy_shape)
	(mirror1, fx1.drive(hunter_proxy, Place(a.pose(Hunt3.roles.hunter) ?? hunter_box.at)))
}

# The effects world's bodies: debris first (they report, so they take the low slots), the room,
# then the hunter's proxy (`hunter_proxy` is its handle).
fill : Sim(Fx) -> Sim(Fx)
fill = |s| {
	(s1, _) = add_room(add_debris(s, 0), 0).add(hunter_box)
	s1
}

add_debris : Sim(Fx), U64 -> Sim(Fx)
add_debris = |s, i|
	if i < debris_count {
		(s1, _) = s.add(debris_spec(i))
		add_debris(s1, i + 1)
	} else {
		s
	}

add_room : Sim(Fx), U64 -> Sim(Fx)
add_room = |s, i|
	if i < Hunt3.room {
		sp = Hunt3.specs.get(i) ?? Hunt3.hider_spec
		(s1, _) = s.add({ ..sp, layer: 1, mask: 3 })
		add_room(s1, i + 1)
	} else {
		s
	}

# A burst of debris just before the hit of this step, along the look `dir`. With no hit it
# drives `none`, which does nothing.
burst : Sim(Fx), Hunt3.Score, { x : F32, y : F32, z : F32 }, U64, U64 -> Sim(Fx)
burst = |s, score, dir, next, k|
	if k < burst_size {
		body = if (score.burst) Phys.Body.make(((next + k) % debris_count).to_u32_wrap(), 0) else none
		side = (k % 3).to_f32() - 1
		up = (k / 3).to_f32()
		at = { ..Phys.identity, x: score.hit.x - 0.2 * dir.x + 0.12 * side, y: score.hit.y - 0.2 * dir.y + 0.12 * up, z: score.hit.z - 0.2 * dir.z + 0.12 * side }
		kick = Kick({ ix: 0.004 * side - 0.004 * dir.x, iy: 0.008 + 0.002 * up, iz: -0.004 * side - 0.004 * dir.z })
		burst(s.drive(body, Place(at)).drive(body, kick), score, dir, next, k + 1)
	} else {
		s
	}

# The curtains: their first positions once, then one step each. Each mirrors the bodies of the
# gameplay world near it.
sway : Drape, Sim(Port), Encoder, List((Phys.Body, Phys.Shape)) -> (Drape, Encoder, List((Phys.Body, Phys.Shape)))
sway = |drape, world, list, near| {
	(fixed, cloths, placed) = apart(drape)
	if cloths.is_empty() {
		return ({ fixed, cloths, placed }, list, near)
	}
	# `init` writes into the pen and keeps the cloth.
	first =
		if placed {
			list
		} else {
			match (cloths.get(0), cloths.get(1)) {
				(Ok(left), Ok(right)) => left.init(right.init(list))
				_ => list
			}
		}
	wind = wind_at(world.now())
	near1 = gather(near, world, left_at)
	(cloths1, list1) = blow(cloths, 0, world, near1, wind, first)
	near2 = gather(near1, world, right_at)
	(cloths2, list2) = blow(cloths1, 1, world, near2, wind, list1)
	({ fixed, cloths: cloths2, placed: True }, list2, near2)
}

# One step of curtain `i`, out of the list while it changes: the third cloth holds its place.
blow : List(Sheet), U64, Sim(Port), List((Phys.Body, Phys.Shape)), { x : F32, y : F32, z : F32 }, Encoder -> (List(Sheet), Encoder)
blow = |cloths, i, world, near, wind, list|
	match cloths.get(2) {
		Ok(holder) => {
			{ list: held, prev } = take(cloths, i, holder)
			(cloth, list1) = prev.mirror_all(world, near).set_wind(wind).step(list, step_dt)
			(held.set(i, cloth) ?? [], list1)
		}
		Err(_) => (cloths, list)
	}

# Cloth `i` out of the list, with `holder` in its place.
take : List(Sheet), U64, Sheet -> { list : List(Sheet), prev : Sheet }
take = |cloths, i, holder| cloths.replace(i, holder) ?? { list: [], prev: holder }

# The parts of the curtains. It is a function of its own, so the `Drape` is gone before a cloth
# changes.
apart : Drape -> ([Loading, On(Box(Drawn))], List(Sheet), Bool)
apart = |{ fixed, cloths, placed }| (fixed, cloths, placed)

step_dt : F32
step_dt = 0.016666668

# A light wind with gusts, toward +z and a little sideways.
wind_at : U64 -> { x : F32, y : F32, z : F32 }
wind_at = |tick| {
	t = tick.to_f32() * step_dt
	{ x: 0.6 * Math.sin(0.6 * t), y: 0, z: 1.0 + 1.2 * Math.sin(1.9 * t) }
}

# The most bodies a curtain mirrors (the collider limit of `cloth`).
near_cap : U64
near_cap = 16

# The props, the hider and the hunter near the curtain at `at`, refilled into `near`.
gather : List((Phys.Body, Phys.Shape)), Sim(Port), { x : F32, z : F32 } -> List((Phys.Body, Phys.Shape))
gather = |near, world, at|
	world.fold_bodies(
		near.clear(),
		|acc, body, p|
			if body.slot().to_u64() >= Hunt3.room and (p.x - at.x).abs() < 2.0 and (p.z - at.z).abs() < 1.5 and acc.len() < near_cap {
				match world.shape(body) {
					Ok(shape) => acc.append((body, shape))
					Err(_) => acc
				}
			} else {
				acc
			},
	)

hud_of : (Stats -> U32) -> (W -> U64)
hud_of = |f| |w| f(w.stats).to_u64()

mode_code : Mode -> U64
mode_code = |mode|
	match mode {
		Menu => 0
		Local => 1
		Lockstep => 2
		Server => 3
	}

# The steps that the gameplay worlds held.
hold_total : Worlds -> U64
hold_total = |p| p.a.hold_count() + p.b.hold_count()

view_code : [First, Third] -> U64
view_code = |v|
	match v {
		First => 1
		Third => 3
	}

game : Game.Spec(W, Actions(Act), {}, [Nothing], RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 1,
	cues: { room: 1, window: 0 },
	stores: [Game.store3("things", things), Game.store3("me", me), Game.store3("marks", marks), Game.store3("bits", bit_lens)],
	phases: [match_phase],
	huds: [
		Game.hud("mode", |w| mode_code(w.game.mode)),
		Game.hud("steps", |w| w.phys.a.now()),
		Game.hud("found", |w| w.game.score_a.found),
		Game.hud("wrong", |w| w.game.score_a.wrong),
		Game.hud("shots", |w| w.game.score_a.shots),
		Game.hud("hp", |w| w.game.score_a.hunter_hp),
		Game.hud("rounds", |w| w.game.score_a.rounds),
		Game.hud("view", |w| view_code(w.game.view)),
		Game.hud("serverfound", |w| w.game.score_b.found),
		Game.hud("servershots", |w| w.game.score_b.shots),
		Game.hud("compared", hud_of(|s| s.compared)),
		Game.hud("different", hud_of(|s| s.different)),
		Game.hud("netholds", hud_of(|s| s.net_holds)),
		Game.hud("lost", hud_of(|s| s.lost)),
		Game.hud("holds", |w| hold_total(w.phys)),
		Game.hud("contacts", hud_of(|s| s.contacts)),
		Game.hud("looks", hud_of(|s| s.looks)),
		Game.hud("sparks", hud_of(|s| s.sparks)),
		Game.hud("bursts", hud_of(|s| s.bursts)),
		Game.hud("snapshots", hud_of(|s| s.snapshots)),
		Game.hud("corrections", hud_of(|s| s.corrections)),
		Game.hud("errmm", hud_of(|s| s.err_mm)),
		Game.hud("hidererrmm", hud_of(|s| s.hider_err_mm)),
		Game.hud("lateinputs", hud_of(|s| s.late_inputs)),
		Game.hud("mirrors", hud_of(|s| s.mirrors)),
		Game.hud("fxgpu", |w| fx_on_gpu(w.phys)),
		Game.hud("fxsteps", hud_of(|s| s.fx_steps)),
		Game.hud("curtains", |w| curtains_on(w.drape)),
	],
	merge: Actions.merge,
}

# 1 when the effects world is on the GPU. It is read from the world, so it shows with no step.
fx_on_gpu : Worlds -> U64
fx_on_gpu = |p| if (p.fx.caps().determinism == Device) 1 else 0

curtains_on : Drape -> U64
curtains_on = |d|
	match d.fixed {
		On(_) => 1
		Loading => 0
	}

# One pass into the canvas with 4 samples, and no shadows.
picture : Stage.Config
picture = { ..Stage.light_solid, tone: Clamp, shadows: NoShadows, clear: { r: 0.55, g: 0.7, b: 0.9, a: 1 } }

# The sun from above and behind the hunter's start, so the faces toward the start are lit.
sun : Stage.Light
sun = Sun({ toward: { x: 0.3, y: 1.0, z: -0.6 }, colour: { x: 0.77, y: 0.77, z: 0.77 }, casts: False })

sky : Stage.Light
sky = Ambient({ up: { x: 0.05, y: 0.05, z: 0.05 }, down: { x: 0.05, y: 0.05, z: 0.05 } })

Game3 : Kit(W, Act, {}, [Nothing])

spec : Kit.Spec(W, Act, {}, [Nothing])
spec = { canvas: "board", picture, keys, game, start: start_world, show, models: Kit.draw_models, no_gpu: Kit.run_without_gpu, contexts }

Model : { kit : Game3, note : Str }

kit : Lens(Model, Game3)
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop, services: [RoccoWorker.phys] }

drag_layer : Bindings.Layer
drag_layer = Bindings.layer(keys, "drag")

locked_layer : Bindings.Layer
locked_layer = Bindings.layer(keys, "locked")

# The look follows the pointer lock.
contexts : Mapper(Act), Controls -> Mapper(Act)
contexts = |m, c| {
	locked = c.pointer_locked()
	Mapper.turn_on(Mapper.turn_on(m, locked_layer, locked), drag_layer, !locked)
}

# The effects world takes the readbacks of the frame.
fx_turned : W, [Vsync, Arrival(U32)], Frame.Arrivals -> W
fx_turned = |w, kind, readbacks| {
	{ phys, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near } = w
	{ ports, armed, a, b, fx, mirror, filled, serving, debris } = phys
	{ phys: { ports, armed, a, b, fx: Link.turn(fx, kind, readbacks), mirror, filled, serving, debris }, game: g, stats, things: t, me: m, marks: k, room, bits, drape, debris_gpu, near }
}

with_world : Game3, (W -> W) -> Game3
with_world = |k, f| { ..k, game: { ..k.game, user: f(k.game.user) } }

with_user : Model, (W -> W) -> Model
with_user = |m, f| { ..m, kit: with_world(m.kit, f) }

start_world : {} -> W
start_world = |{}| {
	hunter = Hunt3.roles.hunter.slot().to_u64()
	(ca, cb) = configs(Local)
	{
		phys: {
			ports: { a: 0, b: 0, open: 0 },
			armed: False,
			a: start_of(ca, Port.new(0)),
			b: start_of(cb, Port.new(0)),
			fx: cpu_fx,
			mirror: Mirror.new(64),
			filled: False,
			serving: False,
			debris: 0,
		},
		game: {
			mode: Menu,
			score_a: Hunt3.start_score,
			score_b: Hunt3.start_score,
			yaw: 0,
			pitch: 0,
			view: First,
			frame: 0,
			book_a: Hunt3.book(ring),
			book_b: Hunt3.book(ring),
			seen_b: List.repeat(0, ring),
			to_a: Net.new(64, empty_msg),
			to_b: Net.new(64, empty_msg),
			parcel: { on: False, at: 0, step: 0, hash: 0, bytes: List.with_capacity(8192) },
			remote: { step: 0, pose: Hunt3.hider_spec.at },
			predicted: List.repeat(empty_seen, ring),
			last_pad: Hunt3.idle,
		},
		stats: { compared: 0, different: 0, net_holds: 0, lost: 0, contacts: 0, looks: 0, sparks: 0, snapshots: 0, corrections: 0, err_mm: 0, hider_err_mm: 0, late_inputs: 0, bursts: 0, mirrors: 0, fx_steps: 0 },
		things: spawn_range(Store.with_capacity3(40), Hunt3.room, Hunt3.specs.len(), hunter),
		me: spawn_range(Store.with_capacity3(1), hunter, hunter + 1, 0),
		marks: Store.with_capacity3(1).spawn3(marker).0,
		room: spawn_range(Store.with_capacity3(Hunt3.room), 0, Hunt3.room, Hunt3.room),
		bits: spawn_bits(Store.with_capacity3(debris_count), 0),
		drape: { fixed: Loading, cloths: [], placed: False },
		debris_gpu: NoDebris,
		near: List.with_capacity(near_cap),
	}
}

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.run!(|io| RoccoGpu.run!(io, scene!, |m, note| { ..m, note: "no GPU: ${note}" }))
	ctx.run!(open!)
	started = Kit.start!(ctx, spec, kit)
	{ kit: { ..started, enc: roomy(started.enc, list_words) }, note: "" }
}

# The load task of the gameplay worlds: open two services, one for world a and one for world b.
open! : Io(Model) => Try({}, [Canceled])
open! = |io| {
	match RoccoWorker.open!(io, RoccoWorker.phys, Service.start_bytes([])) {
		Ok(port) => io.write!(|m| with_user(m, |w| arm(set_port(w, A, port))))
		Err(message) => io.write!(|m| { ..m, note: message })
	}
	match RoccoWorker.open!(io, RoccoWorker.phys, Service.start_bytes([])) {
		Ok(port) => io.write!(|m| with_user(m, |w| arm(set_port(w, B, port))))
		Err(message) => io.write!(|m| { ..m, note: message })
	}
	Ok({})
}

# The interpolated pose of the hunter, for the camera.
hunter_pose : Store(Thing), F32 -> Phys.Pose
hunter_pose = |s, alpha| s.fold_drawn3(alpha, Phys.identity, |_, _, _, p| p)

show : W, Show -> Show
show = |w, s| {
	parts = s.parts()
	camera = Hunt3.camera(hunter_pose(w.me, parts.alpha), w.game.yaw, w.game.pitch, w.game.view)
	lit = Show.make(parts).eye(Deep(camera)).light(sun).light(sky).models(w.room).models(w.things).models(w.marks)
	bitted = draw_bits(lit, w)
	# The body of the hunter shows only from behind.
	all = if (w.game.view == Third) bitted.models(w.me) else bitted
	draw_curtains(all, w.drape)
}

# The debris. A GPU effects world gives no poses back: draw its body buffer, once it has sealed
# a step (before that the records are zero). Else draw the entities that follow the CPU world.
draw_bits : Show, W -> Show
draw_bits = |s, w|
	match w.debris_gpu {
		FromGpu(boxed) if w.phys.fx.caps().determinism == Device =>
			if w.phys.fx.now() <= 1 {
				s
			} else {
				match w.phys.fx.backend_of().bodies() {
					Ok(found) => {
						d = Box.unbox(boxed)
						draw_thirds(s, d.streams, if (found.buf.id == d.a) d.group_a else d.group_b, found.layout)
					}
					Err(Unused) => s
				}
			}
		_ => s.models(w.bits)
	}

# A stream has one look, and every third piece of debris is a ball: draw each third of the slots
# with a stride of 3 records (`thirds`). Slots 0, 3, 6, ... are the balls.
draw_thirds : Show, Streams.Handles, U64, Streams.Layout -> Show
draw_thirds = |s, streams, group, layout| {
	parts = s.parts()
	ball = bit_of(0).look
	cube = bit_of(1).look
	part = |stage, k, look| Streams.stream(
		stage,
		streams,
		parts.art.models(),
		parts.library,
		{ group, offset: k * layout.stride.to_u64(), count: ((debris_count + 2 - k) // 3).to_u32_wrap(), layout: thirds(layout), look, casts: False },
	)
	Show.make({ ..parts, stage: part(part(part(parts.stage, 0, ball), 1, cube), 2, cube) })
}

# The layout of every third record of a body buffer.
thirds : Streams.Layout -> Streams.Layout
thirds = |layout| { ..layout, stride: 3 * layout.stride }

# The curtain meshes: the buffers of the last step, with the fixed index buffer. Before the first
# step of the curtains there is nothing to draw.
draw_curtains : Show, Drape -> Show
draw_curtains = |s, drape|
	match (drape.fixed, drape.cloths.get(0), drape.cloths.get(1)) {
		(On(fixed), Ok(left), Ok(right)) =>
			if drape.placed {
				parts = s.parts()
				d = Box.unbox(fixed)
				one = draw_curtain(parts.stage, parts.art.models(), d, left, d.left_groups)
				Show.make({ ..parts, stage: draw_curtain(one, parts.art.models(), d, right, d.right_groups) })
			} else {
				s
			}
		_ => s
	}

draw_curtain : Stage, Models.Handles, Drawn, Sheet, Groups -> Stage
draw_curtain = |stage, models, d, sheet, groups|
	Streams.mesh(
		stage,
		d.streams,
		models,
		{
			groups: if (sheet.side() == A) groups.a else groups.b,
			positions: Cloth.layout,
			normals: Cloth.layout,
			indices: { buffer: d.indices, format: Index16, count: d.count },
			colour: curtain_colour,
			casts: False,
		},
	)

# The buffers of the curtains and of the effects world, and the bind groups that draw them. Then
# the effects world: on the GPU when one takes it.
scene! : Io(Model) => Try({}, GpuDevice.Error)
scene! = |io| {
	screen = RoccoGpu.open!(io, "board")?
	{ device, render, surface: _ } = screen
	config = Stage.fit(picture, render.caps!()?)
	streams = Streams.handles(RoccoGpu.make!(screen, Streams.kit(config))?)
	gpu = Gpu.on(device)
	left = Cloth.new!(device, gpu, curtain(left_at.x, left_at.z), |buf| buf.id)
	right = Cloth.new!(device, gpu, curtain(right_at.x, right_at.z), |buf| buf.id)
	cloth = curtain(left_at.x, left_at.z)
	indices = device.upload!({ usage: [Index], owner: App }, Cloth.indices(cloth))?
	match (left, right) {
		(Ok(l), Ok(r)) =>
			match (l.normals(), r.normals()) {
				(Ok(ln), Ok(rn)) => {
					left_groups = groups!(screen, config, l, ln.id)?
					right_groups = groups!(screen, config, r, rn.id)?
					fixed = Box.box({ left_groups, right_groups, streams, indices: indices.id, count: Cloth.index_count(cloth) })
					hung = { fixed: On(fixed), cloths: [l, r, l], placed: False }
					io.write!(|m| with_user(m, |w| { ..w, drape: hung }))
				}
				_ => io.write!(|m| { ..m, note: "curtains refused" })
			}
		_ => io.write!(|m| { ..m, note: "curtains refused" })
	}
	back = GpuBack.new!(gpu, fx_gpu_config, fx_options, |buf| buf.id)
	match back {
		Ok(made) => {
			# The first two buffers of the store are the two of the bodies.
			handles = made.store().handles()
			a = handles.get(0) ?? 0
			group_a = RoccoGpu.make!(screen, Streams.stream_group(config, a))?
			group_b = RoccoGpu.make!(screen, Streams.stream_group(config, handles.get(1) ?? 0))?
			debris_gpu = FromGpu(Box.box({ streams, a, group_a: group_a.groups.get(0) ?? 0, group_b: group_b.groups.get(0) ?? 0 }))
			io.write!(|m| with_user(m, |w| { ..w, debris_gpu }))
		}
		Err(_) => {}
	}
	note =
		match back {
			Ok(_) => ""
			Err(Refused(why)) => "effects on the CPU: ${Str.join_with(why, "; ")}"
			Err(Failed(e)) => "effects on the CPU: ${GpuDevice.message(e)}"
		}
	match Auto.choose(fx_need, Web, back, Err(Unavailable), Inline.new([])) {
		Ok(chosen) => io.write!(|m| { ..with_user(m, |w| install_fx(w, chosen)), note })
		Err(Refused(why)) => io.write!(|m| { ..m, note: Str.join_with(why, "; ") })
	}
	Ok({})
}

groups! : RoccoGpu.Screen(Model), Stage.Config, Sheet, U64 => Try(Groups, GpuDevice.Error)
groups! = |screen, config, sheet, normals| {
	pair = sheet.buffers()
	a = RoccoGpu.make!(screen, Streams.mesh_groups(config, { positions: pair.a.id, normals }))?
	b = RoccoGpu.make!(screen, Streams.mesh_groups(config, { positions: pair.b.id, normals }))?
	two = |made| { positions: made.groups.get(0) ?? 0, normals: made.groups.get(1) ?? 0 }
	Ok({ a: two(a), b: two(b) })
}

number : Str, (Model -> Str) -> View(Model)
number = |label, f| Html.scope("kit.game.user.${label}", text_of(f))

pick : Str, Mode -> View(Model)
pick = |id, mode| el("button", [attr("id", id), on_click_with(|m, _| with_user(m, |w| set_mode(w, mode)))], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("div", [], [pick("local", Local), pick("lockstep", Lockstep), pick("server", Server)]),
			el(
				"div",
				[attr("style", "position: relative; width: 800px; height: 600px")],
				[
					el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width: 800px; height: 600px; display: block"), Html.on_pointer_down({ capture: False, lock: True, samples: False }, |_, m| m)], []),
					el("div", [attr("id", "crosshair"), attr("style", "position: absolute; left: 50%; top: 50%; transform: translate(-50%, -50%); color: white; font: 20px monospace; pointer-events: none")], [text("+")]),
				],
			),
			el(
				"p",
				[attr("id", "hud")],
				[
					number("mode", |m| "mode ${mode_code(m.kit.game.user.game.mode).to_str()} "),
					number("steps", |m| "steps ${m.kit.game.user.phys.a.now().to_str()} "),
					number("found", |m| "found ${m.kit.game.user.game.score_a.found.to_str()} "),
					number("wrong", |m| "wrong ${m.kit.game.user.game.score_a.wrong.to_str()} "),
					number("shots", |m| "shots ${m.kit.game.user.game.score_a.shots.to_str()} "),
					number("hp", |m| "hp ${m.kit.game.user.game.score_a.hunter_hp.to_str()} "),
					number("rounds", |m| "rounds ${m.kit.game.user.game.score_a.rounds.to_str()} "),
					number("view", |m| "view ${view_code(m.kit.game.user.game.view).to_str()} "),
					number("lost", |m| "lost ${m.kit.game.user.stats.lost.to_str()} "),
					number("serverfound", |m| "serverfound ${m.kit.game.user.game.score_b.found.to_str()} "),
					number("servershots", |m| "servershots ${m.kit.game.user.game.score_b.shots.to_str()} "),
					number("compared", |m| "compared ${m.kit.game.user.stats.compared.to_str()} "),
					number("different", |m| "different ${m.kit.game.user.stats.different.to_str()} "),
					number("netholds", |m| "netholds ${m.kit.game.user.stats.net_holds.to_str()} "),
					number("holds", |m| "holds ${hold_total(m.kit.game.user.phys).to_str()} "),
					number("contacts", |m| "contacts ${m.kit.game.user.stats.contacts.to_str()} "),
					number("looks", |m| "looks ${m.kit.game.user.stats.looks.to_str()} "),
					number("sparks", |m| "sparks ${m.kit.game.user.stats.sparks.to_str()} "),
					number("bursts", |m| "bursts ${m.kit.game.user.stats.bursts.to_str()} "),
					number("snapshots", |m| "snapshots ${m.kit.game.user.stats.snapshots.to_str()} "),
					number("corrections", |m| "corrections ${m.kit.game.user.stats.corrections.to_str()} "),
					number("errmm", |m| "errmm ${m.kit.game.user.stats.err_mm.to_str()} "),
					number("hidererrmm", |m| "hidererrmm ${m.kit.game.user.stats.hider_err_mm.to_str()} "),
					number("lateinputs", |m| "lateinputs ${m.kit.game.user.stats.late_inputs.to_str()} "),
					number("mirrors", |m| "mirrors ${m.kit.game.user.stats.mirrors.to_str()} "),
					number("fxgpu", |m| "fxgpu ${fx_on_gpu(m.kit.game.user.phys).to_str()} "),
					number("fxsteps", |m| "fxsteps ${m.kit.game.user.stats.fx_steps.to_str()} "),
					number("curtains", |m| "curtains ${curtains_on(m.kit.game.user.drape).to_str()}"),
				],
			),
			el("p", [attr("id", "note")], [Html.scope("note", text_of(|m| m.note))]),
		],
	)
