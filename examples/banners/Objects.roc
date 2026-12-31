import rocco.RoccoObjects
import Powder
import View

## What the picture of a battle and of a war draws with and no other field of the spec makes: the marks on the
## ground, the small map and the smoke.
Objects :: [].{

	make! : RoccoObjects(s) => Try(View.Gpu, Str)
	make! = |gpu| {
		marks = gpu.marks!()?
		map = gpu.canvas!({ width: 128, height: 128 })?
		powder = gpu.particles!(Powder.config)?
		Ok({ marks, map, powder: Powder.new(powder) })
	}
}
