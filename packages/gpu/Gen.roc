import Rg
import Words

## Kernels that come from a Roc function. The author writes one Roc function in a module of the
## package, such as `Steps.step`. A developer tool translates it to WGSL (`packages/wgsl` of
## roc-boink, with the reify compiler) and `Gen` writes the files that the package commits:
## one `.wgsl` for each kernel, and one Roc module with the CPU form, the bindings and the byte
## layouts. Builds and CI use the committed files and need no reify compiler. The README of
## `gpu` has a recipe.
Gen :: [].{

	## One binding of a translated kernel: `Wgsl.Slot`. `fields` are the leaves of an item in
	## layout order, 4 bytes each, with the names on the way to a leaf joined by `.`.
	Slot : {
		slot : U32,
		name : Str,
		access : [Read, ReadWrite, Surface],
		role : [Input, Own, Scatter, AppendCount, AppendItems, Bins, Surface],
		atomic : [NotAtomic, AtomicU32, AtomicI32],
		stride : U32,
		type_name : Str,
		fields : List(Gen.Field),
		scalar : Bool,
	}

	Field : { path : Str, kind : [F32, I32, U32, Bool], offset : U32 }

	## `function`: the name of the source function in its module, which is also the name of the
	## kernel and of its `.wgsl` file. `made`: what `Wgsl.compile` gives.
	Kernel : { function : Str, made : { kernel : Rg.GpuKernel, layout : List(Gen.Slot) } }

	## A text file. `path` is relative to the folder of the package.
	File : { path : Str, text : Str }

	## `from`: the source module `M`. The output module is `MGpu`. `gpu`: the short name of
	## this package in the header of the caller. `tool`: the file that lists the kernels.
	## `sources`: the file of `M` and of each module that it imports, directly or not. All are in
	## the folder of the package, because a bundle has no other files.
	Spec : { from : Str, gpu : Str, kernels : List(Gen.Kernel), tool : Gen.File, sources : List(Gen.File) }

	## The files to commit. A text says why there are none.
	files : Gen.Spec -> Try(List(Gen.File), Str)
	files = |m| {
		check_imports(m.sources)?
		types = types_of(m.kernels)?
		wgsl = m.kernels.map(|k| { path: "${k.function}.wgsl", text: "// Generated from ${m.from}.${k.function} by scripts/kernels.sh. Do not edit.\n${k.made.kernel.source}" })
		inputs = [m.tool].concat(m.sources)
		body = module_text(m, types, inputs, wgsl)
		stamp = "${source_hash(inputs)} ${output_hash(wgsl, body)}"
		Ok(wgsl.append({ path: "${m.from}Gpu.roc", text: "${stamp_mark}${stamp}\n${body}" }))
	}

	## The output of the developer tool, which `scripts/kernels.sh` splits into files.
	print : Try(List(Gen.File), Str) -> Str
	print = |made|
		match made {
			Ok(list) => Str.join_with(list.map(|f| "//== ${f.path}\n${f.text}"), "")
			Err(why) => "//!! ${why}\n"
		}

	## Whether committed files fit their source. Each generated module has an `expect` of this,
	## so `roc test` finds them. `Stale`: the source or this module changed after the files were
	## written. `Edited`: a generated file is not what was written.
	check : { sources : List(Gen.File), wgsl : List(Gen.File), own : Str } -> Try({}, [Stale, Edited])
	check = |c| {
		lines = c.own.split_on("\n")
		stamp = lines.first() ?? ""
		body = Str.join_with(lines.drop_first(1), "\n")
		if !stamp.starts_with("${stamp_mark}${source_hash(c.sources)} ") {
			Err(Stale)
		} else if stamp != "${stamp_mark}${source_hash(c.sources)} ${output_hash(c.wgsl, body)}" {
			Err(Edited)
		} else {
			Ok({})
		}
	}

	## The items that a dispatch computes, at most `len`: the CPU form of a kernel uses it.
	items : Rg.Dispatch, U64 -> U64
	items = |d, len|
		if d.groups.z == 0 {
			0
		} else {
			(d.groups.x.to_u64() * d.workgroup.to_u64() * d.groups.y.to_u64()).min(len)
		}

	## Inputs of plain numbers for the CPU form. A read past the end gives 0.
	F32View :: { bytes : List(U8) }.{
		of : List(U8) -> Gen.F32View
		of = |bytes| { bytes: bytes }

		at : Gen.F32View, U32 -> F32
		at = |v, i| Words.get_f32(v.bytes, 4 * i.to_u64())
	}

	U32View :: { bytes : List(U8) }.{
		of : List(U8) -> Gen.U32View
		of = |bytes| { bytes: bytes }

		at : Gen.U32View, U32 -> U32
		at = |v, i| Words.get(v.bytes, 4 * i.to_u64())
	}

	I32View :: { bytes : List(U8) }.{
		of : List(U8) -> Gen.I32View
		of = |bytes| { bytes: bytes }

		at : Gen.I32View, U32 -> I32
		at = |v, i| Words.get(v.bytes, 4 * i.to_u64()).to_i32_wrap()
	}
}

