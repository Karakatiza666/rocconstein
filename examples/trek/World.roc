import Things
import cpu.Inline
import phys.Phys
import phys.Sim
import rb.Game
import rb.Store
import stream.Zone
import terrain.Ground

## The state of the game, and a lens for each part that the phases change.
World :: [].{
	W : {
		seed : U64,
		zone : Zone,
		spots : List(Zone.Spot),
		ground : Ground,
		sim : Sim(Inline),
		walkers : Store(Things.Walker),
		crates : Store(Things.Crate),
		player : Phys.Pose,
		stick : { x : F32, y : F32 },
		yaw : F32,
		pitch : F32,
		metres : F32,
	}

	start : {} -> World.W
	start = |{}| {
		seed: 7,
		zone: Zone.new({ edge: 32, radius: 64, keep: 16, delay: 12, per_step: 4, window: 16 }),
		spots: List.with_capacity(1).append({ x: 0, z: 0 }),
		ground: Ground.new({}),
		sim: Sim.start({ ..Phys.config(256), geometry_cap: 64 }, Inline.new([])) ?? crash "the CPU world refuses the config",
		walkers: Store.with_capacity3(1),
		crates: Store.with_capacity3(128),
		player: Phys.identity,
		stick: { x: 0, y: 0 },
		yaw: 0,
		pitch: -0.2,
		metres: 0,
	}

	zone : Game.Lens(World.W, Zone, b, c)
	zone = |w, b, f| {
		(a, c) = f(w.zone, b)
		({ ..w, zone: a }, c)
	}

	ground : Game.Lens(World.W, Ground, b, c)
	ground = |w, b, f| {
		(a, c) = f(w.ground, b)
		({ ..w, ground: a }, c)
	}

	sim : Game.Lens(World.W, Sim(Inline), b, c)
	sim = |w, b, f| {
		(a, c) = f(w.sim, b)
		({ ..w, sim: a }, c)
	}

	walkers : Game.Lens(World.W, Store(Things.Walker), b, c)
	walkers = |w, b, f| {
		(a, c) = f(w.walkers, b)
		({ ..w, walkers: a }, c)
	}

	crates : Game.Lens(World.W, Store(Things.Crate), b, c)
	crates = |w, b, f| {
		(a, c) = f(w.crates, b)
		({ ..w, crates: a }, c)
	}
}
