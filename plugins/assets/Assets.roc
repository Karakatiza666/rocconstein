import assets.Pack
import gltf.Bake
import gltf.Gltf
import gltf.Names
import plugin.BoinkPlugin exposing [Batch, Config, Diag, Emitted, Env, Op, Plugin]

## Each folder in `art/` with models, sprites and sounds becomes a pack, and a Roc module with a
## constant for each asset: `art/yard/crate.glb` is `Yard.crate`. README.md has the rules.
Assets :: [].{

	## `folder`: the folder with the packs, `art` without it. `files` and `page` are those of
	## `Bake.Options`, with paths from the folder of the app. `needs`: packs that load together
	## with another one. `shorthand`: the name that the app gives the package `assets`.
	Options : {
		folder ?: Str,
		files ?: List({ file : Str, how : Gltf.Options }),
		page ?: U32,
		needs ?: List({ pack : Str, needs : List(Str) }),
		shorthand ?: Str,
	}

	plugin : Plugin(Assets.Options, Assets.Options)
	plugin = {
		name: "packs",
		version: "2",
		configure: configure,
		needs: |options, batch| Ok(runs_of(options, batch)),
		emit: emit,
		join: join,
	}
}

configure : Assets.Options, Env -> Try((Config, Assets.Options), Str)
configure = |options, _env| Ok(({ claims: [], virtual: [], sources: { folders: [folder_of(options)], extensions: Bake.extensions, split: Folders } }, options))

folder_of : Assets.Options -> Str
folder_of = |options| options.?folder ?? "art"

# A message without a file is about the plugin, and boink shows it at its line of `Build.roc`.
diag : [Error, Warning], Str, Str -> Diag
diag = |severity, file, text| { line: 1, col: 1, title: "ASSET", text, severity, file }

# The batch of a file: `art/yard` for `art/yard/walls/brick.png`, and `art` for `art/coin.png`.
batch_of : Str, Str -> Str
batch_of = |folder, file| match file.drop_prefix("${folder}/").split_on("/") {
	[first, _, ..] => "${folder}/${first}"
	_ => folder
}

input_of : Assets.Options, Batch -> Bake.Input
input_of = |options, batch| { name: Names.value(batch.name.split_on("/").last() ?? ""), folder: batch.name, files: batch.files, options: { files: options.?files ?? [], page: options.?page ?? 1024 } }

# The encoders of the plugin runner make the meshes and animations small. `emit` tells what is
# wrong with a file.
runs_of : Assets.Options, Batch -> List(Op)
runs_of = |options, batch| Bake.runs(input_of(options, batch)).map(|{ args, input }| { tool: "boink-pack", args, input })

emit : Assets.Options, Batch, List(List(U8)) -> Try(Emitted, List(Diag))
emit = |options, batch, results| {
	settings = options.?files ?? []
	missing = settings.keep_if(|s| batch_of(folder_of(options), s.file) == batch.name and !batch.files.any(|f| f.path == s.file))
	if !missing.is_empty() {
		return Err(missing.map(|s| diag(Error, "", "The option `files` names `${s.file}`, which does not exist.")))
	}
	input = input_of(options, batch)
	if input.name == "" {
		return Err([diag(Error, "", "The name of the folder `${batch.name}` has no letter or digit of ASCII.")])
	}
	match Bake.pack(input, results) {
		Err(problems) => Err(problems.map(|p| diag(Error, p.file, p.text)))
		Ok(packed) => Ok({
			files: packed.files,
			modules: [],
			facts: facts_of(batch.name, packed),
			diags: packed.warnings.map(|w| diag(Warning, w.file, w.text)),
		})
	}
}

# The number of a pack is known when all packs are, so `join` writes the index and the modules.
# The facts of a pack are lines with tabs: the batch, the record of the index in hexadecimal, and
# a line for each constant. `#5#` stands for the id of asset 5.
facts_of : Str, Bake.Packed -> Str
facts_of = |batch, packed| {
	index = Pack.write_index({ packs: [packed.entry] }) ?? []
	Str.join_with([batch, hex(index)].concat(packed.names.map(constant)), "\n")
}

