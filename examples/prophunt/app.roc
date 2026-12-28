app [Model, main] {
	auto: "../../packages/phys-auto/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	gpu: "../../packages/phys-gpu/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	hunt: "hunt/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
	worker: "../../packages/phys-worker/main.roc",
}

import auto.Auto
import auto.Choose
import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import cpu.Inline
import draw.Pen
import game.Link
import game.Mirror
import gpu.GpuBack
import html.Html exposing [attr, el, on_click_with, text, text_of]
import hunt.Hunt
import hunt.Net
import input.Actions
import input.Binding
import input.Bindings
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
import text.Book

# Prop hunt on a 2D side view, in three modes: local, lockstep and server (see README.md).

# Screen pixels of a world unit, and the screen x and y of the world origin.
scale : F32
scale = 30

origin_x : F32
origin_x = 400

origin_y : F32
origin_y = 560

to_screen : Phys.Pose -> Store.Pose
to_screen = |p| { x: origin_x + p.x * scale, y: origin_y - p.y * scale, angle: -2.0 * Math.atan2({ x: p.qw, y: p.qz }) }

# The colour (0xBBGGRR), the size on the screen and the form of a sprite.
Look : { rgb : U32, size : F32, round : Bool }

# A body of a world as a sprite.
Thing := { at : Phys.Body, x : F32, y : F32, angle : F32, look : Look }.{
	pose : Thing -> Store.Pose
	pose = |t| { x: t.x, y: t.y, angle: t.angle }

	alive : Thing -> Bool
	alive = |_t| True

	body : Thing -> Phys.Body
	body = |t| t.at

	follow : Thing, Phys.Pose -> Thing
	follow = |t, p| {
		s = to_screen(p)
		{ ..t, x: s.x, y: s.y, angle: s.angle }
	}

	# A square has a dark edge of a tenth of its size on each side.
	draw : Thing, Pen, Store.Pose -> Pen
	draw = |{ look, .. }, pen, at| {
		rgb = look.rgb
		full = { image: Book.white, w: look.size, h: look.size, tint: rgb.bitwise_or(0xFF00_0000) }
		if look.round {
			pen.disc(full, at)
		} else {
			edge = rgb.shr_zf_wrap(1).bitwise_and(0x7F7F7F).bitwise_or(0xFF00_0000)
			pen.sprite({ ..full, tint: edge }, at).sprite({ ..full, w: look.size * 0.8, h: look.size * 0.8 }, at)
		}
	}
}

# The actions. `Move` and `Aim` hold axis values, so their indexes are below 8.
Act := [Move, Aim, Jump, Fire].{
	index : Act -> U64
	index = |a|
		match a {
			Move => 0
			Aim => 1
			Jump => 8
			Fire => 9
		}
}

# The arrows or A and D walk, up and down aim, Space jumps, F (held) fires.
keys : Bindings(Act)
keys = Bindings.new(
	[("move", Move), ("aim", Aim), ("jump", Jump), ("fire", Fire)],
	[
		{
			name: "hunter",
			modal: False,
			bindings: [
				Binding.on(Move, Key(ArrowRight)),
				Binding.scale(Binding.on(Move, Key(ArrowLeft)), -1),
				Binding.on(Move, Key(KeyD)),
				Binding.scale(Binding.on(Move, Key(KeyA)), -1),
				Binding.on(Aim, Key(ArrowUp)),
				Binding.scale(Binding.on(Aim, Key(ArrowDown)), -1),
				Binding.on(Jump, Key(Space)),
				Binding.on(Fire, Key(KeyF)),
			],
		},
	],
)

Mode : [Menu, Local, Lockstep, Server]

Fx : Auto(GpuDevice.Buffer, Encoder.Pipeline)

# A loopback message: a pad of a step, or the server's view step and hider pose.
Msg : { step : U64, pad : Hunt.Pad, seen : U64, x : F32, y : F32, qz : F32, qw : F32, found : U64 }

# A snapshot of the server on its way to the client.
Parcel : { on : Bool, at : U64, step : U64, hash : U64, bytes : List(U8) }

# What the client read in a view: its hunter, the hider and the state hash.
Seen : { step : U64, hx : F32, hy : F32, dx : F32, dy : F32, hash : U64 }

# The match: the mode, the roles, the scores of world a and world b, the loopback.
Match : {
	mode : Mode,
	roles : Hunt.Roles,
	score_a : Hunt.Score,
	score_b : Hunt.Score,
	face : F32,
	frame : U64,
	book_a : List(Hunt.Entry),
	book_b : List(Hunt.Entry),
	seen_b : List(U64),
	to_a : Net(Msg),
	to_b : Net(Msg),
	parcel : Parcel,
	remote : { step : U64, pose : Phys.Pose },
	predicted : List(Seen),
	last_pad : Hunt.Pad,
}

Stats : {
	compared : U64,
	different : U64,
	net_holds : U64,
	lost : U64,
	contacts : U64,
	sparks : U64,
	snapshots : U64,
	corrections : U64,
	err_mm : U64,
	hider_err_mm : U64,
	late_inputs : U64,
	bursts : U64,
	mirrors : U64,
	fx_gpu : U64,
	fx_steps : U64,
}