# The form of the output. A change of the generator raises it, so that all files are stale.
version : Str
version = "1"

stamp_mark : Str
stamp_mark = "# gpu.Gen: "

# FNV-1a with 64 bits. Each text ends with a byte that no UTF-8 text has.
hash : List(Str) -> Str
hash = |texts| {
	mix = |h, byte| h.bitwise_xor(byte.to_u64()).times_wrap(0x100_0000_01B3)
	texts.fold(0xCBF2_9CE4_8422_2325.U64, |h, text| mix(text.to_utf8().fold(h, mix), 0xFF.U8)).to_str()
}

source_hash : List(Gen.File) -> Str
source_hash = |inputs| hash([version].concat(inputs.join_map(|f| [f.path, f.text])))

output_hash : List(Gen.File), Str -> Str
output_hash = |wgsl, body| hash(wgsl.map(|f| f.text).append(body))

# A change in a module that is not in `sources` would not be found.
check_imports : List(Gen.File) -> Try({}, Str)
check_imports = |sources| {
	names = sources.map(|f| f.path)
	for f in sources {
		if f.path.contains("/") {
			return Err("${f.path} is not in the folder of the package, so the package could not be bundled. Write what the kernel needs in a module beside it")
		}
		for line in f.text.split_on("\n") {
			if line.starts_with("import ") and !line.starts_with("import \"") {
				word = line.drop_prefix("import ").split_on(" ").first() ?? ""
				file = "${word.split_on(".").last() ?? ""}.roc"
				if !names.contains(file) {
					return Err("${f.path} imports ${word}: add the text of ${file} to `sources`")
				}
			}
		}
	}
	Ok({})
}

# The translator gives the struct of a record with a Bool the suffix `_s` in a buffer.
record_name : Gen.Slot -> Str
record_name = |s| if (s.fields.any(|f| f.kind == Bool)) s.type_name.drop_suffix("_s") else s.type_name

Item : { name : Str, stride : U32, fields : List(Gen.Field) }

# The record types of all buffers, once each.
types_of : List(Gen.Kernel) -> Try(List(Item), Str)
types_of = |kernels| {
	var $types = []
	for k in kernels {
		for s in k.made.layout {
			if s.role != Input and !(s.role == Own and s.name == "result") {
				return Err("${k.function}: a kernel returns one item for its index. `${s.name}` is another kind of output")
			}
			if !s.scalar {
				name = record_name(s)
				if name.starts_with("S_") {
					return Err("${k.function}: the items of `${s.name}` have no named type. Declare one in the source module")
				}
				match $types.find_first(|t| t.name == name) {
					Ok(t) => if (t.fields != s.fields) return Err("two types have the name ${name}")
					Err(_) => {
						$types = $types.append({ name, stride: s.stride, fields: s.fields })
					}
				}
			}
		}
	}
	Ok($types)
}

# "StepParams" is "step_params".
snake : Str -> Str
snake = |name|
	Str.from_utf8_lossy(
		name.to_utf8().fold(
			[],
			|out, c|
				if c >= 'A' and c <= 'Z' {
					(if (out.is_empty()) out else out.append('_')).append(c + 32)
				} else {
					out.append(c)
				},
		),
	)

