import Put
import Record

## The draws of one item. There is no method for a pass, a viewport or group 0, which the
## stage sets. A handle is the `id` of the object.
PhaseDraws :: { list : List(U8) }.{

	## Continue `list`. For the package only.
	on : List(U8) -> PhaseDraws
	on = |bytes| { list: bytes }

	## The list with what was written. For the package only.
	done : PhaseDraws -> List(U8)
	done = |x| x.list

	pipeline : PhaseDraws, U64 -> PhaseDraws
	pipeline = |d, id| { list: Record.pipeline(d.list, id) }

	## A bind group with no dynamic offsets. An index other than 1 to 3 does nothing.
	group : PhaseDraws, U32, U64 -> PhaseDraws
	group = |d, index, id| if (index == 0 or index > 3) d else { list: Record.group(d.list, index, id) }

	vertices : PhaseDraws, U32, { buffer : U64, offset : U64 } -> PhaseDraws
	vertices = |d, slot, b| { list: d.list |> Put.u32(0x0005_0105) |> Put.u32(slot) |> Put.id(b.buffer) |> Put.u64(b.offset) }

	indices : PhaseDraws, { buffer : U64, offset : U64 }, [Index16, Index32] -> PhaseDraws
	indices = |d, b, format| {
		bits = match format {
			Index16 => 16
			Index32 => 32
		}
		{ list: d.list |> Put.u32(0x0005_0106) |> Put.id(b.buffer) |> Put.u32(bits) |> Put.u64(b.offset) }
	}

	draw : PhaseDraws, { vertices : U32, instances : U32, first_vertex : U32, first_instance : U32 } -> PhaseDraws
	draw = |d, x| { list: Record.draw(d.list, x) }

	draw_indexed : PhaseDraws, { indices : U32, instances : U32, first_index : U32, base_vertex : I32, first_instance : U32 } -> PhaseDraws
	draw_indexed = |d, x| { list: d.list |> Put.u32(0x0006_0108) |> Put.u32(x.indices) |> Put.u32(x.instances) |> Put.u32(x.first_index) |> Put.u32(x.base_vertex.to_u32_wrap()) |> Put.u32(x.first_instance) }

	## The 5 words of the arguments are at `offset` of the buffer `args`.
	draw_indexed_indirect : PhaseDraws, { args : U64, offset : U64 } -> PhaseDraws
	draw_indexed_indirect = |d, x| { list: d.list |> Put.u32(0x0004_010C) |> Put.id(x.args) |> Put.u64(x.offset) }
}
