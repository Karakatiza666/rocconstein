import World

## What a battle sounds like, and each shot for the smoke. A step only names it. `Voices` has the sounds,
## so that a server and the tests need no pack.
Cue := [Volley(Cue.Place), Clash(Cue.Place), Broke(Cue.Place), Rallied(Cue.Place), Shot(World.Shot)].{

	Place : { x : F32, y : F32, z : F32 }

	index : Cue -> U64
	index = |cue| match cue {
		Volley(_) => 0
		Clash(_) => 1
		Broke(_) => 2
		Rallied(_) => 3
		Shot(_) => 4
	}
}
