import Knight
import Sounds
import input.Binding
import input.Bindings
import sound.Sound
import sound.Speakers

## What the player can do and with which keys, what happens in a step, and what is heard of it.
Signals :: [].{
	Act := [Move, Look, Jump, Slash, Walk].{
		index : Act -> U64
		index = |a|
			match a {
				Move => 0
				Look => 1
				Walk => 8
				Jump => 9
				Slash => 10
			}
	}

	Vec : { x : F32, y : F32, z : F32 }

	## `Struck`: the sword is at its farthest, at this point and in this direction.
	Ev : [Struck({ at : Signals.Vec, way : Signals.Vec }), Found]

	Cue := [Footstep(Signals.Vec), Swing(Signals.Vec), Knock(Signals.Vec), Coin(Signals.Vec), Snap(Signals.Vec)].{
		index : Cue -> U64
		index = |c|
			match c {
				Footstep(_) => 0
				Swing(_) => 1
				Knock(_) => 2
				Coin(_) => 3
				Snap(_) => 4
			}

		sound : Cue -> Speakers.Say
		sound = |c|
			match c {
				Footstep(at) => Say(footstep, At3(at))
				Swing(at) => Say(swing, At3(at))
				Knock(at) => Say(knock, At3(at))
				Coin(at) => Say(coin, At3(at))
				Snap(at) => Say(snap, At3(at))
			}
	}

	keys : Bindings(Signals.Act)
	keys = Bindings.new(
		[("move", Move), ("look", Look), ("walk", Walk), ("jump", Jump), ("slash", Slash)],
		[
			{
				name: "yard",
				modal: False,
				bindings: [
					Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
					Binding.on(Move, Stick(Left)).dead_zone(0.2, 1),
					Binding.on(Look, MouseDelta).scale(0.003),
					Binding.on(Look, Stick(Right)).dead_zone(0.2, 1).rate(2.5),
					Binding.on(Walk, Key(ShiftLeft)),
					Binding.on(Jump, Key(Space)),
					Binding.on(Jump, Pad(South)),
					Binding.on(Slash, Button(Primary)),
					Binding.on(Slash, Key(KeyF)),
					Binding.on(Slash, Pad(West)),
				],
			},
		],
	)

	waves : Sound
	waves = Sound.of(Sounds.waves).on(Music).loop().gain(0.5)
}

footstep : Sound
footstep = Sound.of(Sounds.step).vary(0.12).near(4).far(40)

swing : Sound
swing = Sound.of(Sounds.swing).vary(0.08).near(4).far(40)

knock : Sound
knock = Sound.of(Sounds.knock).vary(0.15).near(4).far(50).limit(4)

coin : Sound
coin = Sound.of(Sounds.coin).near(4).far(40)

snap : Sound
snap = Sound.of(Sounds.snap).near(4).far(50)