# The gameplay worlds a and b, the effects world and its mirrors of world a, then the match, the
# numbers of the line under the picture and the entities. `serving`: the server world runs in this
# step. `readbacks`: those of the frame, for the effects world on the GPU.
W : {
	ports : { a : U32, b : U32, open : U64 },
	armed : Bool,
	a : Sim(Port),
	b : Sim(Port),
	fx : Sim(Fx),
	mirror : Mirror,
	filled : Bool,
	serving : Bool,
	debris : U64,
	readbacks : Frame.Arrivals,
	game : Match,
	stats : Stats,
	things : Store(Thing),
	bits : Store(Thing),
}

Ev : [NoEvent]

Cue := [NoCue].{
	index : Cue -> U64
	index = |_| 0
}

G : Game.World(W, Ev, Cue)

things : Game.Lens(W, Store(Thing), b, c)
things = |w, b, f| {
	(a, c) = f(w.things, b)
	({ ..w, things: a }, c)
}

bits : Game.Lens(W, Store(Thing), b, c)
bits = |w, b, f| {
	(a, c) = f(w.bits, b)
	({ ..w, bits: a }, c)
}

# The whole world, for a phase that works on several parts of it.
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

debris_count : U64
debris_count = 40

decor_count : U64
decor_count = 12

burst_size : U64
burst_size = 8

base : Phys.Config
base = { ..Phys.config(32), dims: D2, keep: 32, hash_every: 1, events_cap: 64, asks_cap: 8, out: { poses: All, velocities: True } }

# The configs of world a and world b in each mode.
configs : Mode -> (Phys.Config, Phys.Config)
configs = |mode|
	match mode {
		Lockstep => ({ ..base, sync: Lockstep, latency: Fixed(2) }, { ..base, sync: Lockstep, latency: Fixed(2) })
		Server => ({ ..base, sync: Predict, latency: WhenReady({ max: 2 }), history: 64 }, { ..base, sync: Authority, latency: Fixed(2), history: 64 })
		_ => ({ ..base, latency: Fixed(2) }, { ..base, latency: Fixed(2) })
	}

fx_config : Phys.Config
fx_config = { ..Phys.config(96), dims: D2, class: Cosmetic, latency: Fixed(2), events_cap: 64, asks_cap: 4 }

fx_options : GpuBack.Options
fx_options = { ..GpuBack.options, cell: 1.0, grid: { w: 64, h: 32 }, origin: { x: -32.0, y: -8.0 }, tag: 0x4855 }

debris_spec : Phys.Spec
debris_spec = { kind: Dynamic, shape: Box({ hx: 0.1, hy: 0.1, hz: 0.1 }), material: 0, layer: 2, mask: 3, report: True, bullet: False, at: { ..Phys.identity, x: 0.0, y: -30.0 } }

decor_spec : Phys.Spec
decor_spec = { ..debris_spec, shape: Box({ hx: 0.15, hy: 0.15, hz: 0.15 }), report: False }

wall_spec : F32, F32, F32, F32 -> Phys.Spec
wall_spec = |hx, hy, x, y| { kind: Static, shape: Box({ hx, hy, hz: 1.0 }), material: 0, layer: 1, mask: 3, report: False, bullet: False, at: { ..Phys.identity, x, y } }

# What the effects world spawns: debris, decoration, the room, mirrors (boxes and circles).
fx_need : Choose.Need
fx_need = {
	config: fx_config,
	bodies: [
		debris_spec,
		decor_spec,
		wall_spec(13.0, 1.0, 0.0, -1.0),
		{ ..debris_spec, kind: Kinematic, shape: Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), report: False },
		{ ..debris_spec, kind: Kinematic, shape: Sphere({ r: 0.5 }), report: False },
	],
}

no_gpu : Try(GpuBack(GpuDevice.Buffer, Encoder.Pipeline), [Unavailable])
no_gpu = Err(Unavailable)

# The effects world on the CPU of the main thread, before the GPU world loads or when none does.
cpu_fx : Sim(Fx)
cpu_fx = start_of(fx_config, Auto.choose(fx_need, Web, no_gpu, Err(Unavailable), Inline.new([])) ?? crash "the CPU takes the effects world")

# Proxies of the gameplay bodies past the room, and not the hunter's capsule.
mirror_rule : Mirror.Rule
mirror_rule = { layer: 1, mask: 3, report: False, take: mirror_take }

mirror_take : Phys.Body, Phys.Shape -> Bool
mirror_take = |body, shape|
	body.slot() >= 3 and match shape {
		Capsule(_) => False
		_ => True
	}

# A handle that no body has.
none : Phys.Body
none = Phys.Body.make(0, 0xFFFFFFFF)

empty_msg : Msg
empty_msg = { step: 0, pad: Hunt.idle, seen: 0, x: 0, y: 0, qz: 0, qw: 1, found: 0 }

empty_seen : Seen
empty_seen = { step: 0, hx: 0, hy: 0, dx: 0, dy: 0, hash: 0 }

start_of : Phys.Config, b -> Sim(b) where [b.caps : b -> Phys.Caps]
start_of = |c, backend| Sim.start(c, backend) ?? crash "the world does not take this config"

