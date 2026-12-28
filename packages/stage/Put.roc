import math.Vec3

## Little-endian words at the end of a list of bytes.
Put := [].{

	u32 : List(U8), U32 -> List(U8)
	u32 = |b, x| x.to_u64().append_le_bytes_to(b, 4) ?? crash "stage: 4 bytes of a word"

	u64 : List(U8), U64 -> List(U8)
	u64 = |b, x| x.append_le_bytes_to(b, 8) ?? crash "stage: 8 bytes of two words"

	f32 : List(U8), F32 -> List(U8)
	f32 = |b, x| u32(b, x.to_bits())

	## A handle, which the command list stores in one word.
	id : List(U8), U64 -> List(U8)
	id = |b, x| u32(b, x.to_u32_wrap())

	vec4 : List(U8), F32, F32, F32, F32 -> List(U8)
	vec4 = |b, x, y, z, w| b |> f32(x) |> f32(y) |> f32(z) |> f32(w)

	## A `vec3f` and the `f32` after it.
	vec3 : List(U8), Vec3.Vec3, F32 -> List(U8)
	vec3 = |b, v, w| vec4(b, v.x, v.y, v.z, w)

	zeros : List(U8), U64 -> List(U8)
	zeros = |b, count| if (count == 0) b else zeros(b.append(0), count - 1)

	## Replace the word at byte `at`.
	patch : List(U8), U64, U32 -> List(U8)
	patch = |b, at, x| {
		b0 = b.set(at, x.to_u8_wrap()) ?? crash out_of_range
		b1 = b0.set(at + 1, x.shr_zf_wrap(8).to_u8_wrap()) ?? crash out_of_range
		b2 = b1.set(at + 2, x.shr_zf_wrap(16).to_u8_wrap()) ?? crash out_of_range
		b2.set(at + 3, x.shr_zf_wrap(24).to_u8_wrap()) ?? crash out_of_range
	}
}

out_of_range : Str
out_of_range = "stage: a patched word is outside the list"

expect Put.u32([9], 0x0403_0201) == [9, 1, 2, 3, 4]

expect Put.u64([], 0x0807_0605_0403_0201) == [1, 2, 3, 4, 5, 6, 7, 8]

expect Put.f32([], 1) == [0, 0, 0x80, 0x3F]

expect Put.patch([1, 2, 3, 4, 5, 6], 1, 0x0D0C_0B0A) == [1, 10, 11, 12, 13, 6]

expect Put.zeros([1], 3) == [1, 0, 0, 0]
