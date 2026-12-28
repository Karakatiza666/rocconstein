## Handles of assets. The bake writes them as constants into a generated module, so an app
## names an asset without a string and without a load. `id` is `pack * 65536 + index`, where
## `index` counts the assets of one kind in the pack. Pack 0 is built into the engine. The
## numbers of the other packs follow the sorted names of all packs of the app.
Handle :: [].{
	## `id` is the pack number itself. `ids` is `Pack.ids_hash` of the asset names of the pack,
	## so `Library.indexed` finds an index that does not match the constants of the app.
	Pack := { id : U32, ids : U32 }

	Model := { id : U32 }
	Image := { id : U32 }
	Sound := { id : U32 }
	Font := { id : U32 }
	Data := { id : U32 }

	## A step reads the length and the loop flag from the constant, never from `Library`,
	## because a `Library` differs between machines while packs load. The bake writes the
	## markers of a clip as constants next to it.
	Clip := { id : U32, seconds : F32, loops : Bool }
}
