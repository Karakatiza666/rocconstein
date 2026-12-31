# The war of examples/banners with a save and over `lockstep`, in small cases.
# `tests/banners/war.sh` runs `roc test` on it.
app [main!] {
	areas: "../../packages/areas/main.roc",
	assets: "../../packages/assets/main.roc",
	lockstep: "../../packages/lockstep/main.roc",
	math: "../../packages/math/main.roc",
	msgpack: "https://github.com/Karakatiza666/roc-msgpack/releases/download/0.2.0/E6yMhatM66Dj56HTe7vbwK8dFng3hW2DaT8PmB3Z11Mk.tar.zst",
	navgrid: "../../packages/navgrid/main.roc",
	net: "../../packages/net/main.roc",
	pf: platform "../../tests/determinism/platform/main.roc",
	phys: "../../packages/phys/main.roc",
	ranks: "../../packages/ranks/main.roc",
	rb: "../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	save: "../../packages/save/main.roc",
	scene: "../../packages/scene/main.roc",
	troops: "../../packages/troops/main.roc",
}

import lockstep.Lockstep
import rb.Game
import save.Save
import Battle
import Cue
import Online
import Order
import Records
import Table
import War

main! : U32 => {}
main! = |_| {}

rough : { delay_ms : U64, jitter_ms : U64, lose : U64, loss_ms : U64, mixed : Bool, seed : U64 }
rough = { delay_ms: 90, jitter_ms: 40, lose: 10, loss_ms: 200, mixed: False, seed: 3 }

# The war with no line: the `lockstep` phase would hold each step of a room that nobody entered.
State : Game.State(War.W({}), {}, Battle.Ev, Cue)

spec : Game.Spec(War.W({}), {}, Battle.Ev, Cue, {})
spec = { step_ns: Battle.step_ns, max_steps: 4, events: 4, cues: { room: 64, window: 0 }, stores: War.stores, phases: War.phases, huds: [], merge: |_, b| b }

four : War.Match
four = { seed: 5, map: 0, seats: Table.four(5).seats.map(|s| { ..s, plays: Hard }) }

stepped : State, U64 -> State
stepped = |g, n| if (n == 0) g else stepped(Game.one(spec, g, {}, {}).0, n - 1)

# A war of 4 computers that was played for one minute.
played : State
played = stepped(Game.start(spec, War.begin(four, {})), 1200)

saved : State -> List(U8)
saved = |g| Save.write_game(Records.sections({}), g)

loaded : List(U8) -> Try(State, Save.Error)
loaded = |bytes| Save.read_game(Records.sections({}), Game.start(spec, War.begin(Records.match_of(bytes)?, {})), bytes)

# What a save must bring back beside the stores.
holds : State -> (List(U32), List(U32), List(U32))
holds = |g| (g.user.rest.war.town.stock, g.user.rest.war.town.prices, g.user.rest.war.soldiers)

# The minute was played: the tick, the men and the money are not those of the start. Without this,
# the cases below would pass for a war that never moved.
expect {
	start = Game.start(spec, War.begin(four, {}))
	Game.tick(played) == 1200 and War.hash(played.user) != War.hash(start.user) and holds(played).0 != holds(start).0
}

# A save in the middle goes on equal: after 30 s more, both games write the same bytes.
expect {
	bytes = saved(played)
	match loaded(bytes) {
		Err(_) => False
		Ok(game) => holds(game) == holds(played) and saved(game) == bytes and saved(stepped(game, 600)) == saved(stepped(played, 600))
	}
}

# A file that is cut, or that names a match that cannot begin, is refused.
expect {
	bytes = saved(played)
	cut = loaded(bytes.take_first(bytes.len() - 7))
	no_start = Records.match_of(saved(Game.start(spec, War.begin(Table.four(1), {})))).map_ok(|m| War.can_begin({ ..m, map: 9 }))
	cut.is_err() and no_start == Ok(False)
}

# A save of a match, played on alone from seat 1: the game steps, a computer has seat 0, and the
# player's order runs.
expect {
	m = Table.new(2, Table.four(2), rough).begin().run(3000)
	{ battle, rest } = m.world(1)
	bytes = saved({ ..played, user: { battle, rest: { war: rest.war, own: {} } } })
	own = Table.line_new({}).over_room(|r| r.solo_value({ name: "p1", pick: 1, seat: 1 }, Table.four(2))).begin()
	match Save.read_game(Records.sections({}), Game.start(Table.spec, War.begin(Table.four(2), own)), bytes) {
		Err(_) => False
		Ok(game) => {
			taken = { ..game, user: Online.alone_at(game.user, 1) }
			# The persons have only their towns in the first 3 s, so the order is one to the town.
			ids = taken.user.rest.war.town.peasants.fold([], |all, id, p| if (p.side == 1) all.append(id) else all)
			order : Order
			order = Town(Go({ who: Many(ids), x: 200, z: 300 }))
			still = Table.lone(taken, Table.four(2)).run(3000)
			led = Table.lone(taken, Table.four(2)).edit(0, |l| l.give(order) ?? l).run(3000)
			taken.user.battle.base.players.get(0) == Ok(Computer) and ids != [] and still.tick(0) > Game.tick(taken) + 40 and War.hash(still.world(0)) != War.hash(led.world(0))
		}
	}
}

# Two players and two computers over a bad line: the worlds stay the same.
expect {
	m = Table.new(2, Table.four(2), rough).begin().run(20000)
	{ both, unequal } = m.compare(0, 1)
	both > 8 and unequal == [] and m.tick(0) > 300
}

# A player who leaves: a computer takes his seat, on each machine from the same step.
expect {
	m = Table.new(2, Table.four(3), rough).begin().run(4000).edit(1, |l| l.over_room(|r| r.leave())).run(6000)
	shown = match Table.line_new({}).replay(m.line(0).replay_bytes()) {
		Ok(line) => {
			w = Table.watch(line, 12000)
			{ ..w, machines: w.machines.concat(m.machines) }.compare(0, 1)
		}
		Err(_) => { both: 0, unequal: [] }
	}
	taken = m.world(0).battle.base.players.get(1) == Ok(Computer) and (m.world(0).rest.war.minds.get(1).map_ok(|mind| mind.plays) ?? False)
	taken and shown.both > 8 and shown.unequal == []
}

# A line that is lost for 5 s and comes back: the match goes on equal.
expect {
	m = Table.new(2, Table.four(4), rough).begin().run(4000).cut(1).run(5000).join(1).run(8000)
	{ both, unequal } = m.compare(0, 1)
	both > 8 and unequal == [] and m.tick(0) == m.tick(1) or (unequal == [] and m.tick(0) > 200)
}
