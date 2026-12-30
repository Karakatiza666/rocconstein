import core.Game
import core.Store
import cpu.Inline
import game.Bodies
import game.Body
import game.Loop
import phys.Phys
import phys.Sim
import scene.Rig
import Machines

## A game with rigs, crates and walkers. The input of a step is what the state of the rig and of
## the first walker shall be.
Yard :: [].{
	W : {
		sim : Sim(Inline),
		rig : Rig.Moving,
		to : Machines.State,
		doors : List(Rig.Moving),
		door_goals : List(Machines.State),
		things : Store(Yard.Mover),
		walk : { x : F32, z : F32 },
		begun : U64,
	}

	Input : { to : Machines.State, walk : { x : F32, z : F32 } }

	State : Game.State(Yard.W, Yard.Input, {}, Yard.Cue)

	Cue := [NoCue].{
		index : Yard.Cue -> U64
		index = |_| 0
	}

	sim : Game.Lens(Yard.W, Sim(Inline), b, c)
	sim = |w, b, f| {
		(a, c) = f(w.sim, b)
		({ ..w, sim: a }, c)
	}

	rig : Game.Lens(Yard.W, Rig.Moving, b, c)
	rig = |w, b, f| {
		(a, c) = f(w.rig, b)
		({ ..w, rig: a }, c)
	}

	doors : Game.Lens(Yard.W, List(Rig.Moving), b, c)
	doors = |w, b, f| {
		(a, c) = f(w.doors, b)
		({ ..w, doors: a }, c)
	}

	things : Game.Lens(Yard.W, Store(Yard.Mover), b, c)
	things = |w, b, f| {
		(a, c) = f(w.things, b)
		({ ..w, things: a }, c)
	}

	## The game whose rig is `built`. The doors are copies of `Machines.door`.
	rules : Rig.Built(Machines.State) -> Game.Spec(Yard.W, Yard.Input, {}, Yard.Cue, Loop.Lent({}, {}, {}))
	rules = |built| {
		step_ns: 16666667,
		max_steps: 4,
		events: 4,
		cues: { room: 4, window: 0 },
		stores: [Game.store3("things", Yard.things)],
		phases: Bodies.phases(Yard.sim, |g, _, ev| match ev {
			Begin(_) => g.edit(|w| { ..w, begun: w.begun + 1 })
			_ => g
		}, [Bodies.pair("things", Yard.things, Yard.sim)], [
			Game.run("input", |g, c| g.edit(|w| { ..w, to: c.input.to, walk: c.input.walk })),
			Game.each_out("things", Yard.things, |w| w.walk, |t, _, walk, out| (if (t.walks) { ..t, body: t.body.walk(walk, 0) } else t, out)),
			Rig.phase("rig", built, Yard.rig, Yard.sim, |w| w.to),
			Rig.phase_all("doors", Machines.door, Yard.doors, Yard.sim, |w| w.door_goals),
		]),
		huds: [],
		merge: |a, _| a,
	}

	## A floor with its top at y = 0, and a wall whose side is at x = 1.8 for the door at the origin.
	new : Phys.Config, Rig.Built(Machines.State), Phys.Pose, List(Yard.Mover) -> Yard.W
	new = |limits, built, at, movers| {
		floor = { ..Phys.solid(Box({ hx: 60, hy: 1, hz: 60 }), { ..Phys.identity, y: -1 }), kind: Static }
		wall = { ..Phys.solid(Box({ hx: 0.4, hy: 3, hz: 3 }), { ..Phys.identity, x: 2.2, y: 3 }), kind: Static }
		empty = Sim.start(limits, Inline.new([])) ?? crash "the world does not take this config"
		all : Store(Yard.Mover)
		all = Store.with_capacity3(16)
		{
			sim: empty.add(floor).0.add(wall).0,
			rig: built.start(at, Machines.home),
			to: Machines.home,
			doors: [],
			door_goals: [],
			things: movers.fold(all, |s, m| s.spawn3(m).0),
			walk: { x: 0, z: 0 },
			begun: 0,
		}
	}

	config : Phys.Config
	config = { ..Phys.config(128), out: { poses: All, velocities: True } }

	## A crate, or a character that walks as the input says.
	Mover := { body : Body, half : F32, walks : Bool }.{
		encoder_for : _
		parser_for : _

		body : Yard.Mover -> Body
		body = |t| t.body

		with_body : Yard.Mover, Body -> Yard.Mover
		with_body = |t, b| { ..t, body: b }

		spec : Yard.Mover -> Phys.Spec
		spec = |t| if t.walks {
			{ ..Phys.solid(Capsule({ r: 0.4, half: 0.6 }), t.body.at), kind: Character }
		} else {
			Phys.solid(Box({ hx: t.half, hy: t.half, hz: t.half }), t.body.at)
		}

		pose3 : Yard.Mover -> Store.Pose3
		pose3 = |t| t.body.at

		alive : Yard.Mover -> Bool
		alive = |_| True
	}

	crate : F32, F32, F32, F32 -> Yard.Mover
	crate = |half, x, y, z| { body: Body.new({ ..Phys.identity, x, y, z }), half, walks: False }

	walker : F32, F32, F32 -> Yard.Mover
	walker = |x, y, z| { body: Body.new({ ..Phys.identity, x, y, z }), half: 0, walks: True }

	## The state after `n` steps with the input of each step.
	run : Game.Spec(Yard.W, Yard.Input, {}, Yard.Cue, Loop.Lent({}, {}, {})), Yard.State, U64, (U64 -> Yard.Input) -> Yard.State
	run = |game, state, n, input| List.repeat({}, n).fold(state, |s, _| Game.one(game, s, input(Game.tick(s)), Loop.lend({}, {}, Vsync, {}, [])).0)

	## The place of thing `i`.
	place : Yard.W, U64 -> Phys.Pose
	place = |w, i| w.things.fold([], |l, _, t| l.append(t.body.at)).get(i) ?? Phys.identity
}