# The looks of the bodies: the hunter, the hider, a crate and a barrel.
look_of : Phys.Spec, U64 -> Look
look_of = |sp, slot| {
	size =
		match sp.shape {
			Sphere(s) => 2 * s.r
			Box(b) => 2 * b.hx.max(b.hy)
			Capsule(c) => 2 * (c.r + c.half)
			_ => 1
		}
	px = (size * scale).to_u32_wrap().to_f32()
	if slot == 4 {
		{ rgb: 0x003838E8, size: px, round: True }
	} else if slot == 3 {
		{ rgb: 0x00306A9E, size: px, round: False }
	} else {
		match sp.shape {
			Sphere(_) => { rgb: 0x00A08860, size: px, round: True }
			_ => { rgb: 0x002B5A8B, size: px, round: False }
		}
	}
}

thing_of : U64 -> Thing
thing_of = |slot| {
	sp = Hunt.specs.get(slot) ?? Hunt.hider_spec
	{ at: Phys.Body.make(slot.to_u32_wrap(), 0), x: -100, y: -100, angle: 0, look: look_of(sp, slot) }
}

# Debris and decoration.
bit_of : U64 -> Thing
bit_of = |slot| {
	look : Look
	look = if (slot < debris_count) { rgb: 0x0040D0F0, size: 6, round: False } else { rgb: 0x0050B050, size: 9, round: False }
	{ at: Phys.Body.make(slot.to_u32_wrap(), 0), x: -100, y: -100, angle: 0, look }
}

spawn_things : Store(Thing), U64 -> Store(Thing)
spawn_things = |s, slot|
	if slot < Hunt.specs.len() {
		(s1, _) = s.spawn(thing_of(slot))
		spawn_things(s1, slot + 1)
	} else {
		s
	}

spawn_bits : Store(Thing), U64 -> Store(Thing)
spawn_bits = |s, slot|
	if slot < debris_count + decor_count {
		(s1, _) = s.spawn(bit_of(slot))
		spawn_bits(s1, slot + 1)
	} else {
		s
	}

# The pad of the keyboard hunter. `face` keeps the side of the last walk.
key_pad : Actions(Act), F32 -> Hunt.Pad
key_pad = |input, face| {
	move = input.axis1(Move)
	f = if (move > 0.1) 1 else if (move < -0.1) -1 else face
	{ move, aim: input.axis1(Aim), face: f, jump: input.pressed(Jump), fire: input.down(Fire), lock: False }
}

pad_msg : U64, Hunt.Pad, U64 -> Msg
pad_msg = |step, pad, seen| { ..empty_msg, step, pad, seen }

# The pads of steps 1 to `input_delay` (no one could send them).
prefill : List(Hunt.Entry), U64 -> List(Hunt.Entry)
prefill = |b, step|
	if step <= input_delay {
		prefill(Hunt.put(Hunt.put(b, step, Hunter, Hunt.idle), step, Hider, Hunt.idle), step + 1)
	} else {
		b
	}

# Start the worlds of the mode, when the mode is picked and both ports are open.
arm : W -> W
arm = |w| {
	{ ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt } = w
	if armed or g.mode == Menu or ports.open < 2 {
		return { ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt }
	}
	(ca, cb) = configs(g.mode)
	(a1, roles) = Hunt.arena(start_of(ca, Port.new(ports.a)))
	(b1, _) = Hunt.arena(start_of(cb, Port.new(ports.b)))
	game1 = { ..g, roles, book_a: prefill(g.book_a, 1), book_b: prefill(g.book_b, 1) }
	{ ports, armed: True, a: a1, b: b1, fx, mirror, filled, serving, debris, readbacks, game: game1, stats, things: t, bits: bt }
}

set_port : W, [A, B], U32 -> W
set_port = |w, which, id| {
	p = w.ports
	ports = match which {
		A => { ..p, a: id, open: p.open + 1 }
		B => { ..p, b: id, open: p.open + 1 }
	}
	{ ..w, ports }
}

set_mode : W, Mode -> W
set_mode = |w, mode| if (w.game.mode == Menu) arm({ ..w, game: { ..w.game, mode } }) else w

# The effects world that the load task chose.
install_fx : W, Fx -> W
install_fx = |w, chosen| { ..w, fx: start_of(fx_config, chosen), mirror: Mirror.new(64), filled: False, debris: 0 }

# ---- the frame order

# Start a turn: take the results, then what the loopback brings in this frame.
turned : W, [Vsync, Arrival(U32)], Frame.Arrivals -> W
turned = |w, kind, mail| {
	{ ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt } = w
	a1 = Link.turn(a, kind, mail)
	b1 = Link.turn(b, kind, mail)
	fx1 = Link.turn(fx, kind, readbacks)
	{ mode, roles, score_a, score_b, face, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad } = g
	now = frame + 1
	match mode {
		Lockstep => {
			(to_a1, book_a1) = drain_pads(to_a, book_a, now, Hider)
			(to_b1, book_b1) = drain_pads(to_b, book_b, now, Hunter)
			{ ports, armed, a: a1, b: b1, fx: fx1, mirror, filled, serving, debris, readbacks, game: { mode, roles, score_a, score_b, face, frame: now, book_a: book_a1, book_b: book_b1, seen_b, to_a: to_a1, to_b: to_b1, parcel, remote, predicted, last_pad }, stats, things: t, bits: bt }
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
			(a2, parcel2, stats1) = receive(a1, parcel1, predicted, roles, stats, now)
			{ ports, armed, a: a2, b: b2, fx: fx1, mirror, filled, serving, debris, readbacks, game: { mode, roles, score_a, score_b, face, frame: now, book_a, book_b: book_b1, seen_b: seen_b1, to_a: to_a1, to_b: to_b1, parcel: parcel2, remote: remote1, predicted, last_pad }, stats: stats1, things: t, bits: bt }
		}
		_ => { ports, armed, a: a1, b: b1, fx: fx1, mirror, filled, serving, debris, readbacks, game: { mode, roles, score_a, score_b, face, frame: now, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad }, stats, things: t, bits: bt }
	}
}

