import Machines
import assets.Look
import cpu.Inline
import draw.Models
import game.Bodies
import game.Body
import game.Chase
import game.Stride
import input.Actions
import input.Binding
import input.Bindings
import math.Math
import phys.Phys
import phys.Sim
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import scene.Level
import scene.Rig
import scene.Thing
import stage.Stage

## A yard with a crane, a windmill and two doors. The walker rides on the platform of the crane to
## the roof of a tower.
Yard :: [].{
	Act := [Move, Look, Jump, Slew, Luff, Hoist].{
		index : Act -> U64
		index = |a|
			match a {
				Move => 0
				Look => 1
				Slew => 2
				Luff => 3
				Hoist => 4
				Jump => 8
			}
	}

	W : {
		sim : Sim(Inline),
		walkers : Store(Walker),
		crates : Store(Crate),
		crane : Rig.Moving,
		crane_to : Machines.Crane,
		mill : Rig.Moving,
		mill_to : Machines.Mill,
		doors : List(Rig.Moving),
		doors_to : List(Machines.Door),
		yaw : F32,
		pitch : F32,
		chase : Chase,
		at : Phys.Pose,
	}

	Spec : Kit.Spec(Yard.W, Yard.Act, {}, Yard.Cue)

	rules : Yard.Spec
	rules = { canvas: "yard", picture: { ..Stage.solid, clear: { r: 0.6, g: 0.75, b: 0.88, a: 1 } }, keys, game, start: |_| start, show, models: Kit.draw_models }

	Cue := [NoCue].{
		index : Yard.Cue -> U64
		index = |_| 0
	}

	Walker := { body : Body, stride : Stride }.{
		body : Walker -> Body
		body = |p| p.body

		with_body : Walker, Body -> Walker
		with_body = |p, b| { ..p, body: b }

		spec : Walker -> Phys.Spec
		spec = |p| { ..Phys.solid(Capsule({ r: 0.4, half: 0.5 }), p.body.at), kind: Character }

		alive : Walker -> Bool
		alive = |_| True

		pose3 : Walker -> Store.Pose3
		pose3 = |p| p.body.at

		look : Walker -> Look
		look = |_| Look.capsule(0.4, 0.5, 0xFF30_30D0)

		step : Walker, Game.Ctx(Actions(Yard.Act)), F32 -> Walker
		step = |p, c, yaw| {
			stick = c.input.axis2(Move)
			(sin, cos) = (Math.sin(yaw), Math.cos(yaw))
			move = { x: stick.y * sin - stick.x * cos, y: stick.y * cos + stick.x * sin }
			grounded = p.body.grounded
			stride = p.stride.step({ ..Stride.tuning, walk: 2, run: 4 }, { move, grounded, dt: c.dt })
			{ stride, body: p.body.walk(stride.velocity(), if (grounded and c.input.pressed(Jump)) 5 else 0) }
		}
	}

	Crate := { body : Body }.{
		body : Crate -> Body
		body = |t| t.body

		with_body : Crate, Body -> Crate
		with_body = |_, b| { body: b }

		spec : Crate -> Phys.Spec
		spec = |t| Phys.solid(Box({ hx: 0.4, hy: 0.4, hz: 0.4 }), t.body.at)

		alive : Crate -> Bool
		alive = |_| True

		pose3 : Crate -> Store.Pose3
		pose3 = |t| t.body.at

		look : Crate -> Look
		look = |_| Look.box(0.4, 0.4, 0.4, 0xFF38_70A8)
	}
}

keys : Bindings(Yard.Act)
keys = Bindings.new(
	[("move", Move), ("look", Look), ("jump", Jump), ("slew", Slew), ("luff", Luff), ("hoist", Hoist)],
	[
		{
			name: "yard",
			modal: False,
			bindings: [
				Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
				Binding.on(Look, MouseDelta).scale(0.003),
				Binding.on(Jump, Key(Space)),
				Binding.on(Slew, Key(ArrowLeft)),
				Binding.on(Slew, Key(ArrowRight)).scale(-1),
				Binding.on(Luff, Key(ArrowDown)),
				Binding.on(Luff, Key(ArrowUp)).scale(-1),
				Binding.on(Hoist, Key(KeyE)),
				Binding.on(Hoist, Key(KeyQ)).scale(-1),
			],
		},
	],
)

