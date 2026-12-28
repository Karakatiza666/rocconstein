import core.Cues
import core.Events
import core.Game
import core.Out
import core.Rewind
import core.Store
import core.Timer

## The world of the cases `step1` to `again`: rocks that die, events that make new ones, cues, a
## hook for the dead, a timer and a rollback. In each step about 1 rock in 13 dies.
Field :: [].{
	Pad : { fire : Bool, wind : F32 }

	Ev := [Died({ who : Store.Id, x : F32, size : U32 }), Fired]

	Cue := [Boom({ x : F32, size : U32 }), Pew, Gone(U64)].{
		index : Field.Cue -> U64
		index = |c| match c {
			Boom(_) => 0
			Pew => 1
			Gone(_) => 2
		}
	}

	Rock := { x : F32, vx : F32, hp : U32, size : U32, dies : Timer }.{
		pose : Field.Rock -> Store.Pose
		pose = |r| { x: r.x, y: 0, angle: 0 }

		alive : Field.Rock -> Bool
		alive = |r| r.hp > 0

		step : Field.Rock, Game.Ctx(Field.Pad), { wind : F32 }, Out(Field.Ev, Field.Cue) -> (Field.Rock, Out(Field.Ev, Field.Cue))
		step = |r, c, air, out| {
			moved = { ..r, x: r.x + (r.vx + air.wind) * c.dt }
			if r.dies.due(c) {
				({ ..moved, hp: 0 }, out.emit(Died({ who: out.me(), x: r.x, size: r.size })).cue(Boom({ x: r.x, size: r.size })))
			} else {
				(moved, out)
			}
		}
	}

	Shot := { x : F32, ttl : F32 }.{
		pose : Field.Shot -> Store.Pose
		pose = |s| { x: s.x, y: 1, angle: 0 }

		alive : Field.Shot -> Bool
		alive = |s| s.ttl > 0

		step : Field.Shot, Game.Ctx(Field.Pad) -> Field.Shot
		step = |s, c| { x: s.x + c.dt, ttl: s.ttl - c.dt }
	}

	User : { rocks : Store(Field.Rock), shots : Store(Field.Shot), score : U64, wind : F32, gone : U64 }

	Model : { game : Game.State(Field.User, Field.Pad, Field.Ev, Field.Cue), ring : Rewind(Field.User, Field.Ev), now : U64, heard : U64 }

	start : U64 -> Field.Model
	start = |n| {
		var $rocks = Store.with_capacity(4 * n)
		var $i = 0.U64
		while $i < n {
			$rocks = $rocks.spawn({ x: $i.to_f32(), vx: 1, hp: 1, size: if ($i % 2 == 0) 2 else 1, dies: Timer.at($i % 13 + 7) }).0
			$i = $i + 1
		}
		{
			game: Game.start(spec, { ..empty(0), rocks: $rocks }),
			ring: Rewind.new(9, |_| { user: empty(n), events: Events.with_capacity(16) }),
			now: 1000000000,
			heard: 0,
		}
	}

	## A turn with `k` steps of the clock.
	clocked : Field.Model, U64 -> Field.Model
	clocked = |{ game, ring, now, heard }, k| {
		next = now + k * step_ns
		(g, _) = Game.step(spec, game, { now_ns: next, first: pad, later: { ..pad, fire: False } }, {})
		# The first turn has no time before it. Each later one runs all its steps.
		if now != 1000000000 and Game.steps(g) != k {
			crash "field: a turn ran fewer steps than it owes"
		}
		heard2 = g.cues.fold(heard, count)
		{ game: Game.sent(g), ring, now: next, heard: heard2 }
	}

	## A turn with one entry of a step.
	phase : Field.Model -> Field.Model
	phase = |{ game, ring, now, heard }| {
		next = now + step_ns
		(g, _) = Game.step(spec, Game.set_mode(game, Phases(1)), { now_ns: next, first: pad, later: pad }, {})
		{ game: Game.sent(g), ring, now: next, heard }
	}

	## `Game.one` and `Rewind.keep`. With `back` above 0 the game then goes back so many steps and
	## runs them again.
	kept : Field.Model, U64 -> Field.Model
	kept = |{ game, ring, now, heard }, back| {
		(g1, ring1) = again(game, ring, 1)
		tick = Game.tick(g1)
		if back > 0 and tick > back {
			(g2, ring2) = again(ring1.back(g1, tick - back, copy) ?? crash "field: the step is gone", ring1, back)
			heard2 = g2.cues.fold(heard, count)
			{ game: Game.sent(g2), ring: ring2, now, heard: heard2 }
		} else {
			heard2 = g1.cues.fold(heard, count)
			{ game: Game.sent(g1), ring: ring1, now, heard: heard2 }
		}
	}
}

