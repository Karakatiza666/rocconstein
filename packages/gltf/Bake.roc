import anim.PoseGpu
import assets.Library
import assets.Pack
import assets.Vertex
import Atlas
import Coat
import Encode
import Files
import Flate
import Glb
import Gltf
import Mesh

import Names
import Png
import Sheets
import Sky
import Sounds
import Space
import Texture

## A pack from its source files: the record for the pack index, the files with the bytes, and the
## names of the assets.
Bake :: [].{

	File : { path : Str, bytes : List(U8) }

	## `files`: how to read single files, by their path. `sounds`: the quality of single sounds,
	## `Normal` without it. `page`: the largest side of a sheet for
	## sprites and textures, 1,024 without it. Give the `Book` of `text` the same page. `sets`: the sets of textures
	## that files name with `set`.
	NamedSet : Sheets.Named

	Options : { sets ?: List(Bake.NamedSet), files ?: List({ file : Str, how : Gltf.Options }), sounds ?: List({ file : Str, quality : Bake.Quality }), page ?: U32 }

	## How close a sound in the pack is to its file. `High` is for music that is the point of the
	## game, and `Low` for sounds in the background. `Exact` changes no sample.
	Quality : [Low, Normal, High, Exact]

	## A message about a file.
	Problem : { file : Str, text : Str }

	## The value of a constant. The numbers count the assets of one kind in the pack.
	Value : [
		Model(U32),
		Image(U32),
		Sound(U32),
		Font(U32),
		Data(U32),
		Clip({ index : U32, seconds : F32, loops : Bool, pace : F32 }),
		Marker(List({ clip : U32, at : F32 })),
		Socket({ model : U32, index : U32 }),
		Mask(U32),
	]

	## `from` is the file that the asset comes from.
	Named : { name : Str, from : Str, value : Bake.Value }

	Packed : { entry : Pack.Entry, files : List(Bake.File), names : List(Bake.Named), warnings : List(Bake.Problem) }

	## The extensions of the files that a pack can hold.
	extensions : List(Str)
	extensions = [".glb", ".png", ".wav", ".flac", ".mp3", ".ogg", ".ttf", ".otf", ".woff2", ".json", ".bin", ".hdr"]

	Input : { name : Str, folder : Str, files : List(Bake.File), options : Bake.Options }

	## The runs of the encoders for a folder, for `pack`. None for a folder that `pack` refuses.
	runs : Bake.Input -> List(Encode.Run)
	runs = |{ folder, files, options, name: _ }| {
		qualities = options.?sounds ?? []
		settings = options.?files ?? []
		page = page_of(options) ?? 0
		sets = options.?sets ?? []
		read = sources_of(folder, unnamed(files, settings)).keep_if(|s| s.kind == Glb or s.kind == Picture or s.kind == Sound).map_try(|s| read_source(s, page, settings, files).map_ok(|asset| { path: s.path, asset })) ?? []
		(pools, shapes, clips) = read.fold(
			(no_pools, [], []),
			|acc, { path, asset }| match asset {
				Scene(made) => {
					(filled, more) = made.models.fold(
						(acc.0, acc.1),
						|(p, list), m| {
							(next, row) = add_model(p, m, m.materials.map(|_| nowhere), [])
							(next, list.append({ path, shape: shape_of(m, row, made.images) }))
						},
					)
					(with_keys, rows) = add_clips(filled, made.clips)
					(with_keys, more, acc.2.concat(rows.map(|row| { path, row })))
				}
				_ => acc
			},
		)
		models = shapes.map(|s| s.shape)
		motions = motions_of(clips, shapes.map(|s| { path: s.path, row: s.shape.row }))
		encoded_kinds(pools, motions).map(
			|kind| match kind {
				Meshes => Encode.mesh({ vertices: pools.vertices, skinned: pools.skinned, indices: pools.indices }, models)
				Motions => Encode.motion({ keys: pools.keys, joints: pools.joints, skinned: pools.skinned }, models, motions ?? [])
			},
		)
			.concat(textures_of(read, sets, page).map(Texture.run))
			.concat(sounds_of(read).map(|s| Encode.sound(s.bytes, qualities.find_first(|q| q.file == s.path).map_ok(|q| q.quality) ?? Normal)))
	}

	## Bake the files of the folder `folder` into the pack `name`. `encoded` has the outputs of
	## `runs` for the same input. An empty output for a mesh, an animation or a sound leaves it as it
	## is, and a picture needs its output. The same input gives the same bytes. The name of an asset is the path of its file in the folder.
	pack : Bake.Input, List(List(U8)) -> Try(Bake.Packed, List(Bake.Problem))
	pack = |{ name, folder, files, options }, encoded| {
		settings = options.?files ?? []
		page = page_of(options) ? |BadPage| [{ file: "", text: "The option `page` is not from 1 to 8192." }]
		read = sources_of(folder, unnamed(files, settings)).map(|s| (s.path, read_source(s, page, settings, files)))
		problems = read.keep_oks(
			|(path, r)| match r {
				Err(Refused(why)) => Ok({ file: path, text: sentence(why) })
				Ok(_) => Err({})
			},
		)
		if !problems.is_empty() {
			return Err(problems)
		}
		assembled(name, read.keep_oks(|(path, r)| r.map_ok(|asset| { path, asset })), options.?sets ?? [], page, encoded)
	}

	## The records of all packs as an index, with the packs in the order of their names, and the
	## number of each pack.
	index : List(Pack.Entry) -> Try({ bytes : List(U8), packs : List(Pack.Entry) }, [BadIndex(Str)])
	index = |entries| {
		sorted = entries.sort_with(|a, b| order_of(a.name.to_utf8(), b.name.to_utf8()))
		Ok({ bytes: Pack.write_index({ packs: sorted })?, packs: sorted })
	}
}

# What one file gives.
Asset : [
	Scene(Gltf.Made),
	Picture({ name : Str, image : Atlas.Image }),
	Sound({ name : Str, bytes : List(U8) }),
	Font({ name : Str, bytes : List(U8) }),
	Data({ name : Str, bytes : List(U8) }),
]

Kind : [Glb, Picture, Sound, Font, Data, Panorama]

Source : { path : Str, bytes : List(U8), kind : Kind, name : Str }

# The files in the order of their paths.
sources_of : Str, List(Bake.File) -> List(Source)
sources_of = |folder, files| files.sort_with(|a, b| order_of(a.path.to_utf8(), b.path.to_utf8())).map(
	|f| {
		path = f.path.drop_prefix("${folder}/")
		{ path: f.path, bytes: f.bytes, kind: kind_of(path), name: Names.value(path.drop_suffix(ending(path))) }
	},
)

ending : Str -> Str
ending = |path| {
	lower = path.with_ascii_lowercased()
	found = Bake.extensions.find_first(|e| lower.ends_with(e)) ?? ""
	Str.from_utf8(path.to_utf8().take_last(found.count_utf8_bytes())) ?? ""
}

kind_of : Str -> Kind
kind_of = |path| match ending(path).with_ascii_lowercased() {
	".glb" => Glb
	".png" => Picture
	".wav" | ".flac" | ".mp3" | ".ogg" => Sound
	".ttf" | ".otf" | ".woff2" => Font
	".hdr" => Panorama
	_ => Data
}

# The files without the pictures that the options of other files name. These are no sprites.
unnamed : List(Bake.File), List({ file : Str, how : Gltf.Options }) -> List(Bake.File)
unnamed = |files, settings| {
	named = settings.keep_if(|s| files.any(|f| f.path == s.file)).join_map(|s| Gltf.pictures(s.how))
	files.drop_if(|f| named.contains(f.path))
}

read_source : Source, U32, List({ file : Str, how : Gltf.Options }), List(Bake.File) -> Try(Asset, [Refused(Str)])
read_source = |{ path, bytes, kind, name }, page, settings, files| {
	if name == "" {
		return Err(Refused("the name of the file has no letter or digit of ASCII"))
	}
	match kind {
		Glb => {
			options = match settings.find_first(|s| s.file == path) {
				Ok(s) => s.how
				Err(_) => {}
			}
			Ok(Scene(Gltf.read(bytes, name, options, files.keep_if(|f| Gltf.pictures(options).contains(f.path)))?))
		}
		Picture => {
			{ width, height, .. } = Png.size(bytes)?
			Png.check(bytes)?
			if width > page.to_u64() or height > page.to_u64() {
				return Err(Refused("the image has ${width.to_str()} x ${height.to_str()} pixels. The limit for a sprite is ${page.to_str()} x ${page.to_str()}, the option `page`"))
			}
			Ok(Picture({ name, image: { width, height, id: Files.id_of(bytes), bytes } }))
		}
		Sound => {
			Sounds.check(bytes)?
			Ok(Sound({ name, bytes }))
		}
		Font => Ok(Font({ name, bytes }))
		Data => Ok(Data({ name, bytes }))
		Panorama => Ok(Data({ name, bytes: Sky.bake(bytes)? }))
	}
}

page_of : Bake.Options -> Try(U32, [BadPage])
page_of = |options| {
	page = options.?page ?? 1024
	if (page < 1 or page > 8192) Err(BadPage) else Ok(page)
}

# Byte order, so the order does not depend on a language.
order_of : List(U8), List(U8) -> [Before, Same, After]
order_of = |a, b| {
	most = a.len().min(b.len())
	var $i = 0.U64
	while $i < most {
		(x, y) = (a.get($i) ?? 0, b.get($i) ?? 0)
		if x != y {
			return if (x < y) Before else After
		}
		$i = $i + 1
	}
	if (a.len() < b.len()) Before else if (a.len() > b.len()) After else Same
}

# A message starts with a capital letter and ends with a point.
sentence : Str -> Str
sentence = |text| {
	big = match text.to_utf8() {
		[first, .. as rest] if first >= 'a' and first <= 'z' => Str.from_utf8([first - 32].concat(rest)) ?? text
		_ => text
	}
	if (big.ends_with(".")) big else "${big}."
}

# The pools of a pack while it is filled.
Pools : { vertices : List(U8), skinned : List(U8), indices : List(U8), materials : List(U8), joints : List(U8), keys : List(U8) }

no_pools : Pools
no_pools = { vertices: [], skinned: [], indices: [], materials: [], joints: [], keys: [] }

Read : { path : Str, asset : Asset }

