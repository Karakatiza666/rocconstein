app [Model, main] {
	auto: "../../packages/phys-auto/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	gpu: "../../packages/phys-gpu/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	save: "../../packages/save/main.roc",
	worker: "../../packages/phys-worker/main.roc",
}

import auto.Auto
import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.GpuDevice
import core.Io
import core.Lens
import core.Saves
import core.View
import cpu.Inline
import gpu.GpuBack
import html.Html exposing [attr, el, on_click_with, text, text_of]
import phys.Phys
import phys.Sim
import rocco.RoccoWorker
import save.Save

# A save and a load of a world that runs in a real Web Worker, chosen by `phys-auto`, with late
# answers (`WhenReady`) and a rope. The script of the world depends only on the step, so after a
# load the world has at each step the hash that it had at that step before. `move` starts a new world
# in a new service and closes the old one. worker.mjs checks it.

Back : Auto(GpuDevice.Buffer, Encoder.Pipeline)

G : { sim : Sim(Back) }

# `hashes`: the hash of each step that was seen. `compared` and `different`: the steps that were
# seen again after a load.
Model : {
	game : Try(G, [Opening]),
	port : U32,
	pen : Encoder,
	file : [Idle, Wanted, Frozen, Written(List(U8))],
	send : Bool,
	held : Bool,
	hashes : Dict(U64, U64),
	last : U64,
	compared : U64,
	different : U64,
	loads : U64,
	note : Str,
}

config : Phys.Config
config = { ..Phys.config(64), joints_cap: 4, hash_every: 1, latency: WhenReady({ max: 2 }) }

main = App.{ init!, view, game: loop, services: [RoccoWorker.phys] }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| {
	ctx.run!(open!)
	{ game: Err(Opening), port: 0, pen: Encoder.new({}), file: Idle, send: Bool.False, held: Bool.False, hashes: Dict.empty(), last: 0, compared: 0, different: 0, loads: 0, note: "opening" }
}

ball : F32, F32 -> Phys.Spec
ball = |x, y| { kind: Dynamic, shape: Sphere({ r: 0.4 }), material: 0, layer: 1, mask: 1, report: False, bullet: False, at: { ..Phys.identity, x, y } }

# A world at its start, in a physics service of its own, and the port of the service.
world! : Io(Model) => Try({ game : G, port : U32 }, Str)
world! = |io| {
	none : Try(GpuBack(GpuDevice.Buffer, Encoder.Pipeline), [Unavailable])
	none = Err(Unavailable)
	port = RoccoWorker.open_phys!(io)?
	match Auto.choose({ config, bodies: [ball(0, 0)] }, Web, none, Ok(port), Inline.new([])) {
		Ok(back) =>
			match Sim.start(config, back) {
				Ok(sim) => Ok({ game: { sim: sim }, port: port.port_id() })
				Err(_) => Err("the world does not take the config")
			}
		Err(Refused(why)) => Err(Str.join_with(why, "; "))
	}
}

open! : Io(Model) => Try({}, [Canceled])
open! = |io| {
	match world!(io) {
		Ok({ game, port }) => io.write!(|m| { ..m, game: Ok(game), port, note: "ready" })
		Err(why) => io.write!(|m| { ..m, note: why })
	}
	Ok({})
}

# A new world in a new service. Its steps have the hashes of the first world again.
move! : Io(Model) => Try({}, [Canceled])
move! = |io| {
	old = io.read!(|m| m.port)
	match world!(io) {
		Ok({ game, port }) => {
			io.write!(|m| { ..m, game: Ok(game), port, last: 0, loads: m.loads + 1, file: Idle, note: "moved to port ${port.to_str()}" })
			RoccoWorker.close!(io, old)
		}
		Err(why) => io.write!(|m| { ..m, note: why })
	}
	Ok({})
}

# A floor and a ball on a rope in step 1, then a ball each 20 steps and a kick of the rope each 45.
script : Sim(Back) -> Sim(Back)
script = |s| {
	n = s.now()
	if n == 1 {
		(floored, _) = s.add({ ..ball(0, -1), kind: Static, shape: Box({ hx: 10.0, hy: 1.0, hz: 10.0 }) })
		(hung, got) = floored.add(ball(3, 4))
		rope : Phys.JointSpec
		rope = { a: got ?? Phys.Body.make(0, 0), b: World, on_a: Phys.identity, on_b: { ..Phys.identity, y: 6.0 }, kind: Rope({ min: 0, max: 2, spring: Hard }), collide: False, break_at: Never }
		hung.join(rope).0
	} else if n % 20 == 0 and n <= 600 {
		s.add(ball((n % 7).to_f32() / 3.0, 5.0)).0
	} else if n % 45 == 0 {
		s.drive(Phys.Body.make(1, 0), Kick({ ix: 1.0, iy: 0.0, iz: 0.5 }))
	} else {
		s
	}
}

# The slot that a new joint would take: 1 with the one rope of the script.
joints : Sim(Back) -> U32
joints = |s| {
	probe : Phys.JointSpec
	probe = { a: Phys.Body.make(1, 0), b: World, on_a: Phys.identity, on_b: Phys.identity, kind: Ball({ swing: 3, twist: 3 }), collide: False, break_at: Never }
	match s.join(probe).1 {
		Ok(joint) => joint.slot()
		Err(_) => 999
	}
}

sim_of : G, c, (Sim(Back), c -> (Sim(Back), d)) -> (G, d)
sim_of = |g, b, f| {
	(sim, d) = f(g.sim, b)
	({ sim: sim }, d)
}

sections : {} -> List(Save.Section(G))
sections = |_| [Save.physics("sim", sim_of)]

