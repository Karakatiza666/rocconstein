import lockstep.Lockstep
import net.FakeRelay
import net.Room
import rb.Game
import rb.Store
import Battle
import Cue
import Online
import Order
import War

## Some machines that play one war over `Lockstep`, each with its own clock, and the relay
## between them. Seat n of the room plays side n. The other seats of the war are computers.
Table := { relay : FakeRelay, now : U64, machines : List(Table.Machine) }.{
	State : Game.State(War.W(Lockstep(Order)), {}, Battle.Ev, Cue)

	Machine : {
		game : Table.State,
		setup : War.Match,
		# The time between two frames in ms, and the time of the first one.
		frame_ms : U64,
		first_ms : U64,
		# A machine whose line is lost.
		is_off : Bool,
		is_busy : Bool,
		# The hash of the world after some steps.
		seen : List({ tick : U64, hash : U64 }),
	}

	spec : Game.Spec(War.W(Lockstep(Order)), {}, Battle.Ev, Cue, {})
	spec = { step_ns: Battle.step_ns, max_steps: 4, events: 4, cues: { room: 64, window: 0 }, stores: War.stores, phases: Online.phases(at_line), huds: [], merge: |_, b| b }

	line_new : {} -> Lockstep(Order)
	line_new = |{}| Lockstep.new({ rules: 1, step_ns: Battle.step_ns, turn: 1, every: 20 })

	## A war of 4 seats in 2 teams: the machines of the room are seats 0 and 1, one of each team,
	## and two computers play the seats 2 and 3.
	four : U32 -> War.Match
	four = |seed| {
		seats = [0.U32, 1, 2, 3].map(|i| { plays: if (i < 2) Person else Hard, nation: i % 2, team: i % 2, colour: i, start: i })
		{ seed, map: 0, seats }
	}

	## `n` machines in one room, not started.
	new : U64, War.Match, FakeRelay.Conf -> Table
	new = |n, setup, conf| {
		machines = List.repeat({}, n).map_with_index(
			|_, i| {
				how = if (i == 0) Make(n.to_u8_wrap()) else Join
				own = Table.line_new({}).over_room(|r| r.enter({ room: "field", how }, { name: "p${i.to_str()}", ready: True, pick: i.to_u32_wrap() }))
				{ game: Game.start(Table.spec, War.begin(setup, own)), setup, frame_ms: 16 + i, first_ms: 7 * i, is_off: False, is_busy: True, seen: [] }
			},
		)
		m = { relay: FakeRelay.new(conf), now: 1000, machines }
		# One after the other, so that machine i gets seat i.
		List.repeat({}, n).fold_with_index(m, |acc, _, i| acc.join(i).run(600))
	}

	join : Table, U64 -> Table
	join = |m, i| { ..m, relay: m.relay.connect(i, m.line(i).room().hello()), machines: m.machines.update(i, |a| { ..a, is_off: False }) ?? [] }

	cut : Table, U64 -> Table
	cut = |m, i| { ..m.edit(i, |l| l.over_room(Room.line_lost)), relay: m.relay.cut(i) }.with(i, |a| { ..a, is_off: True })

	with : Table, U64, (Table.Machine -> Table.Machine) -> Table
	with = |m, i, f| { ..m, machines: m.machines.update(i, f) ?? [] }

	edit : Table, U64, (Lockstep(Order) -> Lockstep(Order)) -> Table
	edit = |m, i, f| m.with(i, |a| { ..a, game: with_line(a.game, f) })

	line : Table, U64 -> Lockstep(Order)
	line = |m, i| m.machine(i).game.user.rest.own

	machine : Table, U64 -> Table.Machine
	machine = |m, i| m.machines.get(i) ?? crash "no such machine"

	world : Table, U64 -> War.W(Lockstep(Order))
	world = |m, i| m.machine(i).game.user

	tick : Table, U64 -> U64
	tick = |m, i| Game.tick(m.machine(i).game)

	## The owner starts the match of its machine.
	begin : Table -> Table
	begin = |m| {
		setup = m.machine(0).setup
		m.edit(0, |l| l.over_room(|r| r.start_value(setup) ?? crash "the match does not start")).run(1000)
	}

	## One machine that shows a replay for so many ms.
	watch : Lockstep(Order), U64 -> Table
	watch = |own, ms| {
		setup = Table.four(1)
		viewer = { game: Game.start(Table.spec, War.begin(setup, own)), setup, frame_ms: 16, first_ms: 0, is_off: True, is_busy: False, seen: [] }
		m : Table
		m = { relay: FakeRelay.new({ delay_ms: 0, jitter_ms: 0, lose: 0, loss_ms: 0, mixed: False, seed: 1 }), now: 1000, machines: [viewer] }
		m.run(ms)
	}

	## One machine with a game that is loaded, and no relay.
	lone : Table.State, War.Match -> Table
	lone = |game, setup| {
		one = { game, setup, frame_ms: 16, first_ms: 0, is_off: True, is_busy: False, seen: [] }
		{ relay: FakeRelay.new({ delay_ms: 0, jitter_ms: 0, lose: 0, loss_ms: 0, mixed: False, seed: 1 }), now: 1000, machines: [one] }
	}

	## So many ms, in steps of one.
	run : Table, U64 -> Table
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
	compare : Table, U64, U64 -> { both : U64, unequal : List(U64) }
	compare = |m, a, b| {
		later = m.machine(b).seen
		m.machine(a).seen.fold(
			{ both: 0, unequal: [] },
			|sum, s|
				match later.find_first(|o| o.tick == s.tick) {
					Ok(o) => { both: sum.both + 1, unequal: if (o.hash == s.hash) sum.unequal else sum.unequal.append(s.tick) }
					Err(_) => sum
				},
		)
	}
}

