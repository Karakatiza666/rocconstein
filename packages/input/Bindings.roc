import Binding
import Context
import Source
import Touch

## The input map of a game as one table, which a frame only reads.
##
## ```roc
## keys : Bindings(Act)
## keys = Bindings.new(
## 	[("Move", Move), ("Jump", Jump)],
## 	[{ name: "play", modal: False, bindings: [Binding.on(Jump, Key(Space))] }],
## )
## ```
##
## `new` of a constant runs at compile time, so a wrong map is a compile error: an action that is
## not in the list, an action with no binding, two actions with one index, an index over 63, a
## value on two axes on an index over 7, two contexts with one name. For a binding of a `.rocl`
## file the message has its line.
##
## An action that has no key until the player chooses one is bound to `Unbound`. A map with no
## bindings at all is for a game that takes no input.
Bindings(a) :: {
	rows : List(Bindings.Row),
	actions : List((Str, a)),
	contexts : List(Str),
	modal : U64,
	areas : List(Touch.Area),
	has_needs : Bool,
}.{

	## Engine: one binding of one source. `code` is the source now, `saved` the one the game gave
	## it. `slot`: the number of `saved` among those of its action and context.
	Row : {
		layer : U64,
		index : U64,
		code : U64,
		saved : U64,
		slot : U64,
		also : List(U64),
		needs : List(U64),
		when : Binding.Trigger,
		mods : List(Binding.Mod),
		rate : F32,
		x : F32,
		y : F32,
	}

	## A context, as the constant for `Mapper.turn_on`.
	Layer :: { bit : U64 }.{
		layer_bit : Bindings.Layer -> U64
		layer_bit = |l| l.bit
	}

	## `actions`: each action with its name for saved text. `contexts`: the lowest first.
	new : List((Str, a)), List(Context(a)) -> Bindings(a) where [a.index : a -> U64]
	new = |actions, contexts|
		match Bindings.check(actions, contexts) {
			Err(message) => {
				crash "input: ${message}"
			}
			Ok({}) => {
				rows = table_rows(contexts)
				{
					rows,
					actions,
					contexts: contexts.map(|c| c.name),
					modal: contexts.fold_with_index(0.U64, |bits, c, i| if (c.modal) bits.bitwise_or(1.U64.shl_wrap(i.to_u8_wrap())) else bits),
					areas: [],
					has_needs: rows.any(|r| !r.needs.is_empty()),
				}
			}
		}

	## Why `new` refuses this map.
	check : List((Str, a)), List(Context(a)) -> Try({}, Str) where [a.index : a -> U64]
	check = |actions, contexts| {
		var $seen = 0.U64
		for (name, action) in actions {
			i = action.index()
			if i > 63 {
				return Err("${name} has index ${i.to_str()}. The highest is 63")
			}
			bit = 1.U64.shl_wrap(i.to_u8_wrap())
			if $seen.bitwise_and(bit) != 0 {
				return Err("${name} has index ${i.to_str()}, which another action has")
			}
			$seen = $seen.bitwise_or(bit)
		}
		if contexts.len() > 64 {
			return Err("there are more than 64 contexts")
		}
		var $bound = 0.U64
		var $names = []
		for c in contexts {
			if $names.contains(c.name) {
				return Err("there are two contexts ${c.name}")
			}
			$names = $names.append(c.name)
			for b in c.bindings {
				parts = b.parts()
				i = parts.action.index()
				at = if (parts.line == 0) c.name else "line ${parts.line.to_str()}: ${c.name}"
				if i > 63 or $seen.shr_zf_wrap(i.to_u8_wrap()).bitwise_and(1) == 0 {
					return Err("${at} binds the action with index ${i.to_str()}, which is not in the list of actions")
				}
				if i > 7 and two_axes(parts.from, parts.mods) {
					return Err("${at} binds two axes to ${name_of(actions, i)}, which has index ${i.to_str()}. Actions with axes have an index below 8")
				}
				$bound = $bound.bitwise_or(1.U64.shl_wrap(i.to_u8_wrap()))
			}
		}
		if $bound != 0 {
			for (name, action) in actions {
				if $bound.shr_zf_wrap(action.index().to_u8_wrap()).bitwise_and(1) == 0 {
					return Err("no context binds ${name}. Bind it to a source, or to `Unbound` until the player chooses one")
				}
			}
		}
		Ok({})
	}

	## The touch areas of the `Area(n)` sources. An area that no list entry has, or one that gives
	## two axes to an action over 7, crashes.
	with_areas : Bindings(a), List(Touch.Area) -> Bindings(a) where [a.index : a -> U64]
	with_areas = |b, areas| {
		for r in b.rows {
			if r.code >= 256 and r.code < 320 {
				match areas.get(r.code - 256) {
					Err(_) => {
						crash "input: ${name_of(b.actions, r.index)} is bound to Area(${(r.code - 256).to_str()}), and the list of areas has only ${areas.len().to_str()}. The first is Area(0)"
					}
					Ok(area) =>
						match area.kind {
							Look | Joystick(_) =>
								if r.index > 7 {
									crash "input: Area(${(r.code - 256).to_str()}) gives two axes to ${name_of(b.actions, r.index)}, which has index ${r.index.to_str()}. Actions with axes have an index below 8"
								}
							_ => {}
						}
				}
			}
		}
		{ ..b, areas }
	}

	## The constant of a context. An unknown name crashes, at compile time for a constant.
	layer : Bindings(a), Str -> Bindings.Layer
	layer = |b, name|
		match b.contexts.find_first_index(|n| n == name) {
			Ok(i) => { bit: 1.U64.shl_wrap(i.to_u8_wrap()) }
			Err(_) => {
				crash "input: no context ${name}. The contexts are ${Str.join_with(b.contexts, ", ")}"
			}
		}

	## The sources of an action in a context, in the order of the map. A form or a prompt shows
	## them. The place in this list is the slot of `Rebind.rebind`.
	slots : Bindings(a), Str, a -> List(Source.Source) where [a.index : a -> U64]
	slots = |b, context, action| {
		at = b.contexts.find_first_index(|n| n == context) ?? 64
		index = action.index()
		var $slots = []
		for r in b.rows {
			if r.layer == at and r.index == index and r.slot == $slots.len() {
				$slots = $slots.append(Source.of_code(r.code))
			}
		}
		$slots
	}

	## Engine: the rows, the highest context first and in it the longest chord first.
	row_list : Bindings(a) -> List(Bindings.Row)
	row_list = |b| b.rows

	## Engine: the rows changed one by one.
	map_rows : Bindings(a), (Bindings.Row -> Bindings.Row) -> Bindings(a)
	map_rows = |b, f| { ..b, rows: b.rows.map(f) }

	## Engine: each action with its saved name.
	action_list : Bindings(a) -> List((Str, a))
	action_list = |b| b.actions

	## Engine: the names of the contexts, lowest first.
	context_names : Bindings(a) -> List(Str)
	context_names = |b| b.contexts

	area_list : Bindings(a) -> List(Touch.Area)
	area_list = |b| b.areas

	modal_bits : Bindings(a) -> U64
	modal_bits = |b| b.modal

	has_needs : Bindings(a) -> Bool
	has_needs = |b| b.has_needs
}

