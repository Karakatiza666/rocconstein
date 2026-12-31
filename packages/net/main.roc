## net: what the kinds of multiplayer share. `Room`: the players before and during a match, and the
## messages between them in one order. `Clock`: the delay and the speed that fit the network.
## `Prints` and `Split`: the hashes of a world, and the search for the entity that differs.
## `Record`: the bytes of a replay. `Relay`: the bytes between a seat and the relay. `Reader`: reads
## bytes that can come from anywhere. `FakeRelay`: a relay for tests, with delay and loss.
## How a game stays the same on all machines is the matter of another package, such as `lockstep`.
## The package does no IO: a host carries the bytes, as `RoccoNet` of roc-boink's `rocco` does.
package
	[Clock, FakeRelay, Prints, Reader, Record, Relay, Room, Split]
	{
		core: "../core/main.roc",
		msgpack: "https://github.com/Karakatiza666/roc-msgpack/releases/download/0.2.0/E6yMhatM66Dj56HTe7vbwK8dFng3hW2DaT8PmB3Z11Mk.tar.zst",
		roc: "nightly-2026-12-28-23ebd0a",
	}