constant : Bake.Named -> Str
constant = |{ name, from, value }| {
	id = |n| "#${n.to_str()}#"
	(type, text) = match value {
		Model(n) => ("Model", "{ id: ${id(n)} }")
		Image(n) => ("Image", "{ id: ${id(n)} }")
		Sound(n) => ("Sound", "{ id: ${id(n)} }")
		Font(n) => ("Font", "{ id: ${id(n)} }")
		Data(n) => ("Data", "{ id: ${id(n)} }")
		Clip({ index, seconds, loops, pace }) => ("Clip", "{ id: ${id(index)}, seconds: ${number(seconds)}, loops: ${if (loops) "Bool.True" else "Bool.False"}${if (pace > 0) ", pace: ${number(pace)}" else ""} }")
		Marker(marks) => ("Marker", "{ marks: [${Str.join_with(marks.map(|m| "{ clip: ${id(m.clip)}, at: ${number(m.at)} }"), ", ")}] }")
		Socket({ model, index }) => ("Socket", "{ model: ${id(model)}, index: ${index.to_str()} }")
		Mask(bits) => ("Mask", "{ groups: ${bits.to_str()} }")
	}
	"${name}\t${type}\t${text}\t${plain(from)}"
}

# The bits decide, not the decimals, because the hash of the pack has the bits.
number : F32 -> Str
number = |x| "F32.from_bits(${x.to_bits().to_str()})"

# A path in a comment must stay on its line.
plain : Str -> Str
plain = |path| Str.from_utf8(path.to_utf8().map(|b| if (b < 32) ' ' else b)) ?? ""

