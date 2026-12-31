import core.Cues
import core.Events
import core.Game
import core.Near
import core.Out
import core.Store

## The forms in which an author writes a step: handlers, each phase constructor with a closure
## that holds values, stores in 3D and `Near`. Each `Spec` here is one case of app.roc.
Forms :: [].{
	Dot := { x : F32, hits : U32, dies : U64 }.{
		pose : Forms.Dot -> Store.Pose
		pose = |d| { x: d.x, y: 0, angle: 0 }

		alive : Forms.Dot -> Bool
		alive = |d| d.dies > 0
	}

	Orb := { x : F32, z : F32, dies : U64 }.{
		pose3 : Forms.Orb -> Store.Pose3
		pose3 = |o| { x: o.x, y: 0, z: o.z, qx: 0, qy: 0, qz: 0, qw: 1 }

		alive : Forms.Orb -> Bool
		alive = |o| o.dies > 0
	}

	Ev := [Hit(Store.Id), Lost(U64)]

	Cue := [Ping(F32)].{
		index : Forms.Cue -> U64
		index = |_| 0
	}

	User : { a : Store(Forms.Dot), b : Store(Forms.Dot), orbs : Store(Forms.Orb), near : Near, sum : F32, lost : U64 }

	## What the frame lends: a cache beside the world.
	Lent : { heights : List(F32), turns : U64 }

	Spec : Game.Spec(Forms.User, {}, Forms.Ev, Forms.Cue, Forms.Lent)

	Model : { game : Game.State(Forms.User, {}, Forms.Ev, Forms.Cue), lent : Forms.Lent, now : U64, drawn : F32 }

	start : U64 -> Forms.Model
	start = |n| {
		var $a = Store.with_capacity(n + 64)
		var $b = Store.with_capacity(n + 64)
		var $orbs = Store.with_capacity3(n + 64)
		var $i = 0.U64
		while $i < n {
			$a = $a.spawn({ x: $i.to_f32(), hits: 0, dies: for_ever }).0
			$b = $b.spawn({ x: $i.to_f32() + 0.25, hits: 0, dies: for_ever }).0
			$orbs = $orbs.spawn3({ x: $i.to_f32(), z: 1, dies: $i % 13 + 1 }).0
			$i = $i + 1
		}
		{
			# All specs here have the same number of stores and no HUD number.
			game: Game.start(handlers, { a: $a, b: $b, orbs: $orbs, near: Near.new({ cell: 2, room: n + 64 }), sum: 0, lost: 0 }),
			lent: { heights: List.repeat(0, n), turns: 0 },
			now: 1000000000,
			drawn: 0,
		}
	}

	frame : Forms.Model, Forms.Spec -> Forms.Model
	frame = |{ game, lent, now, drawn }, spec| {
		next = now + 10000000
		(g, x) = Game.step(spec, game, { now_ns: next, first: {}, later: {} }, lent)
		seen = g.cues.fold(drawn, |sum, news| match news {
			Start({ id: _, tick: _, what: Ping(v) }) => sum + v
			Stop(_) => sum
		})
		# `Game.sent` is the last use of `g`: a use after it would make it copy the cues.
		drawn2 = g.user.orbs.fold_drawn3(0.5, seen, |sum, _, _, at| sum + at.x)
		{ game: Game.sent(g), lent: x, now: next, drawn: drawn2 }
	}

	## Handlers that change a store in the ways that do not copy.
	handlers : Forms.Spec
	handlers = {
		..base,
		phases: [
			Game.run("get, then update", |g, _| {
				id = g.read(|w| w.a.find(|d| d.dies > 0)) ?? Store.Id.none
				match g.read(|w| w.a.get(id)) {
					Ok(d) => g.update(a_of, id, |x| { ..x, hits: d.hits + 1 })
					Err(_) => g
				}
			}),
			Game.run("two changes and a cue", |g, c| {
				g2 = g.edit(|w| { ..w, sum: w.sum + 1 })
				g3 = g2.over(a_of, |s| s.each(c.dt, |d, dt| { ..d, x: d.x + dt }))
				g3.cue(0, Ping(g2.read(|w| w.sum)))
			}),
			Game.run("the length of a store", |g, _| g.edit(|w| { ..w, sum: w.a.len().to_f32() })),
			Game.run("a sum over a store", |g, _| g.edit(|w| { ..w, sum: w.a.fold(0, |sum, _, d| sum + d.x) })),
			Game.run("a fold over one store that changes another", |g, _| g.over_with(a_of, |w| w.b, |a, b| b.fold(a, |s, id, _| hit(s, id)))),
			Game.run("a store kept in a closure", |g, _| {
				b = g.read(|w| w.b)
				g.over(a_of, |a| b.fold(a, |s, id, _| hit(s, id)))
			}),
			Game.run("spawns in a loop", |g, _| {
				var $g = g
				for x in [1.F32, 2, 3] {
					$g = $g.spawn(b_of, { x, hits: 0, dies: 1 })
				}
				$g
			}),
			Game.run("two stores in one go, for each item of a list", |g, _|
				g.over(stores_of, |{ a, b }| {
					(a1, b1) = [1.F32, 2, 3].fold((a, b), |(a2, b2), x| moved(a2, b2, x))
					{ a: a1, b: b1 }
				})),
			Game.run("no change in some steps", |g, c| if (c.tick % 2 == 0) g else g.over(a_of, |s| s.each({}, |d, _| { ..d, hits: 0 }))),
			Game.each("b", b_of, |d, _| if (d.dies < for_ever) { ..d, dies: 0 } else d),
		],
	}

	## An outbox next to a value of numbers only (`Store.Both`).
	calm : Forms.Spec
	calm = {
		..base,
		phases: [
			Game.each_out("a", a_of, |w| w.sum, |d, c, sum, out| ({ ..d, x: d.x + sum * c.dt }, if (d.x == 3) out.cue(Ping(d.x)) else out)),
			Game.each_out("b", b_of, |_| {}, |d, c, _, out| ({ ..d, x: d.x + c.dt }, out.emit(Hit(out.me())))),
			Game.on("events", |g, _, ev| match ev {
				Hit(id) => g.update(a_of, id, |d| { ..d, hits: d.hits + 1 })
				Lost(_) => g
			}),
		],
	}

	## Each phase constructor and store hook with a closure that holds values.
	captured : Forms.Spec
	captured = Forms.built(2.5, 7)

	## The spec of `captured`, for a game that makes its spec at run time.
	built : F32, U64 -> Forms.Spec
	built = |speed, every| {
		..base,
		stores: [
			Game.store_gone("a", a_of, |g, id, _| g.emit(Lost(id.key() + every))),
			Game.store("b", b_of),
			Game.store_gone3("orbs", orbs_of, |g, id, o| g.cue(id.key(), Ping(o.x * speed)).emit(Lost(every))),
		],
		phases: [
			Game.each("each", a_of, |d, c| { ..d, x: d.x + speed * c.dt }),
			Game.each_out("each_out", b_of, |w| w.sum * speed, |d, c, sum, out| ({ ..d, x: d.x + sum * c.dt * speed }, if (d.hits.to_u64() == every) out.emit(Hit(out.me())) else out)),
			Game.on("on", |g, _, ev| match ev {
				Hit(id) => g.update(b_of, id, |d| { ..d, hits: 0 })
				Lost(n) => g.edit(|w| { ..w, lost: w.lost + n + every })
			}),
			Game.run("run", |g, c| if (c.tick % every == 0) g.over(a_of, |s| s.each(speed, |d, v| { ..d, x: d.x - v })) else g),
			Game.run_with("run_with", |g, { heights, turns }, c| (g.edit(|w| { ..w, sum: heights.get(c.tick) ?? speed }), { heights: heights.set(c.tick % every, speed) ?? [], turns })),
			Game.custom({
				name: "custom",
				turn: |w, { heights, turns }| (w, { heights, turns: turns + every }),
				ready: |w, x, tick| (w, x, tick + every > 0),
				run: |g, x, _| (g.over(b_of, |s| s.each(speed, |d, v| { ..d, x: d.x + v })), x),
			}),
		],
	}

	## An event that answers itself for ever, so a part of the queue waits at the end of each step.
	storm : Forms.Spec
	storm = {
		..base,
		phases: [
			Game.run("first", |g, c| if (c.tick == 1) g.emit(Lost(1)) else g),
			Game.on("events", |g, _, ev| g.emit(ev)),
		],
	}

	## Stores in 3D: about 1 orb in 13 dies in each step, and as many come.
	solid : Forms.Spec
	solid = {
		..base,
		stores: [Game.store("a", a_of), Game.store("b", b_of), Game.store_gone3("orbs", orbs_of, |g, _, o| g.emit(Lost(o.x.to_u64_wrap())))],
		phases: [
			Game.each("orbs", orbs_of, |o, _| { ..o, dies: o.dies - 1 }),
			Game.on("events", |g, _, ev| match ev {
				Hit(_) => g
				Lost(x) => g.spawn_n3(orbs_of, 1, x, |from, _| { x: from.to_f32(), z: 2, dies: 13 })
			}),
		],
	}

	## `Near` over 2 stores, with a store as the value of the fold.
	near : Forms.Spec
	near = {
		..base,
		phases: [
			Game.run("fill", |g, _| g.over_with(near_of, |w| w.b, |n, b| n.fill(b))),
			Game.each_out("a", a_of, |w| w.near, |d, _, n, out| ({ ..d, hits: n.fold({ x: d.x, y: 0, r: 1 }, 0, |k, _, _| k + 1) }, out)),
			Game.run("push", |g, _| g.over_with(b_of, |w| w.near, |b, n| n.fold({ x: 40, y: 0, r: 30 }, b, |s, id, _| hit(s, id)))),
			Game.run("fill3", |g, _| g.over_with(near_of, |w| w.orbs, |n, orbs| n.fill3(orbs))),
		],
	}

	## The two forms that copy: a fold with the world as the start value. The bounds of these
	## cases ask for a copy, so a compiler that no longer makes one shows here.
	world_fold : Forms.Spec
	world_fold = { ..base, phases: [Game.run("same store", |g, _| g.read(|w| w.a).fold(g, |g2, id, _| g2.over(a_of, |s| hit(s, id))))] }

	world_fold_other : Forms.Spec
	world_fold_other = { ..base, phases: [Game.run("other store", |g, _| g.read(|w| w.b).fold(g, |g2, id, _| g2.over(a_of, |s| hit(s, id))))] }
}

