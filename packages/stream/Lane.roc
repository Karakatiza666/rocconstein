import Grid

## A maker of the bytes of cells, as a worker service or inline. One job in, one answer out. The
## maker must be a pure function of the job: any lane, on any peer, at any time gives the same
## bytes. Its context `c` (scratch lists) is kept from job to job and holds no result.
##
## Numbers in the bytes are little-endian. A job is 6 words: magic, version, the key of the cell
## and the seed. An answer is 10 words (magic, version, the key of the cell, the lengths of the
## three sections, 1, the seed of the job) and the sections `data`, `mesh` and `solid`, each
## padded to a word. A file of an authored cell has the layout of an answer, with 0 for the last
## three words: it belongs to no seed.
Lane(c) :: { scratch : c, make : Lane.Maker(c), out : Lane.Out, answer : List(U8) }.{

	Job : { cell : Grid.Cell, seed : U64 }

	## The sections of a cell. `data`: for the game, such as heights and authored spawns. `mesh`:
	## for the GPU. `solid`: for the collider. The lists of one call are those of the call before,
	## cleared.
	Out : { data : List(U8), mesh : List(U8), solid : List(U8) }

	Maker(c) : c, Lane.Job, Lane.Out -> (c, Lane.Out)

	## The byte range of a section.
	Span : { at : U64, len : U32 }

	Sections : { cell : Grid.Cell, data : Lane.Span, mesh : Lane.Span, solid : Lane.Span }

	new : c, Lane.Maker(c) -> Lane(c)
	new = |scratch, make| { scratch, make, out: { data: [], mesh: [], solid: [] }, answer: [] }

	## One message in, one answer out: the step of `Worker.service`. A message that is not a job
	## gives an empty answer, which `Cells` takes as a failed load.
	step : Lane(c), List(U8) -> (Lane(c), List(U8))
	step = |{ scratch, make, out, answer }, message|
		match Lane.read_job(message) {
			Ok(job) => {
				{ data, mesh, solid } = out
				(scratch2, made) = make(scratch, job, { data: data.clear(), mesh: mesh.clear(), solid: solid.clear() })
				bytes = write_answer(answer.clear(), job, made)
				({ scratch: scratch2, make, out: made, answer: bytes }, bytes)
			}
			Err(_) => ({ scratch, make, out, answer }, [])
		}

	## `into`, cleared, with the bytes of a job.
	write_job : List(U8), Lane.Job -> List(U8)
	write_job = |into, job| {
		key = Grid.key(job.cell)
		into.clear()
			|> word(job_magic)
			|> word(version)
			|> word(key.to_u32_wrap())
			|> word(key.shr_zf_wrap(32).to_u32_wrap())
			|> word(job.seed.to_u32_wrap())
			|> word(job.seed.shr_zf_wrap(32).to_u32_wrap())
	}

	read_job : List(U8) -> Try(Lane.Job, [BadJob])
	read_job = |bytes|
		if bytes.len() == 24 and word_at(bytes, 0) == job_magic and word_at(bytes, 4) == version {
			Ok({ cell: Grid.from_key(wide_at(bytes, 8)), seed: wide_at(bytes, 16) })
		} else {
			Err(BadJob)
		}

	## Where the sections of an answer are, from its header words. `len`: the bytes of the answer.
	## `at`: the byte of the answer in the list that the spans are for. `u32`: the word at a byte
	## of the answer.
	sections : U64, U64, a, (a, U64 -> U32) -> Try(Lane.Sections, [BadAnswer])
	sections = |len, at, source, u32| {
		if len < header_bytes or u32(source, 0) != answer_magic or u32(source, 4) != version {
			return Err(BadAnswer)
		}
		data = u32(source, 16)
		mesh = u32(source, 20)
		solid = u32(source, 24)
		mesh_at = header_bytes + padded(data)
		solid_at = mesh_at + padded(mesh)
		if solid_at + solid.to_u64() > len {
			return Err(BadAnswer)
		}
		key = u32(source, 8).to_u64() + u32(source, 12).to_u64() * 0x1_0000_0000
		Ok(
			{
				cell: Grid.from_key(key),
				data: { at: at + header_bytes, len: data },
				mesh: { at: at + mesh_at, len: mesh },
				solid: { at: at + solid_at, len: solid },
			},
		)
	}

	## The seed that an answer was made for, from its header words. `Any` for a file. `u32`: as
	## for `sections`, which must have accepted the answer.
	made_for : a, (a, U64 -> U32) -> [Any, Seed(U64)]
	made_for = |source, u32|
		if (u32(source, 28) == 0) Any else Seed(u32(source, 32).to_u64() + u32(source, 36).to_u64() * 0x1_0000_0000)

	## The word at a byte of a list, 0 past its end.
	word_at : List(U8), U64 -> U32
	word_at = |bytes, at| U32.from_le_bytes(bytes, at) ?? 0
}

