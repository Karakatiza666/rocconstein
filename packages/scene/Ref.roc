## The name of a thing, to find it in a level or to change it in a prefab:
##
##     gate = Ref.of("gate")
##     Thing.wall(1.5, 1.5, 0.2).named(gate)
##     built.pose(gate)
##
## When several things have one name, `inner` says which one is meant.
Ref :: { path : List(Str), row : [Unknown, Row(U64)] }.{
	encoder_for : _
	parser_for : _

	of : Str -> Ref
	of = |name| if (name == "") crash "Ref.of: a name needs at least one letter" else { path: [name], row: Unknown }

	## The thing `r` somewhere inside this one: `hut_b.inner(lamp)`.
	inner : Ref, Ref -> Ref
	inner = |outer, r| { path: outer.path.concat(r.path), row: Unknown }

	## The name number `i` of a loop: `post.nth(2)` is `post#2`.
	nth : Ref, U64 -> Ref
	nth = |r, i| {
		last = r.path.len() - 1
		{ path: r.path.map_with_index(|name, at| if (at == last) "${name}#${i.to_str()}" else name), row: Unknown }
	}

	## The names from the outside to the thing, such as `hut_b.lamp`.
	text : Ref -> Str
	text = |r| Str.join_with(r.path, ".")

	## The same name, also when only one of the two knows its row.
	is_eq : Ref, Ref -> Bool
	is_eq = |a, b| a.path == b.path

	## Engine: the names, from the outside.
	path : Ref -> List(Str)
	path = |r| r.path

	## Engine: the row that `Level.Built.resolve` found.
	row : Ref -> [Unknown, Row(U64)]
	row = |r| r.row

	## Engine: the same name with its row.
	found : Ref, U64 -> Ref
	found = |r, i| { path: r.path, row: Row(i) }

	## Engine: the known names for a message, at most 20 of them.
	listed : List(Str) -> Str
	listed = |names| {
		shown = Str.join_with(names.take_first(20), ", ")
		if names.is_empty() {
			"Nothing here has a name"
		} else if names.len() <= 20 {
			"The names are ${shown}"
		} else {
			"The names are ${shown} and ${(names.len() - 20).to_str()} more"
		}
	}
}

expect Ref.of("post").nth(2).text() == "post#2"

expect Ref.of("hut_b").inner(Ref.of("lamp")).nth(0).text() == "hut_b.lamp#0"

expect Ref.of("a").found(3) == Ref.of("a") and Ref.of("a") != Ref.of("b") and Ref.of("a").inner(Ref.of("b")) != Ref.of("b")

expect Ref.listed([]) == "Nothing here has a name" and Ref.listed(["a", "b"]) == "The names are a, b"

expect {
	text = Ref.listed(List.repeat("a", 22))
	text.starts_with("The names are a, a") and text.ends_with("a and 2 more") and Ref.listed(List.repeat("a", 20)).ends_with(", a")
}
