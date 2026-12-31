# Two machines of `herd` play over a bad line, one of them leaves, and a third one shows the replay.
#
# The check: `SCENE=tests/lockstep tests/determinism/run.sh x64 wasm32` builds this program, runs
# it and compares its words with golden.txt. The words: for each hash of the world, the step and the
# hash. Then the number of hashes that the two machines have in common and that differ, and the same
# for the match and its replay. Then a hash of the bytes of the replay: a replay of one target runs on
# the other one.
app [main!] {
	core: "../../packages/core/main.roc",
	flock: "../../examples/herd/flock/main.roc",
	matches: "main.roc",
	pf: platform "../determinism/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.Out
import core.Hash
import flock.Herd
import matches.Match

main! : U32 => {}
main! = |seed| {
	both = Match.new(2, Match.rough(5 + seed.to_u64())).begin().run(20000)
	m = both.edit(1, |l| l.over_room(|r| r.leave())).run(8000)
	seen = (m.machines.get(0) ?? crash "no machine").seen
	for { tick, hash } in seen {
		Out.emit!(tick)
		Out.emit!(hash)
	}
	count!(m.compare(0, 1))
	bytes = m.line(0).replay_bytes()
	Out.emit!(bytes.fold(Hash.start, |h, b| h.u8(b)).done())
	match Herd.line({}).replay(bytes) {
		Ok(line) => {
			shown = Match.watch(200, line, 32000)
			count!({ ..shown, machines: shown.machines.concat(m.machines) }.compare(0, 1))
		}
		Err(_) => Out.emit!(0xBAD)
	}
}

count! : { both : U64, unequal : List(U64) } => {}
count! = |{ both, unequal }| {
	Out.emit!(both)
	Out.emit!(unequal.len())
}
