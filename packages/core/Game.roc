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
	World(w, ev, c) :: { user : w, events : Events(ev), cues : Cues(c) }.{

		## A number or another small value of the user record. Not a store: see `over_with`.
		read : Game.World(w, ev, c), (w -> a) -> a
		read = |g, f| f(g.user)

		## Change scalars of the user record.
		edit : Game.World(w, ev, c), (w -> w) -> Game.World(w, ev, c)
		edit = |{ user, events, cues }, f| { user: f(user), events, cues }

		## Change a part in place.
		over : Game.World(w, ev, c), Game.Lens(w, a, {}, {}), (a -> a) -> Game.World(w, ev, c)
		over = |{ user, events, cues }, lens, f| {
			(user2, _) = lens(user, {}, |a, u| (f(a), u))
			{ user: user2, events, cues }
		}

		## Change a part in place, with something read from the rest of the record, such as another
		## store.
		over_with : Game.World(w, ev, c), Game.Lens(w, a, r, {}), (w -> r), (a, r -> a) -> Game.World(w, ev, c)
		over_with = |{ user, events, cues }, lens, get, f| {
			(user2, _) = lens(user, get(user), |a, r| (f(a, r), {}))
			{ user: user2, events, cues }
		}

		## Change a part in place and get an answer from it, such as a new body or id.
		ask : Game.World(w, ev, c), Game.Lens(w, a, {}, b), (a -> (a, b)) -> (Game.World(w, ev, c), b)
		ask = |{ user, events, cues }, lens, f| {
			(user2, b) = lens(user, {}, |a, _| f(a))
			({ user: user2, events, cues }, b)
		}

		## An event for the next `Game.on` phase.
		emit : Game.World(w, ev, c), ev -> Game.World(w, ev, c)
		emit = |{ user, events, cues }, ev| { user, events: events.emit(ev), cues }

		## A cue for the outside. `from`: the entity that it belongs to (`id.key()`), or 0.
		cue : Game.World(w, ev, c), U64, c -> Game.World(w, ev, c) where [c.index : c -> U64]
		cue = |{ user, events, cues }, from, what| { user, events, cues: cues.put(from, what) }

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
		through = |{ user, events, cues }, lens, b, f| {
			(user2, d) = lens(user, b, f)
			({ user: user2, events, cues }, d)
		}

		## Engine: change a part that emits, with something read from the record.
		through_out : Game.World(w, ev, c), Game.Lens(w, a, Store.Both(r, Out(ev, c)), Out(ev, c)), (w -> r), (a, r, Out(ev, c) -> (a, Out(ev, c))) -> Game.World(w, ev, c)
		through_out = |{ user, events, cues }, lens, get, f| {
			out : Out(ev, c)
			out = { events, cues, who: Store.Id.none }
			(user2, { events: events2, cues: cues2, who: _ }) = lens(user, { r: get(user), q: out, pad: [] }, |a, { r, q, pad: _ }| f(a, r, q))
			{ user: user2, events: events2, cues: cues2 }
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
	## step.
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
		|{ user, events, cues }, ctx| {
			(user2, _) = lens(user, {}, |s, u| (s.each(ctx, f), u))
			{ user: user2, events, cues }
		},
	)

	## `f` for each entity, with something read from the rest of the record, and the events and
	## cues that it can emit. What `read` gives is as it was before the first entity.
	each_out : Str, Game.Lens(w, Store(e), Store.Both(r, Out(ev, c)), Out(ev, c)), (w -> r), (e, Game.Ctx(i), r, Out(ev, c) -> (e, Out(ev, c))) -> Game.Phase(w, i, ev, c, x)
	each_out = |name, lens, read, f| plain(
		name,
		|{ user, events, cues }, ctx| {
			out : Out(ev, c)
			out = { events, cues, who: Store.Id.none }
			both = { r: read(user), q: out, pad: [] }
			(user2, { events: events2, cues: cues2, who: _ }) = lens(user, both, |s, b| s.each_with(ctx, b, |id, e, k, r, o| f(e, k, r, o.of(id))))
			{ user: user2, events: events2, cues: cues2 }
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

	start : Game.Spec(w, i, ev, c, x), w -> Game.State(w, i, ev, c)
	start = |spec, user| {
		user,
		events: Events.with_capacity(spec.events),
		cues: Cues.new(spec.cues),
		engine: { carry: Empty, acc_ns: 0, last_ns: 0, tick: 0, steps: 0, alpha: 0, counts: List.repeat(0, spec.stores.len()), huds: List.repeat(0, spec.huds.len()), changed: 0, held: False, mode: Run, at: 0 },
	}

	## One turn of the frame loop: `turn` of each phase, then the steps that are due.
	step : Game.Spec(w, i, ev, c, x), Game.State(w, i, ev, c), Game.Input(i), x -> (Game.State(w, i, ev, c), x)
	step = |spec, state, input, lent| {
		{ user, events, cues, engine } = state
		{ carry, acc_ns, last_ns, tick: done, steps: _, alpha: _, counts, huds, changed: _, held: _, mode, at } = engine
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
		g0 = { user: $u, events, cues }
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
		{ user: user2, events: events2, cues: cues2 } = g3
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
		(g0, x0, go) = ready_all(spec, { user, events, cues }, lent, now)
		(g, x2) = if (go) range(spec, g0, x0, { dt: dt_of(spec), tick: now, input }, 0, end_of(spec)) else (g0, x0)
		{ user: u2, events: e2, cues: c2 } = g
		({ user: u2, events: e2, cues: c2, engine: { ..engine, tick: if (go) now else engine.tick, at: 0, held: !go } }, x2)
	}

	set_mode : Game.State(w, i, ev, c), Game.Mode -> Game.State(w, i, ev, c)
	set_mode = |{ user, events, cues, engine }, m| { user, events, cues, engine: { ..engine, mode: m } }

	## Call it after all consumers have folded the cues of the frame.
	sent : Game.State(w, i, ev, c) -> Game.State(w, i, ev, c)
	sent = |{ user, events, cues, engine }| { user, events, cues: cues.sent(), engine }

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

# At most 4 events for each that waited at the start, and 64 more. The rest waits for the next step,
# so handlers that answer each other for ever slow the game down and do not stop it.
drain : Game.World(w, ev, c), Game.Ctx(i), (Game.World(w, ev, c), Game.Ctx(i), ev -> Game.World(w, ev, c)), U64, U64 -> Game.World(w, ev, c)
drain = |g, ctx, f, i, most|
	match if (i < most) g.events.at(i) else Err(End) {
		Ok(ev) => drain(f(g, ctx, ev), ctx, f, i + 1, most)
		Err(_) => {
			{ user, events, cues } = g
			{ user, events: events.drop_first(i), cues }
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
sweep_all = |{ user, events, cues }, lens| {
	(user2, _) = lens(user, 0, |s, _| (s.sweep(), Done))
	{ user: user2, events, cues }
}

# Remove the dead entities at dense indexes below `n`, from the end, with the hook after each.
sweep_gone : Game.World(w, ev, c), Game.Lens(w, Store(e), U64, Store.Found(e)), (Game.World(w, ev, c), Store.Id, e -> Game.World(w, ev, c)), U64 -> Game.World(w, ev, c)
	where [e.alive : e -> Bool]
sweep_gone = |g, lens, gone, n| {
	{ user, events, cues } = g
	(user2, found) = lens(user, n, |s, below| s.take_dead(below))
	g2 : Game.World(w, ev, c)
	g2 = { user: user2, events, cues }
	match found {
		Dead(i, id, item) => sweep_gone(gone(g2, id, item), lens, gone, i)
		_ => g2
	}
}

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

ready_all : Game.Spec(w, i, ev, c, x), Game.World(w, ev, c), x, U64 -> (Game.World(w, ev, c), x, Bool)
ready_all = |spec, g, lent, tick| {
	{ user, events, cues } = g
	var $u = user
	var $x = lent
	var $go = True
	for p in spec.phases {
		(u2, x2, ok) = (p.ready)($u, $x, tick)
		$u = u2
		$x = x2
		$go = $go and ok
	}
	({ user: $u, events, cues }, $x, $go)
}

# The entries `from` to `to - 1` of a step: 0 keeps the start poses, then the phases, then the sweep.
range : Game.Spec(w, i, ev, c, x), Game.World(w, ev, c), x, Game.Ctx(i), U64, U64 -> (Game.World(w, ev, c), x)
range = |spec, g, lent, ctx, from, to| {
	var $g = if (from == 0) begin(spec, g, ctx.tick) else g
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

begin : Game.Spec(w, i, ev, c, x), Game.World(w, ev, c), U64 -> Game.World(w, ev, c)
begin = |spec, g, tick| {
	{ user, events, cues } = g
	var $u = user
	for p in spec.stores {
		$u = (p.snap)($u)
	}
	{ user: $u, events, cues: cues.begin(tick) }
}

bit : U64 -> U64
bit = |i| (1.U64).shl_wrap(i.min(63).to_u8_wrap())

put : List(U64), U64, U64 -> List(U64)
put = |l, i, v| if (i < l.len()) (l.set(i, v) ?? []) else l.append(v)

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
