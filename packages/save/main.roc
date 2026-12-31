## save: the state of a game as bytes that can be stored, and back. `Save`: the sections of a
## file, one for each part of the world record, and a reader that trusts nothing in a file.
## The bytes go to the saves of the host, which this package does not import.
package
	[Save]
	{
		core: "../core/main.roc",
		phys: "../phys/main.roc",
		msgpack: "https://github.com/Karakatiza666/roc-msgpack/releases/download/0.2.0/E6yMhatM66Dj56HTe7vbwK8dFng3hW2DaT8PmB3Z11Mk.tar.zst",
		roc: "nightly-2026-12-28-23ebd0a",
	}
