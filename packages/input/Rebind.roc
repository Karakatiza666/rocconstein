import Binding
import Bindings
import Source

## The edits of a rebinding form, and their saved text. The form shows `Bindings.slots`, calls
## `Mapper.listen`, reads `Mapper.heard`, shows `conflicts` and writes `rebind`. A task keeps
## `to_text` and gives it back to `from_text` at the next start, after `Bindings.new`.
##
## The text holds one line per changed slot: context, action name, the source of the game, the new
## source, with tabs between. Triggers and modifiers stay with the game, so a new release can tune
## them. A line that does not read, or names something that is gone, is skipped.
Rebind :: [].{

	## The other actions of the context that use `source`. Contexts do not conflict: the higher one
	## takes the source.
	conflicts : Bindings(a), Str, a, Source.Source -> List(a) where [a.index : a -> U64]
	conflicts = |bindings, context, action, source| {
		layer = layer_of(bindings, context)
		code = Source.code(source)
		var $found = []
		for r in bindings.row_list() {
			if r.layer == layer and r.code == code and code != 255 and r.index != action.index() and !$found.any(|a| a.index() == r.index) {
				for (_, a) in bindings.action_list() {
					if a.index() == r.index {
						$found = $found.append(a)
					}
				}
			}
		}
		$found
	}

	## Give the slot `slot` of the action the source `source`. `Unbound` removes it and keeps its
	## place.
	rebind : Bindings(a), Str, a, U64, Source.Source -> Bindings(a) where [a.index : a -> U64]
	rebind = |bindings, context, action, slot, source| {
		layer = layer_of(bindings, context)
		index = action.index()
		code = Source.code(source)
		bindings.map_rows(|r| if (r.layer == layer and r.index == index and r.slot == slot) { ..r, code } else r)
	}

	to_text : Bindings(a) -> Str where [a.index : a -> U64]
	to_text = |bindings| {
		var $lines = []
		for r in bindings.row_list() {
			if r.code != r.saved {
				context = bindings.context_names().get(r.layer) ?? ""
				for (name, a) in bindings.action_list() {
					line = "${context}\t${name}\t${Source.name(Source.of_code(r.saved))}\t${Source.name(Source.of_code(r.code))}\n"
					if a.index() == r.index and !$lines.contains(line) {
						$lines = $lines.append(line)
					}
				}
			}
		}
		Str.join_with($lines, "")
	}

	from_text : Bindings(a), Str -> Bindings(a) where [a.index : a -> U64]
	from_text = |bindings, text|
		text.split_on("\n").fold(
			bindings,
			|kept, line|
				match line.split_on("\t") {
					[context, name, saved, source] => {
						layer = layer_of(kept, context)
						index = kept.action_list().fold(64.U64, |found, (n, a)| if (n == name) a.index() else found)
						match (Source.parse(saved), Source.parse(source)) {
							(Ok(from), Ok(to)) => {
								from_code = Source.code(from)
								code = Source.code(to)
								# An action with two axes takes no source with two axes above index 7.
								if (index > 7 and two_axes(to)) {
									kept
								} else {
									kept.map_rows(|r| if (r.layer == layer and r.index == index and r.saved == from_code) { ..r, code } else r)
								}
							}
							_ => kept
						}
					}
					_ => kept
				},
		)
}

layer_of : Bindings(a), Str -> U64
layer_of = |bindings, context| bindings.context_names().find_first_index(|n| n == context) ?? 64

two_axes : Source.Source -> Bool
two_axes = |source|
	match source {
		MouseDelta | Wheel | Gyro | Stick(_) => True
		_ => False
	}

# ------------------------------------------------------------ tests

Act := [Jump, Fire, Move].{
	index : Act -> U64
	index = |a|
		match a {
			Jump => 8
			Fire => 9
			Move => 0
		}

	is_eq : Act, Act -> Bool
	is_eq = |a, b| a.index() == b.index()
}

map : Bindings(Act)
map = Bindings.new(
	[("Jump", Act.Jump), ("Fire", Act.Fire), ("Move", Act.Move)],
	[
		{
			name: "play",
			modal: False,
			bindings: [
				Binding.on(Jump, Key(Space)).tap(200),
				Binding.on(Jump, Key(Space)).hold(400),
				Binding.on(Jump, Pad(South)),
				Binding.on(Fire, Button(Primary)),
				Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
			],
		},
		{ name: "menu", modal: True, bindings: [Binding.on(Fire, Key(Space))] },
	],
)

# A source of another action in the same context is a conflict. Other contexts and Unbound none.
expect Rebind.conflicts(map, "play", Fire, Key(Space)) == [Jump]

expect Rebind.conflicts(map, "play", Jump, Key(Space)) == [] and Rebind.conflicts(map, "menu", Fire, Key(Space)) == [] and Rebind.conflicts(map, "menu", Jump, Key(Space)) == [Fire]

expect Rebind.conflicts(Rebind.rebind(map, "play", Jump, 0, Unbound), "play", Fire, Unbound) == []

# A slot moves all its bindings (a tap and a hold of one key), in its context only.
expect {
	new = Rebind.rebind(map, "play", Jump, 0, Key(Enter))
	new.slots("play", Jump) == [Key(Enter), Pad(South)] and new.row_list().count_if(|r| r.code == Source.code(Key(Enter))) == 2 and new.slots("menu", Fire) == [Key(Space)]
}

# A part of a cross.
expect Rebind.rebind(map, "play", Move, 0, Key(ArrowUp)).slots("play", Move) == [Key(ArrowUp), Key(KeyA), Key(KeyS), Key(KeyD)]

expect Rebind.to_text(map) == ""

expect Rebind.to_text(Rebind.rebind(map, "play", Jump, 0, Key(Enter))) == "play\tJump\tSpace\tEnter\n"

# The saved text reads back.
expect {
	changed = Rebind.rebind(Rebind.rebind(Rebind.rebind(map, "play", Jump, 1, Pad(East)), "play", Move, 3, Key(ArrowRight)), "menu", Fire, 0, Unbound)
	loaded = Rebind.from_text(map, Rebind.to_text(changed))
	loaded.row_list() == changed.row_list() and loaded.row_list() != map.row_list()
}

# Text of an older release: a context, an action, a source and a default that are gone, a line of
# the format of 0.1.0, and a broken line are skipped. The line that fits loads.
expect {
	old = "car\tJump\tSpace\tKeyJ\nplay\tDuck\tSpace\tKeyJ\nplay\tJump\tHyper\tKeyJ\nplay\tJump\tKeyQ\tKeyJ\nplay\tJump\tSpace\t\tDown\nshort\n\nplay\tFire\tButtonPrimary\tKeyF\n"
	loaded = Rebind.from_text(map, old)
	loaded.slots("play", Jump) == [Key(Space), Pad(South)] and loaded.slots("play", Fire) == [Key(KeyF)]
}

# No saved line gives two axes to an action that holds none.
expect Rebind.from_text(map, "play\tJump\tPadSouth\tStickLeft\n").slots("play", Jump) == [Key(Space), Pad(South)]
