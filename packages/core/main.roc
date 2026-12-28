## core: entity stores, the game spec and the latency rules of rocconstein.
## `Game`: the fixed-step game spec and the `World` that handlers change. `Store`: entities of
## one type, updated in place. `Events`: what a game tells itself. `Cues`: what a step tells the
## outside. `Out`: both, for the step of one entity. `Rewind`: the worlds of the last steps.
## `Timer`: a step of the future. `Near`: the entities near a point.
## `Late`: the latency rules for answers that come later.
package
	[Cues, Events, Game, Late, Near, Out, Rewind, Store, Timer]
	{
		roc: "nightly-2026-12-16-0107675",
	}