at_line = |w, b, f| {
	{ battle, rest: { war, own } } = w
	(own1, c) = f(own, b)
	({ battle, rest: { war, own: own1 } }, c)
}

with_line = |game, f| {
	{ battle, rest: { war, own } } = game.user
	{ ..game, user: { battle, rest: { war, own: f(own) } } }
}

moment : Table -> Table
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

frame : Table, U64, Table.Machine -> Table
frame = |m, i, a| {
	(relay1, heard) = if (a.is_off) (m.relay, []) else m.relay.receive(i)
	now = m.now * 1000000
	awake = with_line(a.game, |l| l.over_room(|r| heard.fold(r, |acc, b| acc.arrive(b))).frame(now))
	given : Try({ value : War.Match, players : List(Room.Player), me : U64 }, [NotStarted, BadStart])
	given = awake.user.rest.own.room().started_value()
	(begun, setup) = match given {
		Ok({ value, .. }) if War.can_begin(value) => (Game.start(Table.spec, War.begin(value, awake.user.rest.own.begin())), value)
		Ok(_) => crash "the start of the match is bad"
		Err(BadStart) => crash "the start of the match is bad"
		Err(NotStarted) => (awake, a.setup)
	}
	# Each 2 s a player sends his squads to a place.
	ordered = if (a.is_busy and (m.now // a.frame_ms) % 120 == i * 7) with_line(begun, |l| l.give(chance(begun.user, i, m.now)) ?? l) else begun
	driven = match ordered.user.rest.own.drive() {
		Speed(p) => Game.set_mode(ordered, Slow(p))
		Skip(n) => Game.set_mode(ordered, Steps(n))
	}
	(after, _) = Game.step(Table.spec, driven, { now_ns: now, first: {}, later: {} }, {})
	game = Game.sent(after)
	(line2, out) = if (a.is_off) (game.user.rest.own, []) else Lockstep.at_room(game.user.rest.own, {}, |r, _| r.outgoing())
	relay2 = out.fold(relay1, |r, b| r.send(i, b))
	tick = Game.tick(game)
	seen = if (Game.steps(game) > 0 and tick % 20 == 0) a.seen.append({ tick, hash: War.hash(game.user) }) else a.seen
	{ ..m, relay: relay2, machines: m.machines.set(i, { ..a, game: with_line(game, |_| line2), setup, seen }) ?? [] }
}

chance : War.W(Lockstep(Order)), U64, U64 -> Order
chance = |w, side, n| {
	ids : List(Store.Id)
	ids = w.battle.army.squads.fold([], |all, id, s| if (s.side.to_u64() == side) all.append(id) else all)
	March({ who: Many(ids), at: { x: 156 + (n % 200).to_f32(), z: 156 + (n // 7 % 200).to_f32() }, front: { x: 0, z: 0 } })
}
