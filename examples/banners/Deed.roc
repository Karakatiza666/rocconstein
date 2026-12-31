import rb.Store

## What a player tells his town. The person, the computer, a save and the network use these
## values, and `Town.obey` checks every one, because the network can bring any.
Deed := [
	## Put up a building of the row `kind` of the rules with its middle at (x, z).
	Build({ who : Deed.Who, kind : U32, x : F32, z : F32 }),
	## Go to work at a building: put it up, farm at a mill or dig in a mine.
	Use({ who : Deed.Who, house : Store.Id }),
	## Fell the wood or break the stone of the site with this number.
	Gather({ who : Deed.Who, site : U32 }),
	## Make `count` units of the row `unit`, one after another. `Deed.endless` never ends,
	## and 0 stops.
	Train({ house : Store.Id, unit : U32, count : U32 }),
	Learn({ house : Store.Id, lesson : U32 }),
	## Give `amount` of one resource at a market for another, at the prices of the day. The
	## numbers are those of `Rule.Resource` in its order.
	Trade({ sell : U32, buy : U32, amount : U32 }),
	Halt(Deed.Who),
	## Walk to the point (x, z) and stand there.
	Go({ who : Deed.Who, x : F32, z : F32 }),
	## Tear down a building of his own. He gets nothing back.
	Raze(Store.Id),
].{
	Who : [One(Store.Id), Many(List(Store.Id))]

	endless : U32
	endless = 0xFFFF_FFFF

	is_eq : _
	encoder_for : _
	parser_for : _
}
