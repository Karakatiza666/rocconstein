import Put

## Records of a command list of roc-boink (`core.Encoder`) that the stage writes. A header has
## the length in words in its high half and the operation in its low half.
Record := [].{

	Clear : { r : F32, g : F32, b : F32, a : F32 }

	pass : List(U8), { colour : U64, resolve : U64, flags : U32, clear : Record.Clear, depth : U64, clear_depth : F32 } -> List(U8)
	pass = |b, p|
		b
			|> Put.u32(0x000A_0101)
			|> Put.id(p.colour)
			|> Put.id(p.resolve)
			|> Put.u32(p.flags)
			|> Put.vec4(p.clear.r, p.clear.g, p.clear.b, p.clear.a)
			|> Put.id(p.depth)
			|> Put.f32(p.clear_depth)

	view_group : List(U8), U64, U32 -> List(U8)
	view_group = |b, id, view_at| b |> Put.u32(0x0005_0104) |> Put.u32(0) |> Put.id(id) |> Put.u32(1) |> Put.u32(view_at)

	lit_group : List(U8), U64, U32, U32 -> List(U8)
	lit_group = |b, id, view_at, lit_at| b |> Put.u32(0x0006_0104) |> Put.u32(0) |> Put.id(id) |> Put.u32(2) |> Put.u32(view_at) |> Put.u32(lit_at)

	pipeline : List(U8), U64 -> List(U8)
	pipeline = |b, id| b |> Put.u32(0x0002_0103) |> Put.id(id)

	group : List(U8), U32, U64 -> List(U8)
	group = |b, index, id| b |> Put.u32(0x0004_0104) |> Put.u32(index) |> Put.id(id) |> Put.u32(0)

	draw : List(U8), { vertices : U32, instances : U32, first_vertex : U32, first_instance : U32 } -> List(U8)
	draw = |b, x| b |> Put.u32(0x0005_0107) |> Put.u32(x.vertices) |> Put.u32(x.instances) |> Put.u32(x.first_vertex) |> Put.u32(x.first_instance)
}
