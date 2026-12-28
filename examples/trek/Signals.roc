import input.Binding
import input.Bindings
import stream.Zone

## What the player can do and with which keys, and what happens in a step.
Signals :: [].{
	Act := [Move, Look, Jump, Walk].{
		index : Act -> U64
		index = |a|
			match a {
				Move => 0
				Look => 1
				Jump => 8
				Walk => 9
			}
	}

	## A cell of the land enters the simulation or leaves it.
	Ev : [Land(Zone.Change)]

	Cue := [Quiet].{
		index : Cue -> U64
		index = |_| 0
	}

	keys : Bindings(Signals.Act)
	keys = Bindings.new(
		[("move", Move), ("look", Look), ("jump", Jump), ("walk", Walk)],
		[
			{
				name: "trek",
				modal: False,
				bindings: [
					Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
					Binding.on(Move, Stick(Left)).dead_zone(0.2, 1),
					Binding.on(Look, MouseDelta).scale(0.003),
					Binding.on(Look, Stick(Right)).dead_zone(0.2, 1).rate(2.5),
					Binding.on(Jump, Key(Space)),
					Binding.on(Jump, Pad(South)),
					Binding.on(Walk, Key(ShiftLeft)),
				],
			},
		],
	)
}