W : Field.User

G : Game.World(W, Field.Ev, Field.Cue)

C : Game.Ctx(Field.Pad)

step_ns : U64
step_ns = 10000000

pad : Field.Pad
pad = { fire: True, wind: 0.5 }

rocks : Game.Lens(W, Store(Field.Rock), b, c)
rocks = |w, b, f| {
	(a, c) = f(w.rocks, b)
	({ ..w, rocks: a }, c)
}

shots : Game.Lens(W, Store(Field.Shot), b, c)
shots = |w, b, f| {
	(a, c) = f(w.shots, b)
	({ ..w, shots: a }, c)
}

empty : U64 -> W
empty = |n| { rocks: Store.with_capacity(4 * n), shots: Store.with_capacity(64), score: 0, wind: 0, gone: 0 }

copy : W, W -> W
copy = |into, from| { ..from, rocks: into.rocks.copy_from(from.rocks), shots: into.shots.copy_from(from.shots) }

rules : G, C -> G
rules = |g, c| {
	fired = if (c.input.fire) g.emit(Fired) else g
	fired.edit(|w| { ..w, wind: c.input.wind })
}

handle : G, C, Field.Ev -> G
handle = |g, c, ev|
	match ev {
		Died(d) => g.spawn_n(rocks, 1, (d, c.tick), piece).edit(|w| { ..w, score: w.score + 10 })
		Fired => {
			(g2, id) = g.ask(shots, |s| s.spawn({ x: 0, ttl: 0.05 }))
			g2.cue(id.key(), Pew)
		}
	}

piece : ({ who : Store.Id, x : F32, size : U32 }, U64), U64 -> Field.Rock
piece = |(d, tick), i| { x: d.x, vx: i.to_f32(), hp: 1, size: 3 - d.size, dies: Timer.at(tick + i + d.who.key() % 13 + 7) }

on_gone : G, Store.Id, Field.Rock -> G
on_gone = |g, id, _r| g.edit(|w| { ..w, gone: w.gone + 1 }).cue(id.key(), Gone(id.key()))

spec : Game.Spec(W, Field.Pad, Field.Ev, Field.Cue, {})
spec = {
	step_ns,
	max_steps: 8,
	events: 40000,
	cues: { room: 80000, window: 8 },
	stores: [Game.store_gone("rocks", rocks, on_gone), Game.store("shots", shots)],
	phases: [
		Game.run("rules", rules),
		Game.each_out("rocks", rocks, |w| { wind: w.wind }, Field.Rock.step),
		Game.each("shots", shots, Field.Shot.step),
		Game.on("events", handle),
	],
	huds: [Game.hud("score", |w| w.score)],
	merge: |a, b| { fire: a.fire or b.fire, wind: b.wind },
}

count : U64, Cues.News(Field.Cue) -> U64
count = |n, news| match news {
	Start({ id: _, tick: _, what: Boom(b) }) => n + b.size.to_u64()
	Start(_) => n + 1
	Stop(_) => n
}

again : Game.State(W, Field.Pad, Field.Ev, Field.Cue), Rewind(W, Field.Ev), U64 -> (Game.State(W, Field.Pad, Field.Ev, Field.Cue), Rewind(W, Field.Ev))
again = |g, ring, n|
	if n == 0 {
		(g, ring)
	} else {
		(g2, _) = Game.one(spec, g, pad, {})
		again(g2, ring.keep(g2, copy), n - 1)
	}