name_of : List((Str, a)), U64 -> Str where [a.index : a -> U64]
name_of = |actions, i| actions.fold("an action", |found, (name, action)| if (action.index() == i) name else found)

two_axes : [One(Source.Source), Cross({ up : Source.Source, left : Source.Source, down : Source.Source, right : Source.Source })], List(Binding.Mod) -> Bool
two_axes = |from, mods|
	mods.any(|m| match m {
		Swap => True
		_ => False
	}) or match from {
		Cross(_) => True
		One(source) =>
			match source {
				MouseDelta | Wheel | Gyro | Stick(_) => True
				_ => False
			}
	}

# The rows of all bindings, then ordered. A cross is four rows with a direction each.
table_rows : List(Context(a)) -> List(Bindings.Row) where [a.index : a -> U64]
table_rows = |contexts| {
	var $rows = []
	var $layer = 0.U64
	for c in contexts {
		layer = $layer
		for b in c.bindings {
			parts = b.parts()
			also = parts.also.map(Source.code)
			one = |source, x, y| {
				layer,
				index: parts.action.index(),
				code: Source.code(source),
				saved: Source.code(source),
				slot: 0,
				also,
				needs: parts.needs,
				when: parts.when,
				mods: parts.mods,
				rate: parts.rate,
				x,
				y,
			}
			match parts.from {
				One(source) => {
					$rows = $rows.append(one(source, 1, 0))
				}
				Cross(k) => {
					$rows = $rows.append(one(k.up, 0, 1)).append(one(k.left, -1, 0)).append(one(k.down, 0, -1)).append(one(k.right, 1, 0))
				}
			}
		}
		$layer = $layer + 1
	}
	numbered = with_slots($rows)
	longest = numbered.fold(0.U64, |n, r| n.max(r.also.len()))
	var $ordered = List.with_capacity(numbered.len())
	var $at = contexts.len()
	while $at > 0 {
		$at = $at - 1
		var $chord = longest + 1
		while $chord > 0 {
			$chord = $chord - 1
			for r in numbered {
				if r.layer == $at and r.also.len() == $chord {
					$ordered = $ordered.append(r)
				}
			}
		}
	}
	$ordered
}