# The step of a turn: the frozen world is written when its snapshot is there.
turn : Model, Frame.Input -> Model
turn = |m, input| {
	g = match m.game {
		Ok(open) => open
		Err(_) => return { ..m, send: Bool.False, held: Bool.False }
	}
	taken = g.sim.turn(input.turn).take(input.mail)
	sim = if (m.file == Wanted and taken.can_run()) taken.checkpoint() else taken
	file = if (m.file == Wanted and taken.can_run()) Frozen else m.file
	if file == Frozen and !sim.awaiting() {
		bytes = Save.write(sections({}), { sim: sim })
		return { ..m, game: Ok({ sim: sim.release() }), file: Written(bytes), send: Bool.False, held: Bool.False }
	}
	if !sim.can_run() {
		(waiting, _) = sim.gate()
		return { ..m, game: Ok({ sim: waiting }), file, send: Bool.False, held: Bool.True }
	}
	(gated, _) = sim.gate()
	# Every step up to the view, also those that no turn showed.
	shown = gated.view_step()
	from = if (m.last == 0 or m.last > shown) shown else m.last + 1
	seen = record({ hashes: m.hashes, compared: m.compared, different: m.different }, gated, from, shown, m.loads > 0)
	(sealed, pen) = script(gated).seal(m.pen.reset())
	{ ..m, game: Ok({ sim: sealed }), pen, file, send: Bool.True, held: Bool.False, hashes: seen.hashes, last: shown, compared: seen.compared, different: seen.different }
}

Seen : { hashes : Dict(U64, U64), compared : U64, different : U64 }

# Keep the hashes of the steps `from` to `to`, and after a load compare those that were kept before.
record : Seen, Sim(Back), U64, U64, Bool -> Seen
record = |seen, sim, from, to, loaded_before| {
	if from > to or from == 0 {
		return seen
	}
	next = match sim.hash(from) {
		Ok(hash) =>
			match seen.hashes.get(from) {
				Ok(before) =>
					if (loaded_before) {
						{ ..seen, compared: seen.compared + 1, different: if (before == hash) seen.different else seen.different + 1 }
					} else {
						seen
					}
				Err(_) => { ..seen, hashes: seen.hashes.insert(from, hash) }
			}
		Err(_) => seen
	}
	record(next, sim, from + 1, to, loaded_before)
}

out : Model -> Frame.Out
out = |m|
	{ commands: if (m.send) m.pen.bytes() else [], changed: 0x8000_0000_0000_0000, run: Continue, on_arrival: m.held }

loop : Frame.Loop(Model)
loop = Frame.loop({ surface: "", at: "", labels: [], ui_every_ns: 0 }, Lens.new(|m| m, |m, f| f(m)), turn, out)

save! : Io(Model) => Try({}, [Canceled])
save! = |io| {
	io.write!(|m| { ..m, file: Wanted, note: "saving" })
	bytes = written!(io)?
	note = match Saves.write!(io, "world", bytes) {
		Ok({}) => "saved ${bytes.len().to_str()} bytes"
		Err(e) => Saves.message(e)
	}
	io.write!(|m| { ..m, note })
	Ok({})
}

written! : Io(Model) => Try(List(U8), [Canceled])
written! = |io|
	match io.read!(|m| m.file) {
		Written(bytes) => {
			io.write!(|m| { ..m, file: Idle })
			Ok(bytes)
		}
		_ => {
			io.sleep!(16)?
			written!(io)
		}
	}

load! : Io(Model) => Try({}, [Canceled])
load! = |io| {
	match Saves.read!(io, "world") {
		Ok(bytes) => io.write!(|m| loaded(m, bytes))
		Err(e) => io.write!(|m| { ..m, note: Saves.message(e) })
	}
	Ok({})
}

# The new world runs on the backend of the old one: the same service.
loaded : Model, List(U8) -> Model
loaded = |m, bytes| {
	running = match m.game {
		Ok(open) => open.sim
		Err(_) => return { ..m, note: "no world yet" }
	}
	fresh = match Sim.start(config, running.backend_of()) {
		Ok(sim) => { sim: sim }
		Err(_) => return { ..m, note: "no new world" }
	}
	match Save.read(sections({}), fresh, bytes) {
		Ok(g) =>
			if (g.sim.resumed()) {
				{ ..m, game: Ok(g), last: 0, loads: m.loads + 1, file: Idle, note: "loaded at step ${g.sim.now().to_str()}" }
			} else {
				{ ..m, note: "the world was not resumed" }
			}
		Err(NotASave) => { ..m, note: "not a save" }
		Err(Damaged(why)) => { ..m, note: "damaged: ${why}" }
	}
}

# The hash that the world had at this step, for a test that compares two pages.
marked : U64
marked = 400

line : Model -> Str
line = |m|
	match m.game {
		Ok(g) => {
			at = m.hashes.get(marked).map_ok(|h| h.to_str()) ?? "-"
			"step ${g.sim.now().to_str()} compared ${m.compared.to_str()} different ${m.different.to_str()} holds ${g.sim.hold_count().to_str()} joints ${joints(g.sim).to_str()} loads ${m.loads.to_str()} at ${at}"
		}
		Err(_) => "opening"
	}

button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
button = |label, task!|
	el(
		"button",
		[
			attr("id", label),
			on_click_with(
				|m, ctx| {
					ctx.run!(task!)
					m
				},
			),
		],
		[text(label)],
	)

view : View(Model)
view =
	el(
		"main",
		[],
		[
			button("save", save!),
			button("load", load!),
			button("move", move!),
			el("p", [attr("id", "note")], [text_of(|m| m.note)]),
			el("p", [attr("id", "line")], [text_of(line)]),
		],
	)
