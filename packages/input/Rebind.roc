import Binding
import Bindings
import Source

## The edits of a rebinding form, and their saved text. The form shows `Bindings.slots`, calls
## `Mapper.listen`, reads `Mapper.heard`, shows `conflicts` and writes `rebind`. A task keeps
## `to_text` and gives it back to `from_text` at the next start, after `Bindings.new`.
##
## The text holds one line per changed key: context, action name, slot (the place among the keys of
## the action, from 0), the key of the game, the new key, with tabs between. Triggers and modifiers
## stay with the game, so a new release can tune them. A new release can also change the keys: a line
## goes to the slot that has its key of the game now, else to its slot. A line that does not read, or
## whose context, action or slot is gone, is skipped.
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
	## place. Another action of the context that has the source keeps it, and then one press does
	## both. A form asks `conflicts` first and shows the player what it finds.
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
					line = "${context}\t${name}\t${r.slot.to_str()}\t${Source.name(Source.of_code(r.saved))}\t${Source.name(Source.of_code(r.code))}\n"
					if a.index() == r.index and !$lines.contains(line) {
						$lines = $lines.append(line)
					}
				}
			}
		}
		Str.join_with($lines, "")
	}

	## The keys of the game with the changes of the text. Changes from before are dropped, so the
	## empty text gives the keys of the game back.
	from_text : Bindings(a), Str -> Bindings(a) where [a.index : a -> U64]
	from_text = |bindings, text| {
		rows = bindings.row_list()
		lines = text.split_on("\n").fold(
			[],
			|all, line|
				match read_line(bindings, line) {
					Ok(l) => all.append({ ..l, moved: rows.any(|r| r.layer == l.layer and r.index == l.index and r.saved == l.saved) })
					Err(_) => all
				},
		)
		bindings.map_rows(
			|r| {
				of_action = lines.keep_if(|l| l.layer == r.layer and l.index == r.index)
				# A line whose key of the game is in the map belongs to that key, also in another slot.
				found = match of_action.keep_if(|l| l.saved == r.saved).last() {
					Ok(l) => Ok(l)
					Err(_) => of_action.keep_if(|l| !l.moved and l.slot == r.slot).last()
				}
				match found {
					Ok(l) => { ..r, code: l.code }
					Err(_) => { ..r, code: r.saved }
				}
			},
		)
	}
}

# `moved`: the key of the game is in the map, in this slot or another.
Line : { layer : U64, index : U64, slot : U64, saved : U64, code : U64, moved : Bool }

read_line : Bindings(a), Str -> Try(Line, [Skipped]) where [a.index : a -> U64]
read_line = |bindings, line|
	match line.split_on("\t") {
		[context, name, place, saved, source] => {
			index = bindings.action_list().fold(64.U64, |found, (n, a)| if (n == name) a.index() else found)
			match (U64.from_str(place), Source.parse(source)) {
				(Ok(slot), Ok(to)) =>
					# An action with two axes takes no source with two axes above index 7.
					if (index > 7 and two_axes(to)) {
						Err(Skipped)
					} else {
						# A key that this version does not know is in no row.
						from = match Source.parse(saved) {
							Ok(s) => Source.code(s)
							Err(_) => no_code
						}
						Ok({ layer: layer_of(bindings, context), index, slot, saved: from, code: Source.code(to), moved: False })
					}
				_ => Err(Skipped)
			}
		}
		_ => Err(Skipped)
	}

no_code : U64
no_code = 0xFFFF_FFFF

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

expect Rebind.to_text(Rebind.rebind(map, "play", Jump, 0, Key(Enter))) == "play\tJump\t0\tSpace\tEnter\n"

# The saved text reads back.
expect {
	changed = Rebind.rebind(Rebind.rebind(Rebind.rebind(map, "play", Jump, 1, Pad(East)), "play", Move, 3, Key(ArrowRight)), "menu", Fire, 0, Unbound)
	loaded = Rebind.from_text(map, Rebind.to_text(changed))
	loaded.row_list() == changed.row_list() and loaded.row_list() != map.row_list()
}

