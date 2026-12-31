import navgrid.Grid
import rb.Store
import Deed
import Things

## What a player tells his army. The person, the computer, a save and the network use these values,
## and `Orders.obey` is the only way from an order into the world.
Order := [
	## Go to `at`, beside each other, and look toward `front` there. A `front` of (0, 0) is the way
	## that they go.
	March({ who : [One(Store.Id), Many(List(Store.Id))], at : Grid.Point, front : Grid.Point }),
	Attack({ who : [One(Store.Id), Many(List(Store.Id))], foe : Store.Id }),
	Take({ who : [One(Store.Id), Many(List(Store.Id))], form : Things.Form }),
	Stop([One(Store.Id), Many(List(Store.Id))]),
	Hold([One(Store.Id), Many(List(Store.Id))]),
	## An order to the town. `Orders.obey` leaves it, `War` obeys it.
	Town(Deed),
	## An order to guns. `Orders.obey` leaves it, `War` obeys it.
	Guns({ who : List(Store.Id), deed : Order.GunDeed }),
].{
	Who : [One(Store.Id), Many(List(Store.Id))]

	## `March`: go there and set up. `SetUp`: set up here, facing the point. `Limber`: ready to
	## march. `Fire` at a point and `Raze` a building until told otherwise. `Hold` the fire.
	## `Free`: aim by itself.
	# Not a nominal type: with `:=`, nightly-2026-12-28 crashes on the program of the war over
	# `lockstep` with `--opt=speed` (roc-lang/roc#14511).
	GunDeed : [March(Grid.Point), SetUp(Grid.Point), Limber, Fire(Grid.Point), Raze(Store.Id), Hold, Free]

	is_eq : _
	encoder_for : _
	parser_for : _
}