assembled : Str, List(Read), List(Sheets.Named), U32, List(List(U8)) -> Try(Bake.Packed, List(Bake.Problem))
assembled = |name, read, sets, page, encoded| {
	var $pools = no_pools
	var $models = []
	var $clips = []
	var $warnings = []
	mask_names = read.join_map(
		|{ asset, .. }| match asset {
			Scene(made) => made.models.join_map(|m| m.masks.map(|k| Names.value(k.name)))
			_ => []
		},
	).fold([], |list, n| if (list.contains(n)) list else list.append(n))
	if mask_names.len() > 32 {
		return Err([{ file: "", text: "The pack ${name} has more than 32 masks." }])
	}
	sheets = sheets_of(read, sets, page) ? |problem| [problem]
	for { path, asset } in read {
		match asset {
			Scene(made) => {
				$warnings = $warnings.concat(made.notes.map(|n| { file: path, text: sentence(n) }))
				for m in made.models {
					number = $models.len()
					(pools, row) = add_model($pools, m, Sheets.spots(sheets, number), mask_names)
					$pools = pools
					wasted = Sheets.wasted(sheets, number)
					if wasted > 0 {
						$warnings = $warnings.append({ file: path, text: sentence("the model `${m.name}` has only colours, and its set `${made.set}` has all maps. They waste ${((wasted + 1023) // 1024).to_str()} KB of the memory of the GPU") })
					}
					$models = $models.append({ path, name: Names.value(m.name), row, group: Sheets.set_of_model(sheets, number), sockets: m.sockets })
				}
				(pools, rows) = add_clips($pools, made.clips)
				$pools = pools
				$clips = $clips.concat(made.clips.map2(rows, |c, row| { path, name: Names.value(c.name), row, pace: c.pace }))
			}
			_ => {}
		}
	}
	(pools, models, clips) = ($pools, $models, $clips)
	pictures = read.keep_oks(
		|{ path, asset }| match asset {
			Picture(p) => Ok({ path, name: p.name, image: p.image })
			_ => Err({})
		},
	)
	sounds = sounds_of(read)
	fonts = read.keep_oks(
		|{ path, asset }| match asset {
			Font(f) => Ok({ path, name: f.name, bytes: f.bytes })
			_ => Err({})
		},
	)
	data = read.keep_oks(
		|{ path, asset }| match asset {
			Data(d) => Ok({ path, name: d.name, bytes: d.bytes })
			_ => Err({})
		},
	)
	kinds = encoded_kinds(pools, motions_of(clips.map(|c| { path: c.path, row: c.row }), models.map(|m| { path: m.path, row: m.row })))
	(f1, blocks) = blocks_of(pools, kinds.map2(encoded, |kind, output| (kind, output)).keep_if(|(_, output)| !output.is_empty()), Files.new(0))
	texture_count = Sheets.textures(sheets).len()
	pages_from = |first_sheet| Atlas.pages(pictures.map(|p| p.image), page.to_u64(), first_sheet)
	picture_count = texture_count + pages_from(0).textures.len()
	outputs = encoded.drop_first(kinds.len())
	if outputs.len() != picture_count + sounds.len() {
		return Err([{ file: "", text: "The encoders have not run for each picture and sound of the pack ${name}." }])
	}
	heard = sounds.map2(outputs.drop_first(picture_count), encoded_sound)
	unheard = heard.keep_oks(
		|r| match r {
			Err(problem) => Ok(problem)
			Ok(_) => Err({})
		},
	)
	if !unheard.is_empty() {
		return Err(unheard)
	}
	(f2, sound_rows) = heard.keep_oks(|r| r).fold(
		(f1, []),
		|(f, list), s| {
			(next, section) = f.raw(s.bytes)
			(next, list.append({ section, ns: s.ns, mode: if (s.ns > stream_over_ns) Stream else Memory }))
		},
	)
	(f3, font_rows) = stored(f2, fonts.map(|f| f.bytes))
	(f4, data_rows) = stored(f3, data.map(|d| d.bytes))
	broken = |Damaged(id)| [{ file: file_with(read, id), text: "A picture of the file is damaged, or has a form that the encoder does not read." }]
	textures = sheets.finish(outputs.take_first(texture_count), { first: f4, later: Files.new(if (f4.bytes().is_empty()) 0 else 1) }) ? broken
	mesh_bytes = textures.files.first.bytes()
	pages = pages_from(textures.sheets.len().to_u32_wrap())
	atlas = Atlas.finish(pages.textures, outputs.take_first(picture_count).drop_first(texture_count), textures.files.later) ? broken
	model_rows = models.map(
		|m| match m.group {
			Ok(g) => { ..m.row, sheet: textures.firsts.get(g) ?? Pack.no_sheet }
			Err(None) => m.row
		},
	)
	clip_id = |i| i.to_u32_wrap()
	names = models.map_with_index(|m, i| { name: m.name, from: m.path, value: Model(i.to_u32_wrap()) })
		.concat(models.map_with_index(|m, i| m.sockets.map_with_index(|s, k| { name: Names.value(s), from: m.path, value: Socket({ model: i.to_u32_wrap(), index: k.to_u32_wrap() }) })).join())
		.concat(clips.map_with_index(|c, i| { name: c.name, from: c.path, value: Clip({ index: clip_id(i), seconds: c.row.seconds, loops: c.row.loops, pace: c.pace }) }))
		.concat(marker_names(clips.map(|c| { path: c.path, markers: c.row.markers })))
		.concat(mask_names.map_with_index(|n, i| { name: n, from: "", value: Mask((1.U32).shl_wrap(i.to_u8_wrap())) }))
		.concat(pictures.map_with_index(|p, i| { name: p.name, from: p.path, value: Image(i.to_u32_wrap()) }))
		.concat(sounds.map_with_index(|s, i| { name: s.name, from: s.path, value: Sound(i.to_u32_wrap()) }))
		.concat(fonts.map_with_index(|f, i| { name: f.name, from: f.path, value: Font(i.to_u32_wrap()) }))
		.concat(data.map_with_index(|d, i| { name: d.name, from: d.path, value: Data(i.to_u32_wrap()) }))
	check_names(names)?
	picture_bytes = atlas.files.bytes()
	file_of = |bytes, ending_, variant| { path: "${name}.${Files.id_of(bytes)}.${ending_}", bytes, variant }
	files = [file_of(mesh_bytes, "pack", Any), file_of(picture_bytes, "tex", Any)].keep_if(|f| !f.bytes.is_empty())
	asset_names = models.join_map(|m| [m.name].concat(m.sockets.map(Names.value)))
		.concat(pictures.map(|p| p.name))
		.concat(sounds.map(|s| s.name))
		.concat(fonts.map(|f| f.name))
		.concat(clips.map(|c| c.name))
		.concat(data.map(|d| d.name))
	entry = {
		name,
		ids: Pack.ids_hash(asset_names.concat(names.keep_oks(value_text))),
		needs: [],
		files: files.map(|f| { variant: f.variant, path: f.path, size: f.bytes.len() }),
		blocks,
		sheets: textures.sheets.concat(atlas.sheets),
		models: model_rows,
		images: pages.places,
		sounds: sound_rows,
		fonts: font_rows,
		clips: clips.map(|c| c.row),
		data: data_rows,
	}
	match Pack.write_index({ packs: [entry] }) {
		Err(BadIndex(why)) => Err([{ file: "", text: sentence("the ${why}") }])
		Ok(_) => Ok({ entry, files: files.map(|f| { path: f.path, bytes: f.bytes }), names, warnings: $warnings.concat(heard.keep_oks(|r| r).keep_if(|s| s.warning != "").map(|s| { file: s.path, text: sentence(s.warning) })) })
	}
}

sounds_of : List(Read) -> List({ path : Str, name : Str, bytes : List(U8) })
sounds_of = |read| read.keep_oks(
	|{ path, asset }| match asset {
		Sound(s) => Ok({ path, name: s.name, bytes: s.bytes })
		_ => Err({})
	},
)

encoded_sound : { path : Str, name : Str, bytes : List(U8) }, List(U8) -> Try({ path : Str, bytes : List(U8), ns : U64, warning : Str }, Bake.Problem)
encoded_sound = |{ path, bytes, name: _ }, output| {
	made = if (output.is_empty()) Sounds.length_ns(bytes).map_ok(|ns| { bytes, ns, warning: "" }) else Encode.sound_of(output)
	match made {
		Ok(s) => Ok({ path, bytes: s.bytes, ns: s.ns, warning: s.warning })
		Err(Refused(why)) => Err({ file: path, text: sentence(why) })
		Err(Broken) => Err({ file: path, text: "The output of the encoder of sounds is broken." })
	}
}

# A longer sound is played from its file and not decoded into memory.
stream_over_ns : U64
stream_over_ns = 10_000_000_000

stored : Files, List(List(U8)) -> (Files, List(Pack.Section))
stored = |files, parts| parts.fold(
	(files, []),
	|(f, list), part| {
		(next, section) = f.small(part)
		(next, list.append(section))
	},
)

# What the model `i` has besides colours: the first such material and its map.
richer_text : List(Read), U64 -> Str
richer_text = |read, i| {
	models = read.join_map(
		|{ asset, .. }| match asset {
			Scene(made) => made.models
			_ => []
		},
	)
	map_of = |c| if (c.normal_map.is_ok()) Ok("a normal map") else if (c.rough_map.is_ok()) Ok("a map of roughness") else if (c.shade_map.is_ok()) Ok("a map of occlusion") else if (Coat.weight_map(c).is_ok()) Ok("a map of the light through it") else Err(None)
	coats = (models.get(i).map_ok(|m| m.materials) ?? []).map(|m| m.coat)
	coats.keep_oks(
		|c| match map_of(c) {
			Ok(map) => Ok("the material `${c.name}` has ${map}")
			Err(None) => Err({})
		},
	).first() ?? ""
}

images_of : Gltf.Made -> List(Sheets.Image)
images_of = |made| made.images.map(|i| { number: i.number, bytes: i.bytes, id: Files.id_of(i.bytes) })

# The textures of the models, then the pages of the sprites. None for models that `pack` refuses.
textures_of : List(Read), List(Sheets.Named), U32 -> List(Texture.Spec)
textures_of = |read, sets, page| {
	images = read.keep_oks(
		|{ asset, .. }| match asset {
			Picture(p) => Ok(p.image)
			_ => Err({})
		},
	)
	match sheets_of(read, sets, page) {
		Ok(s) => Sheets.textures(s).concat(Atlas.pages(images, page.to_u64(), 0).textures)
		Err(_) => []
	}
}

# The sets of all models, in the order of the files and of the models in them.
sheets_of : List(Read), List(Sheets.Named), U32 -> Try(Sheets, Bake.Problem)
sheets_of = |read, sets, page| {
	needs = read.join_map(
		|{ path, asset }| match asset {
			Scene(made) => {
				images = images_of(made)
				made.models.map(|m| (path, m.name, Sheets.need(m.materials.map(|c| { coat: c.coat, rect: c.rect }), made.set, images)))
			}
			_ => []
		},
	)
	problem = |path, name, why| { file: path, text: sentence("the model `${name}`: ${why}") }
	good = needs.map_try(|(path, name, need)| need.map_err(|Refused(why)| problem(path, name, why)))?
	at = |i, why| {
		(path, name, _) = needs.get(i) ?? ("", "", Err(Refused("")))
		problem(path, name, why)
	}
	unknown = read.keep_oks(
		|{ path, asset }| match asset {
			Scene({ set, .. }) if set != "" and !sets.any(|s| s.name == set) => Ok({ file: path, text: "The option `set` names `${set}`, which is not in the option `sets`." })
			_ => Err({})
		},
	)
	match unknown.first() {
		Ok(p) => return Err(p)
		Err(_) => {}
	}
	Sheets.of(good, sets, page).map_err(
		|e| match e {
			TooMany(i) => at(i, "it has more textures than the 256 pages of a set")
			Richer(i) => at(i, "${richer_text(read, i)}, and its set is of the kind Colour. Give it a set of the kind Pbr, or remove the map")
		},
	)
}