tower : F32
tower = 4

yard : Level.Built([Nothing])
yard = Level.new({}).things([
	Thing.wall(20, 0.5, 20).at(0, -0.5, 0).paint(0xFF58_8C60),
	# The tower, with a low wall at two sides of its roof.
	Thing.wall(2, tower / 2, 2).at(-8, tower / 2, 3).paint(0xFF80_8890).things([
		Thing.wall(2, 0.25, 0.1).at(0, tower / 2 + 0.25, -1.9).paint(0xFF60_6870),
		Thing.wall(0.1, 0.25, 2).at(-1.9, tower / 2 + 0.25, 0).paint(0xFF60_6870),
	]),
	# A wall with two doors.
	Thing.wall(1, 1.5, 0.2).paint(0xFF80_8890).at(-2.5, 1.5, -7).copies(3, (5, 0, 0)),
	Thing.wall(6, 0.3, 0.2).at(2.5, 3.3, -7).paint(0xFF60_6870),
]).build()

doors_at : List(Phys.Pose)
doors_at = [0, 5].map(|x| { ..Phys.identity, x, z: -7 })

parked : Machines.Crane
parked = { slew: 0, luff: 0, hoist: -6.85 }

start : Yard.W
start = {
	empty = Sim.start({ ..Phys.config(128), keep: 1 }, Inline.new([])) ?? crash "the CPU world refuses the config"
	(sim, added) = yard.add_plain(empty)
	if added != Ok({}) {
		crash "the yard does not fit into the world"
	}
	at = { ..Phys.identity, x: 0, y: 1, z: 1.5 }
	no_walkers : Store(Yard.Walker)
	no_walkers = Store.with_capacity3(1)
	no_crates : Store(Yard.Crate)
	no_crates = Store.with_capacity3(8)
	{
		sim,
		walkers: no_walkers.spawn3({ body: Body.new(at), stride: Stride.new(0) }).0,
		crates: [(5, 0.4), (5, 1.2), (5.9, 0.4)].fold(no_crates, |s, (x, y)| s.spawn3({ body: Body.new({ ..Phys.identity, x, y, z: 1 }) }).0),
		crane: Machines.crane.start({ ..Phys.identity, x: -3, z: -2 }, parked),
		crane_to: parked,
		mill: Machines.mill.start({ ..Phys.identity, x: 7, z: 9, qy: 1, qw: 0 }, { angle: 0 }),
		mill_to: { angle: 0 },
		doors: doors_at.map(|pose| Machines.door.start(pose, { open: 0 })),
		doors_to: doors_at.map(|_| { open: 0 }),
		yaw: 0,
		pitch: -0.3,
		chase: Chase.new({ ..Chase.tuning, far: 9 }),
		at,
	}
}

game : Game.Spec(Yard.W, Actions(Yard.Act), {}, Yard.Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 4,
	cues: { room: 4, window: 0 },
	stores: [Game.store3("walkers", walkers), Game.store3("crates", crates)],
	phases: Bodies.phases(sim_of, |g, _, _| g, [Bodies.pair("walkers", walkers, sim_of), Bodies.pair("crates", crates, sim_of)], [
		Game.run("input", steer),
		Game.run("walk", |g, c| {
			yaw = g.read(|w| w.yaw)
			g.over(walkers, |all| all.each({ c, yaw }, |p, { c: ctx, yaw: way }| p.step(ctx, way)))
		}),
		Rig.phase("crane", Machines.crane, crane_of, sim_of, |w| w.crane_to),
		Rig.phase("mill", Machines.mill, mill_of, sim_of, |w| w.mill_to),
		Rig.phase_all("doors", Machines.door, doors_of, sim_of, |w| w.doors_to),
	]),
	huds: [],
	merge: Actions.merge,
}