module_text : Gen.Spec, List(Item), List(Gen.File), List(Gen.File) -> Str
module_text = |m, types, inputs, wgsl| {
	out = "${m.from}Gpu"
	texts = inputs.map_with_index(|f, i| "import \"${f.path}\" as text_${i.to_str()} : Str\n")
	shaders = m.kernels.map(|k| "import \"${k.function}.wgsl\" as ${k.function}_wgsl : Str\n")
	files_of = |list, name| Str.join_with(list.map_with_index(|f, i| "{ path: \"${f.path}\", text: ${name(i, f)} }"), ", ")
	parts = types.map(|t| type_text(m, out, t)).concat(m.kernels.map(|k| kernel_text(m, out, k)))
	Str.join_with(
		[
			"# Generated from ${m.from}.roc by scripts/kernels.sh. Do not edit.\n",
			"import ${m.gpu}.Gen\n",
			"import ${m.gpu}.Rg\n",
			"import ${m.gpu}.Words\n",
			"import ${m.from}\n",
		]
			.concat(shaders)
			.concat(texts)
			.concat([
				"import \"${out}.roc\" as own_text : Str\n",
				"\n",
				"## The kernels of `${m.from}`, and the bytes of their records.\n",
				"${out} :: [].{\n",
				Str.join_with(parts, "\n"),
				"}\n",
				"\n",
				"# When this fails, run scripts/kernels.sh.\n",
				"expect Gen.check({ sources: [${files_of(inputs, |i, _| "text_${i.to_str()}")}], wgsl: [${files_of(wgsl, |_, f| f.path.replace_each(".", "_"))}], own: own_text }) == Ok({})\n",
			]),
		"",
	)
}

type_text : Gen.Spec, Str, Item -> Str
type_text = |m, out, t| {
	s = snake(t.name)
	ty = "${m.from}.${t.name}"
	words = t.fields.map(field_word)
	list_of = |f| if (f.offset == 0) "b" else "w${(f.offset // 4 - 1).to_str()}"
	last = t.fields.len() - 1
	puts = t.fields.map_with_index(
		|f, i| {
			call = "Words.set(${list_of(f)}, ${place(f)}, ${field_word(f)})"
			if (i == last) "\t\t${call}\n" else "\t\tw${i.to_str()} = ${call}\n"
		},
	)
	Str.join_with(
		[
			"\t${s}_bytes : U64\n\t${s}_bytes = ${t.stride.to_str()}\n\n",
			"\t## The record at byte `at`. Bytes past the end count as 0.\n",
			"\t${s}_at : List(U8), U64 -> ${ty}\n",
			"\t${s}_at = |b, at| ${literal(t.fields, "")}\n\n",
			"\t${s}_put : List(U8), U64, ${ty} -> List(U8)\n",
			"\t${s}_put = |b, at, r| {\n${Str.join_with(puts, "")}\t}\n\n",
			"\t## The words of a record, for `core.Encoder` and `Cpu` after a write header.\n",
			"\t${s}_pen : e, ${ty} -> e where [e.u32 : e, U32 -> e]\n",
			"\t${s}_pen = |pen, r| pen${Str.join_with(words.map(|w| ".u32(${w})"), "")}\n\n",
			"\t## The struct for WGSL that reads the same buffer.\n",
			"\t${s}_wgsl : Str\n",
			"\t${s}_wgsl = \"struct ${t.name} { ${Str.join_with(t.fields.map(|f| "${f.path.replace_each(".", "_")} : ${wgsl_type(f.kind)}"), ", ")} };\\n\"\n\n",
			"\t## An input of the source functions over the bytes of a buffer.\n",
			"\t${t.name}View :: { bytes : List(U8) }.{\n",
			"\t\tof : List(U8) -> ${out}.${t.name}View\n",
			"\t\tof = |bytes| { bytes: bytes }\n\n",
			"\t\tat : ${out}.${t.name}View, U32 -> ${ty}\n",
			"\t\tat = |v, i| ${out}.${s}_at(v.bytes, ${t.stride.to_str()} * i.to_u64())\n",
			"\t}\n",
		],
		"",
	)
}

wgsl_type : [F32, I32, U32, Bool] -> Str
wgsl_type = |kind|
	match kind {
		F32 => "f32"
		I32 => "i32"
		U32 | Bool => "u32"
	}

# The word of the field `f` of a record `r`.
field_word : Gen.Field -> Str
field_word = |f| {
	from = "r.${f.path}"
	match f.kind {
		F32 => "${from}.to_bits()"
		I32 => "${from}.to_u32_wrap()"
		U32 => from
		Bool => "(if (${from}) 1 else 0)"
	}
}

