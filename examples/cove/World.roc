import Pieces
import Player
import cpu.Inline
import game.Chase
import phys.Phys
import phys.Sim
import rb.Game
import rb.Store

## All that a save of the game would hold, and a lens for each part that the phases change.
World :: [].{
	W : {
		sim : Sim(Inline),
		players : Store(Player),
		loose : Store(Pieces.Loose),
		rafts : Store(Pieces.Raft),
		coins : Store(Pieces.Coin),
		player : Phys.Pose,
		yaw : F32,
		pitch : F32,
		chase : Chase,
		blow : Pieces.Blow,
		row : U64,
		loot : U64,
	}

	start : {} -> World.W
	start = |_| {
		sim: Sim.start({ ..Phys.config(128), joints_cap: 8, keep: 1 }, Inline.new([])) ?? crash "the CPU world refuses the config",
		players: Store.with_capacity3(1),
		loose: Store.with_capacity3(16),
		rafts: Store.with_capacity3(2),
		coins: Store.with_capacity3(16),
		player: Phys.identity,
		yaw: 0,
		pitch: -0.3,
		chase: Chase.new(Chase.tuning),
		blow: NoBlow,
		row: 0,
		loot: 0,
	}

	sim : Game.Lens(World.W, Sim(Inline), b, c)
	sim = |w, b, f| {
		(a, c) = f(w.sim, b)
		({ ..w, sim: a }, c)
	}

	players : Game.Lens(World.W, Store(Player), b, c)
	players = |w, b, f| {
		(a, c) = f(w.players, b)
		({ ..w, players: a }, c)
	}

	loose : Game.Lens(World.W, Store(Pieces.Loose), b, c)
	loose = |w, b, f| {
		(a, c) = f(w.loose, b)
		({ ..w, loose: a }, c)
	}

	rafts : Game.Lens(World.W, Store(Pieces.Raft), b, c)
	rafts = |w, b, f| {
		(a, c) = f(w.rafts, b)
		({ ..w, rafts: a }, c)
	}

	coins : Game.Lens(World.W, Store(Pieces.Coin), b, c)
	coins = |w, b, f| {
		(a, c) = f(w.coins, b)
		({ ..w, coins: a }, c)
	}
}
