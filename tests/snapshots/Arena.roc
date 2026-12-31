import core.Game
import core.Store
import snapshots.Cells
import snapshots.Draft
import snapshots.Row
import snapshots.Seen
import snapshots.Snapshots

## A small game for the tests of `snapshots`: figures on a wide plane, and things that go around. A
## player sees what is within `sight` of the own figure.
Arena := [].{
	Figure := { seat : U32, x : F32, y : F32 }.{
		pose : Arena.Figure -> Store.Pose
		pose = |f| { x: f.x, y: f.y, angle: 0 }

		alive : Arena.Figure -> Bool
		alive = |_| True
	}

	Dot := { from : F32, x : F32, y : F32 }.{
		pose : Arena.Dot -> Store.Pose
		pose = |d| { x: d.x, y: d.y, angle: 0 }

		alive : Arena.Dot -> Bool
		alive = |_| True
	}

	## What a machine that does not run the rules has of a thing.
	Shown := { number : U32, x : F32, y : F32, seat : U32 }.{
		pose : Arena.Shown -> Store.Pose
		pose = |s| { x: s.x, y: s.y, angle: 0 }

		alive : Arena.Shown -> Bool
		alive = |_| True
	}

	## `saw`: where this player sees the dot 0.
	Pad : { dx : F32, dy : F32, saw : F32 }

	Spot : { x : F32, y : F32 }

	## `figures`, `dots`, `past`, `log`: of the owner. `past`: where dot 0 was at the start of each step.
	## `log`: what `act` got. `shown`, `others`, `me`, `points`: what this player sees. `path`: the own
	## figure after each step. `steer`: what the player of this machine does.
	World : {
		figures : Store(Arena.Figure),
		dots : Store(Arena.Dot),
		past : List(F32),
		log : List({ seat : U64, tick : U64, ago : U64, saw : F32, was : F32 }),
		joined : List(U64),
		left : List(U64),
		shown : Store(Arena.Shown),
		others : Store(Arena.Shown),
		me : Arena.Spot,
		path : List(Arena.Spot),
		jumps : F32,
		points : U32,
		steer : Arena.Spot,
		line : Snapshots,
	}

	sight : F32
	sight = 100

	## The way of a figure in one step.
	stride : F32
	stride = 0.5

	step_ns : U64
	step_ns = 16_666_667

	conf : Snapshots.Conf
	conf = { rules: 1, step_ns: Arena.step_ns, every: 3, behind_ms: 100, back_ms: 800, most: 1200 }

	at_line : Game.Lens(Arena.World, Snapshots, b, c)
	at_line = |w, b, f| {
		(a, c) = f(w.line, b)
		({ ..w, line: a }, c)
	}

	at_figures : Game.Lens(Arena.World, Store(Arena.Figure), b, c)
	at_figures = |w, b, f| {
		(a, c) = f(w.figures, b)
		({ ..w, figures: a }, c)
	}

	at_dots : Game.Lens(Arena.World, Store(Arena.Dot), b, c)
	at_dots = |w, b, f| {
		(a, c) = f(w.dots, b)
		({ ..w, dots: a }, c)
	}

	world : U64, Snapshots -> Arena.World
	world = |dots, line| {
		figures: Store.with_capacity(16),
		dots: List.repeat({}, dots).fold_with_index(Store.with_capacity(dots), |s, _, i| s.spawn({ from: i.to_f32() * 1.5, x: 0, y: (i % 10).to_f32() }).0),
		past: [],
		log: [],
		joined: [],
		left: [],
		shown: Store.with_capacity(dots),
		others: Store.with_capacity(16),
		me: { x: 0, y: 0 },
		path: [],
		jumps: 0,
		points: 0,
		steer: { x: 0, y: 0 },
		line,
	}

	spec : {} -> Game.Spec(Arena.World, {}, {}, {}, {})
	spec = |{}| {
		step_ns: Arena.step_ns,
		max_steps: 6,
		events: 0,
		cues: { room: 4, window: 4 },
		stores: [Game.store("figures", Arena.at_figures), Game.store("dots", Arena.at_dots)],
		phases: [
			Snapshots.phase("line", Arena.at_line, { pad, write, read, act, shows, apply, mine, own }),
			Game.run("dots", |g, c| if (g.read(|w| w.line.is_owner())) g.edit(|w| turned(w, c.tick)) else g),
			Game.run("path", |g, _| g.edit(|w| { ..w, path: w.path.append(w.me) })),
		],
		huds: [],
		merge: |_, later| later,
	}

	## Where the figure of a seat is at the owner.
	figure : Arena.World, U64 -> Try(Arena.Spot, [NotFound])
	figure = |w, seat| w.figures.fold(Err(NotFound), |found, _, f| if (f.seat.to_u64() == seat) Ok({ x: f.x, y: f.y }) else found)
}

