import core.Game
import core.Hash
import flock.Herd
import lockstep.Lockstep
import net.FakeRelay
import net.Relay
import net.Room

## Some machines that play `herd`, each with its own clock, and the relay between them.
Match := { relay : FakeRelay, now : U64, machines : List(Match.Machine), sheep : U64 }.{
	Machine : {
		game : Game.State(Herd.World({}), {}, {}, Herd.Cue),
		# The time between two frames in ms, and the time of the first one.
		frame_ms : U64,
		first_ms : U64,
		# A machine with no line, and one whose page is hidden.
		is_off : Bool,
		sleeps : Bool,
		is_busy : Bool,
		seed : U64,
		# The hash of the world after some steps.
		seen : List({ tick : U64, hash : U64 }),
	}

	clean : FakeRelay.Conf
	clean = { delay_ms: 0, jitter_ms: 0, lose: 0, loss_ms: 0, mixed: False, seed: 1 }

	## 200 ms from one player to another, with jitter and lost packets.
	rough : U64 -> FakeRelay.Conf
	rough = |seed| { delay_ms: 90, jitter_ms: 40, lose: 10, loss_ms: 200, mixed: False, seed }

	## `n` machines in one room.
	new : U64, FakeRelay.Conf -> Match
	new = |n, conf| Match.with_sheep(200, n, conf)

	## A small herd, for a long match.
	few : U64, FakeRelay.Conf -> Match
	few = |n, conf| Match.with_sheep(24, n, conf)

	with_sheep : U64, U64, FakeRelay.Conf -> Match
	with_sheep = |sheep, n, conf| {
		machines = List.repeat({}, n).map_with_index(
			|_, i| {
				how = if (i == 0) Make(n.to_u8_wrap()) else Join
				own = Herd.line({}).over_room(|r| r.enter({ room: "meadow", how }, { name: "p${i.to_str()}", ready: True, pick: i.to_u32_wrap() }))
				{ game: Game.start(Herd.spec({}), Herd.empty(own, {})), frame_ms: 16 + i, first_ms: 7 * i, is_off: False, sleeps: False, is_busy: True, seed: i + conf.seed * 100, seen: [] }
			},
		)
		m = { relay: FakeRelay.new(conf), now: 1000, machines, sheep }
		# One after the other, so that machine i gets seat i.
		List.repeat({}, n).fold_with_index(m, |acc, _, i| acc.join(i).run(600))
	}

	## One machine that shows a replay for so many ms.
	watch : U64, Lockstep(Herd.Order), U64 -> Match
	watch = |sheep, own, ms| {
		machine = { game: Game.start(Herd.spec({}), Herd.empty(own, {})), frame_ms: 16, first_ms: 0, is_off: True, sleeps: False, is_busy: False, seed: 0, seen: [] }
		m : Match
		m = { relay: FakeRelay.new(Match.clean), now: 1000, machines: [machine], sheep }
		m.run(ms)
	}

	join : Match, U64 -> Match
	join = |m, i| { ..m, relay: m.relay.connect(i, m.line(i).room().hello()), machines: m.machines.update(i, |a| { ..a, is_off: False }) ?? [] }

	cut : Match, U64 -> Match
	cut = |m, i| { ..m.edit(i, |l| l.over_room(Room.line_lost)), relay: m.relay.cut(i) }.with(i, |a| { ..a, is_off: True })

	with : Match, U64, (Match.Machine -> Match.Machine) -> Match
	with = |m, i, f| { ..m, machines: m.machines.update(i, f) ?? [] }

	## Change the line of a machine, as its player does.
	edit : Match, U64, (Lockstep(Herd.Order) -> Lockstep(Herd.Order)) -> Match
	edit = |m, i, f| m.with(i, |a| { ..a, game: with_line(a.game, f) })

	line : Match, U64 -> Lockstep(Herd.Order)
	line = |m, i| m.world(i).line

	world : Match, U64 -> Herd.World({})
	world = |m, i| (m.machines.get(i) ?? crash "no such machine").game.user

	tick : Match, U64 -> U64
	tick = |m, i| Game.tick((m.machines.get(i) ?? crash "no such machine").game)

	## A match with no other player and no relay.
	solo : U64 -> Match
	solo = |sheep| {
		own = Herd.line({}).over_room(|r| r.solo({ name: "p0", pick: 0 }, [7]))
		m = Match.watch(sheep, own, 0)
		m.with(0, |a| { ..a, is_busy: True })
	}

	## Bytes from the seat `from` to all, as a machine with other code says them.
	inject : Match, U64, List(U8) -> Match
	inject = |m, from, payload| { ..m, relay: m.relay.send(from, Relay.say(payload)) }

	begin : Match -> Match
	begin = |m| m.edit(0, |l| l.over_room(|r| r.start([7]) ?? crash "the match does not start")).run(1000)

	## So many ms, in steps of one.
	run : Match, U64 -> Match
	run = |m, ms| {
		var $m = m
		var $i = 0.U64
		while $i < ms {
			$m = moment($m)
			$i = $i + 1
		}
		$m
	}

	## The steps of which two machines have the hash, and those that differ.
	compare : Match, U64, U64 -> { both : U64, unequal : List(U64) }
	compare = |m, a, b| {
		seen = |i| (m.machines.get(i) ?? crash "no such machine").seen
		later = seen(b)
		seen(a).fold(
			{ both: 0, unequal: [] },
			|sum, s|
				match later.find_first(|o| o.tick == s.tick) {
					Ok(o) => { both: sum.both + 1, unequal: if (o.hash == s.hash) sum.unequal else sum.unequal.append(s.tick) }
					Err(_) => sum
				},
		)
	}

	## All of the world but the line.
	hash : Herd.World({}) -> U64
	hash = |w| Hash.start.store(w.sheep, |h, s| h.f32(s.x).f32(s.y).f32(s.to_x).f32(s.to_y).f32(s.angle)).u32(w.left).u64(w.orders).done()
}