# A leaf of a tuple has its number in place of a name.
is_tuple : List(Str) -> Bool
is_tuple = |names| U32.from_str(names.first() ?? "").is_ok()

# A record or tuple literal that reads the leaves below `prefix`, which are next to each other.
literal : List(Gen.Field), Str -> Str
literal = |fields, prefix| {
	names = fields.fold(
		[],
		|found, f| {
			name = f.path.drop_prefix(prefix).split_on(".").first() ?? ""
			if (found.contains(name)) found else found.append(name)
		},
	)
	parts = names.map(
		|name| {
			path = "${prefix}${name}"
			value = match fields.find_first(|f| f.path == path) {
				Ok(f) => read(f)
				Err(_) => literal(fields.keep_if(|f| f.path.starts_with("${path}.")), "${path}.")
			}
			if (is_tuple(names)) value else "${name}: ${value}"
		},
	)
	list = Str.join_with(parts, ", ")
	if (is_tuple(names)) "(${list})" else "{ ${list} }"
}

# The byte of the leaf `f` in the record at byte `at`.
place : Gen.Field -> Str
place = |f| if (f.offset == 0) "at" else "at + ${f.offset.to_str()}"

read : Gen.Field -> Str
read = |f| {
	from = "(b, ${place(f)})"
	match f.kind {
		F32 => "Words.get_f32${from}"
		I32 => "Words.get${from}.to_i32_wrap()"
		U32 => "Words.get${from}"
		Bool => "Words.get${from} != 0"
	}
}

kernel_text : Gen.Spec, Str, Gen.Kernel -> Str
kernel_text = |m, out, k| {
	layout = k.made.layout
	inputs = layout.keep_if(|s| s.role == Input).map(|s| { slot: s, name: s.name.drop_prefix("in_") })
	names = inputs.map(|i| i.name).append("result")
	view = |s|
		if s.scalar {
			match s.type_name {
				"f32" => "Gen.F32View"
				"i32" => "Gen.I32View"
				_ => "Gen.U32View"
			}
		} else {
			"${out}.${record_name(s)}View"
		}
	binding = |s| {
		access = if (s.access == Read) "Read" else "ReadWrite"
		# A params window has 256 bytes, which is not a multiple of the record.
		stride = if (is_params(s.name)) 0 else s.stride
		"{ slot: ${s.slot.to_str()}, access: ${access}, stride: ${stride.to_str()} }"
	}
	result = layout.find_first(|s| s.role != Input)
	(stride, put) = match result {
		Ok(s) => {
			by = |call, value| "${call}($o, ${s.stride.to_str()} * $i, ${value})"
			made = "${m.from}.${k.function}($i.to_u32_wrap(), inputs)"
			text = match s.type_name {
				"f32" => by("Words.set_f32", made)
				"i32" => by("Words.set", "${made}.to_u32_wrap()")
				"u32" => by("Words.set", made)
				_ => by("${out}.${snake(record_name(s))}_put", made)
			}
			(s.stride, text)
		}
		Err(_) => (4, "$o")
	}
	windows = names.map_with_index(|name, i| "\t\t\tw_${name} = windows.get(${i.to_str()}) ?? []\n")
	f = k.function
	Str.join_with(
		[
			"\t## Bindings: ${Str.join_with(names, ", ")}.\n",
			"\t${f} : Rg.Kernel\n",
			"\t${f} = {\n",
			"\t\tgpu: { contract: ${k.made.kernel.contract.to_str()}, source: ${f}_wgsl, entry: \"${k.made.kernel.entry}\", workgroup: ${k.made.kernel.workgroup.to_str()}, bindings: [${Str.join_with(layout.map(binding), ", ")}] },\n",
			"\t\ttwin: |d, windows| {\n",
			Str.join_with(windows, ""),
			"\t\t\tn = Gen.items(d, w_result.len() // ${stride.to_str()})\n",
			"\t\t\tinputs = { ${Str.join_with(inputs.map(|i| "${i.name}: ${view(i.slot)}.of(w_${i.name})"), ", ")} }\n",
			"\t\t\tvar $o = w_result\n",
			"\t\t\tvar $i = 0.U64\n",
			"\t\t\twhile $i < n {\n",
			"\t\t\t\t$o = ${put}\n",
			"\t\t\t\t$i = $i + 1\n",
			"\t\t\t}\n",
			"\t\t\t[${Str.join_with(inputs.map(|i| "w_${i.name}").append("$o"), ", ")}]\n",
			"\t\t},\n",
			"\t}\n\n",
			"\t## The `binds` of a pass, by name.\n",
			"\t${f}_binds : { ${Str.join_with(names.map(|n| "${n} : Rg.Role"), ", ")} } -> List(Rg.Role)\n",
			"\t${f}_binds = |r| [${Str.join_with(names.map(|n| "r.${n}"), ", ")}]\n",
		],
		"",
	)
}