hex : List(U8) -> Str
hex = |bytes| {
	digit = |n| if (n < 10) '0' + n else 'a' + n - 10
	var $out = List.with_capacity(2 * bytes.len())
	for b in bytes {
		$out = $out.append(digit(b // 16)).append(digit(b % 16))
	}
	Str.from_utf8($out) ?? ""
}

of_hex : Str -> List(U8)
of_hex = |text| {
	digits = text.to_utf8().map(|c| if (c >= 'a') c - 'a' + 10 else c - '0')
	var $out = List.with_capacity(digits.len() // 2)
	var $i = 0.U64
	while $i + 1 < digits.len() {
		$out = $out.append((digits.get($i) ?? 0) * 16 + (digits.get($i + 1) ?? 0))
		$i = $i + 2
	}
	$out
}

Facts : { batch : Str, entry : Pack.Entry, constants : List(Str) }

read_facts : Str -> Try(Facts, [Broken])
read_facts = |text| match text.split_on("\n") {
	[batch, index, .. as constants] => match Pack.read_index(of_hex(index)) {
		Ok({ packs: [entry] }) => Ok({ batch, entry, constants })
		_ => Err(Broken)
	}
	_ => Err(Broken)
}

join : Assets.Options, List({ name : Str, facts : Str }) -> Try(Emitted, List(Diag))
join = |options, list| {
	fail = |text| Err([diag(Error, "", text)])
	packs = list.keep_oks(|f| read_facts(f.facts))
	names = packs.map(|p| p.entry.name)
	match (options.?files ?? []).find_first(|s| !packs.any(|p| p.batch == batch_of(folder_of(options), s.file))) {
		Ok(s) => return fail("The option `files` names `${s.file}`, which does not exist.")
		Err(_) => {}
	}
	match packs.find_first(|p| packs.any(|q| q.batch != p.batch and q.entry.name == p.entry.name)) {
		Ok(p) => return fail("Two folders give the pack `${p.entry.name}`, and one of them is `${p.batch}`. Rename one.")
		Err(_) => {}
	}
	needs = options.?needs ?? []
	match needs.join_map(|n| [n.pack].concat(n.needs)).find_first(|n| !names.contains(n)) {
		Ok(n) => return fail("The option `needs` names the pack `${n}`, which does not exist. There are: ${Str.join_with(names, ", ")}.")
		Err(_) => {}
	}
	# The numbers of the packs that a pack needs depend on the order, so the index is made twice.
	sorted = match Bake.index(packs.map(|p| p.entry)) {
		Ok(i) => i.packs
		Err(BadIndex(why)) => return fail("The index of the packs: ${why}.")
	}
	number_of = |name| sorted.find_first_index(|e| e.name == name).map_ok(|i| i.to_u32_wrap() + 1) ?? 0
	linked = sorted.map(|e| { ..e, needs: needs.keep_if(|n| n.pack == e.name).join_map(|n| n.needs.map(number_of)) })
	match Bake.index(linked) {
		Err(BadIndex(why)) => fail("The index of the packs: ${why}.")
		Ok({ bytes, .. }) => Ok({
			files: [{ path: Pack.index_path, bytes }],
			modules: packs.map(|p| module_of(options.?shorthand ?? "assets", p, number_of(p.entry.name))),
		})
	}
}

module_of : Str, Facts, U32 -> { name : Str, text : Str }
module_of = |shorthand, { batch, entry, constants }, pack| {
	name = Names.type(entry.name)
	blocks = constants.map(
		|line| match line.split_on("\t") {
			[own, type, text, from] => {
				comment = if (from == "") "" else "\t## ${from}\n"
				"\n${comment}\t${own} : Handle.${type}\n\t${own} = ${with_ids(text, pack)}\n"
			}
			_ => ""
		},
	)
	head = "import ${shorthand}.Handle\n\n## The assets of the pack ${entry.name}. The asset plugin makes this module from ${plain(batch)}.\n${name} :: [].{\n\t## The pack, for `Library.want`.\n\tpack : Handle.Pack\n\tpack = { id: ${pack.to_str()}, ids: ${entry.ids.to_str()} }\n"
	{ name, text: "${head}${Str.join_with(blocks, "")}}\n" }
}

# `#5#` as the id of asset 5 of a pack.
with_ids : Str, U32 -> Str
with_ids = |text, pack| Str.join_with(
	text.split_on("#").map_with_index(|part, i| if (i % 2 == 0) part else (pack * 65536 + (U32.from_str(part) ?? 0)).to_str()),
	"",
)

# Tests.

test_batch : Str, List((Str, List(U8))) -> Batch
test_batch = |name, files| { name, files: files.map(|(path, bytes)| { path, bytes }) }

yard : Batch
yard = test_batch("art/yard", [("art/yard/level 1.json", ['{', '}']), ("art/yard/ui/Font.ttf", [1, 2, 3])])

facts_for : Batch -> { name : Str, facts : Str }
facts_for = |batch| {
	facts = match emit({}, batch, []) {
		Ok(out) => out.?facts ?? ""
		Err(_) => ""
	}
	{ name: batch.name, facts }
}

first_text : Try(Emitted, List(Diag)) -> Str
first_text = |r| match r {
	Err([d, ..]) => "${d.?file ?? ""}: ${d.text}"
	_ => "no message"
}

# Two packs get their numbers by name, and the module has them in its constants.
expect {
	castle = test_batch("art/castle", [("art/castle/a.bin", [0]), ("art/castle/b.bin", [1])])
	match join({ needs: [{ pack: "castle", needs: ["yard"] }] }, [facts_for(yard), facts_for(castle)]) {
		Ok({ files: [index], modules: [one, two], .. }) => {
			text = |m| m.text
			packs = (Pack.read_index(index.bytes) ?? { packs: [] }).packs
			index.path == "packs.index" and packs.map(|p| (p.name, p.needs)) == [("castle", [2]), ("yard", [])]
				and one.name == "Yard" and two.name == "Castle"
				and text(one).contains("pack = { id: 2, ids: ") and text(one).contains("level_1 = { id: 131072 }") and text(one).contains("## art/yard/ui/Font.ttf\n\tui_font : Handle.Font")
				and text(two).contains("b = { id: 65537 }") and text(two).starts_with("import assets.Handle\n")
		}
		_ => Bool.False
	}
}

# The files beside the folders are a pack with the name of the folder.
expect batch_of("art", "art/coin.png") == "art" and batch_of("art", "art/yard/a/b.png") == "art/yard" and batch_of("data/art", "data/art/yard/a.png") == "data/art/yard"

# Mistakes in the options and in the folders.
expect {
	list = [facts_for(yard)]
	broken = emit({}, test_batch("art/yard", [("art/yard/x.glb", [1])]), [])
	first_text(broken) == "art/yard/x.glb: This is not a .glb file."
		and first_text(emit({ files: [{ file: "art/yard/no.glb", how: {} }] }, yard, [])).contains("`art/yard/no.glb`, which does not exist")
		and first_text(join({ files: [{ file: "art/hall/no.glb", how: {} }] }, list)).contains("`art/hall/no.glb`, which does not exist")
		and first_text(join({ needs: [{ pack: "yard", needs: ["cellar"] }] }, list)).contains("`cellar`")
		and first_text(join({}, [facts_for(yard), { ..facts_for(yard), facts: facts_for(yard).facts.replace_first("art/yard", "art/Yard") }])).contains("Two folders")
		and first_text(emit({}, test_batch("art/--", []), [])).contains("no letter")
}

expect with_ids("{ a: #5#, b: 5, c: #0# }", 3) == "{ a: 196613, b: 5, c: 196608 }"

expect of_hex(hex([0, 9, 10, 255, 16])) == [0, 9, 10, 255, 16]