# A context, an action and a slot that are gone, a new key and a slot that do not read, a line of the
# format of 0.1.0, and a broken line are skipped. The line that fits loads.
expect {
	old = "car\tJump\t0\tSpace\tKeyJ\nplay\tDuck\t0\tSpace\tKeyJ\nplay\tJump\t2\tKeyQ\tKeyJ\nplay\tJump\t0\tSpace\tHyper\nplay\tJump\tx\tSpace\tKeyJ\nplay\tJump\tSpace\t\tDown\nshort\n\nplay\tFire\t0\tButtonPrimary\tKeyF\n"
	loaded = Rebind.from_text(map, old)
	loaded.slots("play", Jump) == [Key(Space), Pad(South)] and loaded.slots("play", Fire) == [Key(KeyF)]
}

# The keys of `Jump` in a release that has these sources for it, after the load of `text`.
jump_after : List(Source.Source), Str -> List(Source.Source)
jump_after = |sources, text| Rebind.from_text(release(sources), text).slots("play", Jump)

release : List(Source.Source) -> Bindings(Act)
release = |sources| Bindings.new([("Jump", Act.Jump), ("Fire", Act.Fire)], [{ name: "play", modal: False, bindings: sources.map(|s| Binding.on(Act.Jump, s)).append(Binding.on(Act.Fire, Key(KeyF))) }])

# The player changed the first key, Space, to Enter. The next release has another first key, a
# second key after or before it, or the keys in another order.
expect {
	text = Rebind.to_text(Rebind.rebind(release([Key(Space)]), "play", Jump, 0, Key(Enter)))
	jump_after([Key(KeyJ)], text) == [Key(Enter)] and jump_after([Key(Space), Pad(South)], text) == [Key(Enter), Pad(South)] and jump_after([Pad(South), Key(Space)], text) == [Pad(South), Key(Enter)]
}

# The player changed the second key. A release without it skips the line, and one with another
# second key keeps the choice.
expect {
	text = Rebind.to_text(Rebind.rebind(release([Key(Space), Pad(South)]), "play", Jump, 1, Pad(East)))
	jump_after([Key(Space)], text) == [Key(Space)] and jump_after([Key(Space), Pad(West)], text) == [Key(Space), Pad(East)]
}

# Both keys changed, and the first one is gone: the key that is left has its own line.
expect {
	both = Rebind.rebind(Rebind.rebind(release([Key(Space), Pad(South)]), "play", Jump, 0, Key(Enter)), "play", Jump, 1, Pad(East))
	jump_after([Pad(South)], Rebind.to_text(both)) == [Pad(East)]
}

# An action that is gone: its line is skipped, and the line of the other action loads.
expect {
	text = Rebind.to_text(Rebind.rebind(Rebind.rebind(release([Key(Space)]), "play", Jump, 0, Key(Enter)), "play", Fire, 0, Key(KeyG)))
	fire_only = Bindings.new([("Fire", Act.Fire)], [{ name: "play", modal: False, bindings: [Binding.on(Act.Fire, Key(KeyF))] }])
	Rebind.from_text(fire_only, text).slots("play", Fire) == [Key(KeyG)]
}

# No saved line gives two axes to an action that holds none.
expect Rebind.from_text(map, "play\tJump\t1\tPadSouth\tStickLeft\n").slots("play", Jump) == [Key(Space), Pad(South)]

# The whole choice of the player is in the text, so a load drops the changes from before it, and
# the empty text gives the keys of the game.
expect {
	changed = Rebind.rebind(map, "play", Jump, 0, Key(Enter))
	Rebind.from_text(changed, "").row_list() == map.row_list() and Rebind.from_text(changed, "play\tFire\t0\tButtonPrimary\tKeyF\n").slots("play", Jump) == [Key(Space), Pad(South)]
}

# A choice from before a release that adds `Move` on KeyF: `Move` has the key of the game, `Fire` the one
# of the player, and `conflicts` names both.
expect {
	keys = |actions, bindings| Bindings.new(actions, [{ name: "play", modal: False, bindings }])
	old = [("Jump", Act.Jump), ("Fire", Act.Fire)]
	first = [Binding.on(Act.Jump, Key(Space)), Binding.on(Act.Fire, Key(KeyE))]
	text = Rebind.to_text(Rebind.rebind(keys(old, first), "play", Fire, 0, Key(KeyF)))
	next = Rebind.from_text(keys(old.append(("Move", Act.Move)), first.append(Binding.on(Act.Move, Key(KeyF)))), text)
	next.slots("play", Move) == [Key(KeyF)] and next.slots("play", Fire) == [Key(KeyF)] and Rebind.conflicts(next, "play", Fire, Key(KeyF)) == [Move] and Rebind.conflicts(next, "play", Move, Key(KeyF)) == [Fire]
}