drain_pads : Net(Msg), List(Hunt.Entry), U64, [Hunter, Hider] -> (Net(Msg), List(Hunt.Entry))
drain_pads = |net, book, now, role| {
	(net1, msg, got) = net.recv(now, empty_msg)
	if got {
		drain_pads(net1, Hunt.put(book, msg.step, role, msg.pad), now, role)
	} else {
		(net1, book)
	}
}

drain_inputs : Net(Msg), List(Hunt.Entry), List(U64), U64 -> (Net(Msg), List(Hunt.Entry), List(U64))
drain_inputs = |net, book, seen, now| {
	(net1, msg, got) = net.recv(now, empty_msg)
	if got {
		drain_inputs(net1, Hunt.put(book, msg.step, Hunter, msg.pad), poke(seen, msg.step % seen.len(), msg.seen), now)
	} else {
		(net1, book, seen)
	}
}

drain_states : Net(Msg), { step : U64, pose : Phys.Pose }, U64 -> (Net(Msg), { step : U64, pose : Phys.Pose })
drain_states = |net, remote, now| {
	(net1, msg, got) = net.recv(now, empty_msg)
	if got {
		drain_states(net1, { step: msg.seen, pose: { ..Phys.identity, x: msg.x, y: msg.y, qz: msg.qz, qw: msg.qw } }, now)
	} else {
		(net1, remote)
	}
}

# A server snapshot came: the client corrects (`Sim.correct`) and measures the prediction error.
receive : Sim(Port), Parcel, List(Seen), Hunt.Roles, Stats, U64 -> (Sim(Port), Parcel, Stats)
receive = |a, parcel, predicted, roles, stats, now|
	if !parcel.on or parcel.at > now {
		(a, parcel, stats)
	} else {
		n = parcel.step
		mine = predicted.get(n % predicted.len()) ?? empty_seen
		known = mine.step == n
		same = known and parcel.hash != 0 and mine.hash == parcel.hash
		a1 = a.correct(if (same) a.now() else n, parcel.bytes)
		hunter = Hunt.snapshot_pose(parcel.bytes, roles.hunter) ?? Phys.identity
		hider = Hunt.snapshot_pose(parcel.bytes, roles.hider) ?? Phys.identity
		e = if (known) Hunt.distance(hunter, { ..Phys.identity, x: mine.hx, y: mine.hy }) else 0
		d = if (known) Hunt.distance(hider, { ..Phys.identity, x: mine.dx, y: mine.dy }) else 0
		mm = (e * 1000).to_u64_wrap()
		dm = (d * 1000).to_u64_wrap()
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
	{ ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt } = w
	if !armed {
		return ({ ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt }, False)
	}
	(a1, ga) = Link.ready(a)
	match g.mode {
		Lockstep => {
			(b1, gb) = Link.ready(b)
			(_, ia) = Hunt.entry(g.book_a, a1.now())
			(_, ib) = Hunt.entry(g.book_b, b1.now())
			waits = ga and gb and !(ia and ib)
			({ ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris, readbacks, game: g, stats: { ..stats, net_holds: if (waits) stats.net_holds + 1 else stats.net_holds }, things: t, bits: bt }, ga and gb and ia and ib)
		}
		Server => {
			(b1, gb) = Link.ready(b)
			({ ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt }, ga and gb)
		}
		_ => ({ ports, armed, a: a1, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt }, ga)
	}
}

# Gate the gameplay worlds: lockstep compares the two view hashes; server mode keeps the client view.
gate : W, List(Phys.Event) -> (W, List(Phys.Event))
gate = |w, events| {
	{ ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt } = w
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
	stats1 = { ..stats, lost, compared: if (pair) stats.compared + 1 else stats.compared, different: if (differ) stats.different + 1 else stats.different, contacts: stats.contacts + begins(found, 0, 0) }
	{ mode, roles, score_a, score_b, face, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad } = g
	predicted1 = if (mode == Server) note_view(predicted, a1, roles) else predicted
	({ ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris, readbacks, game: { mode, roles, score_a, score_b, face, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted: predicted1, last_pad }, stats: stats1, things: t, bits: bt }, found)
}

