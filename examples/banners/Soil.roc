import areas.Areas

## The kinds of ground of the map in Heath.rocl and how the picture shows each one.
Soil := [Grass, Trodden, Road, Wood, Shore, Water].{

	look : Soil -> Areas.Look
	look = |soil|
		match soil {
			# The tile of the terrain: grass that gets dry on the hills.
			Grass => Areas.keep
			Trodden => { ..Areas.look(0xFF3C_5466), vary: 0.18, hold: 0.6 }
			Road => { ..Areas.look(0xFF4E_6C80), vary: 0.08, hold: 0.3 }
			Wood => { ..Areas.look(0xFF1E_3430), vary: 0.2 }
			Shore => Areas.look(0xFF46_5E70)
			# The wet bed. The water itself is `Banners.waters`.
			Water => Areas.look(0xFF36_4856)
		}
}