is_params : Str -> Bool
is_params = |binding| binding == "in_params" or binding.starts_with("in_params_")

# ---- Tests

# A binding as the translator describes it.
bone : Gen.Slot
bone = {
	slot: 0,
	name: "in_bones",
	access: Read,
	role: Input,
	atomic: NotAtomic,
	stride: 24,
	type_name: "BoneKey_s",
	fields: [{ path: "at.x", kind: F32, offset: 0 }, { path: "at.y", kind: F32, offset: 4 }, { path: "on", kind: Bool, offset: 8 }, { path: "pair.0", kind: I32, offset: 12 }, { path: "pair.1", kind: U32, offset: 16 }, { path: "w", kind: F32, offset: 20 }],
	scalar: Bool.False,
}

number : Str, Str, [F32, I32, U32, Bool] -> Gen.Slot
number = |name, type_name, kind| { ..bone, name, stride: 4, type_name, fields: [{ path: "value", kind, offset: 0 }], scalar: Bool.True }

made_of : List(Gen.Slot) -> Gen.Kernel
made_of = |slots| {
	layout = slots.map_with_index(|s, i| { ..s, slot: i.to_u32_wrap() })
	{ function: "walk", made: { kernel: { contract: 1, source: "fn main() {}\n", entry: "main", workgroup: 32, bindings: [] }, layout } }
}

result_of : Gen.Slot -> Gen.Slot
result_of = |s| { ..s, name: "result", access: ReadWrite, role: Own }

walk : Gen.Spec
walk = {
	from: "Walk",
	gpu: "g",
	kernels: [made_of([bone, number("in_params", "f32", F32), number("in_turns", "i32", I32), result_of(bone)])],
	tool: { path: "kernels.roc", text: "app\nimport other.Thing\n" },
	sources: [{ path: "Walk.roc", text: "import Turn\nimport \"a.txt\" as a : Str\n" }, { path: "Turn.roc", text: "Turn\n" }],
}

text_at : Gen.Spec, U64 -> Str
text_at = |spec, i|
	match Gen.files(spec) {
		Ok(list) => (list.get(i) ?? { path: "", text: "" }).text
		Err(why) => why
	}

expect {
	paths = (Gen.files(walk) ?? []).map(|f| f.path)
	paths == ["walk.wgsl", "WalkGpu.roc"] and text_at(walk, 0) == "// Generated from Walk.walk by scripts/kernels.sh. Do not edit.\nfn main() {}\n"
}

# A record with a record, a tuple and a Bool inside, read and written by leaves.
expect {
	text = text_at(walk, 1)
	[
		"bone_key_bytes = 24\n",
		"bone_key_at = |b, at| { at: { x: Words.get_f32(b, at), y: Words.get_f32(b, at + 4) }, on: Words.get(b, at + 8) != 0, pair: (Words.get(b, at + 12).to_i32_wrap(), Words.get(b, at + 16)), w: Words.get_f32(b, at + 20) }\n",
		"\t\tw0 = Words.set(b, at, r.at.x.to_bits())\n",
		"\t\tw3 = Words.set(w2, at + 12, r.pair.0.to_u32_wrap())\n",
		"\t\tWords.set(w4, at + 20, r.w.to_bits())\n",
		".u32((if (r.on) 1 else 0)).u32(r.pair.0.to_u32_wrap())",
		"struct BoneKey { at_x : f32, at_y : f32, on : u32, pair_0 : i32, pair_1 : u32, w : f32 };",
		"inputs = { bones: WalkGpu.BoneKeyView.of(w_bones), params: Gen.F32View.of(w_params), turns: Gen.I32View.of(w_turns) }\n",
		"$o = WalkGpu.bone_key_put($o, 24 * $i, Walk.walk($i.to_u32_wrap(), inputs))\n",
		"workgroup: 32, bindings: [{ slot: 0, access: Read, stride: 24 }, { slot: 1, access: Read, stride: 0 }, { slot: 2, access: Read, stride: 4 }, { slot: 3, access: ReadWrite, stride: 24 }] }",
		"walk_binds = |r| [r.bones, r.params, r.turns, r.result]\n",
	].all(|part| text.contains(part))
}

