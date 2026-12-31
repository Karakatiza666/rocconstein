import rocl.Doc
import rocl.Lex
import rocl.Words
import session.Session
import Names

## The asset that the author looks at.
##
## | Tag | Meaning |
## |---|---|
## | `Nothing` | no asset is selected |
## | `File` | a file of the list |
## | `Wgsl` | the active file, which is WGSL. Its text is that of the editor |
## | `Named` | the constant of a pack in the selected item, as `Props.crate` |
## | `Prefab` | the selected item calls a prefab of the file `path`. `call` is the text `hut(4)`, and `level` the type of a level that can have it, `Level(Kind)` |
## | `Unused` | the selected item defines a prefab that the file never calls, so its arguments are not known |
Target := [Nothing, File({ path : Str, kind : Kind }), Wgsl(Str), Named(Names.Name), Prefab({ path : Str, call : Str, level : Str }), Unused(Str)].{

	is_eq : _

	Kind : [Picture, Font, Sound, Model]

	## The kind of a file that is no text.
	kind_of : Str -> Try(Kind, [NoAsset])
	kind_of = |path| {
		extension = (path.split_on(".").last() ?? "").with_ascii_lowercased()
		match extension {
			"png" | "jpg" | "jpeg" => Ok(Picture)
			"ttf" | "otf" | "woff2" => Ok(Font)
			"wav" | "ogg" | "mp3" | "flac" => Ok(Sound)
			"glb" => Ok(Model)
			_ => Err(NoAsset)
		}
	}

	## `chosen`: the asset file that the author clicked last, `""` after a click on a text.
	of : Str, Session, List(Names.Name) -> Target
	of = |chosen, session, names|
		match Target.kind_of(chosen) {
			Ok(kind) => File({ path: chosen, kind })
			Err(NoAsset) =>
				match (session.active(), session.selected()) {
					(Ok(d), _) if d.path.ends_with(".wgsl") => Wgsl(d.path)
					(Ok({ path, items: Items(doc), .. }), Ok(selected)) if selected.path == path => of_item(path, doc, selected.item, names)
					_ => Nothing
				}
		}
}

of_item : Str, Doc, U64, List(Names.Name) -> Target
of_item = |path, doc, index, names| {
	items = Doc.items(doc)
	match items.get(index) {
		Err(_) => Nothing
		Ok(item) => {
			own = tokens_of(doc, item)
			looks = items.sublist({ start: index + 1, len: item.next.minus_saturated(index + 1) }).keep_if(|i| i.owner == Owner(index)).map(|i| tokens_of(doc, i)).keep_if(|t| word_at(doc, t, 0) == "Look")
			prefabs = prefabs_of(doc)
			match [own].concat(looks).map(|t| constant_in(doc, t, names)).find_first(|r| r.is_ok()) {
				Ok(Ok(name)) => Named(name)
				_ =>
					match prefabs.find_first(|p| item.owner == Top and p.name == item.piece.name) {
						Ok(defined) =>
							match items.map(|i| call_in(doc, tokens_of(doc, i), [defined])).find_first(|r| r.is_ok()) {
								Ok(Ok({ call, level })) => Prefab({ path, call, level })
								_ => Unused(defined.name)
							}
						Err(_) =>
							match call_in(doc, own, prefabs) {
								Ok({ call, level }) => Prefab({ path, call, level })
								Err(NoCall) => figure_of(item.piece.name, names)
							}
					}
			}
		}
	}
}

# The model of a pack with the name of the item, as `Foot.pikeman` for a row `pikeman` of a table.
figure_of : Str, List(Names.Name) -> Target
figure_of = |item, names|
	match names.find_first(|n| item != "" and n.name.ends_with(".${item}") and n.kind == Model) {
		Ok(name) => Named(name)
		Err(_) => Nothing
	}

tokens_of : Doc, Doc.Item -> List(Lex.Token)
tokens_of = |doc, item| Words.tokens(Doc.bytes(doc), item.at + item.piece.expr, item.at + item.piece.end)

word_at : Doc, List(Lex.Token), U64 -> Str
word_at = |doc, tokens, i| tokens.get(i).map_ok(|t| Str.from_utf8_lossy(Lex.bytes(Doc.bytes(doc), t))) ?? ""