W : Forms.User

for_ever : U64
for_ever = 0xFFFF_FFFF_FFFF

base : Forms.Spec
base = {
	step_ns: 10000000,
	max_steps: 1,
	events: 40000,
	cues: { room: 40000, window: 0 },
	stores: [Game.store("a", a_of), Game.store("b", b_of), Game.store3("orbs", orbs_of)],
	phases: [],
	huds: [],
	merge: |a, _| a,
}

# Two stores as one part, so that one change has both.
stores_of : Game.Lens(Forms.User, { a : Store(Forms.Dot), b : Store(Forms.Dot) }, r, c)
stores_of = |w, r, f| {
	(part, c) = f({ a: w.a, b: w.b }, r)
	({ ..w, a: part.a, b: part.b }, c)
}

# The first dot of `b` goes to the place of the first dot of `a`, and that one goes on.
moved : Store(Forms.Dot), Store(Forms.Dot), F32 -> (Store(Forms.Dot), Store(Forms.Dot))
moved = |a, b, step|
	match (a.find(|_| True), b.find(|_| True)) {
		(Ok(at), Ok(id)) => {
			x = a.get(at).map_ok(|d| d.x) ?? 0
			(a.update(at, |d| { ..d, x: x + step }), b.update(id, |d| { ..d, x }))
		}
		_ => (a, b)
	}

a_of : Game.Lens(W, Store(Forms.Dot), b, c)
a_of = |w, b, f| {
	(a, c) = f(w.a, b)
	({ ..w, a }, c)
}

b_of : Game.Lens(W, Store(Forms.Dot), b, c)
b_of = |w, b, f| {
	(a, c) = f(w.b, b)
	({ ..w, b: a }, c)
}

orbs_of : Game.Lens(W, Store(Forms.Orb), b, c)
orbs_of = |w, b, f| {
	(a, c) = f(w.orbs, b)
	({ ..w, orbs: a }, c)
}

near_of : Game.Lens(W, Near, b, c)
near_of = |w, b, f| {
	(a, c) = f(w.near, b)
	({ ..w, near: a }, c)
}

hit : Store(Forms.Dot), Store.Id -> Store(Forms.Dot)
hit = |s, id| s.update(id, |d| { ..d, hits: d.hits + 1 })
