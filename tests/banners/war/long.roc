# The long case of the war over `lockstep`: `tests/banners/war.sh long` builds and runs it on each
# target. 20 minutes of game time with 2 players on a bad line and 2 computers. At 10 minutes
# seat 0 saves, and the save goes on beside the match that was saved. The words: each 30 s a hash
# of the world, then the hashes that the two machines have in common and those that differ, the
# bytes of the save, their hash, and 1 when both games write the same bytes 30 s later.
app [main!] {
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

import pf.Out
import rb.Game
import rb.Hash
import save.Save
import Battle
import Cue
import Records
import Table
import War

rough : { delay_ms : U64, jitter_ms : U64, lose : U64, loss_ms : U64, mixed : Bool, seed : U64 }
rough = { delay_ms: 90, jitter_ms: 40, lose: 10, loss_ms: 200, mixed: False, seed: 3 }

main! : U32 => {}
main! = |_| {
	var $m = Table.new(2, Table.four(7), rough).begin()
	var $half = 0.U64
	while $half < 2 {
		$m = $m.run(600000)
		if $half == 0 {
			saved!($m.machine(0).game)
		}
		$half = $half + 1
	}
	for { tick, hash } in $m.machine(0).seen {
		if tick % 600 == 0 {
			Out.emit!(hash)
		}
	}
	{ both, unequal } = $m.compare(0, 1)
	Out.emit!(Game.tick($m.machine(0).game))
	Out.emit!(both)
	Out.emit!(unequal.len())
}

# The save of seat 0, beside a game with no line that goes on from the same world.
saved! : Table.State => {}
saved! = |game| {
	lone = alone(game)
	bytes = saved(lone)
	Out.emit!(bytes.len())
	Out.emit!(bytes.fold(Hash.start, |h, b| h.u8(b)).done())
	match loaded(bytes) {
		Ok(other) => Out.emit!(if (saved(stepped(lone, 600)) == saved(stepped(other, 600))) 1 else 0)
		Err(_) => Out.emit!(2)
	}
}

State : Game.State(War.W({}), {}, Battle.Ev, Cue)

spec : Game.Spec(War.W({}), {}, Battle.Ev, Cue, {})
spec = { step_ns: Battle.step_ns, max_steps: 4, events: 4, cues: { room: 64, window: 0 }, stores: War.stores, phases: War.phases, huds: [], merge: |_, b| b }

alone : Table.State -> State
alone = |{ user: { battle, rest }, engine, events, cues }| { user: { battle, rest: { war: rest.war, own: {} } }, engine, events, cues }

saved : State -> List(U8)
saved = |g| Save.write_game(Records.sections({}), g)

loaded : List(U8) -> Try(State, Save.Error)
loaded = |bytes| Save.read_game(Records.sections({}), Game.start(spec, War.begin(Records.match_of(bytes)?, {})), bytes)

stepped : State, U64 -> State
stepped = |g, n| if (n == 0) g else stepped(Game.one(spec, g, {}, {}).0, n - 1)
