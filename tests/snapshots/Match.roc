import core.Game
import net.FakeRelay
import net.Relay
import snapshots.Snapshots
import Arena

## Some machines that play `Arena`, each with its own clock, and the relay between them. Machine 0 is the
## owner.
Match := { relay : FakeRelay, now : U64, dots : U64, machines : List(Match.Machine) }.{
	Machine : {
		game : Game.State(Arena.World, {}, {}, {}),
		# The time between two frames in ms, and the time of the first one.
		frame_ms : U64,
		first_ms : U64,
		is_off : Bool,
		# All that this machine got, and the count of the bytes. `keeps`: whether it keeps them.
		got : List(List(U8)),
		bytes : U64,
		keeps : Bool,
		# The bytes that it sent.
		sent : U64,
	}

	clean : FakeRelay.Conf
	clean = { delay_ms: 5, jitter_ms: 0, lose: 0, loss_ms: 0, mixed: False, seed: 1 }

	## 100 to 200 ms from the owner to a player, with jitter and lost packets.
	rough : U64 -> FakeRelay.Conf
	rough = |seed| { delay_ms: 50, jitter_ms: 50, lose: 10, loss_ms: 200, mixed: False, seed }

	## `n` machines of which `there` begin the match. Of 1,000 words, `dropped` are lost.
	new : { n : U64, there : U64, dots : U64, line : FakeRelay.Conf, dropped : U64 } -> Match
	new = |{ n, there, dots, line, dropped }| {
		machines = List.repeat({}, n).map_with_index(|_, i| { game: started(dots, entered(i)), frame_ms: 16, first_ms: 5 * i, is_off: True, got: [], bytes: 0, keeps: False, sent: 0 })
		m : Match
		m = { relay: FakeRelay.with_owner(line, dropped), now: 1000, dots, machines }
		joined = List.repeat({}, there).fold_with_index(m, |acc, _, i| acc.join(i).run(700))
		joined.edit(0, |l| l.over_room(|r| r.start([7]) ?? crash "the match does not start")).run(1000)
	}

	join : Match, U64 -> Match
	join = |m, i| { ..m.with(i, |a| { ..a, is_off: False }), relay: m.relay.connect(i, m.world(i).line.room().hello()) }

	## A machine that comes with a new program.
	again : Match, U64 -> Match
	again = |m, i| m.with(i, |a| { ..a, game: started(m.dots, entered(i)) }).join(i)

	cut : Match, U64 -> Match
	cut = |m, i| { ..m.edit(i, |l| l.over_room(|r| r.line_lost())), relay: m.relay.cut(i) }.with(i, |a| { ..a, is_off: True })

	with : Match, U64, (Match.Machine -> Match.Machine) -> Match
	with = |m, i, f| { ..m, machines: m.machines.update(i, f) ?? [] }

	edit : Match, U64, (Snapshots -> Snapshots) -> Match
	edit = |m, i, f| m.with(i, |a| { ..a, game: Game.between(a.game, |g| g.over(Arena.at_line, f)) })

	steer : Match, U64, F32, F32 -> Match
	steer = |m, i, x, y| m.with(i, |a| { ..a, game: Game.between(a.game, |g| g.edit(|w| { ..w, steer: { x, y } })) })

	world : Match, U64 -> Arena.World
	world = |m, i| (m.machines.get(i) ?? crash "no such machine").game.user

	machine : Match, U64 -> Match.Machine
	machine = |m, i| m.machines.get(i) ?? crash "no such machine"

	## Bytes from a machine with other code.
	inject : Match, U64, List(U8) -> Match
	inject = |m, from, bytes| { ..m, relay: m.relay.send(from, bytes) }

	word : Match, U64, U64, List(U8) -> Match
	word = |m, from, to, payload| m.inject(from, Relay.words(0xFFFF, [{ seat: to, payload }]).first() ?? [])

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
}

entered : U64 -> Snapshots
entered = |i| {
	how = if (i == 0) Make(16) else Join
	Snapshots.new(Arena.conf).over_room(|r| r.enter({ room: "arena", how }, { name: "p${i.to_str()}", ready: False, pick: 0 }))
}

started : U64, Snapshots -> Game.State(Arena.World, {}, {}, {})
started = |dots, line| Game.start(Arena.spec({}), Arena.world(dots, line))

moment : Match -> Match
moment = |m| {
	now = m.now + 1
	stepped = { ..m, now, relay: m.relay.step(now * 1000000) }
	List.repeat({}, m.machines.len()).fold_with_index(
		stepped,
		|acc, _, i| {
			a = acc.machine(i)
			if ((now + a.first_ms) % a.frame_ms != 0) acc else frame(acc, i, a)
		},
	)
}

size : List(List(U8)) -> U64
size = |l| l.fold(0, |sum, b| sum + b.len())

frame : Match, U64, Match.Machine -> Match
frame = |m, i, a| {
	(relay1, heard) = if (a.is_off) (m.relay, []) else m.relay.receive(i)
	now = m.now * 1000000
	awake = Game.between(a.game, |g| g.over(Arena.at_line, |l| l.over_room(|r| heard.fold(r, |acc, b| acc.arrive(b))).frame(now)))
	begun = match awake.user.line.room().started() {
		Ok(_) => Game.start(Arena.spec({}), Arena.world(m.dots, awake.user.line.begin()))
		Err(_) => awake
	}
	(stepped, _) = Game.step(Arena.spec({}), begun, { now_ns: now, first: {}, later: {} }, {})
	game = Game.sent(stepped)
	(line2, out) = if (a.is_off) (game.user.line, []) else Snapshots.at_room(game.user.line, {}, |r, _| r.outgoing())
	relay2 = out.fold(relay1, |r, b| r.send(i, b))
	after = { ..a, game: { ..game, user: { ..game.user, line: line2 } }, got: if (a.keeps) a.got.concat(heard) else a.got, bytes: a.bytes + size(heard), sent: a.sent + size(out) }
	{ ..m, relay: relay2, machines: m.machines.set(i, after) ?? [] }
}
