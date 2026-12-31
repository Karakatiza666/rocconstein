import areas.Areas
import scene.Ref

## The kinds of ground of the depot, with what each one does to a walker and how it looks.
Zone := [Floor, Mud, Wall, Door, Crater, Alarm({ opens : Ref })].{

	## The share of the full speed of a walker. 0 is a place where no one walks.
	pace : Zone -> F32
	pace = |z|
		match z {
			Floor => 1
			Mud => 0.4
			Crater => 0.55
			Alarm(_) => 1
			Wall => 0
			Door => 0
		}

	## How the picture shows the ground.
	look : Zone -> Areas.Look
	look = |z|
		match z {
			Floor => Areas.look(0xFF4A_4440)
			Mud => Areas.look(0xFF2A_4A6E)
			Crater => { ..Areas.look(0xFF30_3438), vary: 0.2 }
			Alarm(_) => Areas.look(0xFF2C_2C78)
			Wall => { ..Areas.look(0xFFB0_B8C0), vary: 0 }
			Door => { ..Areas.look(0xFF30_90D0), vary: 0 }
		}

	name : Zone -> Str
	name = |z|
		match z {
			Floor => "floor"
			Mud => "mud"
			Crater => "crater"
			Alarm(_) => "alarm"
			Wall => "wall"
			Door => "door"
		}
}
