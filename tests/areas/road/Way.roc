import areas.Areas

## The kinds of ground of Lane.rocl.
Way := [Meadow, Road, Water].{

	look : Way -> Areas.Look
	look = |way|
		match way {
			Meadow => Areas.look(0xFF36_6C56)
			Road => { ..Areas.look(0xFF70_9CB4), vary: 0.08 }
			Water => { ..Areas.look(0xFF8C_6430), vary: 0, hold: 0 }
		}
}