job_magic : U32
job_magic = 0x314A4C43

answer_magic : U32
answer_magic = 0x31414C43

version : U32
version = 1

header_bytes : U64
header_bytes = 40

padded : U32 -> U64
padded = |n| (n.to_u64() + 3) // 4 * 4

wide_at : List(U8), U64 -> U64
wide_at = |bytes, at| Lane.word_at(bytes, at).to_u64() + Lane.word_at(bytes, at + 4).to_u64() * 0x1_0000_0000

word : List(U8), U32 -> List(U8)
word = |l, v| v.to_u64().append_le_bytes_to(l, 4) ?? []

section : List(U8), List(U8) -> List(U8)
section = |l, bytes| pad(l.concat(bytes))

pad : List(U8) -> List(U8)
pad = |l| if (l.len() % 4 == 0) l else pad(l.append(0))

write_answer : List(U8), Lane.Job, Lane.Out -> List(U8)
write_answer = |into, job, out| {
	key = Grid.key(job.cell)
	into
		|> word(answer_magic)
		|> word(version)
		|> word(key.to_u32_wrap())
		|> word(key.shr_zf_wrap(32).to_u32_wrap())
		|> word(out.data.len().to_u32_wrap())
		|> word(out.mesh.len().to_u32_wrap())
		|> word(out.solid.len().to_u32_wrap())
		|> word(1)
		|> word(job.seed.to_u32_wrap())
		|> word(job.seed.shr_zf_wrap(32).to_u32_wrap())
		|> section(out.data)
		|> section(out.mesh)
		|> section(out.solid)
}

# ------------------------------------------------------------ tests

cell : Grid.Cell
cell = { x: -3, y: 0, z: 9, level: 2 }

# Repeats the cell and the seed in the sections, and counts its calls in the scratch value.
echo : U64, Lane.Job, Lane.Out -> (U64, Lane.Out)
echo = |calls, job, { data, mesh, solid }| (
	calls + 1,
	{ data: data.append(job.cell.z.to_u32_wrap().to_u8_wrap()).append(job.seed.to_u8_wrap()), mesh: mesh.append(calls.to_u8_wrap()), solid: solid.append(1).append(2).append(3).append(4).append(5) },
)

answer_of : Lane(U64), Lane.Job -> (Lane(U64), List(U8))
answer_of = |lane, job| lane.step(Lane.write_job([], job))

parts : List(U8) -> Try(Lane.Sections, [BadAnswer])
parts = |bytes| Lane.sections(bytes.len(), 0, bytes, Lane.word_at)

cut : List(U8), Lane.Span -> List(U8)
cut = |bytes, s| bytes.sublist({ start: s.at, len: s.len.to_u64() })

expect Lane.read_job(Lane.write_job([1], { cell, seed: 0x1234_5678_9ABC_DEF0 })).map_ok(|j| (Grid.key(j.cell), j.seed)) == Ok((Grid.key(cell), 0x1234_5678_9ABC_DEF0))

expect Lane.read_job([1, 2]) == Err(BadJob) and Lane.new(0, echo).step([9]).1 == []

expect {
	(lane, first) = answer_of(Lane.new(7, echo), { cell, seed: 5 })
	(_, second) = answer_of(lane, { cell, seed: 6 })
	read = |bytes| match parts(bytes) {
		Ok(s) => (Grid.key(s.cell), cut(bytes, s.data), cut(bytes, s.mesh), cut(bytes, s.solid))
		Err(_) => (0, [], [], [])
	}
	first.len() == 40 + 4 + 4 + 8 and read(first) == (Grid.key(cell), [9, 5], [7], [1, 2, 3, 4, 5]) and read(second) == (Grid.key(cell), [9, 6], [8], [1, 2, 3, 4, 5])
}

# An answer carries the seed of its job.
expect {
	(_, bytes) = answer_of(Lane.new(0, echo), { cell, seed: 0x1_0000_0005 })
	seeded = |b| Lane.made_for(b, Lane.word_at) == Seed(0x1_0000_0005)
	seeded(bytes) and Lane.made_for(bytes.set(28, 0) ?? [], Lane.word_at) == Any
}

# A cut answer, a wrong magic and a length past the end are refused.
expect {
	(_, bytes) = answer_of(Lane.new(0, echo), { cell, seed: 5 })
	bad = |b| parts(b) == Err(BadAnswer)
	bad(bytes.take_first(39)) and bad(bytes.take_first(52)) and bad(bytes.set(0, 0) ?? []) and bad(bytes.set(16, 200) ?? [])
}
