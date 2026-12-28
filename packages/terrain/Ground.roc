import core.Game
import phys.Phys
import phys.Sim
import stream.Cells
import stream.Grid
import stream.Zone
# For the tests.
import phys_cpu.Inline
import stream.Lane
import Terrain

## The colliders of the live cells of a `Zone`: a static body with the heights of its tile for
## each of them, in a physics world of the game. It is part of the world record. A cell that
## enters gets its body in the same step, and a cell that leaves loses it, so the ground is a
## function of the zone.
##
## A save does not need it: with `Ground.new({})` and a new `Sim`, the next step makes the bodies
## of all live cells.
Ground :: { plots : List(Ground.Plot), bytes : List(U8) }.{

	## Engine: the body of a cell.
	Plot : { key : U64, body : Phys.Body, geometry : Phys.Geometry }

	new : {} -> Ground
	new = |{}| { plots: List.with_capacity(64), bytes: List.with_capacity(Terrain.data_bytes.to_u64()) }

	## The phase of the ground. Put it behind `Zone.phase` and before the phases that put bodies on
	## the ground. `zone` and `cells`: how to read them from the world record and from what the
	## frame lends. The config of the `Sim` needs `geometry_cap` for the cells that the zone can hold
	## at one time, and those of the last `history` steps.
	phase : Str, Game.Lens(w, Ground, Ground, Ground), Game.Lens(w, Sim(b), Ground.Work, Ground), (w -> Zone), (x -> Cells) -> Game.Phase(w, i, ev, c, x)
	phase = |name, ground, sim, zone, cells| Game.run_with(
		name,
		|g, x, _| {
			live = g.read(zone)
			(g1, held) = g.through(ground, none, |old, empty| (empty, old))
			(g2, changed) = g1.through(sim, { ground: held, zone: live, cells: cells(x) }, |s, work| laid(s, work, name))
			(g2.through(ground, changed, |_, new_ground| (new_ground, none)).0, x)
		},
	)

	## Engine.
	Work : { ground : Ground, zone : Zone, cells : Cells }

	## The cells that have a body.
	count : Ground -> U64
	count = |ground| ground.plots.len()
}

none : Ground
none = { plots: [], bytes: [] }

laid : Sim(b), Ground.Work, Str -> (Sim(b), Ground)
laid = |sim, { ground: { plots, bytes }, zone, cells }, name| {
	left = clear_left(sim, plots, zone, 0)
	done = zone.fold_cells(
		{ sim: left.sim, plots: left.plots, bytes },
		|acc, cell, _|
			if zone.live(cell) and !laid_at(acc.plots, Grid.key(cell), 0) {
				lay(acc, cell, zone.edge_of(), cells, name)
			} else {
				acc
			},
	)
	(done.sim, { plots: done.plots, bytes: done.bytes })
}

laid_at : List(Ground.Plot), U64, U64 -> Bool
laid_at = |plots, key, i|
	match plots.get(i) {
		Ok(p) => (p.key == key) or laid_at(plots, key, i + 1)
		Err(_) => False
	}

# The last plot takes the place of one that goes.
clear_left : Sim(b), List(Ground.Plot), Zone, U64 -> { sim : Sim(b), plots : List(Ground.Plot) }
clear_left = |sim, plots, zone, i|
	match plots.get(i) {
		Ok({ key, body, geometry }) =>
			if zone.live(Grid.from_key(key)) {
				clear_left(sim, plots, zone, i + 1)
			} else {
				last = plots.len() - 1
				moved = plots.swap(i, last) ?? []
				clear_left(sim.remove(body).unload(geometry), moved.drop_last(1), zone, i)
			}
		Err(_) => { sim, plots }
	}

Laying(b) : { sim : Sim(b), plots : List(Ground.Plot), bytes : List(U8) }

lay : Laying(b), Grid.Cell, F32, Cells, Str -> Laying(b)
lay = |{ sim, plots, bytes }, cell, edge, cells, name| {
	data = cells.data(cell, bytes)
	if data.is_empty() {
		# An empty cell, which has no ground.
		return { sim, plots, bytes: data }
	}
	(sim1, loaded) = sim.load(Terrain.collider_of(edge, data))
	match loaded {
		Ok(geometry) => {
			at = { ..Phys.identity, x: cell.x.to_f32() * edge, z: cell.z.to_f32() * edge }
			spec : Phys.Spec
			spec = { ..Phys.solid(Loaded(geometry), at), kind: Static }
			(sim2, made) = sim1.add(spec)
			match made {
				Ok(body) => { sim: sim2, plots: plots.append({ key: Grid.key(cell), body, geometry }), bytes: data }
				Err(Unsupported(why)) => crash "${name}: the physics world takes no ground: ${why}"
				Err(Full) => crash "${name}: no room for a body of the ground. Raise `capacity` in the config of the physics world"
			}
		}
		Err(Unsupported(why)) => crash "${name}: the physics world takes no ground: ${why}"
		Err(Full) => crash "${name}: no room for the heights of a cell. Raise `geometry_cap` in the config of the physics world"
	}
}

