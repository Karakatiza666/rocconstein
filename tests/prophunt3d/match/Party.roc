import core.Game
import net.FakeRelay
import round.Hall
import round.Round
import snapshots.Snapshots

## Some machines that play prop hunt, each with its own clock, and the relay between them. Machine 0 is
## the owner. The view of a world is what its player does: `aim` changes the pad in each step.
Party := { relay : FakeRelay, now : U64, machines : List(Party.Machine) }.{
	Does : [Stands, Holds(Hall.Pad), Roams(U64)]

	W : Round.World(Party.Does)

	Machine : {
		game : Game.State(Party.W, {}, {}, {}),
		first_ms : U64,
		is_off : Bool,
		# What it got, when it keeps it, and the count of all bytes that it got and sent, with 46 bytes
		# for the headers of each message (TCP, IP, WebSocket).
		got : List(List(U8)),
		keeps : Bool,
		bytes : U64,
		sent : U64,
	}

	clean : FakeRelay.Conf
	clean = { delay_ms: 5, jitter_ms: 0, lose: 0, loss_ms: 0, mixed: False, seed: 1 }

	## 100 to 200 ms from the owner to a player, with jitter and lost packets.
	rough : U64 -> FakeRelay.Conf
	rough = |seed| { delay_ms: 50, jitter_ms: 50, lose: 10, loss_ms: 200, mixed: False, seed }

	## A machine for each pick: 1 a hunter, 2 a hider. The match runs for all of them.
	new : List(U32), FakeRelay.Conf, U64 -> Party
	new = |picks, line, dropped| {
		machines = picks.map_with_index(|pick, i| { game: started(Round.empty(entered(i, pick), Stands)), first_ms: 5 * i, is_off: True, got: [], keeps: False, bytes: 0, sent: 0 })
		p : Party
		p = { relay: FakeRelay.with_owner(line, dropped), now: 1000, machines }
		joined = picks.fold_with_index(p, |acc, _, i| acc.join(i).run(400))
		joined.edit(0, |l| l.over_room(|r| r.start([]) ?? crash "the match does not start")).run(1000)
	}

	join : Party, U64 -> Party
	join = |p, i| { ..p.with(i, |a| { ..a, is_off: False }), relay: p.relay.connect(i, p.world(i).line.room().hello()) }

	with : Party, U64, (Party.Machine -> Party.Machine) -> Party
	with = |p, i, f| { ..p, machines: p.machines.update(i, f) ?? [] }

	over : Party, U64, (Party.W -> Party.W) -> Party
	over = |p, i, f| p.with(i, |a| { ..a, game: Game.between(a.game, |g| g.edit(f)) })

	edit : Party, U64, (Snapshots -> Snapshots) -> Party
	edit = |p, i, f| p.over(i, |w| { ..w, line: f(w.line) })

	does : Party, U64, Party.Does -> Party
	does = |p, i, what| p.over(i, |w| { ..w, view: what })

	machine : Party, U64 -> Party.Machine
	machine = |p, i| p.machines.get(i) ?? crash "no such machine"

	world : Party, U64 -> Party.W
	world = |p, i| p.machine(i).game.user

	## Put the figure of a seat somewhere, at the owner.
	put : Party, U32, { x : F32, y : F32, z : F32 } -> Party
	put = |p, seat, { x, y, z }| p.over(0, |w| { ..w, figures: w.figures.each({}, |f, _| if (f.seat == seat) { ..f, at: { ..f.at, x, y, z, vy: 0 } } else f) })

	run : Party, U64 -> Party
	run = |p, ms| {
		var $p = p
		var $i = 0.U64
		while $i < ms {
			$p = moment($p)
			$i = $i + 1
		}
		$p
	}
}

entered : U64, U32 -> Snapshots
entered = |i, pick| {
	how = if (i == 0) Make(16) else Join
	Round.line({}).over_room(|r| r.enter({ room: "hall", how }, { name: "p${i.to_str()}", ready: False, pick }))
}

spec : {} -> Game.Spec(Party.W, {}, {}, {}, {})
spec = |{}| Round.spec(|w, _| pad_of(w))

pad_of : Party.W -> Hall.Pad
pad_of = |w|
	match w.view {
		Stands => { ..Hall.idle, yaw: w.me.at.yaw }
		Holds(pad) => pad
		Roams(seed) => {
			turn = (w.tick // 50 + seed * 17) % 60
			{ ..Hall.idle, fwd: 1, yaw: turn.to_f32() * 0.1 - 3 + (w.tick % 50).to_f32() * 0.01, pitch: 0.1, jump: w.tick % 90 == 0, fire: w.tick % 100 < 3 }
		}
	}

started : Party.W -> Game.State(Party.W, {}, {}, {})
started = |w| Game.start(spec({}), w)

frame_ms : U64
frame_ms = 16

moment : Party -> Party
moment = |p| {
	now = p.now + 1
	stepped = { ..p, now, relay: p.relay.step(now * 1000000) }
	List.repeat({}, p.machines.len()).fold_with_index(
		stepped,
		|acc, _, i| {
			a = acc.machine(i)
			if ((now + a.first_ms) % frame_ms != 0) acc else frame(acc, i, a)
		},
	)
}

size : List(List(U8)) -> U64
size = |l| l.fold(0, |sum, b| sum + b.len() + 46)

frame : Party, U64, Party.Machine -> Party
frame = |p, i, a| {
	(relay1, heard) = if (a.is_off) (p.relay, []) else p.relay.receive(i)
	now = p.now * 1000000
	awake = Game.between(a.game, |g| g.over(Round.at_line, |l| l.over_room(|r| heard.fold(r, |acc, b| acc.arrive(b))).frame(now)))
	begun = match awake.user.line.room().started() {
		Ok(_) => started(Round.world(awake.user.line.begin(), awake.user.view))
		Err(_) => awake
	}
	(stepped, _) = Game.step(spec({}), begun, { now_ns: now, first: {}, later: {} }, {})
	game = Game.sent(stepped)
	(line2, out) = if (a.is_off) (game.user.line, []) else Snapshots.at_room(game.user.line, {}, |r, _| r.outgoing())
	relay2 = out.fold(relay1, |r, b| r.send(i, b))
	after = { ..a, game: { ..game, user: { ..game.user, line: line2 } }, got: if (a.keeps) a.got.concat(heard) else a.got, bytes: a.bytes + size(heard), sent: a.sent + size(out) }
	{ ..p, relay: relay2, machines: p.machines.set(i, after) ?? [] }
}
