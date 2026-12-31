import scene.Ref
import Maps
import Nations
import Plans
import Rules
import Shapes
import Stats

## The tables of the `.rocl` files. Each is named at this one place, so that `boink dev` brings a
## change of one into the running game without a build.
Tables :: [].{
	rules = Rules.built

	nations = Nations.built

	shapes = Shapes.built

	maps = Maps.built

	plans = Plans.built

	## The numbers of Veldany and of Karsk.
	sides : List(Stats)
	sides = ["veldany", "karsk"].map(|name| Stats.new(Tables.rules, Tables.nations, Ref.of(name)) ?? crash "a nation of the demo has no row in the table of nations")
}
