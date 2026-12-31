## The rules of the example `herd`, with no host: `Herd`. tests/lockstep plays them over `FakeRelay`.
package
	[Herd]
	{
		core: "../../../packages/core/main.roc",
		lockstep: "../../../packages/lockstep/main.roc",
		math: "../../../packages/math/main.roc",
		net: "../../../packages/net/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