constant_in : Doc, List(Lex.Token), List(Names.Name) -> Try(Names.Name, [NoName])
constant_in = |doc, tokens, names| {
	var $i = 0.U64
	while $i + 2 < tokens.len() {
		if word_at(doc, tokens, $i + 1) == "." {
			word = "${word_at(doc, tokens, $i)}.${word_at(doc, tokens, $i + 2)}"
			match names.find_first(|n| n.name == word) {
				Ok(name) => return Ok(name)
				Err(_) => {}
			}
		}
		$i = $i + 1
	}
	Err(NoName)
}

# A function of the file that gives a thing, and the type of a level that can have it.
Function : { name : Str, level : Str }

# The text of the call at the start of an item, when it calls one of these functions.
call_in : Doc, List(Lex.Token), List(Function) -> Try({ call : Str, level : Str }, [NoCall])
call_in = |doc, tokens, functions| {
	name = word_at(doc, tokens, 0)
	function = functions.find_first(|f| f.name == name) ? |_| NoCall
	if word_at(doc, tokens, 1) != "(" {
		return Err(NoCall)
	}
	depth = tokens.get(1).map_ok(|t| t.depth) ?? 0
	match (tokens.first(), tokens.drop_first(2).find_first(|t| t.kind == Close and t.depth == depth)) {
		(Ok(start), Ok(end)) => Ok({ call: Str.from_utf8_lossy(Doc.bytes(doc).sublist({ start: start.at, len: end.at + end.len - start.at })), level: function.level })
		_ => Err(NoCall)
	}
}

# The functions whose annotation gives a `Thing`.
prefabs_of : Doc -> List(Function)
prefabs_of = |doc|
	Str.from_utf8_lossy(Doc.bytes(doc)).split_on("\n").keep_if(|l| l.contains("->")).keep_oks(
		|l| {
			given = (l.split_on("->").last() ?? "").trim()
			match l.split_on(" : ") {
				[name, _] if given.starts_with("Thing(") => Ok({ name, level: "Level(${given.drop_prefix("Thing(")}" })
				_ => Err(NoPrefab)
			}
		},
	)

yard : Str
yard = "hut : F32 -> Thing(Kind)\nhut = |h| Thing.wall(2, h, 2)\n\nshed : F32 -> Thing(Kind)\nshed = |h| Thing.wall(1, h, 1)\n\nyard : Level(Kind)\nyard = Level.new({})\n\thome = hut(4 + size(1)).at(6, 0, -6)\n\tbox = Thing.new({}).look(Look.model(Props.crate).scale(2))\n\tpot = Thing.new({}).at(1, 0, 0)\n\t\tLook.model(Props.pot)\n\tplain = Thing.new({})\n"

names_of_props : List(Names.Name)
names_of_props = ["crate", "pot"].map(|n| { name: "Props.${n}", from: "art/props/kit.glb", kind: Model, id: 1 })

# The target of the item with this text at the start of its line.
target : Str -> Str
target = |start| {
	at = (yard.split_on(start).first() ?? "").to_utf8().len()
	session = Session.new({}).open("Yard.rocl", yard, Writable).select("Yard.rocl", { anchor: at, caret: at })
	match Target.of("", session, names_of_props) {
		Named(n) => n.name
		other => Str.inspect(other)
	}
}

text_of : Target -> Str
text_of = |t| Str.inspect(t)

expect target("home =") == text_of(Prefab({ path: "Yard.rocl", call: "hut(4 + size(1))", level: "Level(Kind)" }))
expect target("hut = ") == target("home =")
expect target("shed = ") == text_of(Unused("shed"))
expect [target("box ="), target("pot ="), target("plain =")] == ["Props.crate", "Props.pot", text_of(Nothing)]
# A row of a table with the name of a model has that model.
expect {
	of_row = |text| Target.of("", Session.new({}).open("Rules.rocl", text, Writable).select("Rules.rocl", { anchor: 0, caret: 0 }), names_of_props)
	of_row("crate = Rule.unit({ hp: 4 })\n") == Named({ name: "Props.crate", from: "art/props/kit.glb", kind: Model, id: 1 }) and of_row("lancer = Rule.unit({ hp: 4 })\n") == Nothing
}
expect Target.of("art/A.PNG", Session.new({}), []) == File({ path: "art/A.PNG", kind: Picture })
expect {
	session = Session.new({}).open("a.wgsl", "x", Writable)
	Target.of("", session, []) == Wgsl("a.wgsl") and Target.of("a.txt", Session.new({}), []) == Nothing
}
