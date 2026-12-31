import Cues
import Events
import Out
import Store

## The fixed-step game: one spec record that names the entity stores, the phases of a step and
## the HUD numbers. The game runs whole steps of `step_ns`, so the simulation does not depend on
## the frame rate, and the frame draws between two steps (`alpha`). It holds no IO: the frame loop
## of the platform gives it the time and the input.
##
## The order of one step:
## 1. Each phase is asked if it is ready. If one is not, the step does not run and `held` is true.
## 2. Each store keeps the poses of its entities for drawing.
## 3. The phases run, in the order of the spec.
## 4. The dead entities leave their stores, and the hook of `store_gone` runs for each.
##
## Nothing runs after the hooks. What a hook changes, such as a stamp in a grid, is read by the
## phases of the next step. So data that is derived from it needs no work in the hook, and a save
## between two steps takes it as it is: `Flows.saved` of `navgrid` reads such stamps itself.
##
## Changes are in place, with no allocation, as long as nothing else holds the store. So a
## handler changes a store through a lens (`World.over`, `over_with`, `update`), and never folds
## over a store with the world as the start value: that copies the store.
##
## Give a spec and the lenses at the top level a type annotation. Without one, the list of phases
## is built again at each use.
Game :: [].{

	## The place of a part `a` in the user record, as one function: it gives the part and a value
	## to `f`, and puts the changed part back. Leave `b` and `c` as type variables, so that one
	## lens serves every use:
	##
	##     rocks : Game.Lens(W, Store(Rock), b, c)
	##     rocks = |w, b, f| {
	##         (a, c) = f(w.rocks, b)
	##         ({ ..w, rocks: a }, c)
	##     }
	Lens(w, a, b, c) : w, b, (a, b -> (a, c)) -> (w, c)

	## `dt`: the length of a step in seconds. `tick`: the number of the step, from 1.
	Ctx(i) : { dt : F32, tick : U64, input : i }

	## What a handler gets and gives back: the user record, the events that wait and the cues. It
	## is opaque, because a store that a handler takes out of it is copied at the next change.
	World(w, ev, c) :: { user : w, events : Events(ev), cues : Cues(c), now : U64 }.{

		## A number or another small value of the user record. Not a store: see `over_with`.
		read : Game.World(w, ev, c), (w -> a) -> a
		read = |g, f| f(g.user)

		## The number of the step, as `Game.Ctx.tick`, for a hook that gets no `Ctx`, such as that of
		## `store_gone`. In `Game.between` it is the last step.
		at_tick : Game.World(w, ev, c) -> U64
		at_tick = |g| g.now

		## Change scalars of the user record.
		edit : Game.World(w, ev, c), (w -> w) -> Game.World(w, ev, c)
		edit = |{ user, events, cues, now }, f| { user: f(user), events, cues, now }

		## Change a part in place.
		over : Game.World(w, ev, c), Game.Lens(w, a, {}, {}), (a -> a) -> Game.World(w, ev, c)
		over = |{ user, events, cues, now }, lens, f| {
			(user2, _) = lens(user, {}, |a, u| (f(a), u))
			{ user: user2, events, cues, now }
		}

		## Change a part in place, with something read from the rest of the record, such as another
		## store.
		over_with : Game.World(w, ev, c), Game.Lens(w, a, r, {}), (w -> r), (a, r -> a) -> Game.World(w, ev, c)
		over_with = |{ user, events, cues, now }, lens, get, f| {
			(user2, _) = lens(user, get(user), |a, r| (f(a, r), {}))
			{ user: user2, events, cues, now }
		}

		## Change a part in place and get an answer from it, such as a new body or id.
		ask : Game.World(w, ev, c), Game.Lens(w, a, {}, b), (a -> (a, b)) -> (Game.World(w, ev, c), b)
		ask = |{ user, events, cues, now }, lens, f| {
			(user2, b) = lens(user, {}, |a, _| f(a))
			({ user: user2, events, cues, now }, b)
		}

		## An event for the next `Game.on` phase.
		emit : Game.World(w, ev, c), ev -> Game.World(w, ev, c)
		emit = |{ user, events, cues, now }, ev| { user, events: events.emit(ev), cues, now }

		## A cue for the outside. `from`: the entity that it belongs to (`id.key()`), or 0.
		cue : Game.World(w, ev, c), U64, c -> Game.World(w, ev, c) where [c.index : c -> U64]
		cue = |{ user, events, cues, now }, from, what| { user, events, cues: cues.put(from, what), now }

		## `ask` with `Store.spawn` gives the id of the new entity.
		spawn : Game.World(w, ev, c), Game.Lens(w, Store(e), {}, {}), e -> Game.World(w, ev, c) where [e.pose : e -> Store.Pose]
		spawn = |g, lens, item| g.over(lens, |s| s.spawn(item).0)

		spawn3 : Game.World(w, ev, c), Game.Lens(w, Store(e), {}, {}), e -> Game.World(w, ev, c) where [e.pose3 : e -> Store.Pose3]
		spawn3 = |g, lens, item| g.over(lens, |s| s.spawn3(item).0)

		## `n` entities, each made from `from` and its number, from 0.
		spawn_n : Game.World(w, ev, c), Game.Lens(w, Store(e), {}, {}), U64, a, (a, U64 -> e) -> Game.World(w, ev, c) where [e.pose : e -> Store.Pose]
		spawn_n = |g, lens, n, from, make| g.over(
			lens,
			|s| {
				var $s = s
				var $i = 0.U64
				while $i < n {
					$s = $s.spawn(make(from, $i)).0
					$i = $i + 1
				}
				$s
			},
		)

		## `spawn_n` for entities in 3D.
		spawn_n3 : Game.World(w, ev, c), Game.Lens(w, Store(e), {}, {}), U64, a, (a, U64 -> e) -> Game.World(w, ev, c) where [e.pose3 : e -> Store.Pose3]
		spawn_n3 = |g, lens, n, from, make| g.over(
			lens,
			|s| {
				var $s = s
				var $i = 0.U64
				while $i < n {
					$s = $s.spawn3(make(from, $i)).0
					$i = $i + 1
				}
				$s
			},
		)

		## Change one entity in place. A stale id does nothing.
		update : Game.World(w, ev, c), Game.Lens(w, Store(e), {}, {}), Store.Id, (e -> e) -> Game.World(w, ev, c)
		update = |g, lens, id, f| g.over(lens, |s| s.update(id, f))

		## Engine: change a part with a value that goes through the lens.
		through : Game.World(w, ev, c), Game.Lens(w, a, b, d), b, (a, b -> (a, d)) -> (Game.World(w, ev, c), d)
		through = |{ user, events, cues, now }, lens, b, f| {
			(user2, d) = lens(user, b, f)
			({ user: user2, events, cues, now }, d)
		}

		## Engine: change a part that emits, with something read from the record.
		through_out : Game.World(w, ev, c), Game.Lens(w, a, Store.Both(r, Out(ev, c)), Out(ev, c)), (w -> r), (a, r, Out(ev, c) -> (a, Out(ev, c))) -> Game.World(w, ev, c)
		through_out = |{ user, events, cues, now }, lens, get, f| {
			out : Out(ev, c)
			out = { events, cues, who: Store.Id.none }
			(user2, { events: events2, cues: cues2, who: _ }) = lens(user, { r: get(user), q: out, pad: [] }, |a, { r, q, pad: _ }| f(a, r, q))
			{ user: user2, events: events2, cues: cues2, now }
		}
	}

	## The game between two turns.
	State(w, i, ev, c) : { user : w, events : Events(ev), cues : Cues(c), engine : Game.Engine(i) }

	## What `Rewind` keeps of a step.
	Kept(w, ev) : { user : w, events : Events(ev) }

	Engine(i) :: {
		# Input of turns that ran no step. It reaches the next step.
		carry : [Empty, Held(i)],
		acc_ns : U64,
		last_ns : U64,
		tick : U64,
		steps : U64,
		alpha : F32,
		counts : List(U64),
		huds : List(U64),
		changed : U64,
		held : Bool,
		mode : Game.Mode,
		# The next entry of a step that `Phases` began, 0 between two steps.
		at : U64,
		# The saves that were loaded into this game.
		loads : U64,
	}

	## How the clock drives the steps, for a pause and for debugging. `Steps(n)`: n whole steps in
	## this turn, then `Paused`. `Phases(n)`: the next n entries of `names`, then `Paused`.
	## `Slow(p)`: p percent of the speed.
	Mode : [Run, Paused, Steps(U32), Phases(U32), Slow(U32)]

	## A store in the spec (`store`, `store_gone`, `store3`, `store_gone3`).
	Part(w, ev, c) :: { name : Str, snap : w -> w, sweep : Game.World(w, ev, c) -> Game.World(w, ev, c), count : w -> U64 }

	## One entry of the step. `x` is what the frame lends to the phases for one turn: the encoder
	## for posts, the mail of the workers, caches. A game that needs none of it uses `{}`.
	Phase(w, i, ev, c, x) :: {
		name : Str,
		turn : w, x -> (w, x),
		ready : w, x, U64 -> (w, x, Bool),
		run : Game.World(w, ev, c), x, Game.Ctx(i) -> (Game.World(w, ev, c), x),
	}

	## A number for the view (`hud`). When it changes, its bit in `changed` is set.
	Hud(w) :: { name : Str, read : w -> U64 }

	Spec(w, i, ev, c, x) : {
		step_ns : U64,
		# The most steps of one turn. Whole steps that a slow frame owes above it are dropped.
		max_steps : U64,
		# The events that fit before the queue allocates.
		events : U64,
		cues : { room : U64, window : U64 },
		stores : List(Game.Part(w, ev, c)),
		phases : List(Game.Phase(w, i, ev, c, x)),
		huds : List(Game.Hud(w)),
		# The input of two turns as one, when the first ran no step.
		merge : i, i -> i,
	}

	## `first`: for the first step of the turn, with the presses. `later`: for the steps after it,
	## without what must not repeat.
	Input(i) : { now_ns : U64, first : i, later : i }

	# ---- stores

	## A store of the spec. The name is the label of the store for the views.
	store : Str, Game.Lens(w, Store(e), U64, Store.Found(e)) -> Game.Part(w, ev, c) where [e.pose : e -> Store.Pose, e.alive : e -> Bool]
	store = |name, lens| part_of(name, lens, |g| sweep_all(g, lens))

	## `store` with a hook: `gone` runs for each entity that a step removes, just after it left
	## the store, with its id and its last value. An event that the hook emits waits for the next
	## step. The number of the step is `at_tick` of the world.
	store_gone : Str, Game.Lens(w, Store(e), U64, Store.Found(e)), (Game.World(w, ev, c), Store.Id, e -> Game.World(w, ev, c)) -> Game.Part(w, ev, c)
		where [e.pose : e -> Store.Pose, e.alive : e -> Bool]
	store_gone = |name, lens, gone| part_of(name, lens, |g| sweep_gone(g, lens, gone, 0xFFFF_FFFF))

	## `store` for entities in 3D.
	store3 : Str, Game.Lens(w, Store(e), U64, Store.Found(e)) -> Game.Part(w, ev, c) where [e.pose3 : e -> Store.Pose3, e.alive : e -> Bool]
	store3 = |name, lens| part3_of(name, lens, |g| sweep_all(g, lens))

	## `store_gone` for entities in 3D.
	store_gone3 : Str, Game.Lens(w, Store(e), U64, Store.Found(e)), (Game.World(w, ev, c), Store.Id, e -> Game.World(w, ev, c)) -> Game.Part(w, ev, c)
		where [e.pose3 : e -> Store.Pose3, e.alive : e -> Bool]
	store_gone3 = |name, lens, gone| part3_of(name, lens, |g| sweep_gone(g, lens, gone, 0xFFFF_FFFF))

	# ---- phases

	## `f` for each entity.
	each : Str, Game.Lens(w, Store(e), {}, {}), (e, Game.Ctx(i) -> e) -> Game.Phase(w, i, ev, c, x)
	each = |name, lens, f| plain(
		name,
		|{ user, events, cues, now }, ctx| {
			(user2, _) = lens(user, {}, |s, u| (s.each(ctx, f), u))
			{ user: user2, events, cues, now }
		},
	)

	## `f` for each entity, with something read from the rest of the record, and the events and
	## cues that it can emit. What `read` gives is as it was before the first entity.
	each_out : Str, Game.Lens(w, Store(e), Store.Both(r, Out(ev, c)), Out(ev, c)), (w -> r), (e, Game.Ctx(i), r, Out(ev, c) -> (e, Out(ev, c))) -> Game.Phase(w, i, ev, c, x)
	each_out = |name, lens, read, f| plain(
		name,
		|{ user, events, cues, now }, ctx| {
			out : Out(ev, c)
			out = { events, cues, who: Store.Id.none }
			both = { r: read(user), q: out, pad: [] }
			(user2, { events: events2, cues: cues2, who: _ }) = lens(user, both, |s, b| s.each_with(ctx, b, |id, e, k, r, o| f(e, k, r, o.of(id))))
			{ user: user2, events: events2, cues: cues2, now }
		},
	)

	## `f` for each event that waits, in the order of emission. Events that `f` emits come after
	## them, in the same phase. Handlers that answer each other for ever cannot stop the game: the
	## phase ends after 4 events for each that waited, and 64 more. The rest waits for the next
	## step.
	on : Str, (Game.World(w, ev, c), Game.Ctx(i), ev -> Game.World(w, ev, c)) -> Game.Phase(w, i, ev, c, x)
	on = |name, f| plain(name, |g, ctx| drain(g, ctx, f, 0, g.events.len() * 4 + 64))

	## Once per step.
	run : Str, (Game.World(w, ev, c), Game.Ctx(i) -> Game.World(w, ev, c)) -> Game.Phase(w, i, ev, c, x)
	run = |name, f| plain(name, f)

	## Once per step, with what the frame lent.
	run_with : Str, (Game.World(w, ev, c), x, Game.Ctx(i) -> (Game.World(w, ev, c), x)) -> Game.Phase(w, i, ev, c, x)
	run_with = |name, f| Game.custom({ name, turn: |w, x| (w, x), ready: |w, x, _| (w, x, True), run: f })

	## Engine: a phase with all hooks. `turn` runs once per turn, before the steps. `ready` runs
	## before the step with the given tick, for all phases also when one of them refuses.
	custom : { name : Str, turn : w, x -> (w, x), ready : w, x, U64 -> (w, x, Bool), run : Game.World(w, ev, c), x, Game.Ctx(i) -> (Game.World(w, ev, c), x) } -> Game.Phase(w, i, ev, c, x)
	custom = |{ name, turn, ready, run: go }| { name, turn, ready, run: go }

	## A HUD number and its label.
	hud : Str, (w -> U64) -> Game.Hud(w)
	hud = |name, read| { name, read }

	## The labels of the views: the stores, then the HUD numbers, in the order of the bits of
	## `changed`.
	labels : Game.Spec(w, i, ev, c, x) -> List(Str)
	labels = |spec| spec.stores.map(|p| "user.${p.name}").concat(spec.huds.map(|h| "user.${h.name}"))

	## The entries of a step: `start`, the phases in order, `sweep`.
	names : Game.Spec(w, i, ev, c, x) -> List(Str)
	names = |spec| ["start"].concat(spec.phases.map(|p| p.name)).append("sweep")

	## The game before its first step. Make the stores with their room before this call.
	start : Game.Spec(w, i, ev, c, x), w -> Game.State(w, i, ev, c)
	start = |spec, user| {
		if spec.step_ns == 0 {
			crash "Game.start: `step_ns` must be above 0"
		}
		{
			user,
			events: Events.with_capacity(spec.events),
			cues: Cues.new(spec.cues),
			engine: { carry: Empty, acc_ns: 0, last_ns: 0, tick: 0, steps: 0, alpha: 0, counts: List.repeat(0, spec.stores.len()), huds: List.repeat(0, spec.huds.len()), changed: 0, held: False, mode: Run, at: 0, loads: 0 },
		}
	}

	## One turn of the frame loop: `turn` of each phase, then the steps that are due.
	step : Game.Spec(w, i, ev, c, x), Game.State(w, i, ev, c), Game.Input(i), x -> (Game.State(w, i, ev, c), x)
	step = |spec, state, input, lent| {
		{ user, events, cues, engine } = state
		{ carry, acc_ns, last_ns, tick: done, steps: _, alpha: _, counts, huds, changed: _, held: _, mode, at, loads: save_loads } = engine
		first = match carry {
			Held(before) => (spec.merge)(before, input.first)
			Empty => input.first
		}
		var $u = user
		var $x = lent
		for p in spec.phases {
			(u2, x2) = (p.turn)($u, $x)
			$u = u2
			$x = x2
		}
		since = if (last_ns == 0 or input.now_ns < last_ns) 0 else input.now_ns - last_ns
		acc = acc_ns + (match mode {
			Slow(percent) => since * percent.to_u64() // 100
			_ => since
		})
		# The whole steps of this turn, the time left after them, and the entries of `Phases`.
		(due, rest, entries) = match mode {
			Paused => (0, 0, 0)
			Steps(k) => (k.to_u64(), 0, 0)
			Phases(k) => (0, 0, k.to_u64())
			_ => ((acc // spec.step_ns).min(spec.max_steps), acc % spec.step_ns, 0)
		}
		g0 : Game.World(w, ev, c)
		g0 = { user: $u, events, cues, now: done }
		var $g = g0
		var $at = at
		var $ran = 0.U64
		var $refused = False
		end = end_of(spec)
		dt = dt_of(spec)
		moved = entries > 0 or (at > 0 and due > 0)
		# Entries of one step: those of `Phases`, or the rest of a step that `Phases` began.
		if moved {
			to = if (entries > 0) (at + entries).min(end) else end
			(g1, x1, go) = if ($at == 0) ready_all(spec, $g, $x, done + 1) else ($g, $x, True)
			(g2, x2) = if (go) range(spec, g1, x1, { dt, tick: done + 1, input: first }, $at, to) else (g1, x1)
			$g = g2
			$x = x2
			$at = if (!go or to == end) 0 else to
			$ran = if (go and to == end) 1 else 0
			$refused = !go
		}
		(g3, x3, all) = steps_from(spec, $g, $x, { dt, done, first, later: input.later, end }, $ran, if (entries > 0) 0 else due)
		{ user: user2, events: events2, cues: cues2, now: _ } = g3
		held_back = $refused or all < due
		(counts2, store_bits) = count_bits(spec.stores, user2, counts, all > 0 or moved)
		(huds2, hud_bits) = hud_bits_of(spec.huds, user2, huds, spec.stores.len())
		runs = match mode {
			Run => True
			Slow(_) => True
			_ => False
		}
		(
			{
				user: user2,
				events: events2,
				cues: cues2,
				engine: {
					carry: if (all > 0) Empty else if (mode == Paused) carry else Held(first),
					acc_ns: rest + (if (runs and all < due) (due - all) * spec.step_ns else 0),
					last_ns: input.now_ns,
					tick: done + all,
					steps: all,
					# With no clock, and while a step is held, the frame draws the newest state.
					alpha: if (runs and !held_back) rest.to_f32() / spec.step_ns.to_f32() else 1,
					counts: counts2,
					huds: huds2,
					changed: store_bits.bitwise_or(hud_bits),
					held: held_back,
					mode: if (runs) mode else Paused,
					at: $at,
					loads: save_loads,
				},
			},
			x3,
		)
	}

	## Exactly one fixed step with this input and no clock, for a rollback, a replay, a server or
	## a test. If a phase is not ready, the step does not run and `held` is true.
	one : Game.Spec(w, i, ev, c, x), Game.State(w, i, ev, c), i, x -> (Game.State(w, i, ev, c), x)
	one = |spec, state, input, lent| {
		{ user, events, cues, engine } = state
		now = engine.tick + 1
		(g0, x0, go) = ready_all(spec, { user, events, cues, now }, lent, now)
		(g, x2) = if (go) range(spec, g0, x0, { dt: dt_of(spec), tick: now, input }, 0, end_of(spec)) else (g0, x0)
		{ user: u2, events: e2, cues: c2, now: _ } = g
		({ user: u2, events: e2, cues: c2, engine: { ..engine, tick: if (go) now else engine.tick, at: 0, held: !go } }, x2)
	}

	## The mode from the next turn on.
	set_mode : Game.State(w, i, ev, c), Game.Mode -> Game.State(w, i, ev, c)
	set_mode = |{ user, events, cues, engine }, m| { user, events, cues, engine: { ..engine, mode: m } }

	## Call it after all consumers have folded the cues of the frame.
	sent : Game.State(w, i, ev, c) -> Game.State(w, i, ev, c)
	sent = |{ user, events, cues, engine }| { user, events, cues: cues.sent(), engine }

	## The game with the world of a save: `from` has the world and the events that waited, and the
	## number is the step of that world. Nothing of the game before stays: its cues stop (`Cues.load`), the
	## input that waits for a step is dropped, and `Rewind.back` gives `Gone` for the steps that
	## were kept before. The mode stays. `from.user` is the whole world record, so the parts that a
	## save does not hold must be those of a new game, as `Reload.game` of `game` does.
	load : Game.State(w, i, ev, c), Game.Kept(w, ev), U64 -> Game.State(w, i, ev, c)
	load = |{ user: _, events, cues, engine }, from, to| {
		{
			user: from.user,
			events: events.copy_from(from.events),
			cues: cues.load(to),
			engine: { ..engine, tick: to, carry: Empty, acc_ns: 0, at: 0, held: False, changed: 0xFFFF_FFFF_FFFF_FFFF, loads: engine.loads + 1 },
		}
	}

	## `f` on the world between two steps, such as to make joints after a load. Its events and cues
	## wait as those of a step do.
	between : Game.State(w, i, ev, c), (Game.World(w, ev, c) -> Game.World(w, ev, c)) -> Game.State(w, i, ev, c)
	between = |{ user, events, cues, engine }, f| {
		done = f({ user, events, cues, now: engine.tick })
		{ user: done.user, events: done.events, cues: done.cues, engine }
	}

	## Engine: the saves that were loaded into this game.
	loads : Game.State(w, i, ev, c) -> U64
	loads = |state| state.engine.loads

	## Engine: for `Rewind`.
	kept : Game.State(w, i, ev, c) -> Game.Kept(w, ev)
	kept = |state| { user: state.user, events: state.events }

	## Engine: the content of the second in the lists of the first.
	copy_kept : Game.Kept(w, ev), Game.Kept(w, ev), (w, w -> w) -> Game.Kept(w, ev)
	copy_kept = |{ user, events }, from, copy| { user: copy(user, from.user), events: events.copy_from(from.events) }

	## Engine: the state after step `tick`, from what was kept of it.
	restore : Game.State(w, i, ev, c), Game.Kept(w, ev), U64, (w, w -> w) -> Game.State(w, i, ev, c)
	restore = |{ user, events, cues, engine }, from, t, copy| {
		k = Game.copy_kept({ user, events }, from, copy)
		{ user: k.user, events: k.events, cues: cues.rewind(t), engine: { ..engine, tick: t, at: 0, held: False } }
	}

	## The labels whose stores or HUD numbers changed in this turn, one bit for each label of
	## `labels`. Past label 62, all labels share bit 63.
	changed : Game.State(w, i, ev, c) -> U64
	changed = |state| state.engine.changed

	## Where the frame draws: 0 at the start of the last step, 1 at its end.
	alpha : Game.State(w, i, ev, c) -> F32
	alpha = |state| state.engine.alpha

	## The steps since the start.
	tick : Game.State(w, i, ev, c) -> U64
	tick = |state| state.engine.tick

	## The steps of the last turn.
	steps : Game.State(w, i, ev, c) -> U64
	steps = |state| state.engine.steps

	## True when a step was due and a phase was not ready for it.
	held : Game.State(w, i, ev, c) -> Bool
	held = |state| state.engine.held

	## The next entry of `names` in a step that `Phases` began, 0 between two steps.
	phase : Game.State(w, i, ev, c) -> U64
	phase = |state| state.engine.at
}

dt_of : Game.Spec(w, i, ev, c, x) -> F32
dt_of = |spec| spec.step_ns.to_f32() / 1000000000

# The number of entries of a step (`Game.names`).
end_of : Game.Spec(w, i, ev, c, x) -> U64
end_of = |spec| spec.phases.len() + 2

plain : Str, (Game.World(w, ev, c), Game.Ctx(i) -> Game.World(w, ev, c)) -> Game.Phase(w, i, ev, c, x)
plain = |name, f| Game.custom({ name, turn: |w, x| (w, x), ready: |w, x, _| (w, x, True), run: |g, x, ctx| (f(g, ctx), x) })

# The events from `i` on, at most `most` (`Game.on`).
drain : Game.World(w, ev, c), Game.Ctx(i), (Game.World(w, ev, c), Game.Ctx(i), ev -> Game.World(w, ev, c)), U64, U64 -> Game.World(w, ev, c)
drain = |g, ctx, f, i, most|
	match if (i < most) g.events.at(i) else Err(End) {
		Ok(ev) => drain(f(g, ctx, ev), ctx, f, i + 1, most)
		Err(_) => {
			{ user, events, cues, now } = g
			{ user, events: events.drop_first(i), cues, now }
		}
	}

part_of : Str, Game.Lens(w, Store(e), U64, Store.Found(e)), (Game.World(w, ev, c) -> Game.World(w, ev, c)) -> Game.Part(w, ev, c) where [e.pose : e -> Store.Pose]
part_of = |name, lens, sweep| {
	name,
	snap: |w| lens(w, 0, |s, _| (s.snapshot(), Done)).0,
	sweep,
	count: |w| match lens(w, 0, |s, _| (s, Count(s.len()))).1 {
		Count(n) => n
		_ => 0
	},
}

part3_of : Str, Game.Lens(w, Store(e), U64, Store.Found(e)), (Game.World(w, ev, c) -> Game.World(w, ev, c)) -> Game.Part(w, ev, c) where [e.pose3 : e -> Store.Pose3]
part3_of = |name, lens, sweep| {
	name,
	snap: |w| lens(w, 0, |s, _| (s.snapshot3(), Done)).0,
	sweep,
	count: |w| match lens(w, 0, |s, _| (s, Count(s.len()))).1 {
		Count(n) => n
		_ => 0
	},
}

sweep_all : Game.World(w, ev, c), Game.Lens(w, Store(e), U64, Store.Found(e)) -> Game.World(w, ev, c) where [e.alive : e -> Bool]
sweep_all = |{ user, events, cues, now }, lens| {
	(user2, _) = lens(user, 0, |s, _| (s.sweep(), Done))
	{ user: user2, events, cues, now }
}

# Remove the dead entities at dense indexes below `n`, from the end, with the hook after each.
sweep_gone : Game.World(w, ev, c), Game.Lens(w, Store(e), U64, Store.Found(e)), (Game.World(w, ev, c), Store.Id, e -> Game.World(w, ev, c)), U64 -> Game.World(w, ev, c)
	where [e.alive : e -> Bool]
sweep_gone = |g, lens, gone, n| {
	{ user, events, cues, now } = g
	(user2, found) = lens(user, n, |s, below| s.take_dead(below))
	g2 : Game.World(w, ev, c)
	g2 = { user: user2, events, cues, now }
	match found {
		Dead(i, id, item) => sweep_gone(gone(g2, id, item), lens, gone, i)
		_ => g2
	}
}

# The steps `k` to `n - 1` of a turn, until a phase is not ready. Gives the number of steps that ran.
steps_from : Game.Spec(w, i, ev, c, x), Game.World(w, ev, c), x, { dt : F32, done : U64, first : i, later : i, end : U64 }, U64, U64 -> (Game.World(w, ev, c), x, U64)
steps_from = |spec, g, lent, at, k, n|
	if k >= n {
		(g, lent, k)
	} else {
		(g1, x1, go) = ready_all(spec, g, lent, at.done + k + 1)
		if go {
			(g2, x2) = range(spec, g1, x1, { dt: at.dt, tick: at.done + k + 1, input: if (k == 0) at.first else at.later }, 0, at.end)
			steps_from(spec, g2, x2, at, k + 1, n)
		} else {
			(g1, x1, k)
		}
	}

# Ask every phase, also after one refused: a phase may start work in `ready`.
ready_all : Game.Spec(w, i, ev, c, x), Game.World(w, ev, c), x, U64 -> (Game.World(w, ev, c), x, Bool)
ready_all = |spec, g, lent, tick| {
	{ user, events, cues, now } = g
	var $u = user
	var $x = lent
	var $go = True
	for p in spec.phases {
		(u2, x2, ok) = (p.ready)($u, $x, tick)
		$u = u2
		$x = x2
		$go = $go and ok
	}
	({ user: $u, events, cues, now }, $x, $go)
}

# The entries `from` to `to - 1` of a step: 0 keeps the start poses, then the phases, then the sweep.
range : Game.Spec(w, i, ev, c, x), Game.World(w, ev, c), x, Game.Ctx(i), U64, U64 -> (Game.World(w, ev, c), x)
range = |spec, g, lent, ctx, from, to| {
	var $g = if (from == 0) begin(spec, g, ctx.tick) else { ..g, now: ctx.tick }
	var $x = lent
	var $k = 1.U64
	for p in spec.phases {
		if $k >= from and $k < to {
			(g2, x2) = (p.run)($g, $x, ctx)
			$g = g2
			$x = x2
		}
		$k = $k + 1
	}
	if to > $k {
		for p in spec.stores {
			$g = (p.sweep)($g)
		}
	}
	($g, $x)
}

# The entry `start` of a step.
begin : Game.Spec(w, i, ev, c, x), Game.World(w, ev, c), U64 -> Game.World(w, ev, c)
begin = |spec, g, tick| {
	{ user, events, cues, now: _ } = g
	var $u = user
	for p in spec.stores {
		$u = (p.snap)($u)
	}
	{ user: $u, events, cues: cues.begin(tick), now: tick }
}

# The bit of label `i`. The labels past 62 share the last one.
bit : U64 -> U64
bit = |i| (1.U64).shl_wrap(i.min(63).to_u8_wrap())

# Write item `i`, or append it to a list that is too short (a spec that grew).
put : List(U64), U64, U64 -> List(U64)
put = |l, i, v| if (i < l.len()) (l.set(i, v) ?? []) else l.append(v)

# The bit of each store that changed its count, or has entities after a step, and the new counts.
count_bits : List(Game.Part(w, ev, c)), w, List(U64), Bool -> (List(U64), U64)
count_bits = |parts, w, counts, stepped| {
	var $counts = counts
	var $bits = 0.U64
	var $i = 0.U64
	for p in parts {
		c = (p.count)(w)
		if (stepped and c > 0) or c != ($counts.get($i) ?? 0) {
			$bits = $bits.bitwise_or(bit($i))
		}
		$counts = put($counts, $i, c)
		$i = $i + 1
	}
	($counts, $bits)
}

# The bit of each HUD number that changed, and the new numbers. HUD labels follow the stores.
hud_bits_of : List(Game.Hud(w)), w, List(U64), U64 -> (List(U64), U64)
hud_bits_of = |all, w, last, first| {
	var $last = last
	var $bits = 0.U64
	var $i = 0.U64
	for h in all {
		v = (h.read)(w)
		if v != ($last.get($i) ?? 0) {
			$bits = $bits.bitwise_or(bit(first + $i))
		}
		$last = put($last, $i, v)
		$i = $i + 1
	}
	($last, $bits)
}

# ------------------------------------------------------------ tests

Ball := { x : F32, v : F32, life : U8 }.{
	pose : Ball -> Store.Pose
	pose = |b| { x: b.x, y: 0, angle: 0 }

	alive : Ball -> Bool
	alive = |b| b.life > 0

	## Moves by `v` a second.
	move : Ball, Game.Ctx(Bool) -> Ball
	move = |b, c| { ..b, x: b.x + b.v * c.dt }

	## Ages by one a step, and tells its last step.
	age : Ball, Game.Ctx(Bool), U64, Out(Ev, Note) -> (Ball, Out(Ev, Note))
	age = |b, _, waves, out| {
		life = b.life - 1
		({ ..b, life }, if (life == 0) out.emit(Last(waves * 100 + out.me().parts().slot.to_u64())).cue(Bye(b.x)) else out)
	}
}

Ev := [Last(U64), Swept(U64), Echo(U64)]

Note := [Bye(F32), Press].{
	index : Note -> U64
	index = |n| match n {
		Bye(_) => 0
		Press => 1
	}
}

W : { balls : Store(Ball), other : Store(Ball), presses : U64, steps : List(U64), waves : U64, heard : List(Ev) }

balls : Game.Lens(W, Store(Ball), b, c)
balls = |w, b, f| {
	(a, c) = f(w.balls, b)
	({ ..w, balls: a }, c)
}

other : Game.Lens(W, Store(Ball), b, c)
other = |w, b, f| {
	(a, c) = f(w.other, b)
	({ ..w, other: a }, c)
}

# What the frame lends in the tests: the ticks that `ready` allows, and the calls of the hooks.
Lent : { until : U64, calls : List(Call) }

Call : [Turn, Ready(U64), Ran(U64)]

free : Lent
free = { until: 99, calls: [] }

# Counts the steps that saw a press, logs the ticks, and starts a wave of two balls in an empty store.
rules : Game.World(W, Ev, Note), Game.Ctx(Bool) -> Game.World(W, Ev, Note)
rules = |g, c| {
	noted = g.edit(|w| { ..w, presses: w.presses + (if (c.input) 1 else 0), steps: w.steps.append(c.tick) })
	pressed = if (c.input) noted.cue(0, Press) else noted
	if pressed.read(|w| w.balls.len()) > 0 {
		pressed
	} else {
		pressed.spawn_n(balls, 2, 10, |gap, i| { x: gap * i.to_f32(), v: 100, life: 3 }).edit(|w| { ..w, waves: w.waves + 1 })
	}
}

test_spec : Game.Spec(W, Bool, Ev, Note, Lent)
test_spec = {
	step_ns: 10000000,
	max_steps: 3,
	events: 4,
	cues: { room: 16, window: 8 },
	stores: [Game.store_gone("balls", balls, |g, id, _| g.emit(Swept(id.key()))), Game.store("other", other)],
	phases: [
		Game.each("move", balls, Ball.move),
		Game.each_out("age", balls, |w| w.waves, Ball.age),
		Game.run("rules", rules),
		Game.on("events", |g, _, ev| g.edit(|w| { ..w, heard: w.heard.append(ev) })),
		Game.custom({
			name: "hooks",
			turn: |w, x| (w, { ..x, calls: x.calls.append(Turn) }),
			ready: |w, x, tick| (w, { ..x, calls: x.calls.append(Ready(tick)) }, tick <= x.until),
			run: |g, x, c| (g, { ..x, calls: x.calls.append(Ran(c.tick)) }),
		}),
	],
	huds: [Game.hud("presses", |w| w.presses), Game.hud("waves", |w| w.waves)],
	merge: |a, b| a or b,
}

St : Game.State(W, Bool, Ev, Note)

new_game : {} -> St
new_game = |_| Game.start(test_spec, { balls: Store.with_capacity(4), other: Store.with_capacity(4), presses: 0, steps: [], waves: 0, heard: [] })

# A turn at `ms` milliseconds.
play : St, U64, Bool -> St
play = |g, ms, pressed| Game.step(test_spec, g, { now_ns: ms * 1000000, first: pressed, later: False }, free).0

# A turn whose steps after tick `until` are not ready.
turn_until : St, U64, Bool, U64 -> (St, List(Call))
turn_until = |g, ms, pressed, until| {
	(g2, x) = Game.step(test_spec, g, { now_ns: ms * 1000000, first: pressed, later: False }, { until, calls: [] })
	(g2, x.calls)
}

# Turns at the times `ms`, with a press in each turn.
turns : List(U64) -> St
turns = |ms| ms.fold(new_game({}), |g, t| play(g, t, True))

drawn : St -> List(F32)
drawn = |g| g.user.balls.fold_drawn(Game.alpha(g), [], |l, _, _, p| l.append(p.x))

xs : St -> List(F32)
xs = |g| g.user.balls.fold([], |l, _, b| l.append(b.x))

expect Game.labels(test_spec) == ["user.balls", "user.other", "user.presses", "user.waves"]
expect Game.names(test_spec) == ["start", "move", "age", "rules", "events", "hooks", "sweep"]

# The first turn runs no step. Then 25 ms owe 2 steps and half a step.
expect {
	g = turns([1000])
	Game.steps(g) == 0 and Game.tick(g) == 0 and Game.changed(g) == 0 and !Game.held(g) and g.user.steps == []
}

expect {
	g = turns([1000, 1025])
	Game.steps(g) == 2 and Game.tick(g) == 2 and Game.alpha(g) == 0.5 and g.user.steps == [1, 2]
}

# Whole steps above max_steps are dropped. The rest stays.
expect {
	g = turns([1000, 1057])
	Game.steps(g) == 3 and Game.alpha(g) == 0.7 and g.user.steps == [1, 2, 3]
}

# A time that goes back runs no step.
expect Game.steps(turns([1000, 1030, 900])) == 0

# A press of the turn reaches its first step only. The later input goes to all others.
expect turns([1000, 1030]).user.presses == 1 and turns([1000, 1030, 1040]).user.presses == 2

expect {
	(g, _) = Game.step(test_spec, play(new_game({}), 1000, False), { now_ns: 1030000000, first: False, later: True }, free)
	g.user.presses == 2
}

# A press in a turn that runs no step reaches the first step of the next turn, once.
expect {
	g1 = play(play(new_game({}), 1000, False), 1001, True)
	g2 = play(play(g1, 1002, False), 1030, False)
	g1.user.presses == 0 and g2.user.presses == 1 and play(g2, 1040, False).user.presses == 1
}

# The wave starts in step 1 at 0 and 10, and step 2 moves it. With alpha 0 the frame draws the
# start of the last step, and with 0.5 the middle.
expect {
	g = turns([1000, 1020])
	g.user.waves == 1 and drawn(g) == [0, 10] and xs(g) == [1, 11]
}
expect drawn(turns([1000, 1025])) == [0.5, 10.5] and drawn(turns([1000, 1035])) == [1.5, 11.5]

# Life 3: the sweep of step 4 removes the balls, and step 5 starts the next wave.
expect {
	g = turns([1000, 1030, 1040])
	g.user.balls.len() == 0 and g.user.waves == 1 and turns([1000, 1030, 1050]).user.waves == 2
}

# The entity emits in its last step, and the handler gets it in the same step. The hook of the
# sweep runs later, so its events wait for the next step.
expect {
	g4 = turns([1000, 1030, 1040])
	g5 = play(g4, 1050, False)
	name = |ev| match ev {
		Last(n) => n
		Swept(n) => n
		Echo(_) => 0
	}
	g4.user.heard.map(name) == [100, 101] and g4.events.len() == 2 and g5.user.heard.map(name) == [100, 101, 0x1_0000_0001, 1] and g5.events.len() == 0
}

# The cues of a turn have their steps, and `sent` ends them.
expect {
	g = turns([1000, 1030, 1040])
	told = |s| s.cues.fold([], |l, news| match news {
		Start({ id: _, tick, what: Bye(x) }) => l.append((tick, x))
		Start({ id: _, tick, what: Press }) => l.append((tick, -1))
		Stop(_) => l
	})
	told(g) == [(1, -1), (4, 3), (4, 13), (4, -1)] and told(Game.sent(g)) == []
}

# Changed bits: balls (bit 0) has entities. other (bit 1) is empty and kept its count. presses
# (bit 2) and waves (bit 3) changed in the first turn with steps, and not in the next.
expect {
	g = turns([1000, 1010])
	Game.changed(g) == 0b1101 and Game.changed(play(g, 1020, False)) == 0b0001 and Game.changed(play(g, 1011, True)) == 0
}

# A store whose count changed to 0 sets its bit once.
expect {
	g1 = play(turns([1000, 1030]), 1040, False)
	g1.user.balls.len() == 0 and Game.changed(g1) == 0b0001 and Game.changed(play(g1, 1041, False)) == 0
}

# A turn with no step reports what the app changed between two turns.
expect {
	g0 = turns([1000, 1030])
	{ user, events, cues, engine } = g0
	(more, _) = user.other.spawn({ x: 0, v: 0, life: 9 })
	g1 = play({ user: { ..user, other: more, presses: 7 }, events, cues, engine }, 1031, False)
	Game.steps(g1) == 0 and Game.changed(g1) == 0b0110 and Game.changed(play(g1, 1032, False)) == 0
}

# Past label 62, every label is bit 63.
expect bit(0) == 1 and bit(62) == 0x4000_0000_0000_0000 and bit(63) == 0x8000_0000_0000_0000 and bit(70) == 0x8000_0000_0000_0000

# ------------------------------------------------------------ phases that are not ready

# The hooks run in this order, and each step asks `ready` with its tick.
expect {
	(g, calls) = turn_until(turns([1000]), 1020, True, 99)
	calls == [Turn, Ready(1), Ran(1), Ready(2), Ran(2)] and !Game.held(g)
}

# A held step keeps its time and its press, and the frame draws the newest state.
expect {
	(g1, calls) = turn_until(turns([1000, 1020]), 1035, True, 2)
	g2 = play(g1, 1035, False)
	calls == [Turn, Ready(3)] and Game.held(g1) and Game.steps(g1) == 0 and Game.alpha(g1) == 1 and Game.changed(g1) == 0
		and g2.user.presses == g1.user.presses + 1 and Game.tick(g2) == 3 and Game.alpha(g2) == 0.5 and !Game.held(g2)
}

# A hold in the middle of a turn: the steps before it ran.
expect {
	(g1, _) = turn_until(turns([1000]), 1030, True, 2)
	g2 = play(g1, 1030, False)
	Game.held(g1) and Game.steps(g1) == 2 and Game.steps(g2) == 1 and g2.user.presses == 1
}

# A phase that refuses does not hide the step from the phases after it.
expect {
	stubborn = Game.custom({ name: "no", turn: |w, x| (w, x), ready: |w, x, _| (w, x, False), run: |g, x, _| (g, x) })
	spec = { ..test_spec, phases: [stubborn].concat(test_spec.phases) }
	(g, x) = Game.step(spec, turns([1000]), { now_ns: 1010000000, first: False, later: False }, free)
	Game.held(g) and x.calls == [Turn, Ready(1)]
}

# ------------------------------------------------------------ modes

# Seven turns of one phase make the same step as one turn, with the press of the first of them.
# A press in the pause between them does not count.
expect {
	start0 = turns([1000])
	whole = play(start0, 1010, True)
	one_phase = |g, pressed| play(Game.set_mode(g, Phases(1)), 1000, pressed)
	half = one_phase(one_phase(one_phase(start0, True), False), False)
	paused = play(half, 1500, True)
	done = [1, 2, 3, 4].fold(paused, |g, _| one_phase(g, False))
	quiet = play(Game.set_mode(play(new_game({}), 1000, False), Phases(2)), 1000, False)
	unpressed = play(Game.set_mode(play(quiet, 1500, True), Phases(9)), 1500, False)
	Game.phase(half) == 3 and Game.phase(paused) == 3 and Game.tick(paused) == 0 and Game.phase(done) == 0 and Game.tick(done) == 1
		and unpressed.user.presses == 0 and done.user.steps == [1] and done.user.presses == 1 and xs(done) == xs(whole) and Game.changed(half) == 0
}

# `Phases` with more entries than the step has stops at its end. A step that `Phases` began ends
# before the next whole steps.
expect {
	g = play(Game.set_mode(turns([1000]), Phases(99)), 1000, False)
	half = play(Game.set_mode(turns([1000]), Phases(4)), 1000, False)
	two = play(Game.set_mode(half, Steps(2)), 1000, False)
	run = play(Game.set_mode(half, Run), 1020, False)
	Game.tick(g) == 1 and Game.phase(g) == 0 and Game.tick(two) == 2 and two.user.steps == [1, 2] and run.user.steps == [1, 2] and Game.phase(run) == 0
}

# A phase that is not ready stops `Phases` at the start of a step.
expect {
	(g, _) = turn_until(Game.set_mode(turns([1000]), Phases(1)), 1000, False, 0)
	Game.held(g) and Game.phase(g) == 0 and Game.tick(g) == 0
}

# `Steps` runs so many steps, then the game is paused. Time in the pause does not count.
expect {
	g1 = play(Game.set_mode(turns([1000]), Steps(5)), 1001, False)
	g2 = play(g1, 2000, False)
	g3 = play(Game.set_mode(g2, Run), 2010, False)
	Game.steps(g1) == 5 and Game.steps(g2) == 0 and Game.steps(g3) == 1 and Game.alpha(g2) == 1
}

# `Slow(50)`: 50 ms are 2 steps and a half, and the frame draws between two steps.
expect {
	g = play(Game.set_mode(turns([1000]), Slow(50)), 1050, False)
	Game.steps(g) == 2 and Game.alpha(g) == 0.5 and Game.steps(play(g, 1070, False)) == 1
}

# ------------------------------------------------------------ one, on

# `one` is a step of the clock, without the clock.
expect {
	a = turns([1000, 1010])
	(b, x) = Game.one(test_spec, new_game({}), True, free)
	(held, _) = Game.one(test_spec, b, True, { ..free, until: 1 })
	Game.tick(b) == 1 and xs(a) == xs(b) and b.user.presses == 1 and x.calls == [Ready(1), Ran(1)]
		and Game.held(held) and Game.tick(held) == 1 and held.user.steps == [1]
}

# Two events that each make two more: 4 for each of the 2 and 64 more run in the step, and the
# rest waits in its order.
expect {
	spec = { ..test_spec, phases: [Game.on("storm", |g, _, ev| match ev {
		Echo(n) => g.edit(|w| { ..w, steps: w.steps.append(n) }).emit(Echo(2 * n)).emit(Echo(2 * n + 1))
		_ => g
	})] }
	{ user, events, cues, engine } = new_game({})
	(g, _) = Game.one(spec, { user, events: events.emit(Echo(2)).emit(Echo(3)), cues, engine }, False, free)
	next = match g.events.at(0) {
		Ok(Echo(n)) => n
		_ => 0
	}
	g.user.steps.len() == 72 and g.user.steps.take_first(5) == [2, 3, 4, 5, 6] and next == 74 and g.events.len() == 74
}

# ------------------------------------------------------------ World

world : {} -> Game.World(W, Ev, Note)
world = |_| {
	{ user, events, cues, engine } = turns([1000, 1010])
	{ user, events, cues, now: engine.tick }
}

expect {
	g = world({})
	(g1, id) = g.ask(other, |s| s.spawn({ x: 5, v: 0, life: 1 }))
	g2 = g1.over_with(balls, |w| w.other, |a, b| b.fold(a, |s, _, o| s.each(o.x, |d, x| { ..d, x: d.x + x })))
	g3 = g2.update(other, id, |b| { ..b, x: 6 }).over(balls, |s| s.each({}, |b, _| { ..b, v: 1 }))
	places = |s| s.fold([], |l, _, b| l.append(b.x))
	places(g3.user.balls) == [5, 15] and places(g3.user.other) == [6] and g3.read(|w| w.other.len()) == 1 and g3.spawn(other, { x: 7, v: 0, life: 1 }).user.other.len() == 2
}

expect {
	g = world({})
	(g1, n) = g.through(balls, 10, |s, k| (s, s.len() + k))
	g2 = g1.through_out(balls, |w| w.waves, |s, waves, out| (s.each({}, |b, _| { ..b, x: 0 }), out.emit(Last(waves)).cue_of(3, Press)))
	n == 12 and g2.user.balls.fold(0, |k, _, b| k + b.x) == 0 and g2.events.len() == g.events.len() + 1 and g2.cues.fold(0, |k, _| k + 1) == 2
}

# ------------------------------------------------------------ 3D

Orb := { z : F32, v : F32 }.{
	pose3 : Orb -> Store.Pose3
	pose3 = |o| { x: 0, y: 0, z: o.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	alive : Orb -> Bool
	alive = |o| o.z < 3
}

W3 : { orbs : Store(Orb), n : U64, gone : List(F32) }

orbs : Game.Lens(W3, Store(Orb), b, c)
orbs = |w, b, f| {
	(a, c) = f(w.orbs, b)
	({ ..w, orbs: a }, c)
}

spec3 : Bool -> Game.Spec(W3, Bool, Ev, Note, {})
spec3 = |hook| {
	step_ns: 10000000,
	max_steps: 3,
	events: 0,
	cues: { room: 0, window: 0 },
	stores: [if (hook) Game.store_gone3("orbs", orbs, |g, _, o| g.edit(|w| { ..w, gone: w.gone.append(o.z) })) else Game.store3("orbs", orbs)],
	phases: [
		Game.each("orbs", orbs, |o, c| { ..o, z: o.z + o.v * c.dt }),
		Game.run("rules", |g, _| if (g.read(|w| w.n) == 0) g.spawn3(orbs, { z: 0, v: 100 }).spawn_n3(orbs, 1, 50, |v, _| { z: 0, v }).edit(|w| { ..w, n: 1 }) else g),
	],
	huds: [],
	merge: |a, b| a or b,
}

turns3 : Bool, List(U64) -> Game.State(W3, Bool, Ev, Note)
turns3 = |hook, ms| {
	spec = spec3(hook)
	ms.fold(Game.start(spec, { orbs: Store.with_capacity3(4), n: 0, gone: [] }), |g, t| Game.step(spec, g, { now_ns: t * 1000000, first: False, later: False }, {}).0)
}

# The 3D store keeps its start poses in each step: the draw is between the last two steps.
expect {
	g = turns3(False, [1000, 1010, 1020, 1035])
	Game.alpha(g) == 0.5 and g.user.orbs.fold_drawn3(Game.alpha(g), [], |l, _, _, p| l.append(p.z)) == [1.5, 0.75]
}

# The sweep of a 3D store, with and without a hook: the fast orb is gone after the step to z 3.
expect {
	end = |hook| turns3(hook, [1000, 1010, 1020, 1030, 1040]).user
	end(False).orbs.len() == 1 and end(True).orbs.len() == 1 and end(True).gone == [3] and end(False).gone == []
}

# A load takes the world, the events and the tick of the save, drops the input that waited for a
# step, and keeps the mode.
expect {
	(turned, _) = Game.step(test_spec, new_game({}), { now_ns: 1000, first: True, later: False }, free)
	waiting = Game.set_mode(turned, Paused)
	kept = Game.kept(Game.one(test_spec, new_game({}), False, free).0)
	loaded = Game.load(waiting, kept, 40)
	(next, _) = Game.one(test_spec, loaded, False, free)
	Game.tick(loaded) == 40 and Game.loads(loaded) == 1 and Game.tick(next) == 41 and Game.loads(next) == 1
		and waiting.engine.carry != Empty and loaded.engine.carry == Empty and loaded.engine.mode == Paused and Game.changed(loaded) != 0 and next.user.presses == kept.user.presses
}

# `between` runs a handler with no step: what it emits and cues waits.
expect {
	state = Game.between(new_game({}), |g| g.emit(Echo(1)).cue(0, Press))
	Game.tick(state) == 0 and state.events.len() == 1 and state.cues.fold(0.U64, |n, _| n + 1) == 1
}

# What a hook changes is there after the step, and no phase sees it before the next one.
expect {
	see = Game.run("see", |g, _| g.edit(|w| { ..w, steps: w.steps.append(w.waves) }))
	spec = { ..test_spec, stores: [Game.store_gone("balls", balls, |g, _, _| g.edit(|w| { ..w, waves: w.waves + 1 }))], phases: [see, Game.each_out("age", balls, |w| w.waves, Ball.age)] }
	lone : St
	lone = Game.between(new_game({}), |g| g.spawn(balls, { x: 0, v: 0, life: 1 }))
	first = Game.one(spec, lone, False, free).0
	next = Game.one(spec, first, False, free).0
	first.user.waves == 1 and first.user.steps == [0] and next.user.steps == [0, 1]
}

# A hook of the sweep and a change between two steps read the number of the step, also of one that
# `Phases` ran in parts.
expect {
	ticks = |g| g.edit(|w| { ..w, steps: w.steps.append(g.at_tick()) })
	spec = { ..test_spec, stores: [Game.store_gone("balls", balls, |g, _, _| ticks(g))], phases: [Game.each_out("age", balls, |w| w.waves, Ball.age)] }
	turn = |g, ms| Game.step(spec, g, { now_ns: ms * 1000000, first: False, later: False }, free).0
	with_balls : St
	with_balls = Game.between(new_game({}), |g| g.spawn(balls, { x: 0, v: 0, life: 2 }).spawn(balls, { x: 0, v: 0, life: 4 }))
	ran = turn(turn(with_balls, 1000), 1030)
	last = [1, 2].fold(ran, |g, n| turn(Game.set_mode(g, Phases(n)), 1040))
	Game.between(last, ticks).user.steps == [2, 4, 4]
}
