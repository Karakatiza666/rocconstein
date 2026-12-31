import core.Game
import core.Hash
import core.Out
import core.Store
import lockstep.Lockstep
import net.Prints
import math.Math

## Up to 4 players send their 200 sheep over a meadow. The sheep keep apart, so a small difference
## between two machines grows. That makes the game a good test of a match in lockstep.
Herd :: [].{

	## A sheep of the player `seat`. `number`: its place in the herd of that player.
	Sheep := { seat : U32, number : U32, x : F32, y : F32, to_x : F32, to_y : F32, angle : F32 }.{
		pose : Herd.Sheep -> Store.Pose
		pose = |s| { x: s.x, y: s.y, angle: s.angle }

		alive : Herd.Sheep -> Bool
		alive = |_| True
	}

	## `Go`: `count` sheep of the player, from number `first`, go to a place. `Stay`: all stop.
	Order := [Go({ first : U32, count : U32, x : F32, y : F32 }), Stay].{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	Spot : { x : F32, y : F32 }

	## `spots`: where the sheep are at the start of a step. `left`: a bit for each player who left, whose
	## sheep walk on their own. `line` and `view` belong to this machine, and no rule may read them.
	## `view` is what only this player sees, such as a mark at the place of an order. The rules know
	## nothing of its type, so the compiler refuses a rule that reads it.
	World(v) : { sheep : Store(Herd.Sheep), spots : List(Herd.Spot), seed : U64, left : U32, orders : U64, line : Lockstep(Herd.Order), view : v }

	Cue := [Baa].{
		index : Herd.Cue -> U64
		index = |_| 0
	}

	width : F32
	width = 640

	height : F32
	height = 360

	count : U64
	count = 200

	step_ns : U64
	step_ns = 50000000

	## The steps of a turn. One gives the shortest wait for an order.
	turn : U64
	turn = 1

	## A new line of a player. Count the number up with each change of the rules.
	line : {} -> Lockstep(Herd.Order)
	line = |{}| Lockstep.new({ rules: 1, step_ns: Herd.step_ns, turn: Herd.turn, every: 20 })

	at_line : Game.Lens(Herd.World(v), Lockstep(Herd.Order), b, c)
	at_line = |w, b, f| {
		(a, c) = f(w.line, b)
		({ ..w, line: a }, c)
	}

	at_sheep : Game.Lens(Herd.World(v), Store(Herd.Sheep), b, c)
	at_sheep = |w, b, f| {
		(a, c) = f(w.sheep, b)
		({ ..w, sheep: a }, c)
	}

	## A meadow with no sheep, for the time before a match.
	empty : Lockstep(Herd.Order), v -> Herd.World(v)
	empty = |own, view| { sheep: Store.with_capacity(Herd.count), spots: List.with_capacity(Herd.count), seed: 1, left: 0, orders: 0, line: own, view }

	## The world of a match: the same on each machine, from the seed and the seats.
	world : U64, List(U64), Lockstep(Herd.Order), v -> Herd.World(v)
	world = |seed, seats, own, view| Herd.world_of(Herd.count, seed, seats, own, view)

	## The computer plays this seat: its sheep walk on their own, as those of a player who left.
	with_computer : Herd.World(v), U64 -> Herd.World(v)
	with_computer = |w, seat| { ..w, left: w.left.bitwise_or(bit(seat)) }

	## Whether no player leads the sheep of this seat.
	is_wild : Herd.World(v), U32 -> Bool
	is_wild = |w, seat| w.left.bitwise_and(bit(seat.to_u64())) != 0

	## A world with another number of sheep, for tests.
	world_of : U64, U64, List(U64), Lockstep(Herd.Order), v -> Herd.World(v)
	world_of = |sheep_count, seed, seats, own, view| {
		players = seats.len().max(1)
		var $sheep = Store.with_capacity(sheep_count)
		var $i = 0.U64
		while $i < sheep_count {
			(x, y) = place(seed + $i)
			seat = (seats.get($i % players) ?? 0).to_u32_wrap()
			$sheep = $sheep.spawn({ seat, number: ($i // players).to_u32_wrap(), x, y, to_x: x, to_y: y, angle: 0 }).0
			$i = $i + 1
		}
		{ sheep: $sheep, spots: List.with_capacity(Herd.count), seed, left: 0, orders: 0, line: own, view }
	}

	spec : {} -> Game.Spec(Herd.World(v), i, {}, Herd.Cue, x)
	spec = |{}| {
		step_ns: Herd.step_ns,
		max_steps: 6,
		events: 0,
		cues: { room: 16, window: 4 },
		stores: [Game.store("sheep", Herd.at_sheep)],
		phases: Herd.phases({}),
		huds: [Game.hud("news", |w| w.line.news())],
		merge: |_, later| later,
	}

	phases : {} -> List(Game.Phase(Herd.World(v), i, {}, Herd.Cue, x))
	phases = |{}| [
		Lockstep.phase("orders", Herd.at_line, { act: obey, prints }),
		Game.run("spots", |g, _| g.edit(|w| { ..w, spots: w.sheep.fold(w.spots.clear(), |l, _, s| l.append({ x: s.x, y: s.y })) })),
		Game.each_out("walk", Herd.at_sheep, |w| { spots: w.spots, seed: w.seed, left: w.left }, walk),
	]
}

G(v) : Game.World(Herd.World(v), {}, Herd.Cue)

# An order comes from another machine. It moves only the sheep of its own player, and a place that is
# no number, or outside of the meadow, does nothing.
obey : G(v), U64, Lockstep.Said(Herd.Order) -> G(v)
obey = |g, seat, said|
	match said {
		Order(Go({ first, count, x, y })) if x >= 0 and x <= Herd.width and y >= 0 and y <= Herd.height =>
			sent(g, |s| if (s.seat.to_u64() == seat and s.number >= first and s.number - first < count) { ..s, to_x: x, to_y: y } else s)
		Order(Go(_)) => g
		Order(Stay) => sent(g, |s| if (s.seat.to_u64() == seat) { ..s, to_x: s.x, to_y: s.y } else s)
		Left => g.edit(|w| { ..w, left: w.left.bitwise_or(bit(seat)) })
	}

sent : G(v), (Herd.Sheep -> Herd.Sheep) -> G(v)
sent = |g, f| g.over(Herd.at_sheep, |s| s.each({}, |one, _| f(one))).edit(|w| { ..w, orders: w.orders + 1 })

prints : Herd.World(v), Prints -> Prints
prints = |w, p|
	p.store("sheep", w.sheep, |h, s| h.f32(s.x).f32(s.y).f32(s.to_x).f32(s.to_y).u32(s.seat).u32(s.number))
		.value("meadow", |h| h.u64(w.seed).u32(w.left).u64(w.orders))

bit : U64 -> U32
bit = |seat| (1.U32).shl_wrap(seat.to_u8_wrap())

speed : F32
speed = 40

walk : Herd.Sheep, Game.Ctx(i), { spots : List(Herd.Spot), seed : U64, left : U32 }, Out({}, Herd.Cue) -> (Herd.Sheep, Out({}, Herd.Cue))
walk = |s, c, { spots, seed, left }, out| {
	is_wild = left.shr_zf_wrap(s.seat.to_u8_wrap()).bitwise_and(1) == 1
	(to_x, to_y) = if (is_wild and (c.tick + s.number.to_u64() * 7) % 80 == 0) place(seed + c.tick * 1000 + s.number.to_u64()) else (s.to_x, s.to_y)
	(dx, dy) = (to_x - s.x, to_y - s.y)
	far = Math.sqrt(dx * dx + dy * dy)
	pull = if (far > 2) speed / far else 0
	push = spots.fold(
		{ x: 0, y: 0 },
		|sum, o| {
			(ox, oy) = (s.x - o.x, s.y - o.y)
			square = ox * ox + oy * oy
			if (square > 0 and square < 144) { x: sum.x + ox / square, y: sum.y + oy / square } else sum
		},
	)
	(vx, vy) = (dx * pull + push.x * 60, dy * pull + push.y * 60)
	moves = vx * vx + vy * vy > 25
	x = (s.x + vx * c.dt).max(0).min(Herd.width)
	y = (s.y + vy * c.dt).max(0).min(Herd.height)
	({ ..s, x, y, to_x, to_y, angle: if (moves) Math.atan2({ x: vx, y: vy }) else s.angle }, out)
}

# A place of the meadow by chance.
place : U64 -> (F32, F32)
place = |n| {
	h = Hash.start.u64(n).done()
	(20 + (h % 600).to_f32(), 20 + (h // 1000 % 320).to_f32())
}