G : Game.World(Arena.World, {}, {})

pad : Arena.World, {} -> Arena.Pad
pad = |w, _| { dx: w.steer.x, dy: w.steer.y, saw: w.shown.fold(-1, |x, _, d| if (d.seat == 0) d.x else x) }

write : Row, Arena.Pad -> Row
write = |row, p| row.real(p.dx, 100).real(p.dy, 100).exact(p.saw)

read : Cells -> Arena.Pad
read = |cells| {
	(dx, r1) = cells.real(100)
	(dy, r2) = r1.real(100)
	(saw, _) = r2.exact()
	{ dx, dy, saw }
}

moved : Arena.Spot, Arena.Pad -> Arena.Spot
moved = |at, p| { x: at.x + p.dx.max(-1).min(1) * Arena.stride, y: at.y + p.dy.max(-1).min(1) * Arena.stride }

act : G, U64, Snapshots.Said(Arena.Pad) -> G
act = |g, seat, said|
	match said {
		Came(_) => g.over(Arena.at_figures, |s| s.spawn({ seat: seat.to_u32_wrap(), x: seat.to_f32() * 10, y: 0 }).0).edit(|w| { ..w, joined: w.joined.append(seat) })
		Left => g.over(Arena.at_figures, |s| s.drop_if(|f| f.seat.to_u64() == seat)).edit(|w| { ..w, left: w.left.append(seat) })
		Pad({ pad: p, ago }) => {
			after = g.over(
				Arena.at_figures,
				|s|
					s.each(
						{},
						|f, _|
							if f.seat.to_u64() == seat {
								at = moved({ x: f.x, y: f.y }, p)
								{ ..f, x: at.x, y: at.y }
							} else {
								f
							},
					),
			)
			after.edit(
				|w| {
					# `past` has the start of this step only after it.
					n = w.past.len()
					was = if (ago == 0 or ago > n) -1 else w.past.get(n - ago) ?? -1
					me = if (seat == 0) (Arena.figure(w, 0) ?? w.me) else w.me
					{ ..w, me, log: w.log.append({ seat, tick: n, ago, saw: p.saw, was }) }
				},
			)
		}
	}

turned : Arena.World, U64 -> Arena.World
turned = |w, tick| {
	past = w.past.append(w.dots.fold(-1, |x, _, d| if (d.from == 0) d.x else x))
	t = (tick % 400).to_f32()
	way = if (t < 200) t else 400 - t
	{ ..w, past, dots: w.dots.each({}, |d, _| { ..d, x: d.from + way * 0.1 }) }
}

shows : Arena.World, U64, Draft -> Draft
shows = |w, seat, d| {
	me = Arena.figure(w, seat) ?? { x: 0, y: 0 }
	sees = |x, y| (x - me.x) * (x - me.x) + (y - me.y) * (y - me.y) < Arena.sight * Arena.sight
	d
		.value(|row| row.exact(me.x).exact(me.y).num(w.past.len().to_u32_wrap()))
		.store(w.figures, |_, f| f.seat.to_u64() != seat and sees(f.x, f.y), |row, f| row.real(f.x, 100).real(f.y, 100).num(f.seat))
		.store(w.dots, |_, e| sees(e.x, e.y), |row, e| row.real(e.x, 100).real(e.y, 100).num(if (e.from == 0) 0 else 1))
}

shown_of : [New(U32), Old(Arena.Shown)], Cells -> Arena.Shown
shown_of = |was, cells| {
	number = match was {
		New(n) => n
		Old(s) => s.number
	}
	(p, r1) = cells.real(100)
	(y, r2) = r1.real(100)
	(seat, _) = r2.num()
	{ number, x: p, y, seat }
}

apply : Arena.World, Seen -> Arena.World
apply = |w, seen| {
	points = match seen.value(0) {
		Ok(row) => {
			(_, r1) = row.exact()
			(_, r2) = r1.exact()
			r2.num().0
		}
		Err(NotSeen) => w.points
	}
	{ ..w, points, others: seen.store(1, w.others, |s| s.number, shown_of), shown: seen.store(2, w.shown, |s| s.number, shown_of) }
}

mine : Arena.World, Seen -> Arena.World
mine = |w, seen|
	match seen.value(0) {
		Ok(row) => {
			(x, r1) = row.exact()
			(y, _) = r1.exact()
			{ ..w, me: { x, y } }
		}
		Err(NotSeen) => w
	}

own : Arena.World, Arena.Pad -> Arena.World
own = |w, p| { ..w, me: moved(w.me, p) }