begins : List(Phys.Event), U64, U64 -> U64
begins = |events, i, n|
	match events.get(i) {
		Ok(Begin(_)) => begins(events, i + 1, n + 1)
		Ok(_) => begins(events, i + 1, n)
		Err(_) => n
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

note_view : List(Seen), Sim(Port), Hunt.Roles -> List(Seen)
note_view = |predicted, a, roles| {
	v = a.view_step()
	h = a.pose(roles.hunter) ?? Phys.identity
	d = a.pose(roles.hider) ?? Phys.identity
	poke(predicted, v % predicted.len(), { step: v, hx: h.x, hy: h.y, dx: d.x, dy: d.y, hash: a.hash(v) ?? 0 })
}

# Once a step: the pads, shots and drives of the mode, then the entities follow the views.
react : W, Game.Ctx(Actions(Act)) -> W
react = |w, c| {
	next =
		match w.game.mode {
			Local => local_step(w, c)
			Lockstep => lock_step(w, c)
			Server => server_step(w, c)
			Menu => w
		}
	{ ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt } = next
	t1 = Link.follow(t, a)
	bt1 = Link.follow(bt, fx)
	{ ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t1, bits: bt1 }
}

local_step : W, Game.Ctx(Actions(Act)) -> W
local_step = |w, c| {
	{ ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt } = w
	{ mode, roles, score_a, score_b, face, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad } = g
	pad = key_pad(c.input, face)
	bot = Hunt.bot(a.now(), a, roles)
	(a1, score_a1) = Hunt.play(a, roles, score_a, pad, bot)
	{ ports, armed, a: a1, b, fx, mirror, filled, serving, debris, readbacks, game: { mode, roles, score_a: score_a1, score_b, face: pad.face, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad }, stats, things: t, bits: bt }
}

# Lockstep: each peer books its pad for `input_delay` steps later, sends it, and plays its book.
lock_step : W, Game.Ctx(Actions(Act)) -> W
lock_step = |w, c| {
	{ ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt } = w
	{ mode, roles, score_a, score_b, face, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad } = g
	m = a.now()
	pad = key_pad(c.input, face)
	bot = Hunt.bot(b.now(), b, roles)
	at = m + input_delay
	book_a1 = Hunt.put(book_a, at, Hunter, pad)
	book_b1 = Hunt.put(book_b, b.now() + input_delay, Hider, bot)
	to_b1 = to_b.send(frame + lock_lag(to_b.sends()), pad_msg(at, pad, 0))
	to_a1 = to_a.send(frame + lock_lag(to_a.sends()), pad_msg(b.now() + input_delay, bot, 0))
	(ea, _) = Hunt.entry(book_a1, m)
	(eb, _) = Hunt.entry(book_b1, b.now())
	(a1, score_a1) = Hunt.play(a, roles, score_a, ea.hunter, ea.hider)
	(b1, score_b1) = Hunt.play(b, roles, score_b, eb.hunter, eb.hider)
	{ ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris, readbacks, game: { mode, roles, score_a: score_a1, score_b: score_b1, face: pad.face, frame, book_a: book_a1, book_b: book_b1, seen_b, to_a: to_a1, to_b: to_b1, parcel, remote, predicted, last_pad }, stats, things: t, bits: bt }
}

# Server mode: the client (a) predicts and sends its pads; the server (b) validates shots and sends states and snapshots.
server_step : W, Game.Ctx(Actions(Act)) -> W
server_step = |w, c| {
	{ ports, armed, a, b, fx, mirror, filled, serving: _, debris, readbacks, game: g, stats, things: t, bits: bt } = w
	{ mode, roles, score_a, score_b, face, frame, book_a, book_b, seen_b, to_a, to_b, parcel, remote, predicted, last_pad } = g
	m = a.now()
	pad = key_pad(c.input, face)
	(a1, score_a1) = Hunt.predict(a, roles, score_a, pad, remote.pose)
	to_b1 = to_b.send(frame + net_delay, pad_msg(m, pad, remote.step))
	serving = m > lead
	n = b.now()
	(e, _) = Hunt.entry(book_b, n)
	got = e.step == n and e.got_hunter
	pad_s = if (got) e.hunter else { ..last_pad, jump: False }
	seen = seen_b.get(n % seen_b.len()) ?? 0
	newest = b.view_step()
	at = if (seen > 0 and seen <= newest and seen + 30 >= newest) seen else newest
	(b1, score_b1, to_a1) = if (serving) serve(b, at, roles, score_b, pad_s, frame, to_a) else (b, score_b, to_a)
	late = if (serving and !got) stats.late_inputs + 1 else stats.late_inputs
	{ ports, armed, a: a1, b: b1, fx, mirror, filled, serving, debris, readbacks, game: { mode, roles, score_a: score_a1, score_b: score_b1, face: pad.face, frame, book_a, book_b, seen_b, to_a: to_a1, to_b: to_b1, parcel, remote, predicted, last_pad: pad_s }, stats: { ..stats, late_inputs: late }, things: t, bits: bt }
}

serve : Sim(Port), U64, Hunt.Roles, Hunt.Score, Hunt.Pad, U64, Net(Msg) -> (Sim(Port), Hunt.Score, Net(Msg))
serve = |b, at, roles, score, pad, frame, net| {
	n = b.now()
	d = b.pose(roles.hider) ?? Hunt.hider_spec.at
	state = { ..empty_msg, step: n, seen: b.view_step(), x: d.x, y: d.y, qz: d.qz, qw: d.qw, found: score.found }
	bot = Hunt.bot(n, b, roles)
	(b1, score1) = Hunt.play_at(b, at, roles, score, pad, bot)
	(b2, _) = if (n % snapshot_every == 0) b1.snapshot() else (b1, 0)
	(b2, score1, net.send(frame + net_delay, state))
}

# Mirrors, the gameplay seals, then the effects world: its room once, debris after a hit, its step.
# The effects world is gated first: while it holds (a GPU result is late), the mirrors are not
# placed. Else the places of each held step stay in its batch until it runs again, and a long
# hold grew the batch past its room in a late turn (perf-010: a lockstep run with a turn of 3
# allocations, a request of 9,220 bytes). The next step that runs places them at the pose of then.
seal : W, RoccoFrame.Lent -> (W, RoccoFrame.Lent)
seal = |w, x| {
	{ ports, armed, a, b, fx, mirror, filled, serving, debris, readbacks, game: g, stats, things: t, bits: bt } = w
	{ post, mail, kind, cache, events, go, view: seen, lost, step } = x
	fx1 = if (filled) fx else fill(fx)
	(gated, got) = fx1.gate()
	held = got == Hold
	(mirror1, fx2) = if (held) (mirror, gated) else mirror.update(a, gated, mirror_rule)
	hit = g.score_a.burst
	fx3 = burst(fx2, g.score_a, debris, 0)
	(a1, post1) = Link.seal(a, post, mail)
	(b1, post2) = if (g.mode == Lockstep or serving) Link.seal(b, post1, mail) else (b, post1)
	(fx4, post3, found) = if (held) (fx3, post2, events.clear()) else fx_step(fx3, post2, readbacks, events.clear())
	debris1 = if (hit) (debris + burst_size) % debris_count else debris
	stats1 = { ..stats, bursts: if (hit) stats.bursts + 1 else stats.bursts, sparks: stats.sparks + begins(found, 0, 0), mirrors: mirror1.count(), fx_gpu: if (fx4.caps().determinism == Device) 1 else 0, fx_steps: fx4.now() }
	(
		{ ports, armed, a: a1, b: b1, fx: fx4, mirror: mirror1, filled: True, serving, debris: debris1, readbacks, game: g, stats: stats1, things: t, bits: bt },
		{ post: post3, mail, kind, cache, events: found, go, view: seen, lost, step },
	)
}

# The step of a gated effects world: its events, then its seal (`Link.fx` after the gate).
fx_step : Sim(Fx), Encoder, Frame.Arrivals, List(Phys.Event) -> (Sim(Fx), Encoder, List(Phys.Event))
fx_step = |s, list, readbacks, events| {
	found = s.fold_events(events, |l, e| l.append(e))
	(sealed, list1) = Link.seal(s, list, readbacks)
	(sealed, list1, found)
}

# The effects world's bodies: debris first (they report, so they take the low slots), decoration, room.
fill : Sim(Fx) -> Sim(Fx)
fill = |s| {
	s1 = add_n(s, debris_spec, debris_count, 0)
	s2 = add_decor(s1, 0)
	(s3, _) = s2.add(wall_spec(13.0, 1.0, 0.0, -1.0))
	(s4, _) = s3.add(wall_spec(1.0, 9.0, -13.0, 8.0))
	(s5, _) = s4.add(wall_spec(1.0, 9.0, 13.0, 8.0))
	s5
}

add_n : Sim(Fx), Phys.Spec, U64, U64 -> Sim(Fx)
add_n = |s, sp, n, i|
	if i < n {
		(s1, _) = s.add({ ..sp, at: { ..Phys.identity, x: i.to_f32() * 0.3 - 6.0, y: -30.0 } })
		add_n(s1, sp, n, i + 1)
	} else {
		s
	}

add_decor : Sim(Fx), U64 -> Sim(Fx)
add_decor = |s, i|
	if i < decor_count {
		(s1, _) = s.add({ ..decor_spec, at: { ..Phys.identity, x: i.to_f32() * 1.9 - 10.5, y: 0.15 + (i % 3).to_f32() * 0.3 } })
		add_decor(s1, i + 1)
	} else {
		s
	}

# A burst of debris at the hit of this step. With no hit it drives `none`, which does nothing.
burst : Sim(Fx), Hunt.Score, U64, U64 -> Sim(Fx)
burst = |s, score, next, k|
	if k < burst_size {
		body = if (score.burst) Phys.Body.make(((next + k) % debris_count).to_u32_wrap(), 0) else none
		x = score.hit_x + 0.1 * k.to_f32() - 0.35
		y = score.hit_y + 0.15
		s1 = s.drive(body, Place({ ..Phys.identity, x, y })).drive(body, Kick({ ix: (k.to_f32() - 3.5) * 0.03, iy: 0.25, iz: 0.0 }))
		burst(s1, score, next, k + 1)
	} else {
		s
	}

hud_of : (Stats -> U64) -> (W -> U64)
hud_of = |f| |w| f(w.stats)

mode_code : Mode -> U64
mode_code = |mode|
	match mode {
		Menu => 0
		Local => 1
		Lockstep => 2
		Server => 3
	}

# The steps that the gameplay worlds held.
hold_total : W -> U64
hold_total = |p| p.a.hold_count() + p.b.hold_count()

# Takes the results, holds the step until the worlds are ready, and gives them their events.
worlds : Game.Phase(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
worlds = Game.custom(
	{
		name: "worlds",
		turn: |w, x| (turned(w, x.kind, x.mail), x),
		ready: |w, x, _| {
			(w1, go) = ready(w)
			(w1, x, go)
		},
		run: |g, x, _| g.through(whole, x, |w, { post, mail, kind, cache, events, go, view: seen, lost, step }| {
			(w1, found) = gate(w, events.clear())
			(w1, { post, mail, kind, cache, events: found, go, view: seen, lost, step })
		}),
	},
)

play : G, Game.Ctx(Actions(Act)) -> G
play = |g, c| g.edit(|w| react(w, c))

game : Game.Spec(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 16,
	cues: { room: 16, window: 0 },
	stores: [Game.store("things", things), Game.store("bits", bits)],
	phases: [worlds, Game.run("play", play), Game.run_with("seal", |g, x, _| g.through(whole, x, seal))],
	huds: [
		Game.hud("mode", |w| mode_code(w.game.mode)),
		Game.hud("steps", |w| w.a.now()),
		Game.hud("found", |w| w.game.score_a.found),
		Game.hud("wrong", |w| w.game.score_a.wrong),
		Game.hud("shots", |w| w.game.score_a.shots),
		Game.hud("hp", |w| w.game.score_a.hunter_hp),
		Game.hud("serverfound", |w| w.game.score_b.found),
		Game.hud("servershots", |w| w.game.score_b.shots),
		Game.hud("compared", hud_of(|s| s.compared)),
		Game.hud("different", hud_of(|s| s.different)),
		Game.hud("netholds", hud_of(|s| s.net_holds)),
		Game.hud("lost", hud_of(|s| s.lost)),
		Game.hud("holds", |w| hold_total(w)),
		Game.hud("contacts", hud_of(|s| s.contacts)),
		Game.hud("sparks", hud_of(|s| s.sparks)),
		Game.hud("bursts", hud_of(|s| s.bursts)),
		Game.hud("snapshots", hud_of(|s| s.snapshots)),
		Game.hud("corrections", hud_of(|s| s.corrections)),
		Game.hud("errmm", hud_of(|s| s.err_mm)),
		Game.hud("hidererrmm", hud_of(|s| s.hider_err_mm)),
		Game.hud("lateinputs", hud_of(|s| s.late_inputs)),
		Game.hud("mirrors", hud_of(|s| s.mirrors)),
		Game.hud("fxgpu", hud_of(|s| s.fx_gpu)),
		Game.hud("fxsteps", hud_of(|s| s.fx_steps)),
	],
	merge: Actions.merge,
}

# The things lie behind the debris and the decoration.
show : W, Show -> Show
show = |w, s| s.eye(Field({ width: 800, height: 600 })).sprites(1, w.things).sprites(0, w.bits)

# The world at the start, before the ports of the gameplay worlds are open.
start : {} -> W
start = |_| {
	(ca, cb) = configs(Local)
	{
		ports: { a: 0, b: 0, open: 0 },
		armed: False,
		a: start_of(ca, Port.new(0)),
		b: start_of(cb, Port.new(0)),
		fx: cpu_fx,
		mirror: Mirror.new(64),
		filled: False,
		serving: False,
		debris: 0,
		readbacks: Frame.Arrivals.empty({}),
		game: {
			mode: Menu,
			roles: { hunter: Phys.Body.make(4, 0), hider: Phys.Body.make(3, 0), first_prop: 5 },
			score_a: Hunt.start_score,
			score_b: Hunt.start_score,
			face: 1,
			frame: 0,
			book_a: Hunt.book(ring),
			book_b: Hunt.book(ring),
			seen_b: List.repeat(0, ring),
			to_a: Net.new(64, empty_msg),
			to_b: Net.new(64, empty_msg),
			parcel: { on: False, at: 0, step: 0, hash: 0, bytes: List.with_capacity(4096) },
			remote: { step: 0, pose: Hunt.hider_spec.at },
			predicted: List.repeat(empty_seen, ring),
			last_pad: Hunt.idle,
		},
		stats: { compared: 0, different: 0, net_holds: 0, lost: 0, contacts: 0, sparks: 0, snapshots: 0, corrections: 0, err_mm: 0, hider_err_mm: 0, late_inputs: 0, bursts: 0, mirrors: 0, fx_gpu: 0, fx_steps: 0 },
		things: spawn_things(Store.with_capacity(Hunt.specs.len()), 3),
		bits: spawn_bits(Store.with_capacity(debris_count + decor_count), 0),
	}
}

app_spec : Kit.Spec(W, Act, Ev, Cue)
app_spec = { canvas: "board", picture: { ..Stage.flat, clear: { r: 0.05, g: 0.06, b: 0.1, a: 1 } }, keys, game, start, show }

Model : { kit : Kit(W, Act, Ev, Cue), note : Str }

kit : Lens(Model, Kit(W, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Frame.loop(RoccoFrame.spec("board", "kit", game), kit, turn, Kit.out)

main = App.{ init!, view, game: loop, services: [RoccoWorker.phys] }

# A turn of `Kit`, with two differences. The effects world needs the readbacks of the frame,
# which `Kit` does not lend to the phases. And the game also runs with no GPU: it then draws
# nothing.
turn : Kit(W, Act, Ev, Cue), Frame.Input -> Kit(W, Act, Ev, Cue)
turn = |k, i| {
	given = with_readbacks(k, i.readbacks)
	done =
		match given.status {
			Failed(_) => Kit.quiet(Kit.step(app_spec, given, i))
			_ => Kit.turn(app_spec, given, i)
		}
	# The list goes back to the host, which else makes a new one.
	with_readbacks(done, Frame.Arrivals.empty({}))
}

with_readbacks : Kit(W, Act, Ev, Cue), Frame.Arrivals -> Kit(W, Act, Ev, Cue)
with_readbacks = |k, readbacks| { ..k, game: { ..k.game, user: { ..k.game.user, readbacks } } }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.run!(open!)
	ctx.run!(effects!)
	{ kit: Kit.start!(ctx, app_spec, kit), note: "" }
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

with_user : Model, (W -> W) -> Model
with_user = |m, f| {
	{ kit: k, note } = m
	{ kit: { ..k, game: { ..k.game, user: f(k.game.user) } }, note }
}

# The effects world on the device, once `Kit` has made the picture (`Auto` falls back to the
# CPU). With no GPU it stays on the CPU.
effects! : Io(Model) => Try({}, [Canceled])
effects! = |io| {
	loaded = io.when!(
		|m|
			match m.kit.status {
				Ready => Ok(Ready)
				Failed(why) => Ok(Failed(why))
				Loading(_) => Err(NotYet)
			},
	)?
	match loaded {
		Failed(why) => io.write!(|m| { ..m, note: "no GPU: ${why}" })
		Ready => {
			match on_device!(io) {
				Ok({ chosen, note }) => io.write!(|m| { ..with_user(m, |w| install_fx(w, chosen)), note })
				Err(note) => io.write!(|m| { ..m, note })
			}
		}
	}
	Ok({})
}

on_device! : Io(Model) => Try({ chosen : Fx, note : Str }, Str)
on_device! = |io| {
	screen = RoccoGpu.open!(io, "board") ? GpuDevice.message
	back = GpuBack.new!(Gpu.on(screen.device), fx_config, fx_options, |buf| buf.id)
	note =
		match back {
			Ok(_) => ""
			Err(Refused(why)) => "effects on the CPU: ${Str.join_with(why, "; ")}"
			Err(Failed(e)) => "effects on the CPU: ${GpuDevice.message(e)}"
		}
	match Auto.choose(fx_need, Web, back, Err(Unavailable), Inline.new([])) {
		Ok(chosen) => Ok({ chosen, note })
		Err(Refused(why)) => Err(Str.join_with(why, "; "))
	}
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
			el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width: 800px; height: 600px; display: block")], []),
			el(
				"p",
				[attr("id", "hud")],
				[
					number("mode", |m| "mode ${mode_code(m.kit.game.user.game.mode).to_str()} "),
					number("steps", |m| "steps ${m.kit.game.user.a.now().to_str()} "),
					number("found", |m| "found ${m.kit.game.user.game.score_a.found.to_str()} "),
					number("wrong", |m| "wrong ${m.kit.game.user.game.score_a.wrong.to_str()} "),
					number("shots", |m| "shots ${m.kit.game.user.game.score_a.shots.to_str()} "),
					number("hp", |m| "hp ${m.kit.game.user.game.score_a.hunter_hp.to_str()} "),
					number("serverfound", |m| "serverfound ${m.kit.game.user.game.score_b.found.to_str()} "),
					number("servershots", |m| "servershots ${m.kit.game.user.game.score_b.shots.to_str()} "),
					number("compared", |m| "compared ${m.kit.game.user.stats.compared.to_str()} "),
					number("different", |m| "different ${m.kit.game.user.stats.different.to_str()} "),
					number("netholds", |m| "netholds ${m.kit.game.user.stats.net_holds.to_str()} "),
					number("lost", |m| "lost ${m.kit.game.user.stats.lost.to_str()} "),
					number("holds", |m| "holds ${hold_total(m.kit.game.user).to_str()} "),
					number("contacts", |m| "contacts ${m.kit.game.user.stats.contacts.to_str()} "),
					number("sparks", |m| "sparks ${m.kit.game.user.stats.sparks.to_str()} "),
					number("bursts", |m| "bursts ${m.kit.game.user.stats.bursts.to_str()} "),
					number("snapshots", |m| "snapshots ${m.kit.game.user.stats.snapshots.to_str()} "),
					number("corrections", |m| "corrections ${m.kit.game.user.stats.corrections.to_str()} "),
					number("errmm", |m| "errmm ${m.kit.game.user.stats.err_mm.to_str()} "),
					number("hidererrmm", |m| "hidererrmm ${m.kit.game.user.stats.hider_err_mm.to_str()} "),
					number("lateinputs", |m| "lateinputs ${m.kit.game.user.stats.late_inputs.to_str()} "),
					number("mirrors", |m| "mirrors ${m.kit.game.user.stats.mirrors.to_str()} "),
					number("fxgpu", |m| "fxgpu ${m.kit.game.user.stats.fx_gpu.to_str()} "),
					number("fxsteps", |m| "fxsteps ${m.kit.game.user.stats.fx_steps.to_str()}"),
				],
			),
			el("p", [attr("id", "note")], [Html.scope("note", text_of(|m| m.note)), Html.scope("kit.fault", text_of(|m| m.kit.fault))]),
		],
	)
