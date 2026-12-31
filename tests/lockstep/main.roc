## Matches of the example `herd` between machines of one test, over `FakeRelay`:
## `roc test tests/lockstep/main.roc`. tests/mutants/tests-lockstep.py changes the package.
package
	[Checks, Match, Waits]
	{
		core: "../../packages/core/main.roc",
		flock: "../../examples/herd/flock/main.roc",
		lockstep: "../../packages/lockstep/main.roc",
		msgpack: "https://github.com/Karakatiza666/roc-msgpack/releases/download/0.2.0/E6yMhatM66Dj56HTe7vbwK8dFng3hW2DaT8PmB3Z11Mk.tar.zst",
		net: "../../packages/net/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