# Results that are plain numbers.
expect {
	put = |name, kind| text_at({ ..walk, kernels: [made_of([result_of(number("", name, kind))])] }, 1)
	put("f32", F32).contains("$o = Words.set_f32($o, 4 * $i, Walk.walk($i.to_u32_wrap(), inputs))")
		and put("u32", U32).contains("$o = Words.set($o, 4 * $i, Walk.walk($i.to_u32_wrap(), inputs))")
		and put("i32", I32).contains("$o = Words.set($o, 4 * $i, Walk.walk($i.to_u32_wrap(), inputs).to_u32_wrap())")
}

# The check of committed files, and each change that it finds.
expect {
	inputs = [walk.tool].concat(walk.sources)
	wgsl = (Gen.files(walk) ?? []).take_first(1)
	own = text_at(walk, 1)
	other = [{ path: "walk.wgsl", text: "fn main() { }\n" }]
	Gen.check({ sources: inputs, wgsl, own }) == Ok({})
		and Gen.check({ sources: [walk.tool, { path: "Walk.roc", text: "import Turn\n" }].concat(walk.sources.drop_first(1)), wgsl, own }) == Err(Stale)
		and Gen.check({ sources: inputs, wgsl: other, own }) == Err(Edited)
		and Gen.check({ sources: inputs, wgsl, own: "${own} " }) == Err(Edited)
		and Gen.check({ sources: inputs, wgsl, own: "" }) == Err(Stale)
}

# Texts do not run into each other.
expect hash(["ab", "c"]) != hash(["a", "bc"]) and hash([]) != hash([""])

# Refusals: a source that is not listed, other outputs, records with no name or two layouts.
expect {
	why = |spec| match Gen.files(spec) {
		Ok(_) => ""
		Err(text) => text
	}
	with_slots = |slots| why({ ..walk, kernels: [made_of(slots)] })
	why({ ..walk, sources: walk.sources.take_first(1) }) == "Walk.roc imports Turn: add the text of Turn.roc to `sources`"
		and why({ ..walk, sources: walk.sources.append({ path: "../math/Quat.roc", text: "" }) }).starts_with("../math/Quat.roc is not in the folder")
		and with_slots([bone, { ..result_of(bone), name: "out_a" }]) == "walk: a kernel returns one item for its index. `out_a` is another kind of output"
		and with_slots([{ ..result_of(bone), role: Scatter }]).contains("another kind of output")
		and with_slots([{ ..bone, type_name: "S_0123" }]) == "walk: the items of `in_bones` have no named type. Declare one in the source module"
		and with_slots([bone, result_of({ ..bone, fields: bone.fields.drop_first(1) })]) == "two types have the name BoneKey"
}

expect Gen.print(Ok([{ path: "a", text: "1\n" }, { path: "b", text: "2\n" }])) == "//== a\n1\n//== b\n2\n" and Gen.print(Err("no")) == "//!! no\n"

expect {
	d = |x, y, z| { groups: { x, y, z }, workgroup: 64 }
	Gen.items(d(2, 1, 1), 1000) == 128 and Gen.items(d(2, 3, 1), 1000) == 384 and Gen.items(d(2, 1, 1), 100) == 100 and Gen.items(d(2, 1, 0), 100) == 0
}

expect {
	b = Words.bytes_of([1, 0xFFFF_FFFF, (1.5.F32).to_bits()])
	Gen.U32View.of(b).at(0) == 1 and Gen.I32View.of(b).at(1) == -1 and Gen.F32View.of(b).at(2) == 1.5 and Gen.U32View.of(b).at(3) == 0
}