# ------------------------------------------------------------ tests

W : { zone : Zone, ground : Ground, sim : Sim(Inline), spots : List(Zone.Spot) }

ground_of : Game.Lens(W, Ground, b, c)
ground_of = |w, b, f| {
	(a, c) = f(w.ground, b)
	({ ..w, ground: a }, c)
}

sim_of : Game.Lens(W, Sim(Inline), b, c)
sim_of = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

zone_of : Game.Lens(W, Zone, b, c)
zone_of = |w, b, f| {
	(a, c) = f(w.zone, b)
	({ ..w, zone: a }, c)
}

# A slope: the height is half of x.
slope : U64, I64, I64 -> F32
slope = |_, x, _| x.to_f32() * 0.5

maker : Lane.Maker(Terrain.Scratch)
maker = Terrain.tile({ edge: 32, height: slope, material: |_, _, _, _| 0 })

# All cells that the cache wants, made at once.
filled : Cells -> Cells
filled = |cells|
	match cells.next() {
		(asked, Want({ cell, stamp, .. })) => filled(asked.deliver(stamp, Lane.new(Terrain.scratch, maker).step(Lane.write_job([], { cell, seed: 1 })).1))
		(asked, Nothing) => asked
	}

walk_spec : Game.Spec(W, {}, Zone.Change, [Nothing], Cells)
walk_spec = {
	step_ns: 16666667,
	max_steps: 1,
	events: 16,
	cues: { room: 4, window: 0 },
	stores: [],
	phases: [
		Zone.phase("cells", zone_of, |w| w.zone, |w| w.spots, |x, cell| x.here(cell), |change| change),
		Game.run("results", |g, _| g.over(sim_of, |s| s.turn(Vsync).take({}).gate().0)),
		Ground.phase("ground", ground_of, sim_of, |w| w.zone, |x| x),
		Game.on("events", |g, _, _| g),
		Game.run("seal", |g, _| g.over(sim_of, |s| s.seal({}).0)),
	],
	huds: [],
	merge: |_, late| late,
}

walked : Game.State(W, {}, Zone.Change, [Nothing]), Cells, F32, F32, U64 -> Game.State(W, {}, Zone.Change, [Nothing])
walked = |state, cells, x, by, left|
	if left == 0 {
		state
	} else {
		moved = Game.between(state, |g| g.edit(|w| { ..w, spots: [{ x, z: 16 }] }))
		ready = filled(cells.look({ x, y: 0, z: 16 }, moved.user.zone, 0))
		(next, _) = Game.one(walk_spec, moved, {}, ready)
		walked(next, ready, x + by, by, left - 1)
	}

begun : {} -> Game.State(W, {}, Zone.Change, [Nothing])
begun = |{}| Game.start(
	walk_spec,
	{
		zone: Zone.new({ edge: 32, radius: 20, keep: 8, delay: 2, per_step: 8, window: 4 }),
		ground: Ground.new({}),
		sim: Sim.start({ ..Phys.config(32), geometry_cap: 16 }, Inline.new([])) ?? crash "the CPU world refuses the config",
		spots: [],
	},
)

cache : {} -> Cells
cache = |{}| Cells.new({ dims: Flat, edge: 32, radii: [40], keep: 1, capacity: 64, in_flight: 8, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All }) ?? crash "the cache refuses the config"

live_cells : W -> List(U64)
live_cells = |w| w.zone.fold_cells([], |l, cell, _| if (w.zone.live(cell)) l.append(Grid.key(cell)) else l)

# Over a walk of 320 m, each live cell has one body, no other cell has one, and the world has no
# body more.
expect {
	w = walked(begun({}), cache({}), 16, 1, 320).user
	keys = w.ground.plots.map(|p| p.key)
	wanted = live_cells(w)
	bodies = w.sim.fold_bodies(0.U64, |n, _, _| n + 1)
	wanted.len() >= 4 and keys.len() == wanted.len() and wanted.all(|k| keys.contains(k)) and bodies == keys.len()
}

# A ball falls on the slope of a cell far from the origin and touches it at its height.
expect {
	far = walked(begun({}), cache({}), 1936, 0, 10)
	with_ball = Game.between(far, |g| g.over(sim_of, |s| s.add(Phys.solid(Sphere({ r: 0.5 }), { ..Phys.identity, x: 1936, y: 970, z: 16 })).0))
	w = walked(with_ball, cache({}), 1936, 0, 60).user
	# The ball rolls down the slope: its height is that of the ground below it and the way out
	# along the normal of a slope of 1 in 2.
	w.sim.fold_bodies(False, |ok, id, at|
		if w.sim.shape(id) == Ok(Sphere({ r: 0.5 })) (at.y - at.x * 0.5 - 0.559).abs() < 0.05 else ok)
}
