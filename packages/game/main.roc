## game: the physics worlds of a game. `Loop` has the phases of a world for `Game.Spec`, `Bodies`
## and `Body` connect the entities to their bodies, and `Owners` finds the entity of a contact.
## `Joint` is a joint that a save holds. `Mirror` keeps proxies of the bodies of one world in
## another. `Stride` is the feel of a walking character, and `Chase` a camera behind it. `Overhead` is a camera that looks down,
## with a pick of entities in the picture. `Replay`
## runs a game again, and `Reload` loads a save into a running game. `Link` has the parts of a step
## for a game without `Loop`.
## The package does not import roc-boink: the frame lends its encoder and its mail (`Loop.lend`).
## `Stride` is ported from rocco (packages/controller), Copyright (c) 2026 Braeden Foster, UPL-1.0
## (see LICENSE and NOTICE).
package
	[Bodies, Body, Chase, Joint, Link, Loop, Mirror, Overhead, Owners, Reload, Replay, Stride]
	{
		cpu: "../phys-cpu/main.roc",
		math: "../math/main.roc",
		phys: "../phys/main.roc",
		rb: "../core/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
