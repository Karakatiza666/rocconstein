## The constants of a pack, as `Props.crate` for a model of `art/props/kit.glb`. `boink check` writes
## a Roc module for each pack, and this module reads its text.
Names :: [].{

	## `seconds`: the bits of an F32.
	Kind : [Model, Image, Sound, Font, Clip({ seconds : U32, loops : Bool })]

	## `from`: the source file, from the folder of the game.
	Name : { name : Str, from : Str, kind : Kind, id : U32 }

	Pack : { id : U32, ids : U32 }

	## `NoPack` for another Roc module.
	read : Str -> Try({ pack : Pack, names : List(Name) }, [NoPack])
	read = |text| {
		made = "The asset plugin makes this module"
		if !text.contains(made) {
			return Err(NoPack)
		}
		var $module = ""
		var $from = ""
		var $kind = Err(NoKind)
		var $pack = { id: 0, ids: 0 }
		var $names = []
		for line in text.split_on("\n") {
			own = line.trim()
			match own.split_on(" ") {
				[name, "::", ..] => {
					$module = name
				}
				["##", ..] => {
					$from = own.drop_prefix("## ")
				}
				[_, ":", type] => {
					$kind = kind_of(type)
				}
				["pack", "=", ..] => {
					$pack = { id: number_after(own, "id: "), ids: number_after(own, "ids: ") }
				}
				[name, "=", ..] => {
					match $kind {
						Ok(kind) => {
							filled = match kind {
								Clip(_) => Clip({ seconds: number_after(own, "from_bits("), loops: own.contains("loops: Bool.True") })
								other => other
							}
							$names = $names.append({ name: "${$module}.${name}", from: $from, kind: filled, id: number_after(own, "id: ") })
						}
						Err(NoKind) => {}
					}
				}
				_ => {}
			}
		}
		Ok({ pack: $pack, names: $names })
	}
}

kind_of : Str -> Try(Names.Kind, [NoKind])
kind_of = |type|
	match type {
		"Handle.Model" => Ok(Model)
		"Handle.Image" => Ok(Image)
		"Handle.Sound" => Ok(Sound)
		"Handle.Font" => Ok(Font)
		"Handle.Clip" => Ok(Clip({ seconds: 0, loops: False }))
		_ => Err(NoKind)
	}

number_after : Str, Str -> U32
number_after = |text, word| {
	digits = (text.split_on(word).get(1) ?? "").to_utf8().keep_until(|b| b < '0' or b > '9')
	U32.from_str(Str.from_utf8_lossy(digits)) ?? 0
}

props : Str
props =
	\\import assets.Handle
	\\
	\\## The assets of the pack props. The asset plugin makes this module from art/props.
	\\Props :: [].{
	\\	## The pack, for `Library.want`.
	\\	pack : Handle.Pack
	\\	pack = { id: 2, ids: 1007086858 }
	\\
	\\	## art/props/kit.glb
	\\	floor : Handle.Model
	\\	floor = { id: 131072 }
	\\
	\\	## art/props/kit.glb
	\\	hand : Handle.Socket
	\\	hand = { model: 65536, index: 0 }
	\\
	\\	## art/props/walk it.glb
	\\	walk : Handle.Clip
	\\	walk = { id: 131073, seconds: F32.from_bits(1065353216), loops: Bool.False }
	\\}

expect Names.read(props) == Ok({
	pack: { id: 2, ids: 1007086858 },
	names: [
		{ name: "Props.floor", from: "art/props/kit.glb", kind: Model, id: 131072 },
		{ name: "Props.walk", from: "art/props/walk it.glb", kind: Clip({ seconds: 1065353216, loops: False }), id: 131073 },
	],
})
expect Names.read("Yard :: [].{\n\tpack : Handle.Pack\n}") == Err(NoPack)
