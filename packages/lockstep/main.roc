## lockstep: a game of several machines that send only their orders. Each machine runs the whole
## simulation, and all run the same orders in the same step. `Lockstep`: the line of one player,
## with turns, a delay that follows the network, hashes of the world, replays, and what the players
## see. `Wire`: what the seats say in a match. The room, the clock and the hashes are in `net`.
package
	[Lockstep, Wire]
	{
		core: "../core/main.roc",
		msgpack: "https://github.com/Karakatiza666/roc-msgpack/releases/download/0.2.0/E6yMhatM66Dj56HTe7vbwK8dFng3hW2DaT8PmB3Z11Mk.tar.zst",
		net: "../net/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