# Number the sources of each action in each context, in map order. Bindings with one source
# (a tap and a hold of one key) share its slot, so a rebinding moves both.
with_slots : List(Bindings.Row) -> List(Bindings.Row)
with_slots = |rows|
	rows.fold(
		[],
		|done, r| {
			same = done.keep_if(|d| d.layer == r.layer and d.index == r.index)
			slot = match same.keep_if(|d| d.saved == r.saved).first() {
				Ok(d) => d.slot
				Err(_) => same.fold(0.U64, |n, d| n.max(d.slot + 1))
			}
			done.append({ ..r, slot })
		},
	)

# ------------------------------------------------------------ tests

Act := [Move, Jump, Fire, Other, High].{
	index : Act -> U64
	index = |a|
		match a {
			Move => 0
			Jump => 8
			Fire => 8
			Other => 9
			High => 64
		}
}

play : List(Binding(Act)) -> Context(Act)
play = |bindings| { name: "play", modal: False, bindings }

# The four refusals of an action map, each with its text.
expect Bindings.check([("High", Act.High)], []) == Err("High has index 64. The highest is 63")

expect Bindings.check([("Jump", Act.Jump), ("Fire", Act.Fire)], []) == Err("Fire has index 8, which another action has")

expect Bindings.check([("Jump", Act.Jump)], [play([Binding.on(Other, Key(Space))])]) == Err("play binds the action with index 9, which is not in the list of actions")

expect Bindings.check([("Jump", Act.Jump)], [play([Binding.on(Jump, Stick(Left))])]) == Err("play binds two axes to Jump, which has index 8. Actions with axes have an index below 8")

expect Bindings.check([("Jump", Act.Jump)], [play([Binding.on(Jump, Key(KeyW)).swap()])]).is_err()

expect Bindings.check([("Jump", Act.Jump)], [play([Binding.cross(Jump, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) })])]).is_err()

expect Bindings.check([("Move", Act.Move)], [play([]), play([])]) == Err("there are two contexts play")

expect Bindings.check([("Move", Act.Move), ("Jump", Act.Jump)], [play([Binding.on(Move, Stick(Left)), Binding.on(Jump, Trigger(Right))])]) == Ok({})

# The line of an item is in the message.
expect {
	c : Context(Act)
	c = Context.new("play").own(7, Binding.on(Jump, Key(Space))).own(8, Binding.on(Other, Key(KeyW)))
	Bindings.check([("Jump", Act.Jump)], [c]) == Err("line 8: play binds the action with index 9, which is not in the list of actions")
}

expect {
	c : Context(Act)
	c = Context.new("play").own(9, Binding.on(Jump, Stick(Left)))
	Bindings.check([("Jump", Act.Jump)], [c]) == Err("line 9: play binds two axes to Jump, which has index 8. Actions with axes have an index below 8")
}

# Each action needs a binding, in any context, unless the map has none at all.
expect Bindings.check([("Jump", Act.Jump), ("Other", Act.Other)], [play([Binding.on(Jump, Key(Space))])]) == Err("no context binds Other. Bind it to a source, or to `Unbound` until the player chooses one")

expect Bindings.check([("Jump", Act.Jump), ("Other", Act.Other)], [play([Binding.on(Jump, Key(Space)), Binding.on(Other, Unbound)])]) == Ok({})

expect Bindings.check([("Jump", Act.Jump)], [play([])]) == Ok({}) and Bindings.check([("Jump", Act.Jump)], []) == Ok({})

# The order: the highest context first, then the longest chord.
expect {
	low = play([Binding.on(Jump, Key(KeyS)), Binding.on(Jump, Key(KeyS)).and_held(Key(ShiftLeft))])
	high : Context(Act)
	high = { name: "menu", modal: True, bindings: [Binding.on(Jump, Key(KeyM))] }
	b = Bindings.new([("Jump", Act.Jump)], [low, high])
	b.row_list().map(|r| (r.layer, r.also.len())) == [(1, 0), (0, 1), (0, 0)] and b.modal_bits() == 2 and b.layer("menu").layer_bit() == 2
}

# Slots count distinct sources. A tap and a hold of one key share one.
expect {
	b = Bindings.new([("Jump", Act.Jump)], [play([Binding.on(Jump, Key(Space)).tap(200), Binding.on(Jump, Pad(South)), Binding.on(Jump, Key(Space)).hold(500)])])
	b.slots("play", Jump) == [Key(Space), Pad(South)] and b.slots("menu", Jump) == []
}

# A context built item by item.
expect {
	c : Context(Act)
	c = Context.new("menu").modal().own(1, Binding.on(Jump, Key(Space)))
	c.modal and c.bindings.len() == 1
}
