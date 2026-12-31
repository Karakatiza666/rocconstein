import scene.Ref

## One area of `Areas`, as an author writes it: an outline, a line with a width or a circle,
## with its kind, and the areas that it owns. `Areas.outline`, `line` and `circle` make one.
Area(k) :: { name : Str, at : U32, form : Area.Form, kind : k, curve : F32, mix : F32, does : Area.Heights, owned : List(Area(k)) }.{

	## A point of an outline or a line, `(x, z)`.
	P : (F32, F32)

	Form : [Outline(List(Area.P)), Line(List(Area.P), F32), Circle(F32, F32, F32)]

	## What an area does to the height of the ground: at its outline, and further inside. `bank`, `height`,
	## `by` and `at` are metres. `Up` with a height below 0 is a cut.
	Heights : { outline : [Ground, Level({ at : F32, bank : F32 }), Flat({ by : F32, bank : F32 })], inside : [Even, Up({ height : F32, bank : F32 })] }

	## For `Areas`: an area with no name that owns nothing.
	of : k, Area.Form -> Area(k)
	of = |kind, form| { name: "", at: 0, form, kind, curve: 0, mix: 0, does: Area.untouched, owned: [] }

	## The ground as it is.
	untouched : Area.Heights
	untouched = { outline: Ground, inside: Even }

	## The name of the area, for `find` and `set`.
	named : Area(k), Ref -> Area(k)
	named = |a, ref| { ..a, name: ref.text() }

	## Corners as curves with this radius.
	round : Area(k), F32 -> Area(k)
	round = |a, radius| { ..a, curve: radius }

	## The width over which a picture mixes the kind with the one around it. It changes no
	## answer of `Areas`.
	soft : Area(k), F32 -> Area(k)
	soft = |a, width| { ..a, mix: width }

	## The ground has the height `at` in the whole area, and outside goes from there to the ground around it
	## over `bank` metres: a plateau, or the shore of a lake when `cut` follows. `level` and `flat` replace
	## each other.
	level : Area(k), { at : F32, bank : F32 } -> Area(k)
	level = |a, to| { ..a, does: { ..a.does, outline: Level(to) } }

	## For a line: the ground is flat across it, with the height that its middle has plus `by`, and outside
	## goes to the ground around it over `bank` metres. A road has a `by` of 0, and a river one below 0.
	flat : Area(k), { by : F32, bank : F32 } -> Area(k)
	flat = |a, to| { ..a, does: { ..a.does, outline: Flat(to) } }

	## The ground goes down inside of the outline, by `depth` metres over `bank` metres. `cut` and `raise`
	## replace each other. After `level` or `flat` it starts with the slope that the bank outside has.
	cut : Area(k), { depth : F32, bank : F32 } -> Area(k)
	cut = |a, { depth, bank }| a.raise({ height: 0 - depth, bank })

	## The ground goes up inside of the outline, by `height` metres over `bank` metres.
	raise : Area(k), { height : F32, bank : F32 } -> Area(k)
	raise = |a, by| { ..a, does: { ..a.does, inside: Up(by) } }

	## Areas that this one owns.
	add : Area(k), List(Area(k)) -> Area(k)
	add = |a, more| { ..a, owned: a.owned.concat(more) }

	## For a `.rocl` file: add an item of the source line `line`.
	own : Area(k), U32, c -> Area(k) where [c.to_area_part : c -> [AreaPart(Area(k))]]
	own = |a, line, item| match item.to_area_part() {
		AreaPart(x) => { ..a, owned: a.owned.append(x.at_line(line)) }
	}

	to_area_part : Area(k) -> [AreaPart(Area(k))]
	to_area_part = |a| AreaPart(a)

	## For a `.rocl` file: the source line of the area.
	at_line : Area(k), U32 -> Area(k)
	at_line = |a, line| { ..a, at: line }

	## For `Areas`: what the area holds.
	parts : Area(k) -> { name : Str, line : U32, form : Area.Form, kind : k, round : F32, soft : F32, does : Area.Heights, owns : List(Area(k)) }
	parts = |a| { name: a.name, line: a.at, form: a.form, kind: a.kind, round: a.curve, soft: a.mix, does: a.does, owns: a.owned }
}
