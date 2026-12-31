import math.Random
import Drove
import Land

## The interruptions of the flocks, each one as a list of deeds with their steps. The picture plays
## them and tests/drove measures them, with other places and times for each seed.
Script :: [].{

	## What interrupts the flocks while all of them walk to the other side of the ridge.
	Kind : [Cross, Wolf, Thunder, Slide, Bridge, Snow, Change]

	kinds : List(Script.Kind)
	kinds = [Cross, Wolf, Thunder, Slide, Bridge, Snow, Change]

	## The pastures: four south of the river and four north of the ridge.
	homes : U32 -> List(Drove.Point)
	homes = |seed|
		[{ x: 70, z: 50 }, { x: 180, z: 45 }, { x: 300, z: 50 }, { x: 430, z: 50 }, { x: 80, z: 440 }, { x: 190, z: 430 }, { x: 310, z: 440 }, { x: 430, z: 420 }].map_with_index(
			|h, i| {
				dice = |salt| Random.at({ seed, key: i.to_u32_wrap(), salt }).between(-12, 12)
				{ x: h.x + dice(21), z: h.z + dice(22) }
			},
		)

	## The deeds of a step.
	deeds : Script.Kind, List(Drove.Point), U32, U64 -> List(Drove.Deed)
	deeds = |kind, places, seed, tick| {
		# The interruption comes up to 10 s sooner or later.
		late = Random.at({ seed, key: 0, salt: 23 }).below(200).to_u64()
		go = |turn| places.map_with_index(|_, i| Go(i, places.get((i + turn) % places.len()) ?? { x: 0, z: 0 }))
		if tick == 20 {
			go(4)
		} else {
			match kind {
				Cross => []
				# It runs through the flocks on the road again and again.
				Wolf if tick >= 1000 and (tick - 1000) % 300 == late % 300 => {
					key = (tick // 300).to_u32_wrap()
					x = if (key % 2 == 0) 120.F32 else 262
					z = Random.at({ seed, key, salt: 24 }).between(150, 350)
					[Run({ x, z, vx: if (key % 2 == 0) 9 else -9, vz: 0, r: 16, fear: 1.5, life: 15 })]
				}
				Thunder if tick == 1500 + late or tick == 2300 + late => [Run({ x: 200, z: 230, vx: 0, vz: 0, r: 900, fear: 4, life: 0.1 })]
				# With an even seed no animal hears the rocks before they fall.
				Slide if tick == 1500 + late and seed % 2 == 1 => [Run({ x: Land.pass_x, z: 268, vx: 0, vz: 0, r: 40, fear: 4, life: 3 })]
				Slide if tick == 1560 + late => [Slide]
				Slide if tick == 3400 + late => [Clear]
				Bridge if tick == 900 + late => [Break]
				Bridge if tick == 2100 + late => [Mend]
				Snow if tick == 1000 + late => [Snow]
				Snow if tick == 2800 + late => [Thaw]
				Change if tick >= 600 and tick < 3000 and (tick - 600) % 600 == late => go(1 + tick // 600)
				_ => []
			}
		}
	}

	## The steps until all flocks can be at their pastures.
	steps : Script.Kind -> U64
	steps = |kind|
		match kind {
			Change => 12000
			Slide => 12000
			_ => 10000
		}
}
