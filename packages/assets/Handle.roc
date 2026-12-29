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

	## The ground of a large world, in files of its own that load cell by cell. `path` is that of
	## the index of these files, `edge` the edge of a cell of level 0 in metres, and `levels` the
	## number of levels of detail. A cell of level 0 is the cell of `stream` with the same number.
	Land := { path : Str, edge : F32, levels : U32 }

	## A step reads the length and the loop flag from the constant, never from `Library`,
	## because a `Library` differs between machines while packs load. `pace` is the speed over the
	## ground at which the feet of the clip do not slide, for `Anim.play_paced`. A clip that does
	## not walk has none.
	Clip := { id : U32, seconds : F32, loops : Bool, pace ?: F32 }

	## A marker of one name, such as a footstep, in all clips of a pack that have it. `clip` is
	## the id of a clip and `at` a time in it, in seconds.
	Marker := { marks : List({ clip : U32, at : F32 }) }

	## A place on the skeleton of a model where another model can be attached, such as a hand.
	## `model` is the id of the model and `index` counts its sockets.
	Socket := { model : U32, index : U32 }

	## A part of a skeleton, such as the upper body: the joints that have one of these bits in
	## the field `groups` of their row.
	Mask := { groups : U32 }
}