# The targets of the machines and the camera, from the input and from where the walker is.
steer : Game.World(Yard.W, {}, Yard.Cue), Game.Ctx(Actions(Yard.Act)) -> Game.World(Yard.W, {}, Yard.Cue)
steer = |g, c| {
	turn = c.input.motion2(Look)
	at = g.read(|w| w.walkers.fold(w.at, |_, _, p| p.body.at))
	opened = g.over(doors_goal, |all| all.map_with_index(|_, i| {
		door = doors_at.get(i) ?? Phys.identity
		{ open: if ((at.x - door.x).abs() < 2 and (at.z - door.z).abs() < 2.5) 1.9 else 0 }
	}))
	opened.edit(|w| {
		yaw = w.yaw - turn.x
		pitch = (w.pitch + turn.y).min(0.2).max(-1.2)
		chase = w.chase.step(w.sim, { ..Chase.tuning, far: 9 }, { at: { x: at.x, y: at.y + 0.6, z: at.z }, yaw, pitch, mask: 1, dt: c.dt })
		crane_to = {
			slew: w.crane_to.slew + c.input.axis1(Slew) * 0.5 * c.dt,
			luff: (w.crane_to.luff + c.input.axis1(Luff) * 0.25 * c.dt).max(-0.7).min(0.1),
			hoist: (w.crane_to.hoist + c.input.axis1(Hoist) * 1.2 * c.dt).max(-6.85).min(-1.5),
		}
		round = w.mill_to.angle + 0.8 * c.dt
		{ ..w, yaw, pitch, chase, at, crane_to, mill_to: { angle: if (round > 6.2831855) round - 6.2831855 else round } }
	})
}

show : Yard.W, Show -> Show
show = |w, s| {
	target = w.walkers.fold_drawn3(s.alpha(), { x: 0, y: 0, z: 0 }, |_, _, _, at| { x: at.x, y: at.y + 0.6, z: at.z })
	s.eye(Deep(w.chase.camera({ at: target, yaw: w.yaw, pitch: w.pitch, alpha: s.alpha() })))
		.light(Sun({ toward: { x: 0.5, y: 0.8, z: -0.45 }, colour: { x: 2.4, y: 2.3, z: 2.1 }, casts: True }))
		.light(Ambient({ up: { x: 0.45, y: 0.55, z: 0.7 }, down: { x: 0.2, y: 0.18, z: 0.15 } }))
		.level(yard)
		.models(w.walkers)
		.models(w.crates)
		.models_with(w.crane, |models, m, alpha| Machines.crane.scenery(m, alpha, models, Models.one))
		.models_with(w.mill, |models, m, alpha| Machines.mill.scenery(m, alpha, models, Models.one))
		.models_with(w.doors, |models, all, alpha| Machines.door.scenery_all(all, alpha, models, Models.one))
}

sim_of : Game.Lens(Yard.W, Sim(Inline), b, c)
sim_of = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

walkers : Game.Lens(Yard.W, Store(Yard.Walker), b, c)
walkers = |w, b, f| {
	(a, c) = f(w.walkers, b)
	({ ..w, walkers: a }, c)
}

crates : Game.Lens(Yard.W, Store(Yard.Crate), b, c)
crates = |w, b, f| {
	(a, c) = f(w.crates, b)
	({ ..w, crates: a }, c)
}

crane_of : Game.Lens(Yard.W, Rig.Moving, b, c)
crane_of = |w, b, f| {
	(a, c) = f(w.crane, b)
	({ ..w, crane: a }, c)
}

mill_of : Game.Lens(Yard.W, Rig.Moving, b, c)
mill_of = |w, b, f| {
	(a, c) = f(w.mill, b)
	({ ..w, mill: a }, c)
}

doors_of : Game.Lens(Yard.W, List(Rig.Moving), b, c)
doors_of = |w, b, f| {
	(a, c) = f(w.doors, b)
	({ ..w, doors: a }, c)
}

doors_goal : Game.Lens(Yard.W, List(Machines.Door), b, c)
doors_goal = |w, b, f| {
	(a, c) = f(w.doors_to, b)
	({ ..w, doors_to: a }, c)
}
