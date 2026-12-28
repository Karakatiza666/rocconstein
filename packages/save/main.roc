## save: the state of a game as bytes that can be stored, and back. `Save`: the sections of a
## file, one for each part of the world record, and a reader that trusts nothing in a file.
## The bytes go to the saves of the host, which this package does not import.
package
	[Save]
	{
		core: "../core/main.roc",
		phys: "../phys/main.roc",
		msgpack: "https://github.com/Karakatiza666/roc-msgpack/releases/download/0.1.0/76GhcDHxkgvpuyZfUwZzjWCoGgL22CQnPznu7HTVx1k8.tar.zst",
		roc: "nightly-2026-12-16-0107675",
	}
