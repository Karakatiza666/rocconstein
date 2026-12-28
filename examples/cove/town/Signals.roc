import input.Binding
import input.Bindings

## What the player of the town can do and with which keys, and what happens in a step.
Signals :: [].{
	Act := [Move, Look].{
		index : Act -> U64
		index = |a|
			match a {
				Move => 0
				Look => 1
			}
	}

	## `Halted`: the guard has seen the player.
	Ev : [Halted]

	## The town is silent.
	Cue := [Quiet].{
		index : Cue -> U64
		index = |_| 0
	}

	keys : Bindings(Signals.Act)
	keys = Bindings.new(
		[("move", Move), ("look", Look)],
		[
			{
				name: "town",
				modal: False,
				bindings: [
					Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
					Binding.on(Move, Stick(Left)).dead_zone(0.2, 1),
					Binding.on(Look, MouseDelta).scale(0.003),
					Binding.on(Look, Stick(Right)).dead_zone(0.2, 1).rate(2.5),
					Binding.cross(Look, { up: Key(ArrowUp), left: Key(ArrowLeft), down: Key(ArrowDown), right: Key(ArrowRight) }).rate(1.5),
				],
			},
		],
	)
}
