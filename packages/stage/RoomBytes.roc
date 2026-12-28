import Put

## A writer at the end of a room or of a buffer write.
RoomBytes :: { list : List(U8) }.{

	## Continue `list`. For the package only.
	on : List(U8) -> RoomBytes
	on = |bytes| { list: bytes }

	## The list with what was written. For the package only.
	done : RoomBytes -> List(U8)
	done = |x| x.list

	u32 : RoomBytes, U32 -> RoomBytes
	u32 = |b, x| { list: Put.u32(b.list, x) }

	## Two words with one append.
	two : RoomBytes, U32, U32 -> RoomBytes
	two = |b, x, y| { list: Put.u64(b.list, x.to_u64().bitwise_or(y.to_u64().shl_wrap(32))) }

	f32 : RoomBytes, F32 -> RoomBytes
	f32 = |b, x| { list: Put.f32(b.list, x) }

	list : RoomBytes, List(U8) -> RoomBytes
	list = |b, l| { list: b.list.concat(l) }

	## `count` bytes from `at` of the arrivals of the frame, with no list between.
	mail : RoomBytes, m, U64, U32 -> RoomBytes where [m.append_to : m, U64, U32, List(U8) -> List(U8)]
	mail = |b, m, at, count| { list: m.append_to(at, count, b.list) }

	## The bytes of the whole writer, which has more than this room. The difference of two
	## calls is what was written between them.
	len : RoomBytes -> U64
	len = |b| b.list.len()
}
