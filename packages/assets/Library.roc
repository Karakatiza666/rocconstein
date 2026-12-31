## Which asset packs a game wants, which are loaded, and where each asset lies. The library is
## a plain value of the model. It allocates the ranges of fixed GPU buffers and sheet slots,
## and it describes each load as a `Job` that the engine adapter runs.
##
## A simulation step must not read a library, because load times differ between machines.
##
## A loader calls `next`, then `begin` with the job before any other change, then runs the job,
## then calls `finish`. Several loaders can run at once.
##
## A sheet whose layers have two sections loads its small mip levels first, and the pack is `Ready`
## with them. The loader then takes the large levels from `next_detail`, one set of maps in each
## `Detail`: `begin_detail`, the uploads, `finish_detail`. A sampler must not read a level below
## `NewSheet.first` before that.
##
## A loaded pack whose record changes stays loaded until the new one is complete. Both need room for
## that time. The new one loads with all its levels.
##
## The rows of the models of all packs lie behind each other in the order of the pack numbers,
## so the row of a model does not depend on the order of the loads.
import Handle
import Pack
import Room

Library :: {
	# The two lists that a frame reads for each instance.
	spans : List(Library.Span),
	models : List(Library.Model),
	# The rest changes only when packs load. It is the one item of a list, so that a turn of a game
	# does not copy its bytes into the new model, and a load changes it in place.
	rest : List(Library.Rest),
}.{

	## Every field of a library but `spans` and `models`.
	Rest : {
		config : Library.Config,
		room : Room,
		packs : List(Library.State),
		wants : List(Library.Want),
		sounds : List(Library.Sound),
		images : List(Library.Image),
		clips : List(Library.Clip),
		trash : Library.Freed,
		blurred : List(Library.Blurred),
		rev : U64,
		releases : U64,
		index_hash : U64,
		has_index : Bool,
	}

	## All fields of a library as one record.
	Full : {
		config : Library.Config,
		room : Room,
		packs : List(Library.State),
		spans : List(Library.Span),
		wants : List(Library.Want),
		models : List(Library.Model),
		sounds : List(Library.Sound),
		images : List(Library.Image),
		clips : List(Library.Clip),
		trash : Library.Freed,
		blurred : List(Library.Blurred),
		rev : U64,
		releases : U64,
		index_hash : U64,
		has_index : Bool,
	}

	## Capacities are elements of each `Pack.Pool`. `sheets` is the number of texture arrays
	## that can be loaded at once, and `sheet_bytes` the texture memory of all of them. `packs`
	## are the `Handle.Pack` constants of the app, which `indexed` checks against the index.
	Config : {
		vertices : U32,
		skinned : U32,
		indices : U32,
		materials : U32,
		joints : U32,
		keys : U32,
		sheets : U32,
		sheet_bytes : U64,
		variant : [Plain, Bc, Astc],
		packs : List(Handle.Pack),
	}

	Want : { owner : U32, pack : Handle.Pack, priority : U32 }

	## Where the rows of one pack lie. A count is 0 while the pack is not loaded, so a lookup
	## reads one span and then one row.
	Span : { model0 : U32, models : U32, sound0 : U32, sounds : U32, image0 : U32, images : U32, clip0 : U32, clips : U32 }

	## A range of the index buffer.
	IndexRange : { first : U32, count : U32 }

	## The row of one model. `l0` to `l3` are the levels of detail, the finest first. Level `i`
	## can be drawn when its error `e<i>` is smaller than a pixel. Do not draw a row that is not
	## `live`.
	Model : {
		radius : F32,
		extent : F32,
		lods : U32,
		e1 : F32,
		e2 : F32,
		e3 : F32,
		kind : U32,
		sheet : U32,
		base : I32,
		skinned : Bool,
		live : Bool,
		casts : Bool,
		material0 : U32,
		joint0 : U32,
		joints : U32,
		l0 : Library.IndexRange,
		l1 : Library.IndexRange,
		l2 : Library.IndexRange,
		l3 : Library.IndexRange,
	}

	## `clip` is the id of the sound in the host, and `ns` its length.
	Sound : { clip : U32, ns : U64 }

	## A rectangle of a layer of the texture array in slot `sheet`, which is `page_width` by
	## `page_height`.
	Image : { sheet : U32, layer : U32, x : U32, y : U32, width : U32, height : U32, page_width : U32, page_height : U32 }

	## The poses of a clip in the `Keys` buffer: `samples` times `joints` keys from `first_key`.
	## `extent` is the scale of the translations.
	Clip : { first_key : U32, samples : U32, joints : U32, keys_per_second : F32, extent : F32 }

	Status : [Absent, Loading, Ready, Failed(Str)]

	Progress : { done : U64, total : U64, failed : U32 }

	## A set of maps of the pack that the job `ticket` loaded, whose large levels have no texels
	## yet: `count` sheets from `index` on. `tries` counts the loads that failed.
	Blurred : { pack : U32, ticket : U64, index : U64, count : U64, tries : U32, state : [Idle, Loading, Failed] }

	## A range of the file `file` of the job.
	Slice : { file : U32, at : U64, len : U64, size : U64, codec : Pack.Codec }

	## `Buffer`: `offset` is in bytes. `Layer`: a `Picture` slice fills level 0 of the layer
	## and the host makes the other levels. Other slices hold the `levels` from level `first` on,
	## the largest first.
	Upload : [
		Buffer({ pool : Pack.Pool, offset : U64, from : Library.Slice }),
		Layer({ slot : U32, layer : U32, first : U32, levels : U32, from : Library.Slice }),
	]

	## A texture array that the loader creates for slot `slot`, with room for all `levels`. The job
	## fills the levels from `first` on.
	NewSheet : { slot : U32, width : U32, height : U32, layers : U32, levels : U32, first : U32, format : Pack.Format }

	## Host objects that nothing uses: clips and the textures of sheets. The loader destroys them.
	Freed : { clips : List(U32), textures : List(U64) }

	## What `begin` changes.
	Plan :: {
		room : Room,
		taken : Library.Taken,
		evict : List(U32),
		verdict : [Load, NoRoom(Str), Broken(Str)],
	}

	## One load. The loader destroys `free`, creates `sheets`, opens `files` (paths under the
	## assets of the app), does `uploads`, loads `sounds` as clips, gives `fonts` to the text
	## system under their names, and reads `keep` into lists. `finish` takes the clip ids in
	## the order of `sounds`, the lists in the order of `keep` and the textures in the order of
	## `sheets`. A job can be empty apart from `free`.
	Job : {
		ticket : U64,
		pack : U32,
		free : Library.Freed,
		sheets : List(Library.NewSheet),
		files : List(Str),
		uploads : List(Library.Upload),
		sounds : List({ from : Library.Slice, mode : Pack.Mode }),
		fonts : List({ name : Str, from : Library.Slice }),
		keep : List(Library.Slice),
		plan : Library.Plan,
	}

	Loaded : { clips : List(U32), data : List(List(U8)), textures : List(U64) }

	## The large levels of one set of maps of a loaded pack: a sheet, and the up to two linear
	## sheets behind it (`Models.sheet_kit` of `draw` puts them into one group). `sheets` are those
	## of the job that loaded the pack, with their textures. The uploads name the slots.
	Detail : {
		ticket : U64,
		pack : U32,
		index : U64,
		tries : U32,
		sheets : List({ sheet : Library.NewSheet, texture : U64 }),
		files : List(Str),
		uploads : List(Library.Upload),
	}

	## The state of one pack. `taken` is what it holds of the room.
	State : {
		entry : Pack.Entry,
		status : Library.Phase,
		priority : I64,
		released : U64,
		ticket : U64,
		taken : Library.Taken,
		clips : List(U32),
		data : List(List(U8)),
		textures : List(U64),
	}

	## A pack is loaded in `Ready`, and in two phases of `boink dev`: in `Waits` a newer record has to
	## load, and in `Loads` a job loads it. The boxes keep a `State` as small as the texts do, because
	## a change of the list of packs can copy it.
	Phase : [Absent, Loading, Dropping, Ready, Waits(Box(Pack.Entry)), Loads(Box(Library.Taking)), NoRoom(Str), Broken(Str)]

	## The job `ticket` loads `entry` into `taken`. When a newer record came, it is `then`.
	Taking : { entry : Pack.Entry, ticket : U64, taken : Library.Taken, then : [Same, Newer(Pack.Entry)] }

	## First element and count in each space of the room, and the texture bytes.
	Taken : { firsts : List(U32), counts : List(U32), bytes : U64 }

	## The number of built-in models of pack 0.
	builtin_models : U32
	builtin_models = 5

	defaults : Library.Config
	defaults = {
		vertices: 262144,
		skinned: 65536,
		indices: 1048576,
		materials: 4096,
		joints: 4096,
		keys: 262144,
		sheets: 32,
		sheet_bytes: 268435456,
		variant: Plain,
		packs: [],
	}

	new : Library.Config -> Library
	new = |config| {
		room = Room.new(
			[config.vertices, config.skinned, config.indices, config.materials, config.joints, config.keys, config.sheets],
			config.sheet_bytes,
		)
		close(
			{
				config,
				room,
				packs: [fresh(empty_entry)],
				spans: [builtin_span],
				wants: [],
				models: List.repeat(dead_model, Library.builtin_models.to_u64()),
				sounds: [],
				images: [],
				clips: [],
				trash: { clips: [], textures: [] },
				blurred: [],
				rev: 1,
				releases: 1,
				index_hash: 0,
				has_index: False,
			},
			[blank_rest],
		)
	}

	## Set the rows of the built-in models (ids 0 to 4) and reserve the first `vertices` and
	## `indices` of the buffers for their meshes. Call it before `indexed`. It crashes when the
	## capacities are smaller than the reservation.
	builtin : Library, { models : List(Library.Model), vertices : U32, indices : U32 } -> Library
	builtin = |whole, built| {
		(full, cell) = open(whole)
		{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index } = full
		room2 = match room.take([built.vertices, 0, built.indices, 0, 0, 0, 0], 0) {
			Ok((taken, _)) => taken
			Err(_) => {
				crash "assets: the capacities are smaller than the built-in models"
			}
		}
		var $models = models
		var $i = 0.U64
		for built_row in built.models.take_first(Library.builtin_models.to_u64()) {
			$models = $models.set($i, built_row) ?? $models
			$i = $i + 1
		}
		close({ config, room: room2, packs, spans, wants, models: $models, sounds, images, clips, trash, blurred, rev: rev + 1, releases, index_hash, has_index }, cell)
	}

	## A new library after `old`, for a load that starts again. The loaders of `old` can still run:
	## the new one takes nothing of their jobs, and destroys what they made.
	restart : Library, Library.Config -> Library
	restart = |old, config| {
		(full, cell) = open(Library.new(config))
		rev = rest_of(old).rev + 1
		close({ ..full, rev }, cell)
	}

	## Read the pack index. `Stale` when a pack of `config.packs` differs from the index, which
	## means that the app and the assets are from different bakes. A later call with a changed
	## index reloads the packs that changed. `Err` leaves the caller with its library.
	indexed : Library, List(U8) -> Try(Library, [Stale(Str), BadIndex(Str)])
	indexed = |lib, bytes| {
		index = match Pack.read_index(bytes) {
			Ok(read) => read
			Err(BadIndex(problem)) => return Err(BadIndex(problem))
		}
		for pack in rest_of(lib).config.packs {
			matches = pack.id >= 1 and match index.packs.get(pack.id.to_u64() - 1) {
				Ok(e) => e.ids == pack.ids
				Err(_) => False
			}
			if !matches {
				return Err(Stale("pack ${pack.id.to_str()} of the app is not in the index"))
			}
		}
		if index.packs.len() + 1 < rest_of(lib).packs.len() {
			return Err(Stale("the index has fewer packs than before"))
		}
		(full, cell) = open(lib)
		Ok(close(settle(adopt(full, index, fnv64(bytes))), cell))
	}

	is_indexed : Library -> Bool
	is_indexed = |l| rest_of(l).has_index

	## A number of the index bytes, 0 before `indexed`. Peers of a lockstep game compare it.
	hash : Library -> U64
	hash = |l| rest_of(l).index_hash

	## Load `pack` and the packs that it needs. `owner` is a number that the game chooses, such
	## as a level. A repeated call changes only the priority. Higher priorities load first.
	want : Library, Library.Want -> Library
	want = |lib, added| {
		same = |w| w.owner == added.owner and w.pack.id == added.pack.id
		if rest_of(lib).wants.any(|w| same(w) and w.priority == added.priority) {
			return lib
		}
		(full, cell) = open(lib)
		{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index } = full
		wants2 = wants.drop_if(same).append(added)
		close(settle({ config, room, packs, spans, wants: wants2, models, sounds, images, clips, trash, blurred, rev: rev + 1, releases, index_hash, has_index }), cell)
	}

	## Remove all wants of `owner`. A pack that no owner wants stays loaded until another pack
	## needs its room. The pack that lost its last owner first is evicted first.
	release : Library, U32 -> Library
	release = |lib, owner| {
		if !rest_of(lib).wants.any(|w| w.owner == owner) {
			return lib
		}
		(full, cell) = open(lib)
		{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index } = full
		wants2 = wants.drop_if(|w| w.owner == owner)
		close(settle(retry_no_room({ config, room, packs, spans, wants: wants2, models, sounds, images, clips, trash, blurred, rev: rev + 1, releases, index_hash, has_index })), cell)
	}

	## `Absent` for a pack that the index does not have.
	state : Library, Handle.Pack -> Library.Status
	state = |l, pack|
		match rest_of(l).packs.get(pack.id.to_u64()) {
			Ok(s) => match s.status {
				Absent => Absent
				Loading => Loading
				Dropping => Loading
				Ready | Waits(_) | Loads(_) => Ready
				NoRoom(why) => Failed(why)
				Broken(why) => Failed(why)
			}
			Err(_) => Absent
		}

	## Bytes of the files of the packs that `owner` wants, with the packs that they need.
	## `failed` counts the packs that cannot load, unknown ones included.
	progress : Library, U32 -> Library.Progress
	progress = |l, owner| {
		tally = tally_of(l, owner)
		{ done: tally.done, total: tally.total, failed: tally.failed }
	}

	## Whether all packs that `owner` wants are loaded.
	ready : Library, U32 -> Bool
	ready = |l, owner| tally_of(l, owner).waiting == 0

	## The row of a model handle. Row 0, a box, stands for a model that is not loaded.
	row_of : Library, U32 -> U32
	row_of = |l, id| match l.spans.get(id.shr_zf_wrap(16).to_u64()) {
		Ok(span) => {
			at = id.bitwise_and(0xFFFF)
			if (at < span.models) span.model0 + at else 0
		}
		Err(_) => 0
	}

	## The pack of the model `id`, when the library knows the pack and nothing asks for it: a mistake
	## of the game, which draws the model. A pack that a wanted one needs comes with it.
	unwanted : Library, U32 -> Try(Str, [Wanted])
	unwanted = |l, id| {
		number = id.shr_zf_wrap(16).to_u64()
		match rest_of(l).packs.get(number) {
			Ok({ entry, status: Absent, priority, .. }) if number > 0 and priority < 0 => Ok(entry.name)
			_ => Err(Wanted)
		}
	}

	## All rows, built-in ones first. The number of rows changes only when `indexed` runs.
	models_of : Library -> List(Library.Model)
	models_of = |l| l.models

	sound : Library, Handle.Sound -> Try(Library.Sound, [Absent])
	sound = |l, h| match l.spans.get(h.id.shr_zf_wrap(16).to_u64()) {
		Ok(span) => {
			at = h.id.bitwise_and(0xFFFF)
			if at >= span.sounds {
				return Err(Absent)
			}
			match rest_of(l).sounds.get((span.sound0 + at).to_u64()) {
				Ok(found) => if (found.clip == 0) Err(Absent) else Ok(found)
				Err(_) => Err(Absent)
			}
		}
		Err(_) => Err(Absent)
	}

	## The sphere of a model around `centre`. Known as soon as the index is, before the pack is.
	bounds : Library, Handle.Model -> Try({ centre : { x : F32, y : F32, z : F32 }, radius : F32 }, [Absent])
	bounds = |l, h| match rest_of(l).packs.get(h.id.shr_zf_wrap(16).to_u64()) {
		Ok(s) => match s.entry.models.get(h.id.bitwise_and(0xFFFF).to_u64()) {
			Ok(m) => Ok({ centre: { x: m.cx, y: m.cy, z: m.cz }, radius: m.radius })
			Err(_) => Err(Absent)
		}
		Err(_) => Err(Absent)
	}

	image : Library, Handle.Image -> Try(Library.Image, [Absent])
	image = |l, h| match l.spans.get(h.id.shr_zf_wrap(16).to_u64()) {
		Ok(span) => {
			at = h.id.bitwise_and(0xFFFF)
			if at >= span.images {
				return Err(Absent)
			}
			match rest_of(l).images.get((span.image0 + at).to_u64()) {
				Ok(found) => Ok(found)
				Err(_) => Err(Absent)
			}
		}
		Err(_) => Err(Absent)
	}

	## The name under which the loader gave the font to the text system.
	font : Library, Handle.Font -> Try(Str, [Absent])
	font = |l, h| {
		s = ready_pack(l, h.id)?
		if (h.id.bitwise_and(0xFFFF).to_u64() < s.entry.fonts.len()) Ok(font_name(h.id)) else Err(Absent)
	}

	clip : Library, Handle.Clip -> Try(Library.Clip, [Absent])
	clip = |l, h| match l.spans.get(h.id.shr_zf_wrap(16).to_u64()) {
		Ok(span) => {
			at = h.id.bitwise_and(0xFFFF)
			if at >= span.clips {
				return Err(Absent)
			}
			match rest_of(l).clips.get((span.clip0 + at).to_u64()) {
				Ok(found) => Ok(found)
				Err(_) => Err(Absent)
			}
		}
		Err(_) => Err(Absent)
	}

	## The joint of a socket, and its place in the space of the model in its rest pose.
	socket : Library, Handle.Socket -> Try(Pack.Socket, [Absent])
	socket = |l, h| {
		s = ready_pack(l, h.model)?
		match s.entry.models.get(h.model.bitwise_and(0xFFFF).to_u64()) {
			Ok(m) => m.sockets.get(h.index.to_u64()).map_err(|_| Absent)
			Err(_) => Err(Absent)
		}
	}

	## Bytes of a loaded pack, such as a level or a collision mesh.
	data : Library, Handle.Data -> Try(List(U8), [NotReady])
	data = |l, h|
		match ready_pack(l, h.id) {
			Ok(s) => match s.data.get(h.id.bitwise_and(0xFFFF).to_u64()) {
				Ok(bytes) => Ok(bytes)
				Err(_) => Err(NotReady)
			}
			Err(_) => Err(NotReady)
		}

	## The next job: the wanted pack of the highest priority, or only objects to destroy.
	## `Nothing` costs no allocation, so a task can wait for a job with a read of the model.
	next : Library -> Try(Library.Job, [Nothing])
	next = |l| {
		var $best = 0.U64
		var $priority = -1.I64
		var $i = 1.U64
		while $i < rest_of(l).packs.len() {
			match rest_of(l).packs.get($i) {
				Ok(s) => if s.priority > $priority and wants_load(s) {
					$best = $i
					$priority = s.priority
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		if $best > 0 {
			job_for(l, $best.to_u32_wrap())
		} else {
			free_only(l)
		}
	}

	## Take the room of the job. A job from an older state of the library changes nothing.
	begin : Library, Library.Job -> Library
	begin = |lib, job| {
		if job.ticket != rest_of(lib).rev {
			return lib
		}
		(full, cell) = open(lib)
		var $lib = full
		for number in job.plan.evict {
			$lib = unload($lib, number)
		}
		{ config, room: _, packs, spans, wants, models, sounds, images, clips, trash: _, blurred, rev, releases, index_hash, has_index } = $lib
		number = job.pack.to_u64()
		packs2 = match packs.get(number) {
			Ok(s) => if job.pack == 0 {
				packs
			} else if is_loaded(s) {
				status = match (job.plan.verdict, s.status) {
					(Load, Waits(entry)) => Loads(Box.box({ entry: Box.unbox(entry), ticket: job.ticket, taken: job.plan.taken, then: Same }))
					_ => Ready
				}
				packs.set(number, { ..s, status }) ?? packs
			} else {
				(status, taken) = match job.plan.verdict {
					Load => (Loading, job.plan.taken)
					NoRoom(why) => (NoRoom(why), nothing_taken)
					Broken(why) => (Broken(why), nothing_taken)
				}
				packs.set(number, { ..s, status, taken, ticket: job.ticket }) ?? packs
			}
			Err(_) => packs
		}
		close({ config, room: job.plan.room, packs: packs2, spans, wants, models, sounds, images, clips, trash: { clips: [], textures: [] }, blurred, rev: rev + 1, releases, index_hash, has_index }, cell)
	}

	## The end of a job. `Err` marks the pack `Failed` with the text, until no owner wants it.
	finish : Library, Library.Job, Try(Library.Loaded, Str) -> Library
	finish = |lib, job, result| {
		number = job.pack.to_u64()
		current = match rest_of(lib).packs.get(number) {
			Ok(s) => if (job.pack > 0 and is_loaded_by(s, job.ticket)) Ok(s) else Err(Gone)
			Err(_) => Err(Gone)
		}
		s = match current {
			Ok(found) => found
			Err(Gone) => return match result {
				Ok(loaded) => {
					(full, cell) = open(lib)
					close(discard(full, loaded.clips, loaded.textures), cell)
				}
				Err(_) => lib
			}
		}
		outcome = match result {
			Ok(loaded) => if loaded.clips.len() == job.sounds.len() and loaded.data.len() == job.keep.len() and loaded.textures.len() == job.sheets.len() {
				Ok(loaded)
			} else {
				Err({ why: "the load gave a wrong number of results", clips: loaded.clips, textures: loaded.textures })
			}
			Err(why) => Err({ why, clips: [], textures: [] })
		}
		if is_dropping(s) {
			(clips, textures) = match outcome {
				Ok(loaded) => (loaded.clips, loaded.textures)
				Err(failed) => (failed.clips, failed.textures)
			}
			(full, cell) = open(lib)
			return close(settle(retry_no_room(discard(unload(full, job.pack), clips, textures))), cell)
		}
		(full, cell) = open(lib)
		match s.status {
			Loads(taking) => return close(settle(retry_no_room(exchange(full, job.pack, s, Box.unbox(taking), outcome))), cell)
			_ => {}
		}
		match outcome {
			Ok(loaded) => {
				{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index } = full
				packs2 = packs.set(number, { ..s, status: Ready, clips: loaded.clips, data: loaded.data, textures: loaded.textures }) ?? packs
				blurred2 = blurred_sets(job, 0, blurred)
				close(place({ config, room, packs: packs2, spans, wants, models, sounds, images, clips, trash, blurred: blurred2, rev: rev + 1, releases, index_hash, has_index }, job.pack), cell)
			}
			Err(failed) => {
				emptied = discard(unload(full, job.pack), failed.clips, failed.textures)
				{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index } = emptied
				broken = match packs.get(number) {
					Ok(empty) => packs.set(number, { ..empty, status: Broken(failed.why) }) ?? packs
					Err(_) => packs
				}
				close(retry_no_room({ config, room, packs: broken, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }), cell)
			}
		}
	}

	## The large levels to load next, of the wanted pack with the highest priority. `Nothing` while
	## `at_once` sets load. It costs no allocation then, as `next`.
	next_detail : Library, U64 -> Try(Library.Detail, [Nothing])
	next_detail = |l, at_once| {
		rest = rest_of(l)
		var $best = Err(Nothing)
		var $priority = -1.I64
		var $loading = 0.U64
		var $i = 0.U64
		while $i < rest.blurred.len() {
			match rest.blurred.get($i) {
				Ok(b) => {
					priority = rest.packs.get(b.pack.to_u64()).map_ok(|s| s.priority) ?? -1
					if b.state == Loading {
						$loading = $loading + 1
					} else if b.state == Idle and priority > $priority {
						$best = Ok(b)
						$priority = priority
					}
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		if ($loading >= at_once) Err(Nothing) else detail_of(l, $best?)
	}

	## Note that a loader has taken `job`.
	begin_detail : Library, Library.Detail -> Library
	begin_detail = |lib, job| change_blurred(lib, job, Begun)

	## Whether pack `number` is loaded by the job with this ticket. A loader asks it in the write that
	## shows textures of the job, because another job can have destroyed them.
	holds : Library, U32, U64 -> Bool
	holds = |l, number, ticket| match rest_of(l).packs.get(number.to_u64()) {
		Ok(s) => is_loaded(s) and s.ticket == ticket
		Err(_) => False
	}

	## The end of `job`. After `Failed` the pack keeps its small levels, and `next_detail` does not
	## give the set again before `retry_detail`.
	finish_detail : Library, Library.Detail, [Loaded, Failed] -> Library
	finish_detail = |lib, job, end|
		match end {
			Loaded => change_blurred(lib, job, Loaded)
			Failed => change_blurred(lib, job, Failed)
		}

	retry_detail : Library, Library.Detail -> Library
	retry_detail = |lib, job| change_blurred(lib, job, Again)

	## Whether each loaded pack that an owner wants has all levels of its textures.
	sharp : Library -> Bool
	sharp = |l| {
		rest = rest_of(l)
		!rest.blurred.any(|b| rest.packs.get(b.pack.to_u64()).map_ok(|s| s.priority >= 0) ?? False)
	}
}

# A pack that a job must load: it has nothing, or its record is an old one.
wants_load : Library.State -> Bool
wants_load = |s|
	match s.status {
		Absent | Waits(_) => True
		_ => False
	}

# A pack whose models the game can draw.
is_loaded : Library.State -> Bool
is_loaded = |s|
	match s.status {
		Ready | Waits(_) | Loads(_) => True
		_ => False
	}

is_dropping : Library.State -> Bool
is_dropping = |s|
	match s.status {
		Dropping => True
		_ => False
	}

# A pack that a job loads for the first time, or whose load ends in the trash.
is_loading : Library.State -> Bool
is_loading = |s|
	match s.status {
		Loading | Dropping => True
		_ => False
	}

is_loaded_by : Library.State, U64 -> Bool
is_loaded_by = |s, ticket|
	match s.status {
		Loading | Dropping => s.ticket == ticket
		Loads(job) => Box.unbox(job).ticket == ticket
		_ => False
	}

# The end of the job that loads a new record of the loaded pack `number`, which `s` is. After an error
# the old one stays.
exchange : Library.Full, U32, Library.State, Library.Taking, Try(Library.Loaded, { why : Str, clips : List(U32), textures : List(U64) }) -> Library.Full
exchange = |full, number, s, { entry, ticket, taken, then }, outcome| {
	{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index } = full
	(status, is_newest) = match then {
		Newer(newest) => (Waits(Box.box(newest)), False)
		Same => (Ready, True)
	}
	with = |state, room2, clips2, textures| {
		packs2 = packs.set(number.to_u64(), state) ?? packs
		trash2 = { clips: joined(trash.clips, clips2), textures: joined(trash.textures, textures) }
		{ config, room: room2, packs: packs2, spans, wants, models, sounds, images, clips, trash: trash2, blurred, rev: rev + 1, releases, index_hash, has_index }
	}
	match outcome {
		Ok(loaded) if is_newest => {
			state = { ..s, entry, ticket, taken, clips: loaded.clips, data: loaded.data, textures: loaded.textures, status }
			after = with(state, room.give(s.taken.firsts, s.taken.counts, s.taken.bytes), s.clips, s.textures)
			place({ ..after, blurred: after.blurred.drop_if(|b| b.pack == number) }, number)
		}
		Ok(loaded) => with({ ..s, status }, room.give(taken.firsts, taken.counts, taken.bytes), loaded.clips, loaded.textures)
		Err(failed) => with({ ..s, status }, room.give(taken.firsts, taken.counts, taken.bytes), failed.clips, failed.textures)
	}
}

is_srgb : Pack.Format -> Bool
is_srgb = |f|
	match f {
		Rgba8Srgb | Bc7Srgb | Astc4x4Srgb => True
		_ => False
	}

# The sets of maps from sheet `i` on that `job` fills in part, behind `found`.
blurred_sets : Library.Job, U64, List(Library.Blurred) -> List(Library.Blurred)
blurred_sets = |job, i, found|
	if i >= job.sheets.len() {
		found
	} else {
		count = 1 + count_maps(job.sheets, i + 1, 2)
		is_blurred = job.sheets.sublist({ start: i, len: count }).any(|sheet| sheet.first > 0)
		blurred_sets(job, i + count, if (is_blurred) found.append({ pack: job.pack, ticket: job.ticket, index: i, count, tries: 0, state: Idle }) else found)
	}

# How many linear sheets there are from `i` on, at most `most`: the maps of the sheet before `i`.
count_maps : List(Library.NewSheet), U64, U64 -> U64
count_maps = |sheets, i, most|
	match sheets.get(i) {
		Ok(sheet) => if (most > 0 and !is_srgb(sheet.format)) 1 + count_maps(sheets, i + 1, most - 1) else 0
		Err(_) => 0
	}

detail_of : Library, Library.Blurred -> Try(Library.Detail, [Nothing])
detail_of = |l, b| {
	s = rest_of(l).packs.get(b.pack.to_u64()).map_err(|_| Nothing)?
	all = choose_variants(s.entry.sheets, rest_of(l).config.variant).map_err(|_| Nothing)?
	var $files = []
	var $uploads = []
	var $sheets = []
	var $i = b.index
	for chosen in all.sublist({ start: b.index, len: b.count }) {
		sheet = new_sheet(chosen, nth(s.taken.firsts, sheet_space) + $i.to_u32_wrap())
		texture = s.textures.get($i).map_err(|_| Nothing)?
		$sheets = $sheets.append({ sheet, texture })
		if sheet.first > 0 {
			(files, uploads) = layer_uploads($files, $uploads, s.entry.files, chosen, sheet.slot, Whole)
			$files = files
			$uploads = uploads
		}
		$i = $i + 1
	}
	Ok({ ticket: s.ticket, pack: b.pack, index: b.index, tries: b.tries, sheets: $sheets, files: $files, uploads: $uploads })
}

# Change the set of `job`, or drop it after `Loaded`. A pack that has gone has no sets. The change is
# data, because the compiler makes a copy of this function for each closure.
change_blurred : Library, Library.Detail, [Begun, Loaded, Failed, Again] -> Library
change_blurred = |lib, job, news| {
	is_of_job = |b| b.ticket == job.ticket and b.index == job.index
	(full, cell) = open(lib)
	{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index } = full
	changed = match news {
		Loaded => blurred.drop_if(is_of_job)
		Begun => blurred.map(|b| if (is_of_job(b)) { ..b, state: Loading } else b)
		Failed => blurred.map(|b| if (is_of_job(b)) { ..b, tries: b.tries + 1, state: Failed } else b)
		Again => blurred.map(|b| if (is_of_job(b)) { ..b, state: Idle } else b)
	}
	close({ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred: changed, rev, releases, index_hash, has_index }, cell)
}

# `a` and then `b`. It makes no list when one is empty.
joined : List(a), List(a) -> List(a)
joined = |a, b| if (a.is_empty()) b else a.concat(b)

# The space of the sheet slots, behind the spaces of the pools.
sheet_space : U64
sheet_space = 6

dead_model : Library.Model
dead_model = {
	radius: 0,
	extent: 0,
	lods: 0,
	e1: 0,
	e2: 0,
	e3: 0,
	kind: 0,
	sheet: Pack.no_sheet,
	base: 0,
	skinned: False,
	live: False,
	casts: False,
	material0: 0,
	joint0: 0,
	joints: 0,
	l0: { first: 0, count: 0 },
	l1: { first: 0, count: 0 },
	l2: { first: 0, count: 0 },
	l3: { first: 0, count: 0 },
}

builtin_span : Library.Span
builtin_span = { model0: 0, models: Library.builtin_models, sound0: 0, sounds: 0, image0: 0, images: 0, clip0: 0, clips: 0 }

empty_entry : Pack.Entry
empty_entry = { name: "", ids: 0, needs: [], files: [], blocks: [], sheets: [], models: [], images: [], sounds: [], fonts: [], clips: [], data: [] }

nothing_taken : Library.Taken
nothing_taken = { firsts: [], counts: [], bytes: 0 }

# The item that the list holds while `open` has the record out. Its lists are empty, so that it
# takes no memory.
blank_rest : Library.Rest
blank_rest = {
	config: { vertices: 0, skinned: 0, indices: 0, materials: 0, joints: 0, keys: 0, sheets: 0, sheet_bytes: 0, variant: Plain, packs: [] },
	room: Room.new([], 0),
	packs: [],
	wants: [],
	sounds: [],
	images: [],
	clips: [],
	trash: { clips: [], textures: [] },
	blurred: [],
	rev: 0,
	releases: 0,
	index_hash: 0,
	has_index: False,
}

# Take the record out of the library, so that the steps of a load change its lists in place.
# `close` puts it back into the same list.
open : Library -> (Library.Full, List(Library.Rest))
open = |{ spans, models, rest }| {
	taken = match List.replace(rest, 0, blank_rest) {
		Ok(replaced) => replaced
		Err(OutOfBounds) => {
			crash "a library has one item of rest"
		}
	}
	{ config, room, packs, wants, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index } = taken.prev
	({ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }, taken.list)
}

close : Library.Full, List(Library.Rest) -> Library
close = |{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }, cell| {
	spans,
	models,
	rest: cell.set(0, { config, room, packs, wants, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }) ?? [],
}

# A copy of the record, to read. It makes no allocation.
rest_of : Library -> Library.Rest
rest_of = |l| l.rest.get(0) ?? blank_rest

fresh : Pack.Entry -> Library.State
fresh = |entry| { entry, status: Absent, priority: -1, released: 0, ticket: 0, taken: nothing_taken, clips: [], data: [], textures: [] }

nth : List(U32), U64 -> U32
nth = |list, i| list.get(i) ?? 0

font_name : U32 -> Str
font_name = |id| "asset-font-${id.to_str()}"

fnv64 : List(U8) -> U64
fnv64 = |bytes| bytes.fold(0xCBF2_9CE4_8422_2325, |h, b| h.bitwise_xor(b.to_u64()).times_wrap(0x0000_0100_0000_01B3))

ready_pack : Library, U32 -> Try(Library.State, [Absent])
ready_pack = |l, id| match rest_of(l).packs.get(id.shr_zf_wrap(16).to_u64()) {
	Ok(s) => if (is_loaded(s)) Ok(s) else Err(Absent)
	Err(_) => Err(Absent)
}

# Add to the trash the clips and textures of a load that the library does not keep.
discard : Library.Full, List(U32), List(U64) -> Library.Full
discard = |{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }, dropped, textures| {
	trash2 = { clips: joined(trash.clips, dropped), textures: joined(trash.textures, textures) }
	{ config, room, packs, spans, wants, models, sounds, images, clips, trash: trash2, blurred, rev: rev + 1, releases, index_hash, has_index }
}

# Give back the room of pack `number`, put its host objects into the trash, and make its rows
# dead.
unload : Library.Full, U32 -> Library.Full
unload = |lib, number| {
	{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index } = lib
	s = match packs.get(number.to_u64()) {
		Ok(found) => found
		Err(_) => return { config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }
	}
	room2 = room.give(s.taken.firsts, s.taken.counts, s.taken.bytes)
	trash2 = { clips: joined(trash.clips, s.clips), textures: joined(trash.textures, s.textures) }
	entry = match s.status {
		Waits(newer) => Box.unbox(newer)
		_ => s.entry
	}
	emptied = { ..s, entry, status: Absent, taken: nothing_taken, clips: [], data: [], textures: [] }
	packs2 = packs.set(number.to_u64(), emptied) ?? packs
	place({ config, room: room2, packs: packs2, spans, wants, models, sounds, images, clips, trash: trash2, blurred: blurred.drop_if(|b| b.pack == number), rev: rev + 1, releases, index_hash, has_index }, number)
}

# Write the span and the rows of pack `number` from its state.
place : Library.Full, U32 -> Library.Full
place = |{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }, number| {
	var $spans = spans
	var $models = models
	var $sounds = sounds
	var $images = images
	var $clips = clips
	# Two matches and not one on a pair: a pair that holds `s` makes nightly-2026-12-28 copy the
	# lists that the branch writes.
	match packs.get(number.to_u64()) {
		Ok(s) => match spans.get(number.to_u64()) {
			Ok(span) => {
				is_ready = is_loaded(s)
				shown = |list_len| if (is_ready) list_len.to_u32_wrap() else 0
				$spans = $spans.set(number.to_u64(), { ..span, models: shown(s.entry.models.len()), sounds: shown(s.entry.sounds.len()), images: shown(s.entry.images.len()), clips: shown(s.entry.clips.len()) }) ?? $spans
				$models = place_models($models, span.model0.to_u64(), s, 0)
				$sounds = place_sounds($sounds, span.sound0.to_u64(), s, 0)
				# The rows of images and clips are read only through a span that counts them.
				if is_ready {
					$images = place_images($images, span.image0.to_u64(), s, 0)
					$clips = place_clips($clips, span.clip0.to_u64(), s, 0)
				}
			}
			Err(_) => {}
		}
		Err(_) => {}
	}
	{ config, room, packs, spans: $spans, wants, models: $models, sounds: $sounds, images: $images, clips: $clips, trash, blurred, rev, releases, index_hash, has_index }
}

# The loops over rows are recursions, because a `for` loop that carries a list copies it once
# (nightly-2026-12-16).
place_models : List(Library.Model), U64, Library.State, U64 -> List(Library.Model)
place_models = |rows, first, s, i|
	match s.entry.models.get(i) {
		Ok(m) => place_models(rows.set(first + i, if (is_loaded(s)) model_row(m, s.taken.firsts) else dead_model) ?? [], first, s, i + 1)
		Err(_) => rows
	}

place_sounds : List(Library.Sound), U64, Library.State, U64 -> List(Library.Sound)
place_sounds = |rows, first, s, i|
	match s.entry.sounds.get(i) {
		Ok(found) => {
			clip = if (is_loaded(s)) s.clips.get(i) ?? 0 else 0
			place_sounds(rows.set(first + i, { clip, ns: found.ns }) ?? [], first, s, i + 1)
		}
		Err(_) => rows
	}

place_images : List(Library.Image), U64, Library.State, U64 -> List(Library.Image)
place_images = |rows, first, s, i|
	match s.entry.images.get(i) {
		Ok(image) => place_images(rows.set(first + i, image_row(image, s.entry.sheets, s.taken.firsts)) ?? [], first, s, i + 1)
		Err(_) => rows
	}

place_clips : List(Library.Clip), U64, Library.State, U64 -> List(Library.Clip)
place_clips = |rows, first, s, i|
	match s.entry.clips.get(i) {
		Ok(c) => {
			first_key = nth(s.taken.firsts, Pack.pool_number(Keys).to_u64()) + c.first_key
			place_clips(rows.set(first + i, { first_key, samples: c.samples, joints: c.joints, keys_per_second: c.keys_per_second, extent: c.extent }) ?? [], first, s, i + 1)
		}
		Err(_) => rows
	}

image_row : Pack.Image, List(Pack.Sheet), List(U32) -> Library.Image
image_row = |i, sheets, firsts| {
	(page_width, page_height) = match sheets.get(i.sheet.to_u64()) {
		Ok(sheet) => (sheet.width, sheet.height)
		Err(_) => (0, 0)
	}
	{ sheet: nth(firsts, sheet_space) + i.sheet, layer: i.layer, x: i.x, y: i.y, width: i.width, height: i.height, page_width, page_height }
}

model_row : Pack.Model, List(U32) -> Library.Model
model_row = |m, firsts| {
	first_of = |pool| nth(firsts, Pack.pool_number(pool).to_u64())
	index0 = first_of(Indices)
	range = |i| match m.lods.get(i) {
		Ok(l) => { first: index0 + l.first_index, count: l.index_count }
		Err(_) => { first: 0, count: 0 }
	}
	error = |i| match m.lods.get(i) {
		Ok(l) => l.error
		Err(_) => 0
	}
	vertex0 = first_of(if (m.skinned) Skinned else Vertices)
	{
		radius: m.radius,
		extent: m.extent,
		lods: m.lods.len().to_u32_wrap(),
		e1: error(1),
		e2: error(2),
		e3: error(3),
		kind: m.kind,
		sheet: if (m.sheet == Pack.no_sheet) Pack.no_sheet else nth(firsts, sheet_space) + m.sheet,
		base: (vertex0 + m.first_vertex).to_i32_wrap(),
		skinned: m.skinned,
		live: True,
		casts: m.casts,
		material0: first_of(Materials) + m.first_material,
		joint0: first_of(Joints) + m.first_joint,
		joints: m.joints,
		l0: range(0),
		l1: range(1),
		l2: range(2),
		l3: range(3),
	}
}

# Take over a new index. A pack whose record did not change keeps its state. A changed pack stays
# loaded until the new one is there, when both have the same rows. Else it gives back its room. A
# changed pack that is loading keeps the room until its `finish`, because the loader still writes
# there.
adopt : Library.Full, Pack.Index, U64 -> Library.Full
adopt = |lib, index, new_hash| {
	var $lib = lib
	var $number = 1.U32
	for entry in index.packs {
		match $lib.packs.get($number.to_u64()) {
			Ok(old) => {
				is_changed = Pack.entry_bytes(old.entry) != Pack.entry_bytes(entry)
				if is_loading(old) {
					if is_changed {
						$lib = set_state($lib, $number, { ..old, entry, status: Dropping })
					}
				} else if is_loaded(old) and has_same_rows(old.entry, entry) {
					$lib = set_state($lib, $number, { ..old, status: next_of(old.status, entry, is_changed) })
				} else if is_changed {
					$lib = unload($lib, $number)
					emptied = { ..fresh(entry), priority: old.priority, released: old.released }
					# The job of an older record still writes into its room.
					state = match old.status {
						Loads(taking) => {
							{ ticket, taken, .. } = Box.unbox(taking)
							{ ..emptied, status: Dropping, ticket, taken }
						}
						_ => emptied
					}
					$lib = set_state($lib, $number, state)
				}
			}
			Err(_) => {}
		}
		$number = $number + 1
	}
	{ config, room, packs, spans: _, wants, models, sounds: _, images: _, clips: _, trash, blurred, rev, releases, index_hash: _, has_index: _ } = $lib
	var $packs = packs
	for entry in index.packs.drop_first(packs.len() - 1) {
		$packs = $packs.append(fresh(entry))
	}
	# The rows of all packs are laid out again, because the counts of a pack can change.
	var $spans = [builtin_span]
	var $models = models.take_first(Library.builtin_models.to_u64())
	var $sounds = []
	var $images = []
	var $clips = []
	var $i = 1.U64
	while $i < $packs.len() {
		match $packs.get($i) {
			Ok(s) => {
				$spans = $spans.append({ model0: $models.len().to_u32_wrap(), models: 0, sound0: $sounds.len().to_u32_wrap(), sounds: 0, image0: $images.len().to_u32_wrap(), images: 0, clip0: $clips.len().to_u32_wrap(), clips: 0 })
				$models = $models.concat(List.repeat(dead_model, s.entry.models.len()))
				$sounds = $sounds.concat(List.repeat({ clip: 0, ns: 0 }, s.entry.sounds.len()))
				$images = $images.concat(List.repeat({ sheet: 0, layer: 0, x: 0, y: 0, width: 0, height: 0, page_width: 0, page_height: 0 }, s.entry.images.len()))
				$clips = $clips.concat(List.repeat({ first_key: 0, samples: 0, joints: 0, keys_per_second: 0, extent: 0 }, s.entry.clips.len()))
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	var $done = { config, room, packs: $packs, spans: $spans, wants, models: $models, sounds: $sounds, images: $images, clips: $clips, trash, blurred, rev: rev + 1, releases, index_hash: new_hash, has_index: True }
	var $n = 1.U32
	while $n.to_u64() < $packs.len() {
		$done = place($done, $n)
		$n = $n + 1
	}
	$done
}

# The phase of a loaded pack, when `entry` is its record in the newest index.
next_of : Library.Phase, Pack.Entry, Bool -> Library.Phase
next_of = |phase, entry, is_changed|
	match phase {
		Loads(taking) => {
			job = Box.unbox(taking)
			Loads(Box.box({ ..job, then: if (Pack.entry_bytes(job.entry) == Pack.entry_bytes(entry)) Same else Newer(entry) }))
		}
		_ => if (is_changed) Waits(Box.box(entry)) else Ready
	}

# Whether each row of one pack has its place in the other one.
has_same_rows : Pack.Entry, Pack.Entry -> Bool
has_same_rows = |a, b| {
	counts = |e| (e.ids, [e.models.len(), e.sounds.len(), e.images.len(), e.clips.len()])
	counts(a) == counts(b)
}

set_state : Library.Full, U32, Library.State -> Library.Full
set_state = |{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }, number, s| {
	packs2 = packs.set(number.to_u64(), s) ?? packs
	{ config, room, packs: packs2, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }
}

# Raise the priority of pack `number` and of the packs that it needs to `priority`.
visit : List(I64), List(Library.State), U64, I64 -> List(I64)
visit = |priorities, packs, number, priority|
	match priorities.get(number) {
		Ok(old) => match packs.get(number) {
			Ok(s) => if number == 0 or old >= priority {
				priorities
			} else {
				var $out = priorities.set(number, priority) ?? priorities
				for need in s.entry.needs {
					$out = visit($out, packs, need.to_u64(), priority)
				}
				$out
			}
			Err(_) => priorities
		}
		Err(_) => priorities
	}

# Set the priority of each pack from the wants, and note the packs that lost their last owner.
settle : Library.Full -> Library.Full
settle = |{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }| {
	var $priorities = List.repeat(-1.I64, packs.len())
	for w in wants {
		$priorities = visit($priorities, packs, w.pack.id.to_u64(), w.priority.to_i64())
	}
	var $packs = packs
	var $releases = releases
	var $i = 1.U64
	while $i < $packs.len() {
		match $packs.get($i) {
			Ok(s) => {
				priority = $priorities.get($i) ?? -1
				if priority != s.priority {
					lost = s.priority >= 0 and priority < 0
					status = match s.status {
						Broken(why) => if (lost) Absent else Broken(why)
						other => other
					}
					released = if (lost) $releases else s.released
					$releases = if (lost) $releases + 1 else $releases
					$packs = $packs.set($i, { ..s, priority, released, status }) ?? $packs
				}
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	{ config, room, packs: $packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases: $releases, index_hash, has_index }
}

# Room became free, or the wants changed: try again the packs that did not fit.
retry_no_room : Library.Full -> Library.Full
retry_no_room = |{ config, room, packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }| {
	var $packs = packs
	var $i = 1.U64
	while $i < $packs.len() {
		match $packs.get($i) {
			Ok(s) => match s.status {
				NoRoom(_) => {
					$packs = $packs.set($i, { ..s, status: Absent }) ?? $packs
				}
				_ => {}
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	{ config, room, packs: $packs, spans, wants, models, sounds, images, clips, trash, blurred, rev, releases, index_hash, has_index }
}

Tally : { done : U64, total : U64, failed : U32, waiting : U32 }

tally_of : Library, U32 -> Tally
tally_of = |l, owner| {
	var $wanted = List.repeat(-1.I64, rest_of(l).packs.len())
	var $unknown = 0.U32
	for w in rest_of(l).wants {
		if w.owner == owner {
			number = w.pack.id.to_u64()
			if number >= rest_of(l).packs.len() or number == 0 {
				$unknown = $unknown + 1
			} else {
				$wanted = visit($wanted, rest_of(l).packs, number, 0)
			}
		}
	}
	# Before the index, every pack is unknown and none of them has failed.
	var $tally = { done: 0.U64, total: 0.U64, failed: if (rest_of(l).has_index) $unknown else 0, waiting: $unknown }
	var $i = 1.U64
	while $i < rest_of(l).packs.len() {
		match rest_of(l).packs.get($i) {
			Ok(s) => if ($wanted.get($i) ?? -1) >= 0 {
				size = bytes_of(s.entry, rest_of(l).config.variant)
				is_ready = is_loaded(s)
				failed = match s.status {
					NoRoom(_) => 1
					Broken(_) => 1
					_ => 0
				}
				$tally = {
					done: $tally.done + (if (is_ready) size else 0),
					total: $tally.total + size,
					failed: $tally.failed + failed,
					waiting: $tally.waiting + (if (is_ready) 0 else 1),
				}
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	$tally
}

# The bytes that a device with `variant` downloads for the pack.
bytes_of : Pack.Entry, [Plain, Bc, Astc] -> U64
bytes_of = |entry, variant| {
	wanted : Pack.Variant
	wanted = match variant {
		Plain => Plain
		Bc => Bc
		Astc => Astc
	}
	used = if (entry.files.any(|f| f.variant == wanted)) wanted else Plain
	entry.files.fold(0, |sum, f| if (f.variant == Any or f.variant == used) sum + f.size else sum)
}

# The texture memory of a sheet with all its mip levels.
sheet_size : Pack.Sheet, Pack.SheetVariant, Pack.Format -> U64
sheet_size = |sheet, v, format| {
	var $width = sheet.width.to_u64()
	var $height = sheet.height.to_u64()
	var $bytes = 0.U64
	var $level = 0.U32
	while $level < v.levels {
		level_bytes = match format {
			Rgba8 => $width * $height * 4
			Rgba8Srgb => $width * $height * 4
			_ => (($width + 3) // 4) * (($height + 3) // 4) * 16
		}
		$bytes = $bytes + level_bytes
		$width = if ($width > 1) $width // 2 else 1
		$height = if ($height > 1) $height // 2 else 1
		$level = $level + 1
	}
	$bytes * sheet.layers.to_u64()
}

# What this device does with a sheet: the variant that it loads, and the format of the texture.
Chosen : { sheet : Pack.Sheet, v : Pack.SheetVariant, format : Pack.Format }

# The format of the texture for the format or the role of a variant.
gpu_format : Pack.SheetFormat, [Plain, Bc, Astc] -> Pack.Format
gpu_format = |format, variant| match format {
	Rgba8 => Rgba8
	Rgba8Srgb => Rgba8Srgb
	Bc5 => Bc5
	Bc7 => Bc7
	Bc7Srgb => Bc7Srgb
	Astc4x4 => Astc4x4
	Astc4x4Srgb => Astc4x4Srgb
	Pixels => Rgba8Srgb
	Colour => match variant {
		Plain => Rgba8Srgb
		Bc => Bc7Srgb
		Astc => Astc4x4Srgb
	}
	Mask => match variant {
		Plain => Rgba8
		Bc => Bc7
		Astc => Astc4x4
	}
	Normal => match variant {
		Plain => Rgba8
		Bc => Bc5
		Astc => EacRg11
	}
}

expect [Plain, Bc, Astc].map(|variant| gpu_format(Normal, variant)) == [Rgba8, Bc5, EacRg11]

# The variant `first` of a sheet, else `second`, else the one for every device.
variant_of : Pack.Sheet, Pack.Variant, Pack.Variant -> Try(Pack.SheetVariant, [NotFound])
variant_of = |sheet, first, second| {
	var $found = Err(NotFound)
	var $rank = 3.U32
	for v in sheet.variants {
		rank = if (v.variant == first) 0.U32 else if (v.variant == second) 1 else if (v.variant == Any) 2 else 3
		if rank < $rank {
			$found = Ok(v)
			$rank = rank
		}
	}
	$found
}

# The variant of each sheet for this device: the configured one, else the plain one, else the
# one for every device.
choose_variants : List(Pack.Sheet), [Plain, Bc, Astc] -> Try(List(Chosen), [Missing])
choose_variants = |sheets, variant| {
	var $chosen = []
	for sheet in sheets {
		found = match variant {
			Plain => variant_of(sheet, Plain, Any)
			Bc => variant_of(sheet, Bc, Plain)
			Astc => variant_of(sheet, Astc, Plain)
		}
		match found {
			Ok(v) => {
				$chosen = $chosen.append({ sheet, v, format: gpu_format(v.format, variant) })
			}
			Err(_) => return Err(Missing)
		}
	}
	Ok($chosen)
}

free_only : Library -> Try(Library.Job, [Nothing])
free_only = |l|
	if rest_of(l).trash.clips.is_empty() and rest_of(l).trash.textures.is_empty() {
		Err(Nothing)
	} else {
		Ok(empty_job(l, 0, rest_of(l).trash, { room: rest_of(l).room, taken: nothing_taken, evict: [], verdict: Load }))
	}

empty_job : Library, U32, Library.Freed, Library.Plan -> Library.Job
empty_job = |l, pack, free, plan| { ticket: rest_of(l).rev, pack, free, sheets: [], files: [], uploads: [], sounds: [], fonts: [], keep: [], plan }

# The loaded pack without an owner that lost its last owner first. With none, it is the old one of pack
# `own`, which a job replaces.
victim : List(Library.State), List(U32), U32 -> Try(U32, [NoVictim])
victim = |packs, evicted, own| {
	var $best = Err(NoVictim)
	var $released = 0.U64
	var $i = 1.U64
	while $i < packs.len() {
		match packs.get($i) {
			Ok(s) => {
				number = $i.to_u32_wrap()
				free = is_loaded(s) and s.priority < 0 and !evicted.contains(number) and !is_replacing(s)
				if free and ($best.is_err() or s.released < $released) {
					$best = Ok(number)
					$released = s.released
				}
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	match ($best, packs.get(own.to_u64())) {
		(Err(NoVictim), Ok(s)) if is_loaded(s) and !evicted.contains(own) => Ok(own)
		_ => $best
	}
}

is_replacing : Library.State -> Bool
is_replacing = |s|
	match s.status {
		Loads(_) => True
		_ => False
	}

# The job of pack `number`: choose what to evict, and describe the load.
job_for : Library, U32 -> Try(Library.Job, [Nothing])
job_for = |l, number| {
	s = match rest_of(l).packs.get(number.to_u64()) {
		Ok(found) => found
		Err(_) => return Err(Nothing)
	}
	(entry, part) = match s.status {
		Waits(newer) => (Box.unbox(newer), Whole)
		_ => (s.entry, First)
	}
	refuse = |verdict| {
		# A job without a load takes out the old pack, so that its state tells why.
		(evict, room, free) = if is_loaded(s) {
			([number], rest_of(l).room.give(s.taken.firsts, s.taken.counts, s.taken.bytes), { clips: joined(rest_of(l).trash.clips, s.clips), textures: joined(rest_of(l).trash.textures, s.textures) })
		} else {
			([], rest_of(l).room, rest_of(l).trash)
		}
		Ok(empty_job(l, number, free, { room, taken: nothing_taken, evict, verdict }))
	}
	sheets = match choose_variants(entry.sheets, rest_of(l).config.variant) {
		Ok(chosen) => chosen
		Err(Missing) => return refuse(Broken("no texture variant for this device"))
	}
	var $counts = [0.U32, 0, 0, 0, 0, 0, sheets.len().to_u32_wrap()]
	for b in entry.blocks {
		$counts = $counts.set(Pack.pool_number(b.pool).to_u64(), b.count) ?? $counts
	}
	bytes = sheets.fold(0.U64, |sum, c| sum + sheet_size(c.sheet, c.v, c.format))

	var $room = rest_of(l).room
	var $evicted = []
	var $firsts = []
	var $fits = False
	while !$fits {
		match $room.take($counts, bytes) {
			Ok((taken_room, firsts)) => {
				$room = taken_room
				$firsts = firsts
				$fits = True
			}
			Err(Full(space)) => match victim(rest_of(l).packs, $evicted, number) {
				Ok(other) => match rest_of(l).packs.get(other.to_u64()) {
					Ok(o) => {
						$room = $room.give(o.taken.firsts, o.taken.counts, o.taken.bytes)
						$evicted = $evicted.append(other)
					}
					Err(_) => return Err(Nothing)
				}
				Err(NoVictim) =>
				# A load that no owner wants any more frees its room when it ends.
					if rest_of(l).packs.any(|o| o.priority < 0 and (is_loading(o) or is_replacing(o))) {
						return free_only(l)
					} else {
						return refuse(NoRoom(no_room(space, $counts, bytes, rest_of(l).config)))
					}
			}
		}
	}

	free = $evicted.fold(
		rest_of(l).trash,
		|freed, other| match rest_of(l).packs.get(other.to_u64()) {
			Ok(o) => { clips: joined(freed.clips, o.clips), textures: joined(freed.textures, o.textures) }
			Err(_) => freed
		},
	)
	taken = { firsts: $firsts, counts: $counts, bytes }
	plan = { room: $room, taken, evict: $evicted, verdict: Load }
	Ok(describe(empty_job(l, number, free, plan), entry, sheets, $firsts, part))
}

no_room : U64, List(U32), U64, Library.Config -> Str
no_room = |space, counts, bytes, config| {
	names = ["vertices", "skinned vertices", "indices", "materials", "joints", "keys", "sheet slots"]
	capacities = [config.vertices, config.skinned, config.indices, config.materials, config.joints, config.keys, config.sheets]
	match names.get(space) {
		Ok(name) => "no room: the pack needs ${nth(counts, space).to_str()} ${name}, and the capacity is ${nth(capacities, space).to_str()}"
		Err(_) => "no room: the pack needs ${bytes.to_str()} sheet bytes, and the capacity is ${config.sheet_bytes.to_str()}"
	}
}

# Fill the loads of a job. Only the files that a slice reads are in `files`.
describe : Library.Job, Pack.Entry, List(Chosen), List(U32), [First, Whole] -> Library.Job
describe = |job, entry, sheets, firsts, part| {
	var $files = []
	var $uploads = []
	var $new = []
	var $sounds = []
	var $fonts = []
	var $keep = []
	for b in entry.blocks {
		(files, from) = slice($files, entry.files, b.section)
		$files = files
		offset = nth(firsts, Pack.pool_number(b.pool).to_u64()).to_u64() * Pack.stride(b.pool).to_u64()
		$uploads = $uploads.append(Buffer({ pool: b.pool, offset, from }))
	}
	var $slot = nth(firsts, sheet_space)
	for { sheet, v, format } in sheets {
		chosen = { sheet, v, format }
		$new = $new.append(if (part == First) new_sheet(chosen, $slot) else { ..new_sheet(chosen, $slot), first: 0 })
		(files, uploads) = layer_uploads($files, $uploads, entry.files, chosen, $slot, part)
		$files = files
		$uploads = uploads
		$slot = $slot + 1
	}
	for sound in entry.sounds {
		(files, from) = slice($files, entry.files, sound.section)
		$files = files
		$sounds = $sounds.append({ from, mode: sound.mode })
	}
	var $font = job.pack.shl_wrap(16)
	for section in entry.fonts {
		(files, from) = slice($files, entry.files, section)
		$files = files
		$fonts = $fonts.append({ name: font_name($font), from })
		$font = $font + 1
	}
	for section in entry.data {
		(files, from) = slice($files, entry.files, section)
		$files = files
		$keep = $keep.append(from)
	}
	{ ..job, sheets: $new, files: $files, uploads: $uploads, sounds: $sounds, fonts: $fonts, keep: $keep }
}

new_sheet : Chosen, U32 -> Library.NewSheet
new_sheet = |{ sheet, v, format }, slot| { slot, width: sheet.width, height: sheet.height, layers: sheet.layers, levels: v.levels, first: first_level(sheet, v), format }

# The first level of the sections with only small levels, 0 for a sheet that loads all its levels at
# once: one without such sections, and pixel art, which a game shows at the size of its texels.
first_level : Pack.Sheet, Pack.SheetVariant -> U32
first_level = |sheet, v| if (v.format == Pixels or v.layers.len() < 2 * sheet.layers.to_u64()) 0 else Pack.small_level(sheet.width, sheet.height)

# The uploads of a sheet, one for each layer: the small levels of a sheet that has them, or all levels.
layer_uploads : List(Str), List(Library.Upload), List(Pack.File), Chosen, U32, [First, Whole] -> (List(Str), List(Library.Upload))
layer_uploads = |paths, uploads, files, { sheet, v, format: _ }, slot, part| {
	first = if (part == First) first_level(sheet, v) else 0
	count = sheet.layers.to_u64()
	sections = if (first > 0) v.layers.take_first(count) else v.layers.drop_first(v.layers.len().minus_wrap(count))
	var $paths = paths
	var $uploads = uploads
	var $layer = 0.U32
	for section in sections {
		(paths2, from) = slice($paths, files, section)
		$paths = paths2
		$uploads = $uploads.append(Layer({ slot, layer: $layer, first, levels: v.levels - first, from }))
		$layer = $layer + 1
	}
	($paths, $uploads)
}

# The slice of a section in the file list of a job, which gets the path when it is new.
slice : List(Str), List(Pack.File), Pack.Section -> (List(Str), Library.Slice)
slice = |paths, files, s| {
	path = match files.get(s.file.to_u64()) {
		Ok(f) => f.path
		Err(_) => ""
	}
	(paths2, at) = match paths.find_first_index(|p| p == path) {
		Ok(found) => (paths, found)
		Err(_) => (paths.append(path), paths.len())
	}
	(paths2, { file: at.to_u32_wrap(), at: s.at, len: s.len, size: s.size, codec: s.codec })
}

# Tests. Pack `name` has one model with two levels of detail, one sound, one kept list and a
# sheet of 64 by 64, so two packs need two sheet slots and 200 vertices.
test_entry : Str, U32, List(U32) -> Pack.Entry
test_entry = |name, ids, needs| {
	raw = |file, at, len| { file, at, len, size: len, codec: Raw }
	{
		name,
		ids,
		needs,
		files: [{ variant: Any, path: "${name}.pack", size: 3000 }, { variant: Plain, path: "${name}.plain", size: 500 }],
		blocks: [{ pool: Vertices, count: 100, section: raw(0, 0, 2000) }, { pool: Indices, count: 60, section: raw(0, 2000, 240) }, { pool: Keys, count: 2, section: raw(0, 2344, 32) }],
		sheets: [{ width: 64, height: 64, layers: 1, variants: [{ variant: Plain, format: Rgba8Srgb, levels: 1, layers: [{ file: 1, at: 0, len: 500, size: 16384, codec: Picture }] }] }],
		models: [{ cx: 0, cy: 1, cz: 0, radius: 2, extent: 1, kind: 0, sheet: 0, first_vertex: 10, skinned: False, casts: True, first_material: 0, first_joint: 0, joints: 0, lods: [{ first_index: 0, index_count: 45, error: 0, hero_count: 0 }, { first_index: 45, index_count: 15, error: 0.5, hero_count: 0 }], sockets: [] }],
		images: [{ sheet: 0, layer: 0, x: 8, y: 0, width: 8, height: 16 }],
		sounds: [{ section: raw(0, 2240, 100), ns: 7000, mode: Memory }],
		fonts: [],
		clips: [{ seconds: 1, loops: True, joints: 1, keys_per_second: 30, first_key: 0, samples: 2, extent: 1, markers: [] }],
		data: [raw(0, 2340, 4)],
	}
}

test_bytes : List(Pack.Entry) -> List(U8)
test_bytes = |packs| Pack.write_index({ packs: packs }) ?? []

pack_a : Handle.Pack
pack_a = { id: 1, ids: 11 }

pack_b : Handle.Pack
pack_b = { id: 2, ids: 22 }

model_a : U32
model_a = 65536

model_b : U32
model_b = 131072

two_packs : List(U8)
two_packs = test_bytes([test_entry("a", 11, []), test_entry("b", 22, [])])

# Room for `n` packs.
test_library : U32 -> Library
test_library = |n| {
	config = { ..Library.defaults, vertices: 100 * n, indices: 60 * n, sheets: n, packs: [pack_a, pack_b] }
	Library.new(config).indexed(two_packs) ?? Library.new(config)
}

# Run the next job with the clip id `clip` and textures from `100 * clip`, as a loader does.
load_one : Library, U32 -> Library
load_one = |l, clip|
	match l.next() {
		Ok(job) => l.begin(job).finish(job, Ok({ clips: List.repeat(clip, job.sounds.len()), data: job.keep.map(|_| [1, 2, 3, 4]), textures: job.sheets.map_with_index(|_, i| 100 * clip.to_u64() + i) }))
		Err(Nothing) => l
	}

want_of : Library, U32, Handle.Pack, U32 -> Library
want_of = |l, owner, pack, priority| l.want({ owner, pack, priority })

# Packs that load in any order give the same rows.
expect {
	base = test_library(2)
	forward = load_one(load_one(base |> want_of(1, pack_a, 2) |> want_of(1, pack_b, 1), 7), 8)
	backward = load_one(load_one(base |> want_of(1, pack_a, 1) |> want_of(1, pack_b, 2), 7), 8)
	rows = |l| (l.row_of(model_a), l.row_of(model_b))
	bases = |l| (l.models_of().get(5).map_ok(|r| r.base), l.models_of().get(6).map_ok(|r| r.base))
	rows(forward) == (5, 6) and rows(backward) == (5, 6) and bases(forward) == (Ok(10), Ok(110)) and bases(backward) == (Ok(110), Ok(10))
}

# A model of a pack that is not loaded or not known is a box, and its sound is absent.
expect {
	l = test_library(2) |> want_of(1, pack_a, 1)
	unknown : Handle.Pack
	unknown = { id: 9, ids: 0 }
	l.row_of(model_a) == 0 and l.row_of(9 * 65536) == 0 and l.sound({ id: 9 * 65536 }) == Err(Absent) and l.sound({ id: model_a }) == Err(Absent) and l.state(unknown) == Absent
}

# The rows, the sound, the image, the data and the bounds of a loaded pack. A second asset of
# the kind, which the pack does not have, is absent.
expect {
	l = load_one(test_library(2) |> want_of(1, pack_a, 1), 7)
	row_ok = match l.models_of().get(5) {
		Ok(r) => r.live and r.base == 10 and r.lods == 2 and r.l1.first == 45 and r.l1.count == 15 and r.sheet == 0
		Err(_) => False
	}
	l.ready(1) and row_ok and l.row_of(model_a + 1) == 0
		and l.sound({ id: model_a }) == Ok({ clip: 7, ns: 7000 })
		and l.sound({ id: model_a + 1 }) == Err(Absent)
		and l.image({ id: model_a }) == Ok({ sheet: 0, layer: 0, x: 8, y: 0, width: 8, height: 16, page_width: 64, page_height: 64 })
		and l.data({ id: model_a }) == Ok([1, 2, 3, 4])
		and l.bounds({ id: model_a }) == Ok({ centre: { x: 0, y: 1, z: 0 }, radius: 2 })
}

# Each pack has its own keys. The lookups of a pack that left are absent, and the keys of the
# pack that took its place are where its keys were.
test_keys : Library, U32 -> Try(U32, [Absent])
test_keys = |l, id| l.clip({ id, seconds: 1, loops: True }).map_ok(|c| c.first_key)

expect {
	both = load_one(load_one(test_library(2) |> want_of(1, pack_a, 2) |> want_of(1, pack_b, 1), 7), 8)
	swapped = load_one(load_one(test_library(1) |> want_of(1, pack_a, 1), 7).release(1) |> want_of(1, pack_b, 1), 8)
	test_keys(both, model_a) == Ok(0) and test_keys(both, model_b) == Ok(2)
		and test_keys(swapped, model_b) == Ok(0) and test_keys(swapped, model_a) == Err(Absent)
		and swapped.image({ id: model_a }) == Err(Absent) and swapped.image({ id: model_b }).map_ok(|i| i.sheet) == Ok(0)
		and swapped.data({ id: model_a }) == Err(NotReady)
}

# A job describes the load with offsets in bytes and only the files that it reads.
expect {
	l = load_one(test_library(2) |> want_of(1, pack_a, 1), 7) |> want_of(1, pack_b, 1)
	match l.next() {
		Ok(job) => job.files == ["b.pack", "b.plain"] and job.sheets.map(|s| s.slot) == [1] and job.uploads.map(
			|u| match u {
				Buffer(b) => b.offset
				Layer(x) => x.slot.to_u64()
			},
		) == [2000, 240, 32, 1]
		Err(Nothing) => False
	}
}

# The wants of one pack stay when another owner releases it.
expect {
	l = load_one(test_library(1) |> want_of(1, pack_a, 1) |> want_of(2, pack_a, 1), 7).release(1) |> want_of(3, pack_b, 1)
	after = load_one(l, 8)
	after.state(pack_a) == Ready and after.state(pack_b) != Ready
}

# The sockets of a model are there while its pack is loaded.
expect {
	entry = test_entry("a", 11, [])
	blocks = entry.blocks.append({ pool: Joints, count: 1, section: { file: 0, at: 0, len: 64, size: 64, codec: Raw } })
	hand = { joint: 0, x: 1, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }
	bytes = test_bytes([{ ..entry, blocks, models: entry.models.map(|m| { ..m, joints: 1, sockets: [hand] }) }])
	start = Library.new(Library.defaults).indexed(bytes) ?? test_library(1)
	loaded = load_one(start.want({ owner: 1, pack: pack_a, priority: 0 }), 7)
	at = |l, model, index| l.socket({ model, index })
	at(start, model_a, 0) == Err(Absent) and at(loaded, model_a, 0) == Ok(hand) and at(loaded, model_a, 1) == Err(Absent) and at(loaded, model_a + 1, 0) == Err(Absent)
}

# With room for one pack, a released pack is evicted, its clips are freed, and it loads again
# later.
expect {
	full = load_one(test_library(1) |> want_of(1, pack_a, 1), 7).release(1)
	stays = full.state(pack_a) == Ready
	swapping = full |> want_of(1, pack_b, 1)
	freed = swapping.next().map_ok(|j| (j.free.clips, j.free.textures))
	swapped = load_one(swapping, 8)
	back = load_one(swapped.release(1) |> want_of(1, pack_a, 1), 9)
	stays and freed == Ok(([7], [700])) and swapped.state(pack_a) == Absent and swapped.row_of(model_a) == 0 and swapped.row_of(model_b) == 6
		and back.state(pack_a) == Ready and back.sound({ id: model_a }) == Ok({ clip: 9, ns: 7000 }) and back.row_of(model_b) == 0
}

# Of two released packs, the one that lost its owner first is evicted first.
expect {
	c : Handle.Pack
	c = { id: 3, ids: 33 }
	bytes = test_bytes([test_entry("a", 11, []), test_entry("b", 22, []), test_entry("c", 33, [])])
	config = { ..Library.defaults, vertices: 200, indices: 120, sheets: 2 }
	start = Library.new(config).indexed(bytes) ?? Library.new(config)
	both = load_one(load_one(start |> want_of(1, pack_a, 1) |> want_of(2, pack_b, 1), 7), 8)
	after = load_one(both.release(2).release(1) |> want_of(3, c, 1), 9)
	after.state(pack_a) == Ready and after.state(pack_b) == Absent and after.state(c) == Ready
}

# Wanted packs that do not fit give `Failed` with the numbers. A release tries them again.
expect {
	stuck = load_one(load_one(test_library(1) |> want_of(1, pack_a, 2) |> want_of(2, pack_b, 1), 7), 8)
	failed = stuck.state(pack_b) == Failed("no room: the pack needs 100 vertices, and the capacity is 100")
	progress = stuck.progress(2)
	retried = load_one(stuck.release(1), 8)
	failed and progress == { done: 0, total: 3500, failed: 1 } and !stuck.ready(2) and stuck.ready(1) and retried.ready(2)
}

# A pack brings the packs that it needs, and progress counts their bytes.
expect {
	bytes = test_bytes([test_entry("a", 11, [2]), test_entry("b", 22, [])])
	start = Library.new(Library.defaults).indexed(bytes) ?? Library.new(Library.defaults)
	one = load_one(start |> want_of(1, pack_a, 1), 7)
	two = load_one(one, 8)
	one.progress(1) == { done: 3500, total: 7000, failed: 0 } and !one.ready(1) and two.ready(1) and two.state(pack_b) == Ready and two.next().is_err()
}

# `unwanted` names a pack that nothing asks for: not a wanted one, not one that a wanted one needs,
# not a pack that the index does not have.
expect {
	bytes = test_bytes([test_entry("a", 11, [2]), test_entry("b", 22, []), test_entry("c", 33, [])])
	start = Library.new(Library.defaults).indexed(bytes) ?? Library.new(Library.defaults)
	wanted = start |> want_of(1, pack_a, 1)
	said = |l| [0, 65536, 131073, 196610, 262144].map(|id| l.unwanted(id) ?? "")
	(said(start), said(wanted), said(load_one(wanted, 7))) == (["", "a", "b", "c", ""], ["", "", "", "c", ""], ["", "", "", "c", ""])
}

# A failed load gives back its room, and a new want tries again.
expect {
	wanted = test_library(1) |> want_of(1, pack_a, 1)
	failed = match wanted.next() {
		Ok(job) => wanted.begin(job).finish(job, Err("network"))
		Err(Nothing) => wanted
	}
	again = load_one(load_one(failed.release(1) |> want_of(1, pack_a, 1), 7), 7)
	failed.state(pack_a) == Failed("network") and failed.progress(1).failed == 1 and failed.next().is_err() and again.ready(1)
}

# Wants made before the index arrives load after it.
expect {
	early = Library.new(Library.defaults) |> want_of(1, pack_a, 1)
	late = load_one(early.indexed(two_packs) ?? early, 7)
	!early.ready(1) and early.progress(1).failed == 0 and early.next().is_err() and late.ready(1)
}

# A cut index and an index of another bake are errors.
expect {
	l = Library.new({ ..Library.defaults, packs: [{ id: 1, ids: 99 }] })
	cut = match l.indexed(two_packs.take_first(two_packs.len() - 1)) {
		Err(BadIndex(_)) => True
		_ => False
	}
	stale = match l.indexed(two_packs) {
		Err(Stale(_)) => True
		_ => False
	}
	cut and stale
}

# A changed index reloads only the changed pack. The other pack keeps its place when the
# rows move.
expect {
	loaded = load_one(load_one(test_library(2) |> want_of(1, pack_a, 2) |> want_of(1, pack_b, 1), 7), 8)
	changed = test_entry("a", 11, [])
	more = { ..changed, models: changed.models.concat(changed.models) }
	reloading = loaded.indexed(test_bytes([more, test_entry("b", 22, [])])) ?? loaded
	reloaded = load_one(reloading, 9)
	reloading.state(pack_a) == Absent and reloading.state(pack_b) == Ready and reloading.row_of(model_b) == 7
		and reloading.next().map_ok(|j| j.free.clips) == Ok([7]) and reloaded.row_of(model_a + 1) == 6 and reloaded.hash() != loaded.hash()
}

# A pack that changes while it loads keeps its room until the old load ends. The clips and
# textures of that load are freed.
expect {
	wanted = test_library(1) |> want_of(1, pack_a, 1)
	match wanted.next() {
		Ok(job) => {
			loading = wanted.begin(job)
			changed = test_entry("a", 11, [])
			reindexed = loading.indexed(test_bytes([{ ..changed, models: [] }, test_entry("b", 22, [])])) ?? loading
			waiting = reindexed.next().is_err() and reindexed.state(pack_a) == Loading
			ended = reindexed.finish(job, Ok({ clips: [7], data: [[]], textures: [70] }))
			next = ended.next()
			waiting and ended.state(pack_a) == Absent and next.map_ok(|j| (j.pack, j.free.clips, j.free.textures)) == Ok((1, [7], [70]))
		}
		Err(Nothing) => False
	}
}

# The built-in rows take the start of the buffers.
expect {
	box = { radius: 1, extent: 1, lods: 1, e1: 0, e2: 0, e3: 0, kind: 0, sheet: Pack.no_sheet, base: 0, skinned: False, live: True, casts: True, material0: 0, joint0: 0, joints: 0, l0: { first: 0, count: 36 }, l1: { first: 0, count: 0 }, l2: { first: 0, count: 0 }, l3: { first: 0, count: 0 } }
	start = Library.new({ ..Library.defaults, packs: [] }).builtin({ models: [box], vertices: 24, indices: 36 })
	l = load_one((start.indexed(two_packs) ?? start) |> want_of(1, pack_a, 1), 7)
	l.models_of().get(0).map_ok(|r| r.live) == Ok(True) and l.models_of().get(5).map_ok(|r| (r.base, r.l0.first)) == Ok((34, 36))
}

# A step takes the length of a clip from its constant.
test_clip : Handle.Clip
test_clip = { id: 65536, seconds: 1.5, loops: True }

expect test_clip.seconds == 1.5 and test_clip.loops

# One sheet with a role serves each device in its own format, with room for that format, and
# the job loads the section with the small levels.
expect {
	part = |at, size| { file: 0, at, len: 9, size, codec: Packed }
	sheet = { width: 128, height: 128, layers: 1, variants: [{ variant: Any, format: Colour, levels: 2, layers: [part(100, 64 * 64 * 4), part(200, (128 * 128 + 64 * 64) * 4)] }] }
	seen = |variant| match choose_variants([sheet], variant) {
		Ok(chosen) => {
			job = describe(empty_job(test_library(1), 1, { clips: [], textures: [] }, { room: rest_of(test_library(1)).room, taken: nothing_taken, evict: [], verdict: Load }), { ..test_entry("a", 1, []), blocks: [], sheets: [sheet] }, chosen, List.repeat(0, 7), First)
			(
				job.sheets.map(|s| s.format),
				job.uploads.map(
					|u| match u {
						Layer(x) => x.from.at
						Buffer(_) => 0
					},
				),
				chosen.map(|c| sheet_size(c.sheet, c.v, c.format)),
			)
		}
		Err(Missing) => ([], [], [])
	}
	seen(Plain) == ([Rgba8Srgb], [100], [81920]) and seen(Bc) == ([Bc7Srgb], [100], [20480]) and seen(Astc) == ([Astc4x4Srgb], [100], [20480])
}

# Tests of the large levels. The sheets are a colour with a normal map and a mask, a colour of its
# own, and pixel art, which loads whole.
detail_entry : Pack.Entry
detail_entry = {
	part = |at, size| { file: 0, at, len: 9, size, codec: Packed }
	(small, whole) = (64 * 64 * 4, (256 * 256 + 128 * 128 + 64 * 64) * 4)
	sheet = |format, at| { width: 256, height: 256, layers: 1, variants: [{ variant: Any, format, levels: 3, layers: [part(at, small), part(at + 10, whole)] }] }
	{ ..test_entry("a", 11, []), sheets: [sheet(Colour, 100), sheet(Normal, 120), sheet(Mask, 140), sheet(Colour, 160), sheet(Pixels, 180)] }
}

detail_start : Library
detail_start = {
	config = { ..Library.defaults, variant: Bc }
	start = Library.new(config).indexed(test_bytes([detail_entry, test_entry("b", 22, [])])) ?? Library.new(config)
	load_one(start |> want_of(1, pack_a, 1), 7)
}

layers_of : List(Library.Upload) -> List((U32, U32, U32, U64))
layers_of = |uploads| uploads.keep_if(
	|u| match u {
		Layer(_) => True
		Buffer(_) => False
	},
).map(
	|u| match u {
		Layer(x) => (x.slot, x.first, x.levels, x.from.at)
		Buffer(_) => (0, 0, 0, 0)
	},
)

take_detail : Library -> (Library, List(Library.Detail))
take_detail = |l|
	match l.next_detail(9) {
		Ok(job) => (l.begin_detail(job), [job])
		Err(Nothing) => (l, [])
	}

# A pack is ready with its small levels, then each set of maps loads once, with its textures.
expect {
	config = { ..Library.defaults, variant: Bc }
	start = (Library.new(config).indexed(test_bytes([detail_entry])) ?? Library.new(config)) |> want_of(1, pack_a, 1)
	first = start.next().map_ok(|job| (layers_of(job.uploads), job.sheets.map(|s| s.first)))
	(one, jobs1) = take_detail(detail_start)
	(two, jobs2) = take_detail(one)
	(three, jobs3) = take_detail(two)
	seen = |jobs| jobs.map(|j| (j.index, j.sheets.map(|s| s.texture), layers_of(j.uploads)))
	half = jobs1.fold(three, |l, j| l.finish_detail(j, Loaded))
	done = jobs2.fold(half, |l, j| l.finish_detail(j, Loaded))
	first == Ok(([(0, 2, 1, 100), (1, 2, 1, 120), (2, 2, 1, 140), (3, 2, 1, 160), (4, 0, 3, 190)], [2, 2, 2, 2, 0]))
		and detail_start.ready(1) and !detail_start.sharp()
		and seen(jobs1) == [(0, [700, 701, 702], [(0, 0, 3, 110), (1, 0, 3, 130), (2, 0, 3, 150)])]
		and seen(jobs2) == [(3, [703], [(3, 0, 3, 170)])] and jobs3 == []
		and !half.sharp() and done.sharp() and done.next_detail(9).is_err()
}

# `at_once` limits the sets that load.
expect {
	(one, _) = take_detail(detail_start)
	one.next_detail(1).is_err() and one.next_detail(2).is_ok() and detail_start.next_detail(0).is_err()
}

# After a failed load the pack stays ready, and the set comes again after `retry_detail`.
expect {
	(one, jobs) = take_detail(detail_start)
	failed = jobs.fold(one, |l, j| l.finish_detail(j, Failed))
	again = jobs.fold(failed, |l, j| l.retry_detail(j))
	index_of = |l| l.next_detail(9).map_ok(|j| (j.index, j.tries))
	failed.ready(1) and !failed.sharp() and index_of(failed) == Ok((3, 0)) and index_of(again) == Ok((0, 1))
}

# A pack that is evicted, or that no owner wants, gets no large levels, and the end of an old load
# changes nothing in the pack that came after it.
expect {
	(one, jobs) = take_detail(detail_start)
	released = one.release(1)
	config = { ..Library.defaults, variant: Bc, vertices: 100 }
	tight = load_one((Library.new(config).indexed(test_bytes([detail_entry, test_entry("b", 22, [])])) ?? Library.new(config)) |> want_of(1, pack_a, 1), 7)
	(loading, old) = take_detail(tight)
	gone = load_one(loading.release(1) |> want_of(1, pack_b, 1), 8)
	back = load_one(gone.release(1) |> want_of(1, pack_a, 1), 9)
	late = old.fold(back, |l, j| l.finish_detail(j, Loaded))
	released.next_detail(9).is_err() and released.sharp() and jobs.all(|j| released.holds(j.pack, j.ticket)) and old.len() == 1
		and !old.any(|j| gone.holds(j.pack, j.ticket)) and !old.any(|j| back.holds(j.pack, j.ticket))
		and late.next_detail(9).map_ok(|j| (j.index, j.sheets.map(|s| s.texture))) == Ok((0, [900, 901, 902]))
}

# After `restart`, a job of the old library ends in the trash.
expect {
	wanted = test_library(1) |> want_of(1, pack_a, 1)
	match wanted.next() {
		Ok(job) => {
			config = { ..Library.defaults, packs: [pack_a, pack_b] }
			fresh_one = Library.restart(wanted.begin(job), config)
			next = (fresh_one.indexed(two_packs) ?? fresh_one) |> want_of(1, pack_a, 1)
			ended = next.finish(job, Ok({ clips: [7], data: [[]], textures: [70] }))
			# One more step gives its job the ticket of the old job, if `restart` counts from the start.
			more = next |> want_of(2, pack_b, 0)
			begun = more.next().map_ok(|j| more.begin(j)).ok_or(more)
			begun.state(pack_a) == Loading and begun.finish(job, Ok({ clips: [7], data: [[]], textures: [70] })).state(pack_a) == Loading
				and ended.state(pack_a) == Absent and ended.next().map_ok(|j| (j.pack, j.free.clips, j.free.textures)) == Ok((1, [7], [70]))
		}
		Err(Nothing) => False
	}
}

# Tests of a changed pack. Its model has another radius, so its record differs and its rows do not.
grown_index : F32 -> List(U8)
grown_index = |radius| {
	entry = test_entry("a", 11, [])
	test_bytes([{ ..entry, models: entry.models.map(|m| { ..m, radius }) }, test_entry("b", 22, [])])
}

radius_a : Library -> F32
radius_a = |l| match l.models_of().get(l.row_of(model_a).to_u64()) {
	Ok(row) if row.live => row.radius
	_ => 0
}

reindex : Library, F32 -> Library
reindex = |l, radius| l.indexed(grown_index(radius)) ?? l

freed_by : Library -> (List(U32), List(U64))
freed_by = |l| l.next().map_ok(|j| (j.free.clips, j.free.textures)).ok_or(([], []))

loaded_a : U32 -> Library
loaded_a = |n| load_one(test_library(n) |> want_of(1, pack_a, 1), 7)

# The old pack stays until the new one is there, and then the new one has another place. Its place
# is free after it.
expect {
	changed = reindex(loaded_a(2), 5)
	match changed.next() {
		Ok(job) => {
			loading = changed.begin(job)
			done = loading.finish(job, Ok({ clips: [8], data: [[9]], textures: [800] }))
			seen = |l| (l.state(pack_a), radius_a(l), l.sound({ id: model_a }).map_ok(|s| s.clip), l.data({ id: model_a }))
			old = (Ready, 2, Ok(7), Ok([1, 2, 3, 4]))
			seen(changed) == old and seen(loading) == old and loading.next().is_err() and job.free.textures == []
				and seen(done) == (Ready, 5, Ok(8), Ok([9])) and job.sheets.map(|s| s.slot) == [1] and freed_by(done) == ([7], [700])
				and !done.holds(1, 0) and done.holds(1, job.ticket) and load_one(done |> want_of(2, pack_b, 1), 9).ready(2)
		}
		Err(Nothing) => False
	}
}

# With room for one pack, the old one goes first.
expect {
	changed = reindex(loaded_a(1), 5)
	match changed.next() {
		Ok(job) => {
			loading = changed.begin(job)
			radius_a(changed) == 2 and job.free.textures == [700] and loading.state(pack_a) == Loading and radius_a(loading) == 0
				and radius_a(loading.finish(job, Ok({ clips: [8], data: [[]], textures: [800] }))) == 5
		}
		Err(Nothing) => False
	}
}

# A failed load keeps the old pack and frees its own room, and the next change is taken.
expect {
	changed = reindex(loaded_a(2), 5)
	match changed.next() {
		Ok(job) => {
			failed = changed.begin(job).finish(job, Err("network"))
			failed.state(pack_a) == Ready and radius_a(failed) == 2 and failed.next().is_err() and radius_a(load_one(reindex(failed, 6), 8)) == 6
				and load_one(failed |> want_of(2, pack_b, 1), 9).ready(2)
		}
		Err(Nothing) => False
	}
}

# A change during the load: what that load made goes, and the newest record loads. The old pack stays
# until then.
expect {
	changed = reindex(loaded_a(2), 5)
	match changed.next() {
		Ok(job) => {
			ended = reindex(changed.begin(job), 6).finish(job, Ok({ clips: [8], data: [[]], textures: [800] }))
			radius_a(ended) == 2 and freed_by(ended) == ([8], [800]) and radius_a(load_one(ended, 9)) == 6
		}
		Err(Nothing) => False
	}
}

# A change of the rows during the load takes out the old pack, and the room of the load stays until its end.
expect {
	changed = reindex(loaded_a(2), 5)
	entry = test_entry("a", 11, [])
	more = test_bytes([{ ..entry, models: entry.models.concat(entry.models) }, test_entry("b", 22, [])])
	match changed.next() {
		Ok(job) => {
			dropping = changed.begin(job).indexed(more) ?? changed
			ended = dropping.finish(job, Ok({ clips: [8], data: [[]], textures: [800] }))
			done = load_one(ended, 9)
			dropping.state(pack_a) == Loading and dropping.row_of(model_a) == 0 and done.row_of(model_a + 1) == 6
				and load_one(done |> want_of(2, pack_b, 1), 9).ready(2)
		}
		Err(Nothing) => False
	}
}

# A change back before the load starts loads nothing, and a pack without an owner waits with its old record.
expect {
	back = reindex(reindex(loaded_a(2), 5), 2)
	released = reindex(loaded_a(2).release(1), 5)
	back.next().is_err() and released.next().is_err() and radius_a(released) == 2 and radius_a(load_one(released |> want_of(1, pack_a, 1), 8)) == 5
}

# A new record that fits nowhere takes out the old pack, and its state tells why.
expect {
	entry = test_entry("a", 11, [])
	huge = test_bytes([{ ..entry, blocks: entry.blocks.map(|b| if (b.pool == Vertices) { ..b, count: 999, section: { file: 0, at: 0, len: 9, size: 999 * 20, codec: Deflate } } else b) }, test_entry("b", 22, [])])
	changed = loaded_a(2).indexed(huge) ?? test_library(1)
	refused = load_one(changed, 8)
	fits = load_one(reindex(refused, 5), 9)
	radius_a(changed) == 2 and refused.state(pack_a) == Failed("no room: the pack needs 999 vertices, and the capacity is 200") and radius_a(refused) == 0
		and radius_a(fits) == 5 and load_one(fits |> want_of(2, pack_b, 1), 9).ready(2)
}

# The new record loads with all levels of its sheets, also when the pack has small ones.
expect {
	more = { ..detail_entry, models: detail_entry.models.map(|m| { ..m, radius: 5 }) }
	changed = detail_start.indexed(test_bytes([more, test_entry("b", 22, [])])) ?? detail_start
	(loading, old) = take_detail(changed)
	done = load_one(loading, 8)
	late = old.fold(done, |l, j| l.finish_detail(j, Loaded))
	changed.next().map_ok(|j| (layers_of(j.uploads), j.sheets.map(|s| s.first))) == Ok(([(5, 0, 3, 110), (6, 0, 3, 130), (7, 0, 3, 150), (8, 0, 3, 170), (9, 0, 3, 190)], [0, 0, 0, 0, 0]))
		and old.len() == 1 and !changed.sharp() and done.sharp() and late.sharp() and radius_a(done) == 5
}