with_line : Game.State(Herd.World({}), {}, {}, Herd.Cue), (Lockstep(Herd.Order) -> Lockstep(Herd.Order)) -> Game.State(Herd.World({}), {}, {}, Herd.Cue)
with_line = |game, f| Game.between(game, |g| g.over(Herd.at_line, f))

moment : Match -> Match
moment = |m| {
	now = m.now + 1
	stepped = { ..m, now, relay: m.relay.step(now * 1000000) }
	List.repeat({}, m.machines.len()).fold_with_index(
		stepped,
		|acc, _, i| {
			a = acc.machines.get(i) ?? crash "no such machine"
			if (a.sleeps or (now + a.first_ms) % a.frame_ms != 0) acc else frame(acc, i, a)
		},
	)
}

frame : Match, U64, Match.Machine -> Match
frame = |m, i, a| {
	(relay1, heard) = if (a.is_off) (m.relay, []) else m.relay.receive(i)
	now = m.now * 1000000
	awake = with_line(a.game, |l| l.over_room(|r| heard.fold(r, |acc, b| acc.arrive(b))).frame(now))
	begun = match awake.user.line.room().started() {
		Ok({ bytes, players, .. }) => Game.start(Herd.spec({}), Herd.world_of(m.sheep, (bytes.first() ?? 0).to_u64(), players.map(|p| p.seat), awake.user.line.begin(), {}))
		Err(_) => awake
	}
	ordered = if (a.is_busy and (m.now // a.frame_ms) % 40 == 0) with_line(begun, |l| l.give(chance(a.seed + m.now)) ?? l) else begun
	driven = match ordered.user.line.drive() {
		Speed(p) => Game.set_mode(ordered, Slow(p))
		Skip(n) => Game.set_mode(ordered, Steps(n))
	}
	(stepped, _) = Game.step(Herd.spec({}), driven, { now_ns: now, first: {}, later: {} }, {})
	game = Game.sent(stepped)
	(line2, out) = if (a.is_off) (game.user.line, []) else Lockstep.at_room(game.user.line, {}, |r, _| r.outgoing())
	relay2 = out.fold(relay1, |r, b| r.send(i, b))
	tick = Game.tick(game)
	seen = if (Game.steps(game) > 0 and tick % 5 == 0) a.seen.append({ tick, hash: Match.hash(game.user) }) else a.seen
	{ ..m, relay: relay2, machines: m.machines.set(i, { ..a, game: { ..game, user: { ..game.user, line: line2 } }, seen }) ?? [] }
}

chance : U64 -> Herd.Order
chance = |n| {
	h = Hash.start.u64(n).done()
	if (h % 9 == 0) Stay else Go({ first: (h // 16 % 40).to_u32_wrap(), count: 25, x: (h // 1024 % 640).to_f32(), y: (h // 0x100000 % 360).to_f32() })
}
