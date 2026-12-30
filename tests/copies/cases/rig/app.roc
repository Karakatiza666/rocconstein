app [Model, main] {
	assets: "../../../../packages/assets/main.roc",
	core: "../../../../packages/core/main.roc",
	cpu: "../../../../packages/phys-cpu/main.roc",
	game: "../../../../packages/game/main.roc",
	pf: platform "../../platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../packages/scene/main.roc",
	yard: "../../../rig/main.roc",
}

import pf.App
import core.Game
import cpu.Inline
import game.Loop
import phys.Phys
import phys.Sim
import scene.Rig
import yard.Machines
import yard.Yard

# The copy check of `scene.Rig`. tests/rig has the machines, and checks what they do.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | rig | a step of a game with one rig of `n` parts in arms of 8. All parts turn, and 1,000 of them have a body |
# | 1 | copies | the same with a door for each 4 of `n`, all by one phase, that open and shut |
# | 2 | draw | the looks and places of a rig of `n` parts and of a crane with a slack rope, between two steps |
# | 3 | pass | `Rig.Built.step` alone for `n` parts with no body |

Model : { state : Yard.State, events : List(Phys.Event), now : U64, comb : Rig.Built(Machines.State), sheet : List(F32), n : U64, rules : Box(Rules) }

# In a box, as `Kit` keeps it: a game that makes its spec in each turn allocates for that.
Rules : Game.Spec(Yard.W, Yard.Input, {}, Yard.Cue, Loop.Lent({}, {}, {}))

main : App(Model)
main = App.{ cases: 4, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	comb = Machines.comb(if (case == 1) 8 else n, if (case == 0) 1000 else if (case == 2) n else 0)
	world = Yard.new(Phys.config(4096), comb, Phys.identity, [])
	crane = Machines.crane.start(Phys.identity, { ..Machines.home, reach: -1 })
	doors = if (case == 1) List.repeat({}, n // 4).map_with_index(|_, i| Machines.door.start({ ..Phys.identity, x: (i % 50).to_f32() * 5, y: 10, z: (i // 50).to_f32() }, Machines.home)) else if (case == 2) [crane] else []
	user = { ..world, doors, door_goals: doors.map(|_| Machines.home) }
	{ state: Game.start(Yard.rules(comb), user), events: List.with_capacity(1024), now: 1000000000, comb, sheet: List.with_capacity(2 * n + 32), n, rules: Box.box(Yard.rules(comb)) }
}

turn : Model, U64 -> Model
turn = |m, case| match case {
	2 => pictured(m)
	3 => passed(m)
	_ => stepped(m)
}

pictured : Model -> Model
pictured = |{ state, events, now, comb, sheet, n, rules }| {
	parts = comb.scenery(state.user.rig, 0.5, sheet.clear(), |l, _, at| l.append(at.x))
	sheet2 = Machines.crane.scenery_all(state.user.doors, 0.5, parts, |l, _, at| l.append(at.y))
	if sheet2.len() < n + 4 {
		crash "a part has no look"
	}
	{ state, events, now, comb, sheet: sheet2, n, rules }
}

passed : Model -> Model
passed = |{ state: { user: { sim, rig, to, doors, door_goals, things, walk, begun }, events: waiting, cues, engine }, events, now, comb, sheet, n, rules }| {
	(rig2, sim2) = comb.step(rig, sim, target(now), 0.016666667)
	{ state: { user: { sim: sim2, rig: rig2, to, doors, door_goals, things, walk, begun }, events: waiting, cues, engine }, events, now: now + 16666667, comb, sheet, n, rules }
}

# A target that goes to and fro, so that the joints always move.
target : U64 -> Machines.State
target = |now| {
	far = (now // 1000000000) % 2 == 0
	{ slew: if (far) 3 else 0, luff: if (far) 0.4 else -0.4, reach: 0, open: if (far) -2 else 0 }
}

stepped : Model -> Model
stepped = |{ state, events, now, comb, sheet, n, rules }| {
	now2 = now + 16666667
	input = { to: target(now2), walk: { x: 0, z: 0 } }
	aimed = { ..state, user: { ..state.user, door_goals: state.user.door_goals.map(|_| target(now2)) } }
	(g, x) = Game.step(Box.unbox(rules), aimed, { now_ns: now2, first: input, later: input }, Loop.lend({}, {}, Vsync, {}, events))
	{ state: Game.sent(g), events: x.events, now: now2, comb, sheet, n, rules }
}

