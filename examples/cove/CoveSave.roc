import Arena
import Cove
import Pieces
import Signals
import World
import core.Frame
import game.Bodies
import game.Reload
import input.Actions
import phys.Phys
import rb.Game
import rocco.Kit
import save.Save

## Saving and loading the game of Cove.roc: what a file holds, a load into a running game, and a
## frame loop that writes a file without a long frame.
CoveSave :: [].{
	G : Game.World(World.W, Signals.Ev, Signals.Cue)

	State : Game.State(World.W, Actions(Signals.Act), Signals.Ev, Signals.Cue)

	## What a save holds. A function, because a list of sections is made where it is used.
	sections : {} -> List(Save.Section(World.W))
	sections = |_| [
		Save.store3("players", 1, World.players),
		Save.store3("loose", 16, World.loose),
		Save.store3("rafts", 2, World.rafts),
		Save.store3("coins", 16, World.coins),
		Save.part(
			"yard",
			|w| { player: w.player, yaw: w.yaw, pitch: w.pitch, chase: w.chase, blow: w.blow, row: w.row, loot: w.loot },
			|w, { player, yaw, pitch, chase, blow, row, loot }| Ok({ ..w, player, yaw, pitch, chase, blow, row, loot }),
		),
		Save.physics("sim", World.sim),
	]

	## `file` loaded into `running`. A load starts from the yard with its floors and walls, and the
	## file replaces the rest.
	load : CoveSave.State, List(U8) -> Try(CoveSave.State, Save.Error)
	load = |running, file|
		Reload.game(running, {
			fresh,
			read: |base| Save.read_game(sections({}), base, file),
			rejoin: [Reload.joints(World.sim, hang_lamps)],
		})

	## Whether the level is in, so that a save holds all of it.
	whole : World.W -> Bool
	whole = |w| w.row >= Arena.arena.len()

	## The state of the player and the things as one line, with the bits of each number, so that a
	## test can compare two games.
	line : World.W -> Str
	line = |w| {
		bits = |x| x.to_bits().to_str()
		body = |b| "${bits(b.at.x)},${bits(b.at.y)},${bits(b.at.z)},${bits(b.v.x)},${bits(b.v.y)},${bits(b.v.z)}"
		players = w.players.fold("", |acc, _, p| "${acc} player ${body(p.body)} ${if (p.body.grounded) "ground" else "air"}")
		rafts = w.rafts.fold("", |acc, _, r| "${acc} raft ${body(r.body)}")
		loose = w.loose.fold("", |acc, _, l| "${acc} ${if (l.joint == Free) "free" else "hung"} ${body(l.body)}")
		"loot ${w.loot.to_str()}${players}${rafts}${loose}"
	}

	## `Wanted`: a key or a button asked for a save. `Waiting`: the world holds after its step
	## until its snapshot is there. `Writing`: the file is written in pieces. `Written`: the bytes
	## wait for a task to store them.
	File : [Idle, Wanted, Waiting, Writing(Save.Writer(World.W), Str), Written(List(U8), Str)]

	## `note`: what the last save or load did. `saved`: the line of the world of the last save.
	Model : { kit : Kit(World.W, Signals.Act, Signals.Ev, Signals.Cue), file : CoveSave.File, note : Str, saved : Str }

	## The pieces of a save that one frame writes.
	budget : U64
	budget = 250

	## The turn of the loop for `Frame.loop`: `Kit.turn`, and a piece of the save that is asked
	## for. A constant with a type, so that it is made once.
	turn : CoveSave.Model, Frame.Input -> CoveSave.Model
	turn = turns(Cove.spec)
}

# As `Kit.loop` does: the turn holds the spec with no list of its `game`, so that no turn makes
# the lists again.
turns : Kit.Spec(World.W, Signals.Act, Signals.Ev, Signals.Cue) -> (CoveSave.Model, Frame.Input -> CoveSave.Model)
turns = |spec| {
	rest = { ..spec, game: { ..spec.game, stores: [], phases: [], huds: [] } }
	|model, i| turned(rest, model, i)
}

turned : Kit.Spec(World.W, Signals.Act, Signals.Ev, Signals.Cue), CoveSave.Model, Frame.Input -> CoveSave.Model
turned = |spec, { kit, file, note, saved }, i|
	match file {
		Wanted => {
			asked = { ..kit, game: Game.between(kit.game, |g| g.over(World.sim, |s| s.checkpoint())) }
			started(Kit.turn(spec, asked, i), note, saved)
		}
		Waiting => started(Kit.turn(spec, kit, i), note, saved)
		Writing(writer, seen) => {
			next = Kit.turn(spec, kit, i)
			match writer.more(CoveSave.budget) {
				Busy(rest) => { kit: next, file: Writing(rest, seen), note, saved }
				Done(bytes) => { kit: next, file: Written(bytes, seen), note, saved }
			}
		}
		_ => { kit: Kit.turn(spec, kit, i), file, note, saved }
	}

# Start the writer when the snapshot of the checkpoint is there, and let the game go on: the
# writer keeps the world of that step.
started : Kit(World.W, Signals.Act, Signals.Ev, Signals.Cue), Str, Str -> CoveSave.Model
started = |kit, note, saved|
	if (kit.game.user.sim.awaiting()) {
		{ kit, file: Waiting, note, saved }
	} else {
		writer = Save.start_game(CoveSave.sections({}), kit.game)
		seen = CoveSave.line(kit.game.user)
		released = { ..kit, game: Game.between(kit.game, |g| g.over(World.sim, |s| s.release())) }
		{ kit: released, file: Writing(writer, seen), note, saved }
	}

fresh : {} -> World.W
fresh = |_| {
	w = World.start({})
	(sim, added) = Arena.arena.add_plain(w.sim)
	# The floors and walls are those of the level, so they fit as they do in `Cove`.
	_ = added
	{ ..w, sim, row: Arena.arena.len() }
}

# A rope for each lamp that hung at the save.
hang_lamps : CoveSave.G -> CoveSave.G
hang_lamps = |loaded| {
	g = Bodies.embody(loaded, World.loose, World.sim)
	hung = g.read(|w| w.loose.fold([], |l, id, thing| match (thing.joint, thing.body.id()) {
		(Hangs({ hook, .. }), Ok(body)) => l.append({ id, spec: Pieces.rope(body, { ..Phys.identity, x: hook.x, y: hook.y, z: hook.z }) })
		_ => l
	}))
	hung.fold(g, |acc, { id, spec }| {
		(joined, made) = acc.through(World.sim, spec, |s, wanted| s.join(wanted))
		# Without room for the rope, the lamp falls.
		joined.update(World.loose, id, |thing| match made {
			Ok(joint) => thing.rehang(joint)
			Err(_) => { ..thing, joint: Free }
		})
	})
}
