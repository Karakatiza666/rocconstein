import Tables
import War
import World

## A large war for the measurements: two hard computers with their towns, and `men` soldiers
## between them, in squads of 72 before each other.
Crowd :: [].{

	war : U32, U64 -> War.W({})
	war = |seed, men| {
		w = War.start({ seed, levels: [Hard, Hard], swap: False }, {})
		each = (men // 2).to_u32_wrap().min(72 * War.squads)
		var $battle = w.battle
		var $side = 0.U32
		while $side < 2 {
			ahead = if ($side == 0) 1.F32 else -1
			var $i = 0.U32
			while $i < each {
				k = $i // 72
				at = { x: 256 + ((k % 10).to_f32() - 4.5) * 26, z: 256 + ahead * (20 + (k // 10).to_f32() * 12) }
				$battle = World.enlist($battle, $side, if (k % 2 == 0) Musket else Pike, at, { x: 0, z: 0 - ahead })
				$i = $i + 1
			}
			$side = $side + 1
		}
		{ battle: $battle, rest: w.rest }
	}
}
