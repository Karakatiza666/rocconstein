## The rules that the frames of a case keep on every GPU (holds.mjs), as the JSON of a frame.
Holds :: [].{

	## The records that a rule reads: `count` of `stride` bytes from record `first` of the buffer
	## `buffer`, and in each the `words` F32 at byte `at`.
	Records : { buffer : U64, stride : U32, first : U32, count : U32, at : U32, words : U32, live : Holds.Live }

	## The records that count: all, or those with an F32 or a U32 at byte `at` within limits.
	Live : [All, Float({ at : U32, low : F32, high : F32 }), Whole({ at : U32, low : U32, high : U32 })]

	## Each word is from `low` to `high`.
	range : Str, Holds.Records, F32, F32 -> Str
	range = |name, r, low, high| rule("range", name, r, low, high, "")

	## The length of the words as a vector is from `low` to `high`.
	length : Str, Holds.Records, F32, F32 -> Str
	length = |name, r, low, high| rule("length", name, r, low, high, "")

	## No two balls overlap by more than `overlap`. `sizes`: the radius of each record.
	gaps : Str, Holds.Records, List(F32), F32 -> Str
	gaps = |name, r, sizes, overlap| rule("gaps", name, r, 0 - overlap, 1.0e9, ",\"sizes\":[${Str.join_with(sizes.map(|s| s.to_str()), ",")}]")

	## Each record is within `most` of the same record of the CPU.
	place : Str, Holds.Records, F32 -> Str
	place = |name, r, most| rule("place", name, r, 0, most, "")

	## The mean of the vectors is within `most` of that of the CPU.
	mean : Str, Holds.Records, F32 -> Str
	mean = |name, r, most| rule("mean", name, r, 0, most, "")

	## The mean square of the vectors is `low` to `high` times that of the CPU.
	energy : Str, Holds.Records, F32, F32 -> Str
	energy = |name, r, low, high| rule("energy", name, r, low, high, "")
}

rule : Str, Str, Holds.Records, F32, F32, Str -> Str
rule = |kind, name, r, low, high, more| {
	live = match r.live {
		All => ""
		Float(l) => ",\"live\":{\"at\":${l.at.to_str()},\"low\":${l.low.to_str()},\"high\":${l.high.to_str()}}"
		Whole(l) => ",\"live\":{\"at\":${l.at.to_str()},\"low\":${l.low.to_str()},\"high\":${l.high.to_str()},\"whole\":true}"
	}
	"{\"rule\":\"${kind}\",\"name\":\"${name}\",\"buffer\":${r.buffer.to_str()},\"stride\":${r.stride.to_str()},\"first\":${r.first.to_str()},\"count\":${r.count.to_str()},\"at\":${r.at.to_str()},\"words\":${r.words.to_str()},\"low\":${low.to_str()},\"high\":${high.to_str()}${live}${more}}"
}