# The place of a material before its set is known.
nowhere : Sheets.Spot
nowhere = { maps: 0, x: 0, y: 0, width: 1, height: 1 }

# The file that has the picture `id`.
file_with : List(Read), Str -> Str
file_with = |read, id| read.find_first(
	|{ asset, .. }| match asset {
		Scene(made) => made.images.any(|i| Files.id_of(i.bytes) == id)
		Picture(p) => p.image.id == id
		_ => Bool.False
	},
).map_ok(|r| r.path) ?? ""

add_model : Pools, Gltf.Model, List(Sheets.Spot), List(Str) -> (Pools, Pack.Model)
add_model = |{ vertices, skinned, indices, materials, joints, keys }, m, spots, mask_names| {
	masks = m.masks.map(|k| { bit: (1.U32).shl_wrap((mask_names.find_first_index(|n| n == Names.value(k.name)) ?? 0).to_u8_wrap()), joints: k.joints })
	joint_rows = m.joints.map_with_index(
		|j, i| {
			groups = masks.fold(0.U32, |g, k| if (k.joints.contains(i.to_u32_wrap())) g.bitwise_or(k.bit) else g)
			{ ..j, groups }
		},
	)
	row = {
		..m.row,
		first_vertex: (if (m.row.skinned) skinned.len() // Vertex.skinned_bytes else vertices.len() // Vertex.bytes).to_u32_wrap(),
		first_material: (materials.len() // Pack.stride(Materials).to_u64()).to_u32_wrap(),
		first_joint: (joints.len() // 64).to_u32_wrap(),
		lods: m.row.lods.map(|l| { ..l, first_index: (indices.len() // 4).to_u32_wrap() + l.first_index }),
	}
	(
		{
			vertices: if (m.row.skinned) vertices else vertices.concat(m.vertices),
			skinned: if (m.row.skinned) skinned.concat(m.vertices) else skinned,
			indices: indices.concat(m.indices),
			materials: m.materials.map2(spots, |c, spot| (c, spot)).fold(materials, |out, (c, spot)| put_material(out, c, spot)),
			joints: joint_rows.fold(
				joints,
				|out, j| {
					at = out.len()
					PoseGpu.joint_put(out.concat(List.repeat(0, 64)), at, j)
				},
			),
			keys,
		},
		row,
	)
}

# The keys of the clips of a file, and the rows of the clips.
add_clips : Pools, List(Gltf.Clip) -> (Pools, List(Pack.Clip))
add_clips = |pools, clips| clips.fold(
	(pools, []),
	|(p, rows), c| ({ ..p, keys: p.keys.concat(c.keys) }, rows.append({ ..c.row, first_key: (p.keys.len() // 16).to_u32_wrap() })),
)

shape_of : Gltf.Model, Pack.Model, List({ number : U64, bytes : List(U8) }) -> Encode.Shape
shape_of = |m, row, images| {
	row,
	vertices: (m.vertices.len() // (if (row.skinned) Vertex.skinned_bytes else Vertex.bytes)).to_u32_wrap(),
	indices: (m.indices.len() // 4).to_u32_wrap(),
	spans: m.materials.map(|c| Encode.span(c.coat, c.rect, images)),
}

# The clips with a skeleton for each: that of its own file, or else the first one in the pack with
# as many joints. `NoSkeleton` when a clip has none.
motions_of : List({ path : Str, row : Pack.Clip }), List({ path : Str, row : Pack.Model }) -> Try(List(Encode.Motion), [NoSkeleton])
motions_of = |clips, models| clips.map_try(
	|c| {
		fitting = models.keep_if(|m| m.row.skinned and m.row.joints == c.row.joints)
		own = fitting.find_first(|m| m.path == c.path)
		model = (
			match own {
				Ok(m) => Ok(m)
				Err(_) => fitting.first()
			}
		) ? |_| NoSkeleton
		Ok({ row: c.row, first_joint: model.row.first_joint })
	},
)

EncodedKind : [Meshes, Motions]

# What the encoders make of these pools, in the order of the runs.
encoded_kinds : Pools, Try(List(Encode.Motion), [NoSkeleton]) -> List(EncodedKind)
encoded_kinds = |pools, motions| [(Meshes, !pools.indices.is_empty()), (Motions, !pools.keys.is_empty() and motions.is_ok())].keep_if(|(_, is_used)| is_used).map(|(kind, _)| kind)

put_material : List(U8), Gltf.Material, Sheets.Spot -> List(U8)
put_material = |out, { coat, cutoff, rect, other }, { maps, x, y, width, height }| {
	# The tint with the weight in alpha, then `reach`, `power` and `bend` of the light through the surface.
	through = match coat.scatter {
		NoScatter => [0, 0, 0, 0]
		Scatter(s) => [s.tint + 16777216 * (255 * s.weight + 0.5).to_u32_wrap()].concat([s.reach, s.power, s.bend].map(|n| n.to_f32_wrap().to_bits()))
	}
	numbers = |list| list.map(|n| n.to_f32_wrap().to_bits())
	other_bit = match other {
		Nothing => 0
		Wind => 0x80_0000
		Occlusion => 0x100_0000
	}
	# `Sheets` can leave a map of emitted light out. Without it the whole surface would glow.
	glow = if (coat.glow_map.is_err() or maps.bitwise_and(Sheets.has_glow) != 0) 1 else 0
	numbers([coat.emitted.r * glow, coat.emitted.g * glow, coat.emitted.b * glow])
		.concat([coat.base])
		.concat(numbers([coat.rough, coat.metal, cutoff]))
		.concat([maps + other_bit])
		.concat(numbers([x + rect.u0 * width, y + rect.v0 * height, (rect.u1 - rect.u0) * width, (rect.v1 - rect.v0) * height]))
		.concat(through)
		.fold(out, |o, w| o.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap()))
}

blocks_of : Pools, List((EncodedKind, List(U8))), Files -> (Files, List(Pack.Block))
blocks_of = |{ vertices, skinned, indices, materials, joints, keys }, encoded, files| {
	output = |kind| encoded.find_first(|(k, _)| k == kind).map_ok(|(_, bytes)| bytes)
	meshes = output(Meshes) ?? []
	slices = Encode.slices(meshes)
	(f0, whole) = match slices {
		Ok({ bytes, .. }) => files.encoded(bytes, 0)
		Err(Broken) => (files, { file: 0, at: 0, len: 0, size: 0, codec: Raw })
	}
	# The section of a pool that an encoder made. The slices of a mesh lie in `whole`.
	coded = |pool| match (pool, slices) {
		(Vertices, Ok(s)) => Ok(s.vertices)
		(Skinned, Ok(s)) => Ok(s.skinned)
		(Indices, Ok(s)) => Ok(s.indices)
		_ => Err(None)
	}
	parts : List((Pack.Pool, List(U8)))
	parts = [(Vertices, vertices), (Skinned, skinned), (Indices, indices), (Materials, materials), (Joints, joints), (Keys, keys)]
	parts.keep_if(|(_, bytes)| !bytes.is_empty()).fold(
		(f0, []),
		|(f, list), (pool, bytes)| {
			(next, section) = match (pool, coded(pool), output(Motions)) {
				(_, Ok((at, len)), _) => (f, { ..whole, at: whole.at + at, len, size: bytes.len() })
				(Keys, _, Ok(slice)) => f.encoded(slice, bytes.len())
				_ => f.small(bytes)
			}
			(next, list.append({ pool, count: (bytes.len() // Pack.stride(pool).to_u64()).to_u32_wrap(), section }))
		},
	)
}

# One constant for each name of a marker, with its times in all clips.
marker_names : List({ path : Str, markers : List(Pack.Marker) }) -> List(Bake.Named)
marker_names = |clips| {
	all = clips.map_with_index(|c, i| c.markers.map(|m| { name: Names.value(m.name), from: c.path, mark: { clip: i.to_u32_wrap(), at: m.at } })).join()
	names = all.fold([], |list, m| if (list.contains(m.name)) list else list.append(m.name))
	names.map(
		|name| {
			own = all.keep_if(|m| m.name == name)
			{ name, from: (own.first() ?? { name, from: "", mark: { clip: 0, at: 0 } }).from, value: Marker(own.map(|m| m.mark)) }
		},
	)
}

# The text of a value that the app has as a constant, for the hash of the names.
value_text : Bake.Named -> Try(Str, [None])
value_text = |{ name, value, .. }| match value {
	Clip({ seconds, loops, pace, index: _ }) => Ok("clip ${name} ${seconds.to_bits().to_str()} ${if (loops) "loops" else "ends"} ${pace.to_bits().to_str()}")
	Marker(marks) => Ok("marker ${name} ${Str.join_with(marks.map(|m| "${m.clip.to_str()}:${m.at.to_bits().to_str()}"), " ")}")
	Mask(bits) => Ok("mask ${name} ${bits.to_str()}")
	_ => Err(None)
}

what : Bake.Value -> Str
what = |value| match value {
	Model(_) => "a model"
	Image(_) => "an image"
	Sound(_) => "a sound"
	Font(_) => "a font"
	Data(_) => "data"
	Clip(_) => "a clip"
	Marker(_) => "a marker"
	Socket(_) => "a socket"
	Mask(_) => "a mask"
}

# Every asset of a pack is a constant of one module, so each name is there once.
check_names : List(Bake.Named) -> Try({}, List(Bake.Problem))
check_names = |names| {
	sorted = names.sort_with(|a, b| order_of(a.name.to_utf8(), b.name.to_utf8()))
	pairs = sorted.map2(sorted.drop_first(1), |a, b| (a, b))
	twice = pairs.keep_if(|(a, b)| a.name == b.name).map(
		|(a, b)| { file: b.from, text: "The name `${b.name}` is taken twice in the pack: ${what(a.value)} of `${a.from}` and ${what(b.value)} of `${b.from}`. Give one of them another name, or move its file to another folder." },
	)
	empty = names.keep_if(|n| n.name == "").map(|n| { file: n.from, text: "${sentence(what(n.value)).drop_suffix(".")} has a name with no letter or digit of ASCII." })
	all = twice.concat(empty)
	if (all.is_empty()) Ok({}) else Err(all)
}

# Tests. The file `hero` has a square of two triangles with 1 joint for its lower corners and 1
# for its upper ones, a socket, a mask, two textures and three clips.

le32 : U32 -> List(U8)
le32 = |w| [w.to_u8_wrap(), w.shr_zf_wrap(8).to_u8_wrap(), w.shr_zf_wrap(16).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]

floats : List(F32) -> List(U8)
floats = |list| list.join_map(|x| le32(x.to_bits()))

# With one other byte, because a map of one colour is a number of its material.
test_png : U8 -> List(U8)
test_png = |shade| Png.encode({ width: 4, height: 4, rgba: List.repeat(shade, 63).append(shade + 1) })

# A WAV file of 8 kHz with `size` bytes of silence in 16 bits.
test_wav : U32 -> List(U8)
test_wav = |size| "RIFF....WAVEfmt ".to_utf8().concat([16.U32, 0x0001_0001, 8000, 16000, 0x0010_0002].join_map(le32)).concat("data".to_utf8()).concat(le32(size)).concat(List.repeat(0, size.to_u64()))

# The binary parts of `hero`, in the order of its buffer views.
hero_parts : List(List(U8))
hero_parts = [
	floats([-1, 0, 0, 1, 0, 0, 1, 2, 0, -1, 2, 0]),
	floats([0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1]),
	floats([0, 1, 1, 1, 1, 0, 0, 0]),
	[0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0],
	floats([1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0]),
	floats([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, -1, 0, 1]),
	[0, 0, 1, 0, 2, 0, 0, 0, 2, 0, 3, 0],
	floats([0, 1]),
	floats([0, 0, 0, 1, 0, 0, 0.70710677, 0.70710677]),
	floats([0, 0, 0, 0, 3, 0]),
	test_png(200),
	test_png(90),
]

hero_json : Str
hero_json = json_of(hero_parts)

json_of : List(List(U8)) -> Str
json_of = |own_parts| {
	(views, size) = own_parts.fold(
		([], 0.U64),
		|(list, at), p| (list.append("{\"buffer\":0,\"byteOffset\":${at.to_str()},\"byteLength\":${p.len().to_str()}}"), at + p.len()),
	)
	accessor = |view, type, count, kind| "{\"bufferView\":${view},\"componentType\":${kind},\"count\":${count},\"type\":\"${type}\"}"
	accessors = [
		accessor("0", "VEC3", "4", "5126"),
		accessor("1", "VEC3", "4", "5126"),
		accessor("2", "VEC2", "4", "5126"),
		accessor("3", "VEC4", "4", "5121"),
		accessor("4", "VEC4", "4", "5126"),
		accessor("5", "MAT4", "2", "5126"),
		accessor("6", "SCALAR", "6", "5123"),
		accessor("7", "SCALAR", "2", "5126"),
		accessor("8", "VEC4", "2", "5126"),
		accessor("9", "VEC3", "2", "5126"),
	]
	clip = |name, path, output, extras| "{\"name\":\"${name}\",\"channels\":[{\"sampler\":0,\"target\":{\"node\":2,\"path\":\"${path}\"}}],\"samplers\":[{\"input\":7,\"output\":${output}}]${extras}}"
	clips = [
		clip("Rig|Walk_loop", "rotation", "8", ",\"extras\":{\"markers\":{\"step\":[0.25,0.75]}}"),
		clip("Rig|Wave", "rotation", "8", ",\"extras\":{\"markers\":{\"step\":0.5}}"),
		clip("Rig|Jump", "translation", "9", ""),
	]
	"{\"asset\":{\"version\":\"2.0\"},\"scene\":0,\"scenes\":[{\"nodes\":[0,1]}],\"nodes\":[{\"name\":\"Body\",\"mesh\":0,\"skin\":0},{\"name\":\"Hips\",\"children\":[2]},{\"name\":\"Chest\",\"translation\":[0,1,0],\"children\":[3],\"extras\":{\"mask\":\"upper\"}},{\"name\":\"socket_hand\",\"translation\":[0.5,0,0]}],\"skins\":[{\"joints\":[1,2],\"inverseBindMatrices\":5}],\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0,\"NORMAL\":1,\"TEXCOORD_0\":2,\"JOINTS_0\":3,\"WEIGHTS_0\":4},\"indices\":6,\"material\":0}]}],\"materials\":[{\"name\":\"Skin\",\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0},\"metallicFactor\":0,\"roughnessFactor\":0.5},\"normalTexture\":{\"index\":1}}],\"textures\":[{\"source\":0},{\"source\":1}],\"images\":[{\"bufferView\":10,\"mimeType\":\"image/png\"},{\"bufferView\":11,\"mimeType\":\"image/png\"}],\"animations\":[${Str.join_with(clips, ",")}],\"accessors\":[${Str.join_with(accessors, ",")}],\"bufferViews\":[${Str.join_with(views, ",")}],\"buffers\":[{\"byteLength\":${size.to_str()}}]}"
}

glb_of : Str, List(U8) -> List(U8)
glb_of = |json, bin| {
	padded = json.to_utf8().concat(List.repeat(' ', (4 - json.count_utf8_bytes() % 4) % 4))
	whole = bin.concat(List.repeat(0, (4 - bin.len() % 4) % 4))
	size = (28 + padded.len() + whole.len()).to_u32_wrap()
	[le32(0x4654_6C67), le32(2), le32(size), le32(padded.len().to_u32_wrap()), le32(0x4E4F_534A), padded, le32(whole.len().to_u32_wrap()), le32(0x004E_4942), whole].join()
}

hero : List(U8)
hero = glb_of(hero_json, hero_parts.join())

# `hero` with one text of its JSON changed, which must be there.
changed : Str, Str -> List(U8)
changed = |old, new| {
	expect hero_json.contains(old)
	glb_of(Str.join_with(hero_json.split_on(old), new), hero_parts.join())
}

bake_one : List(U8), Gltf.Options -> Try(Bake.Packed, List(Bake.Problem))
bake_one = |bytes, how| bake_plain({ name: "yard", folder: "art/yard", files: [{ path: "art/yard/hero.glb", bytes }], options: { files: [{ file: "art/yard/hero.glb", how }] } })

# Only the pictures have an output, a slice with their number.
bake_plain : Bake.Input -> Try(Bake.Packed, List(Bake.Problem))
bake_plain = |input| Bake.pack(input, Bake.runs(input).map_with_index(|r, i| if (r.args.first() == Ok("picture")) [0, 0, 0, 0, i.to_u8_wrap()] else []))

upto : U64 -> List(U64)
upto = |n| List.repeat({}, n).map_with_index(|_, i| i)

# The bytes of a section.
body_of : Bake.Packed, Pack.Section -> List(U8)
body_of = |p, s| {
	stored_ = (p.files.get(s.file.to_u64()) ?? { path: "", bytes: [] }).bytes.sublist({ start: s.at, len: s.len })
	if (s.codec == Deflate) Flate.inflate(stored_, s.size) ?? [] else stored_
}

pool_of : Bake.Packed, Pack.Pool -> List(U8)
pool_of = |p, pool| match p.entry.blocks.find_first(|b| b.pool == pool) {
	Ok(b) => body_of(p, b.section)
	Err(_) => []
}

name_list : Bake.Packed -> List(Str)
name_list = |p| p.names.map(|n| n.name)

# The whole message of the only problem.
problem_of : Try(Bake.Packed, List(Bake.Problem)) -> Str
problem_of = |r| match r {
	Err([{ file, text }]) => "${file}: ${text}"
	Err(list) => "${list.len().to_str()} problems"
	Ok(_) => "no problem"
}

# A skinned model with three clips and two textures: `Library` reads the index, and the numbers
# are those of the file. The place of a socket is in the space of the model.
expect {
	p = bake_one(hero, {})?
	i = Bake.index([p.entry])?
	lib = Library.new({ ..Library.defaults, packs: [{ id: 1, ids: p.entry.ids }] }).indexed(i.bytes)
	m = p.entry.models.first()?
	lib.is_ok()
		and name_list(p) == ["hero", "hand", "walk", "wave", "jump", "step", "upper"]
		and p.warnings == []
		and p.files.map(|f| f.path.drop_prefix("yard.").count_utf8_bytes()) == [37]
		and p.files.map(|f| f.bytes.len()) == p.entry.files.map(|f| f.size)
		and m.skinned and m.joints == 2 and m.kind == 0 and m.casts and m.extent == 3.9998779296875 and m.sheet == 0
		and (m.cx, m.cy, m.cz) == (0, 1, 0)
		and m.lods == [{ first_index: 0, index_count: 6, error: 0, hero_count: 0 }]
		and m.sockets == [{ joint: 1, x: 0.5, y: 1, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }]
		and p.entry.sheets.map(|s| (s.width, s.height, s.layers)) == [(4, 4, 1), (4, 4, 1)]
		and p.entry.sheets.join_map(|s| s.variants.map(|v| v.format)) == [Colour, Normal]
}

# Each picture is a run with the bytes of its file, and its slice is in the pack.
expect {
	input : Bake.Input
	input = { name: "yard", folder: "art/yard", files: [{ path: "art/yard/hero.glb", bytes: hero }, { path: "art/yard/coin.png", bytes: test_png(7) }], options: {} }
	p = bake_plain(input)?
	pictures = Bake.runs(input).drop_first(2)
	pictures.map(|r| r.args) == [["picture", "colour"], ["picture", "normal"], ["picture", "pixels"]]
		and pictures.map2([200, 90, 7], |r, shade| r.input.take_last(test_png(shade).len()) == test_png(shade)).all(|ok| ok)
		and p.entry.sheets.join_map(|s| s.variants.join_map(|v| v.layers.map(|l| (body_of(p, l), l.codec, l.size)))) == [([2], Packed, 84), ([3], Packed, 84), ([4], Packed, 64)]
}

# Each sound is a run with its quality, behind those of the pictures. Its output goes into the pack, or the file
# where the output is empty.
expect {
	second = test_wav(8000)
	input : Bake.Input
	input = {
		name: "yard",
		folder: "art/yard",
		files: [{ path: "art/yard/boom.wav", bytes: test_wav(16000) }, { path: "art/yard/coin.png", bytes: test_png(7) }, { path: "art/yard/tick.flac", bytes: second }],
		options: { sounds: [{ file: "art/yard/tick.flac", quality: High }] },
	}
	reply = |form, text| [form, 5, 2, text.count_utf8_bytes().to_u32_wrap()].join_map(le32).concat(text.to_utf8())
	picture = [0, 0, 0, 0, 1]
	said = |outputs| problem_of(Bake.pack(input, outputs))
	p = Bake.pack(input, [picture, reply(2, "it is loud").concat([1, 2, 3]), []])?
	Bake.runs(input).map(|r| (r.tool, r.args)) == [("boink-pack", ["picture", "pixels"]), ("boink-sound", ["normal"]), ("boink-sound", ["high"])]
		and Bake.runs(input).last().map_ok(|r| r.input) == Ok(second)
		and p.entry.sounds.map(|s| (body_of(p, s.section), s.ns, s.mode)) == [([1, 2, 3], 8_589_934_597, Memory), (second, 500_000_000, Memory)]
		and p.warnings == [{ file: "art/yard/boom.wav", text: "It is loud." }]
		and said([picture, reply(0, "it has no sound"), []]) == "art/yard/boom.wav: It has no sound."
		and said([picture, [1], []]).starts_with("art/yard/boom.wav: The output")
		and said([picture, []]).contains("have not run") and said([picture]).contains("have not run") and said([picture, [], [], []]).contains("have not run")
}

# A damaged picture names its file, and a picture without an output is no pack.
expect {
	input : Bake.Input
	input = { name: "yard", folder: "art/yard", files: [{ path: "art/yard/hero.glb", bytes: hero }, { path: "art/yard/coin.png", bytes: test_png(7) }], options: {} }
	good : List(U8)
	good = [0, 0, 0, 0, 1]
	said : List(List(U8)) -> Str
	said = |outputs| problem_of(Bake.pack(input, [[], []].concat(outputs)))
	said([good, [0, 0, 0, 0], good]).starts_with("art/yard/hero.glb: A picture") and said([good, good, [0, 0, 0, 0]]).starts_with("art/yard/coin.png: A picture") and said([good, good]).contains("have not run") and said([]).contains("have not run")
}

# The runs of the encoders: the model with its 4 vertices and 6 indices, steps of 4 for its positions, 10 bits
# for normals and 8 for a picture of 4 texels. Then the skeleton and the three clips.
expect {
	runs = Bake.runs({ name: "yard", folder: "art/yard", files: [{ path: "art/yard/hero.glb", bytes: hero }], options: {} })
	number = |list, k| U32.from_le_bytes(list, 4 * k) ?? 0
	p = bake_one(hero, {})?
	match runs {
		[mesh, motion, _, _] => mesh.args == ["mesh"] and motion.args == ["motion"]
			and upto(12).map(|k| number(mesh.input, k)) == [1, 0, 112, 24, 4, 6, 1, 2, 10, 8, 8, 256]
			and mesh.input.drop_first(48) == pool_of(p, Skinned).concat(pool_of(p, Indices))
			and upto(9).map(|k| number(motion.input, k)) == [1, 3, 186 * 16, 128, 112, 0, 4, 0, (3.9998779296875.F32).to_bits()]
			and upto(5).map(|k| number(motion.input, 9 + k)) == [31, 2, 0, 1, (1.F32).to_bits()]
			and motion.input.drop_first(96) == pool_of(p, Keys).concat(pool_of(p, Joints)).concat(pool_of(p, Skinned))
		_ => Bool.False
	}
}

# A pack with the outputs of the encoders: the slices of a mesh overlap, and the materials and joints are as before.
expect {
	slice = |n| List.repeat(n, 10)
	mesh = [0, 6, 6, 9, 8, 7].join_map(le32).concat(slice(5).concat(slice(6)))
	input : Bake.Input
	input = { name: "yard", folder: "art/yard", files: [{ path: "art/yard/hero.glb", bytes: hero }], options: {} }
	picture = [0, 0, 0, 0, 1]
	p = Bake.pack(input, [mesh, slice(7), picture, picture])?
	plain = Bake.pack(input, [[], [], picture, picture])?
	packed = p.entry.blocks.keep_if(|b| b.section.codec == Packed).map(|b| (b.pool, body_of(p, b.section), b.section.size, b.count))
	packed == [(Skinned, List.repeat(5, 4).concat(List.repeat(6, 5)), 112, 4), (Indices, [5, 5].concat(List.repeat(6, 5)), 24, 6), (Keys, slice(7), 2976, 186)]
		and pool_of(p, Joints) == pool_of(plain, Joints) and pool_of(p, Materials) == pool_of(plain, Materials)
		and p.entry.ids == plain.entry.ids and Bake.index([p.entry]).is_ok()
}

# A clip goes with the skeleton of its file, or else with one that has as many joints.
expect {
	p = bake_one(hero, {})?
	(model, clip) = (p.entry.models.first()?, p.entry.clips.first()?)
	models = [{ path: "a", row: { ..model, first_joint: 0 } }, { path: "b", row: { ..model, first_joint: 2 } }, { path: "c", row: { ..model, first_joint: 4, joints: 5 } }]
	joints_of = |path, joints| motions_of([{ path, row: { ..clip, joints } }], models).map_ok(|list| list.map(|m| m.first_joint))
	joints_of("b", 2) == Ok([2]) and joints_of("d", 2) == Ok([0]) and joints_of("a", 5) == Ok([4]) and joints_of("a", 3) == Err(NoSkeleton)
}

# The clips: the last pose of a loop is the first one, and the other one ends in its last key.
# Joint 1 turns by a quarter around z, 1 m above joint 0.
expect {
	p = bake_one(hero, {})?
	keys = pool_of(p, Keys)
	short = |clip, pose, joint, k| {
		row = p.entry.clips.get(clip) ?? { seconds: 0, loops: False, joints: 0, keys_per_second: 0, first_key: 0, samples: 0, extent: 0, markers: [] }
		at = 16 * (row.first_key.to_u64() + pose * 2 + joint) + 2 * k
		U16.from_le_bytes(keys, at) ?? 0
	}
	p.entry.clips.map(|c| (c.seconds, c.loops, c.samples, c.first_key, c.extent)) == [(1, True, 31, 0, 1), (1, False, 31, 62, 1), (1, False, 31, 124, 3)]
		and p.entry.clips.map(|c| c.markers) == [[{ name: "step", at: 0.25 }, { name: "step", at: 0.75 }], [{ name: "step", at: 0.5 }], []]
		and [2, 3, 5, 7].map(|k| short(0, 30, 1, k)) == [0, 32767, 32767, 8192]
		and [2, 3, 5, 7].map(|k| short(1, 30, 1, k)) == [23170, 23170, 32767, 8192]
		and [3, 5, 7].map(|k| short(2, 0, 1, k)) == [32767, 0, 8192]
		and [3, 5, 7].map(|k| short(2, 30, 1, k)) == [32767, 32767, 8192]
}

# The radius covers the highest pose: the upper corners at (1, 4, 0) from the middle (0, 1, 0).
expect {
	p = bake_one(hero, {})?
	(p.entry.models.first()?).radius >= 3.1622
}

# The markers, clips and masks as constants.
expect {
	p = bake_one(hero, {})?
	value = |name| p.names.find_first(|n| n.name == name).map_ok(|n| n.value)
	value("step") == Ok(Marker([{ clip: 0, at: 0.25 }, { clip: 0, at: 0.75 }, { clip: 1, at: 0.5 }]))
		and value("walk") == Ok(Clip({ index: 0, seconds: 1, loops: True, pace: 0 }))
		and value("hand") == Ok(Socket({ model: 0, index: 0 }))
		and value("upper") == Ok(Mask(1))
		and U32.from_le_bytes(pool_of(p, Joints), 0) == Ok(0)
		and U32.from_le_bytes(pool_of(p, Joints), 64) == Ok(1)
		and U32.from_le_bytes(pool_of(p, Joints), 68) == Ok(0)
}

# The row of the material: roughness, metal, the layer with the bits of its two maps, and the
# rectangle of the texture coordinates.
expect {
	p = bake_one(hero, {})?
	row = pool_of(p, Materials)
	words = upto(16).map(|k| U32.from_le_bytes(row, 4 * k) ?? 0)
	row.len() == 64 and words.sublist({ start: 3, len: 5 }) == [0xFFFF_FFFF, (0.5.F32).to_bits(), 0, 0, 0x30000] and words.drop_first(8) == [0, 0, (1.F32).to_bits(), (1.F32).to_bits(), 0, 0, 0, 0]
}

# `hero` with a colour and the numbers 1, 0, 0 and 0 at its vertices for each attribute of `names`.
with_attributes : List(Str), Str -> List(U8)
with_attributes = |names, material| {
	expect hero_json.contains("],\"bufferViews\":[")
	more = ",{\"bufferView\":4,\"componentType\":5126,\"count\":4,\"type\":\"SCALAR\"},{\"bufferView\":3,\"componentType\":5121,\"normalized\":true,\"count\":4,\"type\":\"VEC4\"}],\"bufferViews\":["
	json = Str.join_with(hero_json.split_on("],\"bufferViews\":["), more)
	named = Str.join_with(json.split_on("\"NORMAL\":1,"), "\"NORMAL\":1,\"COLOR_0\":11,${Str.join_with(names.map(|n| "\"${n}\":10,"), "")}")
	glb_of(Str.join_with(named.split_on("\"name\":\"Skin\","), "\"name\":\"Skin\",${material}"), hero_parts.join())
}

# The share of the team and the last byte of the vertices, with the bit in the material that says
# what the last byte is. A vertex has no room for wind and occlusion together.
expect {
	made = |names| bake_one(with_attributes(names, ""), {})
	bytes = |p| upto(4).map(|k| Vertex.read(pool_of(p, Skinned), Vertex.skinned_bytes * k)).map(|v| (v.team, v.other))
	maps = |p| (U32.from_le_bytes(pool_of(p, Materials), 28) ?? 0).bitwise_and(0x180_0000)
	(team, wind, dark) = (made(["_TEAM"])?, made(["_WIND"])?, made(["_TEAM", "_OCCLUSION"])?)
	bytes(team) == [(255, 255), (0, 255), (0, 255), (0, 255)] and maps(team) == 0
		and bytes(wind) == [(255, 255), (255, 0), (255, 0), (255, 0)] and maps(wind) == 0x80_0000
		and bytes(dark) == [(255, 255), (0, 0), (0, 0), (0, 0)] and maps(dark) == 0x100_0000
		and problem_of(made(["_WIND", "_OCCLUSION"])).contains("he material `Skin` has the vertex attributes _WIND and _OCCLUSION")
}

# A vertex keeps no opacity: its alpha says that it is opaque, and a material that shows opacity
# gives a warning with the name of the file.
expect {
	made = |material| bake_one(with_attributes([], material), {}).map_ok(
		|p| (Vertex.read(pool_of(p, Skinned), 0).colour // 0x100_0000, p.warnings.keep_if(|w| w.text.contains("alpha below 1")).map(|w| w.file)),
	)
	made("") == Ok((0, []))
		and made("\"alphaMode\":\"BLEND\",") == Ok((0, ["art/yard/hero.glb"]))
		and made("\"alphaMode\":\"MASK\",") == Ok((0, ["art/yard/hero.glb"]))
		and Vertex.read(pool_of(bake_one(hero, {})?, Skinned), 0).colour == 0x00FF_FFFF
}

# A material with `scatter` has its type and the opacity of the file, here 0, in each vertex, and its numbers in the row.
expect {
	made = |scatter| bake_one(with_attributes([], "\"alphaMode\":\"BLEND\","), { materials: [{ name: "Skin", scatter }] })
	alphas = |p| upto(4).map(|k| Vertex.read(pool_of(p, Skinned), Vertex.skinned_bytes * k).colour // 0x100_0000)
	words = |p| [48.U64, 52, 56, 60].map(|at| U32.from_le_bytes(pool_of(p, Materials), at) ?? 0)
	bits = |list| list.map(|n| F32.to_bits(n))
	leaf = made(Leaf({ weight: Same(0.5), tint: 0x60_D0A8, power: 3, reach: 0.25 }))?
	alphas(leaf) == [1, 1, 1, 1] and words(leaf) == [0x8060_D0A8].concat(bits([0.25, 3, 0])) and leaf.warnings.all(|w| !w.text.contains("alpha below 1"))
		and alphas(made(Solid({}))?) == [64, 64, 64, 64] and words(made(Solid({}))?) == [0xFFFF_FFFF].concat(bits([0.1, 4, 0.3]))
		and alphas(made(Skin({}))?) == [128, 128, 128, 128] and words(made(Skin({}))?) == [0xFFA4_C8FF].concat(bits([0.0015, 1, 0]))
		and alphas(made(Skin({ hero: True }))?) == [192, 192, 192, 192]
		and words(bake_one(hero, {})?) == [0, 0, 0, 0]
}

# The triangles of hero skin are the last ones of their level, with their count. Plain skin stays in its place.
expect {
	attributes = "{\"attributes\":{\"POSITION\":0,\"NORMAL\":1,\"TEXCOORD_0\":2,\"JOINTS_0\":3,\"WEIGHTS_0\":4},\"indices\":6,\"material\":0}"
	expect hero_json.contains(attributes) and hero_json.contains("\"materials\":[")
	two = Str.join_with(hero_json.split_on(attributes), "${attributes},${Str.join_with(attributes.split_on("\"material\":0"), "\"material\":1")}")
	bytes = glb_of(Str.join_with(two.split_on("\"images\":["), "\"images\":[").replace_each("\"normalTexture\":{\"index\":1}}]", "\"normalTexture\":{\"index\":1}},{\"name\":\"Cloth\"}]"), hero_parts.join())
	made = |hero_| bake_one(bytes, { materials: [{ name: "Skin", scatter: Skin({ hero: hero_ }) }] })
	alphas = |p| [0.U64, 4].map(|k| Vertex.read(pool_of(p, Skinned), Vertex.skinned_bytes * k).colour // 0x100_0000)
	counts = |p| p.entry.models.join_map(|m| m.lods.map(|l| (l.index_count, l.hero_count)))
	(hero_skin, plain) = (made(Bool.True)?, made(Bool.False)?)
	counts(hero_skin) == [(12, 6)] and alphas(hero_skin) == [0, 255] and counts(plain) == [(12, 0)] and alphas(plain) == [191, 0]
}

# The picture of a weight is no sprite, and one that is not there or a wrong name or number stops the build.
expect {
	thin = { path: "art/yard/thin.png", bytes: test_png(90) }
	even = { path: "art/yard/even.png", bytes: Png.encode({ width: 4, height: 4, rgba: List.repeat(51, 64) }) }
	bake = |files, materials| bake_plain({ name: "yard", folder: "art/yard", files: files.append({ path: "art/yard/hero.glb", bytes: hero }), options: { files: [{ file: "art/yard/hero.glb", how: { materials } }] } })
	weighted = |files, file| bake(files, [{ name: "Skin", scatter: Leaf({ weight: Map(file) }) }])
	word = |p, at| U32.from_le_bytes(pool_of(p, Materials), at) ?? 0
	mapped = weighted([thin, even], "art/yard/thin.png")?
	folded = weighted([even], "art/yard/even.png")?
	name_list(mapped).contains("even") and !name_list(mapped).contains("thin")
		and word(mapped, 28).bitwise_and(0x60_0000) != 0 and word(mapped, 28).bitwise_and(0x4_0000) != 0
		and word(folded, 28).bitwise_and(0x60_0000) == 0 and word(folded, 48) == 0x33FF_FFFF
		and problem_of(weighted([], "art/yard/thin.png")).contains("names the picture art/yard/thin.png, which is not in the folder")
		and problem_of(bake([], [{ name: "Skni", tile: True }])).contains("names `Skni`. The file has the materials `Skin`")
		and problem_of(bake([], [{ name: "Skin", scatter: Skin({ weight: Same(2) }) }])).contains("`weight` is not from 0 to 1")
}

# A model with more materials than a vertex can name.
expect {
	most = Vertex.most_materials
	part = |k| "{\"attributes\":{\"POSITION\":0},\"material\":${k.to_str()}}"
	json = "{\"asset\":{\"version\":\"2.0\"},\"scenes\":[{\"nodes\":[0]}],\"nodes\":[{\"mesh\":0}],\"meshes\":[{\"primitives\":[${Str.join_with(upto(most + 1).map(part), ",")}]}],\"materials\":[${Str.join_with(upto(most + 1).map(|_| "{}"), ",")}]}"
	problem_of(bake_one(glb_of(json, []), {})).contains("4097 materials, and a vertex can name 4096")
}

# A map with one value everywhere is no map: its value goes into the row, and the pack has no sheet.
expect {
	flat = |r, g, b| Png.encode({ width: 4, height: 4, rgba: List.repeat([r, g, b, 255], 16).join() })
	parts = hero_parts.take_first(10).concat([flat(0, 255, 0), flat(128, 128, 255)])
	p = bake_one(glb_of(json_of(parts), parts.join()), {})?
	word = |k| U32.from_le_bytes(pool_of(p, Materials), 4 * k) ?? 0
	p.entry.sheets == [] and p.entry.models.map(|m| m.sheet) == [Pack.no_sheet] and (word(3), word(7)) == (0xFF00_FF00, 0)
}

# The options win over the file.
expect {
	p = bake_one(
		hero,
		{
			scale: 2,
			rate: 10,
			clips: [{ clip: "Wave", call: "Hello", loops: Bool.True, markers: [{ name: "top", at: [0.5] }] }],
			masks: [{ name: "All", node: "Hips" }],
			sockets: [{ name: "Head", node: "Chest" }],
		},
	)?
	m = p.entry.models.first()?
	m.extent == 7.999755859375 and p.entry.clips.map(|c| c.samples) == [11, 11, 11] and name_list(p) == ["hero", "head", "hand", "walk", "hello", "jump", "step", "top", "all", "upper"]
		and p.entry.clips.map(|c| c.loops) == [True, True, False]
		and p.names.keep_oks(
			|n| match n.value {
				Mask(bits) => Ok(bits)
				_ => Err({})
			},
		) == [1, 2]
		and U32.from_le_bytes(pool_of(p, Joints), 0) == Ok(1)
		and U32.from_le_bytes(pool_of(p, Joints), 64) == Ok(3)
}

# The option `pace` goes into the constant and the hash of the names, and a wrong one is refused.
expect {
	paced = |pace| bake_one(hero, { clips: [{ clip: "Walk", pace }] })
	p = paced(1.5)?
	p.names.map(|n| n.value).contains(Clip({ index: 0, seconds: 1, loops: True, pace: 1.5 })) and p.entry.ids != bake_one(hero, {})?.entry.ids
		and [-1, F64.nan, 1000000].all(|x| problem_of(paced(x)).contains("the option `pace`"))
}

# A kit: each node at the top is a model at its own origin.
expect {
	node = |name, x| "{\"name\":\"${name}\",\"mesh\":0,\"translation\":[${x},5,0]}"
	json = Str.join_with(hero_json.split_on("\"skin\":0"), "\"extras\":{}")
	head = "\"nodes\":[{\"name\":\"Body\",\"mesh\":0,\"extras\":{}}"
	both = Str.join_with(json.split_on(head), "\"nodes\":[${node("Crate", "7")}").split_on("{\"name\":\"Hips\",\"children\":[2]}")
	p = bake_one(glb_of(Str.join_with(both, node("Barrel", "-7")), hero_parts.join()), { kit: Bool.True })?
	name_list(p) == ["crate", "barrel"]
		and p.entry.models.map(|m| (m.cx, m.cy, m.first_vertex, m.first_material, m.skinned)) == [(0, 1, 0, 0, False), (0, 1, 4, 1, False)]
		and p.entry.models.map(|m| m.lods.map(|l| l.first_index)) == [[0], [6]]
		and p.entry.clips == []
		and p.warnings == [{ file: "art/yard/hero.glb", text: "The file is a kit, so its animations are left out." }]
}

# `hero` with the nodes `Man`, `Man_LOD2` and `Cart` on its skeleton, the second one with one of the two
# triangles. The hips lean, so a joint moves with its parent.
crowd : Str -> List(U8)
crowd = |coarse| {
	old = "\"nodes\":[{\"name\":\"Body\",\"mesh\":0,\"skin\":0},{\"name\":\"Hips\","
	expect hero_json.contains(old) and hero_json.contains("\"nodes\":[0,1]") and hero_json.contains("\"material\":0}]}]")
	node = |name, mesh, more| ",{\"name\":\"${name}\",\"mesh\":${mesh},\"skin\":0${more}}"
	tail = "\"extras\":{\"mask\":\"upper\"}},{\"name\":\"socket_hand\",\"translation\":[0.5,0,0]}"
	expect hero_json.contains(tail)
	fan = ",{\"primitives\":[{\"attributes\":{\"POSITION\":0,\"NORMAL\":1,\"TEXCOORD_0\":2,\"JOINTS_0\":3,\"WEIGHTS_0\":4},\"mode\":4,\"material\":0}]}]"
	json = [
		(old, "\"nodes\":[{\"name\":\"Man_LOD2\",\"mesh\":1,\"skin\":0${coarse}},{\"name\":\"Hips\",\"rotation\":[0,0,0.6,0.8],"),
		("\"nodes\":[0,1]", "\"nodes\":[0,1,4,5]"),
		("\"material\":0}]}]", "\"material\":0}]}${fan}"),
		(tail, "${tail}${node("Man", "0", "")}${node("Cart", "0", "")}"),
	].fold(hero_json, |text, (from, to)| Str.join_with(text.split_on(from), to))
	glb_of(json, hero_parts.join())
}

# The place in key `i` of a pack, whose translations are parts of `extent`.
place_in : Bake.Packed, U32, U32 -> Space.Place
place_in = |p, i, extent_bits| {
	keys = pool_of(p, Keys)
	half = |k| (U16.from_le_bytes(keys, 16 * i.to_u64() + 2 * k) ?? 0)
	part = |k| (if (half(k) > 32767) half(k).to_f64() - 65536 else half(k).to_f64()) / 32767
	extent = F32.from_bits(extent_bits).to_f64()
	{ qx: part(0), qy: part(1), qz: part(2), qw: part(3), x: part(4) * extent, y: part(5) * extent, z: part(6) * extent, s: half(7).to_f64() / 8192 }
}

# The models of a crowd have the levels of their nodes, one skeleton and one set of clips.
expect {
	p = bake_one(crowd(""), { crowd: Bool.True })?
	measured = bake_one(crowd(",\"extras\":{\"error\":0.25}"), { crowd: Bool.True })?
	lods = |made| made.entry.models.map(|m| m.lods)
	fine = { first_index: 0, index_count: 6, error: 0, hero_count: 0 }
	name_list(p) == ["man", "cart", "walk", "wave", "jump", "step", "upper"]
		and lods(measured) == [[fine, { first_index: 6, index_count: 3, error: 0.25, hero_count: 0 }], [{ ..fine, first_index: 9 }]]
		and lods(p).first()?.get(1)?.error > 0.1 and lods(p).first()?.get(1)?.error < 1
		and corner_list(p).take_first(9) == [0, 1, 2, 0, 2, 3, 4, 5, 6]
		and p.entry.models.map(|m| (m.skinned, m.joints)) == [(True, 2), (True, 2)]
		and upto(4).map(|j| U32.from_le_bytes(pool_of(p, Joints), 64 * j + 4)) == upto(4).map(|_| Ok(0xFFFF_FFFF))
		and problem_of(bake_one(crowd(""), { crowd: Bool.True, kit: Bool.True })).contains("do not go together")
		and problem_of(bake_one(changed("\"skin\":0", "\"extras\":{}"), { crowd: Bool.True })) != "no problem"
}

# In a crowd the joint with the largest weight of a vertex comes first, and in another file the order stays.
expect {
	leaning = glb_of(hero_json, (hero_parts.set(4, floats([1, 0, 0, 0, 1, 0, 0, 0, 0.25, 0.75, 0, 0, 1, 0, 0, 0])) ?? []).join())
	third = |p| pool_of(p, Skinned).sublist({ start: 28 * 2 + 20, len: 8 })
	third(bake_one(leaning, {})?) == [1, 0, 0, 0, 64, 191, 0, 0] and third(bake_one(leaning, { crowd: Bool.True })?) == [0, 1, 0, 0, 191, 64, 0, 0]
}

# A key of a crowd takes a point from the rest pose to where the chain of joints has it.
expect {
	plain = bake_one(crowd(""), {})?
	flat = bake_one(crowd(""), { crowd: Bool.True })?
	(a, b) = (plain.entry.clips.first()?, flat.entry.clips.first()?)
	rest_of = |j| {
		at = |k| F32.from_bits(U32.from_le_bytes(pool_of(plain, Joints), 64 * j + 8 + 4 * k) ?? 0).to_f64()
		{ qw: at(0), qx: at(1), qy: at(2), qz: at(3), s: at(4), x: at(5), y: at(6), z: at(7) }
	}
	point = { x: 0.5, y: 1.5, z: 0.25 }
	near = |k| {
		chain = Space.compose(place_in(plain, a.first_key + 2 * k, a.extent.to_bits()), place_in(plain, a.first_key + 2 * k + 1, a.extent.to_bits()))
		wanted = Space.apply(Space.compose(chain, rest_of(1)), point)
		Space.distance(wanted, Space.apply(place_in(flat, b.first_key + 2 * k + 1, b.extent.to_bits()), point)) < 0.001
	}
	a.samples == b.samples and [0, 7, 15, 30].all(near)
}

corner_list : Bake.Packed -> List(U32)
corner_list = |p| {
	list = pool_of(p, Indices)
	upto(list.len() // 4).map(|k| U32.from_le_bytes(list, 4 * k) ?? 0)
}

# A fan and a strip of the 4 vertices, a list with no indices, and lines.
expect {
	part = |text| bake_one(changed("\"indices\":6", text), {})
	fan = part("\"mode\":6")?
	strip = part("\"mode\":5")?
	list = part("\"mode\":4")?
	corner_list(fan) == [0, 1, 2, 0, 2, 3] and corner_list(strip) == [0, 1, 2, 2, 1, 3] and corner_list(list) == [0, 1, 2]
		and pool_of(fan, Skinned) == pool_of(bake_one(hero, {})?, Skinned)
		and problem_of(part("\"mode\":1")).contains("no triangles")
}

# A mesh without a skeleton. A mirror turns the triangles and the vertices, and the animations
# that move nothing give a warning.
expect {
	still = |more| bake_one(changed("\"skin\":0", more), {})
	plain = still("\"extras\":{}")?
	mirrored = still("\"scale\":[-1,1,1]")?
	x_of = |p, k| (U32.from_le_bytes(pool_of(p, Vertices), 20 * k) ?? 0).bitwise_and(0xFFFF)
	corner_list(plain) == [0, 1, 2, 0, 2, 3] and corner_list(mirrored) == [0, 1, 2, 0, 3, 1]
		and upto(4).map(|k| x_of(plain, k)) == [57344, 8192, 8192, 57344]
		and upto(4).map(|k| x_of(mirrored, k)) == [8192, 57344, 57344, 8192]
		and plain.entry.clips == [] and plain.warnings.len() == 3
		and plain.entry.models.map(|m| (m.skinned, m.joints, m.sockets)) == [(False, 0, [])]
}

# A node that moves and has a mesh is a joint, and a mesh beside it holds on to a joint that
# stands still.
expect {
	json = Str.join_with(hero_json.split_on("\"skin\":0"), "\"extras\":{}")
	p = bake_one(glb_of(Str.join_with(json.split_on("\"name\":\"Chest\""), "\"name\":\"Chest\",\"mesh\":0"), hero_parts.join()), {})?
	joint_at = |k| (pool_of(p, Skinned).get(28 * k + 20), pool_of(p, Skinned).get(28 * k + 24))
	p.entry.models.map(|m| m.joints) == [2] and p.entry.clips.map(|c| c.joints) == [2, 2, 2]
		and joint_at(0) == (Ok(1), Ok(255)) and joint_at(4) == (Ok(0), Ok(255))
		and p.entry.models.map(|m| m.extent) == [3.9998779296875]
}

# A scale above the skeleton goes into the places of the joints, so the keys keep the scale 1.
expect {
	json = Str.join_with(hero_json.split_on("\"name\":\"Hips\""), "\"name\":\"Hips\",\"scale\":[4,4,4]")
	p = bake_one(glb_of(json, hero_parts.join()), {})?
	keys = pool_of(p, Keys)
	short = |joint, k| U16.from_le_bytes(keys, 16 * joint + 2 * k) ?? 0
	p.entry.clips.take_first(1).map(|c| c.extent) == [4] and [short(0, 7), short(1, 7), short(1, 5)] == [8192, 8192, 32767]
}

# The kinds of materials: a mask with its limit, glass without a shadow, and two sides.
expect {
	kind = |text, how| {
		p = bake_one(changed("\"name\":\"Skin\"", text), how)?
		cutoff = F32.from_bits(U32.from_le_bytes(pool_of(p, Materials), 24) ?? 0)
		Ok(p.entry.models.map(|m| (m.kind, m.casts, cutoff)))
	}
	kind("\"alphaMode\":\"MASK\"", {}) == Ok([(1, True, 0.5)])
		and kind("\"alphaMode\":\"MASK\",\"alphaCutoff\":0.25", {}) == Ok([(1, True, 0.25)])
		and kind("\"alphaMode\":\"BLEND\"", {}) == Ok([(2, False, 0)])
		and kind("\"doubleSided\":true", {}) == Ok([(1, True, 0)])
		and kind("\"doubleSided\":true", { one_sided: Bool.True }) == Ok([(0, True, 0)])
}

# Emitted light with its strength, and the rectangle of coordinates that are moved and scaled.
expect {
	bright = bake_one(changed("\"name\":\"Skin\"", "\"emissiveFactor\":[1,0.5,0],\"extensions\":{\"KHR_materials_emissive_strength\":{\"emissiveStrength\":4}}"), {})?
	moved = Str.join_with(hero_json.split_on("{\"index\":0}"), "{\"index\":0,\"extensions\":{\"KHR_texture_transform\":{\"offset\":[0.5,0.25],\"scale\":[2,3]}}}")
	p = bake_one(glb_of(moved, hero_parts.join()), {})?
	number = |list, k| F32.from_bits(U32.from_le_bytes(list, 4 * k) ?? 0)
	upto(3).map(|k| number(pool_of(bright, Materials), k)) == [4, 2, 0]
		and [8, 9, 10, 11].map(|k| number(pool_of(p, Materials), k)) == [0.5, 0.25, 2, 3]
		and p.warnings.len() == 1
}

# A material with a map of emitted light keeps its colour of light, and its map has the bit. With
# no colour, which is 0 in glTF, the map is not in the pack.
expect {
	word = |p, k| U32.from_le_bytes(pool_of(p, Materials), 4 * k) ?? 0
	map = "\"emissiveTexture\":{\"index\":0}"
	with_light = bake_one(changed("\"name\":\"Skin\"", "\"emissiveFactor\":[1,1,1],${map}"), {})?
	without = bake_one(changed("\"name\":\"Skin\"", map), {})?
	word(with_light, 0) == F32.to_bits(1) and word(with_light, 7).bitwise_and(Sheets.has_glow) != 0
		and word(without, 0) == 0 and word(without, 7).bitwise_and(Sheets.has_glow) == 0
		and with_light.warnings == without.warnings
}

# A material whose map of emitted light was left out does not glow.
expect {
	coat = { ..Coat.plain, emitted: { r: 1, g: 1, b: 1 }, glow_map: Ok(0) }
	light = |maps| put_material([], { coat, cutoff: 0, rect: { u0: 0, v0: 0, u1: 1, v1: 1 }, other: Nothing }, { ..nowhere, maps }).take_first(12)
	light(0x10000) == List.repeat(0, 12) and light(0x110000) == [0, 0, 128, 63, 0, 0, 128, 63, 0, 0, 128, 63]
}

# A picture with a wrong checksum does not get into a pack, also if the bake does not change it.
expect {
	at = hero_parts.drop_last(1).join().len() + 60
	bin = hero_parts.join()
	text = problem_of(bake_one(glb_of(hero_json, bin.set(at, (bin.get(at) ?? 0) + 1)?), {}))
	text.contains("damaged")
}

# `hero` with other bytes, of the same length, for one of its parts.
with_part : U64, List(U8) -> List(U8)
with_part = |k, bytes| glb_of(hero_json, (hero_parts.set(k, bytes) ?? []).join())

# An index behind the last vertex, and a number that is none.
expect {
	problem_of(bake_one(with_part(6, [0, 0, 1, 0, 2, 0, 0, 0, 2, 0, 4, 0]), {})).contains("an index is larger")
		and problem_of(bake_one(with_part(0, floats([F32.nan, 0, 0, 1, 0, 0, 1, 2, 0, -1, 2, 0])), {})).contains("not a number")
}

# The four weights add to 255 after the rounding, and a vertex without weights holds on to the
# first joint.
expect {
	p = bake_one(with_part(4, floats([0.5, 0.5, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])), {})?
	list = pool_of(p, Skinned)
	list.sublist({ start: 24, len: 4 }) == [127, 128, 0, 0] and list.sublist({ start: 48, len: 8 }) == [0, 0, 0, 0, 255, 0, 0, 0]
}

# Without normals each triangle has its own vertices, and its normal points to the side from
# where its corners go around to the left.
expect {
	p = bake_one(changed("\"NORMAL\":1,", ""), {})?
	list = pool_of(p, Skinned)
	list.len() == 6 * 28 and corner_list(p) == [0, 1, 2, 3, 4, 5] and upto(6).map(|k| Vertex.read(list, Vertex.skinned_bytes * k)).all(|v| (v.nx, v.ny) == (511, 511))
}

# The parts of a file share one room.
expect {
	doc = Glb.parse(hero)?
	tree = (doc.json.get("meshes").items().first()?).get("primitives").items().first()?
	part = |vertices, corners| Mesh.part(doc, tree, { slot: 0, to_model: Space.identity, hold: Still, uv_set: 0 }, { vertices, corners })
	left = part(5, 7).map_ok(|(_, room)| room)
	left == Ok({ vertices: 1, corners: 1 }) and part(3, 6).is_err() and part(4, 5).is_err() and part(4, 6).is_ok()
}

# Two skins with one joint in different rest places: the second skin gets a joint of its own,
# which moves with the first one.
expect {
	json = Str.join_with(hero_json.split_on("\"skins\":["), "\"skins\":[{\"joints\":[1,2]},")
	more = Str.join_with(json.split_on("\"nodes\":[0,1]"), "\"nodes\":[0,1,4]")
	both = Str.join_with(more.split_on("\"translation\":[0.5,0,0]}"), "\"translation\":[0.5,0,0]},{\"mesh\":0,\"skin\":1}")
	p = bake_one(glb_of(both, hero_parts.join()), {})?
	keys = pool_of(p, Keys)
	p.entry.models.map(|m| m.joints) == [3] and pool_of(p, Joints).len() == 192 and keys.sublist({ start: 16, len: 16 }) == keys.sublist({ start: 32, len: 16 })
		and pool_of(p, Joints).sublist({ start: 64, len: 64 }) != pool_of(p, Joints).sublist({ start: 128, len: 64 })
}

# A scene with 600 nodes inside each other.
expect {
	chain = Str.join_with(upto(600).map(|k| "{\"children\":[${(k + 1).to_str()}]}"), ",")
	json = "{\"asset\":{\"version\":\"2.0\"},\"scenes\":[{\"nodes\":[0]}],\"nodes\":[${chain},{}]}"
	problem_of(bake_one(glb_of(json, []), {})).contains("512 nodes inside each other")
}

# Two bakes give equal bytes, and the order of the files does not matter.
expect {
	files = [{ path: "art/yard/b.png", bytes: test_png(1) }, { path: "art/yard/hero.glb", bytes: hero }, { path: "art/yard/a.png", bytes: test_png(2) }]
	bake = |list| bake_plain({ name: "yard", folder: "art/yard", files: list, options: {} })
	one = bake(files)?
	other = bake([files.get(2)?, files.get(0)?, files.get(1)?])?
	one.files == other.files and one.entry == other.entry and name_list(one) == name_list(other) and one.entry.images.map(|i| i.sheet) == [2, 2]
}

# A change of a value that is a constant in the app changes `ids`, and a change of a colour does not.
expect {
	ids = |bytes| bake_one(bytes, {}).map_ok(|p| p.entry.ids)
	same = ids(changed("\"roughnessFactor\":0.5", "\"roughnessFactor\":0.7"))
	same == ids(hero) and ids(changed("0.25,0.75", "0.25,0.5")) != ids(hero) and ids(changed("Walk_loop", "Walk")) != ids(hero) and ids(changed("socket_hand", "socket_fist")) != ids(hero)
}

# What a pack cannot hold is refused with the path of the file and the reason.
expect {
	cases = [
		("\"version\":\"2.0\"", "\"version\":\"1.0\"", "The version of the asset is 1.0"),
		("\"scene\":0", "\"extensionsRequired\":[\"KHR_draco_mesh_compression\"]", "Export the file without compression"),
		("\"children\":[3]", "\"children\":[1]", "The "),
		("\"children\":[3]", "\"children\":[9]", "The "),
		("\"mesh\":0", "\"mesh\":5", "a mesh that does not exist"),
		("\"skin\":0", "\"skin\":5", "a skin that does not exist"),
		("\"joints\":[1,2]", "\"joints\":[1,9]", "A joint of a skin is not in the scene"),
		("\"joints\":[1,2]", "\"joints\":[]", "0 joints"),
		("\"POSITION\":0", "\"POSITION\":2", "has the type VEC2 and not VEC3"),
		("\"POSITION\":0", "\"POSITION\":77", "accessor 77 is missing"),
		("\"material\":0", "\"material\":3", "Material 3 is missing"),
		("\"count\":6", "\"count\":4294967295", "reaches outside"),
		("\"count\":6", "\"count\":0", "is empty"),
		("\"count\":6", "\"count\":6,\"sparse\":{}", "is sparse"),
		("\"byteOffset\":0", "\"byteOffset\":4294967295", "reaches behind the end"),
		("[0,1,0]", "[0,1]", "The translation of the node `Chest`"),
		("[0,1,0]", "[0,1e300,0]", "The translation of the node `Chest`"),
		("\"buffers\":[{", "\"buffers\":[{\"uri\":\"a.bin\",", "another file"),
		("0.25,0.75", "0.25,1.5", "the marker `step` at 1.5 s"),
		("\"source\":1", "\"source\":9", "a texture without a picture"),
		("\"skin\":0", "\"skin\":0,\"scale\":[1,2,1]", "no problem"),
		("\"translation\":[0,1,0]", "\"translation\":[0,1,0],\"scale\":[1,2,1]", "different scales along its axes"),
	]
	wrong = cases.keep_if(
		|(old, new, part)| {
			text = problem_of(bake_one(changed(old, new), {}))
			!text.contains(part) or (part != "no problem" and !text.starts_with("art/yard/hero.glb: "))
		},
	)
	wrong == []
}

# Options that do not fit the file name what the file has.
expect {
	said = |how| problem_of(bake_one(hero, how))
	said({ clips: [{ clip: "Run" }] }).contains("It has: Walk, Wave, Jump")
		and said({ masks: [{ name: "m", node: "Nose" }] }).contains("It has: Body, Hips, Chest, socket_hand")
		and said({ sockets: [{ name: "s", node: "Nose" }] }).contains("the node `Nose`")
		and said({ rate: 0 }).contains("`rate`")
		and said({ rate: 241 }).contains("`rate`")
		and said({ scale: 0 }).contains("`scale`")
		and said({ scale: 0 - 1 }).contains("`scale`")
}

# A cut or changed file gives a message or a pack, and never crashes.
expect {
	most = hero.len()
	ends = upto(200).map(|k| k * most // 200)
	ends.all(|n| bake_one(hero.take_first(n), {}).is_err())
}

expect {
	most = hero.len()
	spots = upto(400).map(|k| k * most // 400)
	results = spots.map(|k| bake_one(hero.set(k, (hero.get(k) ?? 0).bitwise_xor(0x5A)) ?? [], {}))
	results.len() == 400 and results.any(|r| r.is_err()) and results.all(
		|r| match r {
			Err(list) => list.all(|p| p.file == "art/yard/hero.glb" and p.text != "")
			Ok(p) => Bake.index([p.entry]).is_ok()
		},
	)
}

# All broken files of a folder are told at once, each with its path.
expect {
	files = [{ path: "art/yard/x.glb", bytes: [1, 2, 3] }, { path: "art/yard/y.png", bytes: [] }, { path: "art/yard/z.ogg", bytes: [0] }, { path: "art/yard/ok.bin", bytes: [0] }]
	match Bake.pack({ name: "yard", folder: "art/yard", files, options: {} }, []) {
		Err(list) => list.map(|p| p.file) == ["art/yard/x.glb", "art/yard/y.png", "art/yard/z.ogg"] and list.all(|p| p.text.ends_with("."))
		Ok(_) => False
	}
}

# Equal names are refused with both files.
expect {
	files = [{ path: "art/yard/Hero.png", bytes: test_png(0) }, { path: "art/yard/hero.glb", bytes: hero }]
	text = problem_of(bake_plain({ name: "yard", folder: "art/yard", files, options: {} }))
	text.contains("`art/yard/Hero.png`") and text.contains("`art/yard/hero.glb`") and text.contains("`hero`")
}

# The map of a sky is data.
expect {
	rows = List.repeat([128.U8, 128, 128, 129], 64 * 32).fold([], |out, t| out.concat(t))
	file = "#?RADIANCE\n\n-Y 32 +X 64\n".to_utf8().concat(rows)
	p = bake_plain({ name: "sky", folder: "art/sky", files: [{ path: "art/sky/Noon.hdr", bytes: file }], options: {} })?
	name_list(p) == ["noon"] and p.entry.data.map(|s| Ok(body_of(p, s))) == [Sky.bake(file)]
		and problem_of(Bake.pack({ name: "sky", folder: "art/sky", files: [{ path: "art/sky/Noon.hdr", bytes: file.drop_last(1) }], options: {} }, [])).contains("ends before its last row")
}

# A folder with other files only: the names have the folders below the pack, and there is no
# file without bytes.
expect {
	bake = |files| bake_plain({ name: "ui", folder: "art", files, options: { page: 4 } })
	p = bake([{ path: "art/maps/Level 1.json", bytes: ['{', '}'] }, { path: "art/Title.TTF", bytes: [1, 2, 3, 4, 5] }])?
	sprites = bake([{ path: "art/coin.png", bytes: test_png(7) }])?
	name_list(p) == ["title", "maps_level_1"] and p.entry.data.map(|s| body_of(p, s)) == [['{', '}']] and p.entry.fonts.map(|s| body_of(p, s)) == [[1, 2, 3, 4, 5]] and p.files.len() == 1
		and sprites.files.len() == 1 and Bake.index([sprites.entry]).is_ok()
		and sprites.entry.images == [{ sheet: 0, layer: 0, x: 0, y: 0, width: 4, height: 4 }]
		and problem_of(Bake.pack({ name: "ui", folder: "art", files: [{ path: "art/coin.png", bytes: test_png(7) }], options: { page: 3 } }, [])).contains("4 x 4 pixels")
}
