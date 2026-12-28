import draw.Pen
import rb.Game
import rb.Store
import text.Book
import Setting

## The debug panel of a game. A game keeps a `Debug.State` in its model and calls `Debug.turn`
## before each `Game.step`. While the panel is closed, a turn is one test of a flag and no
## allocation. A release game that does not call the package has nothing of it.
##
## ```roc
## tools : Debug.Spec(W)
## tools = {
##     probes: [Debug.entities("rocks", |w| w.rocks), Debug.number("wave", |w| w.wave.to_f32())],
##     knobs: [Debug.knob(Setting.new("gravity", 0, 20), gravity)],
##     groups: ["colliders"],
## }
##
## # In each turn that steps the game
## (debug, game) = Debug.turn(model.debug, model.game, facts)
## # .. Game.step(spec, game, ..), then in the drawing
## s2 = Draw.paint(s1, art, Screen, { lines: Debug.lines(debug, tools, spec, game), ink }, Debug.paint)
## ```
##
## The host counts allocations for one call, not for a phase. So `profile` steps the game one
## entry of a step in each turn (`Game.Phases(1)`), with a turn that runs nothing between two
## steps as the base. The game runs slowly while it measures.
Debug :: [].{

	## A number of the world that the panel changes. Make it with `knob`.
	Knob(w) :: { setting : Setting, get : w -> F32, set : w, F32 -> w }

	knob : Setting, Game.Lens(w, F32, F32, F32) -> Debug.Knob(w)
	knob = |setting, lens| {
		setting,
		get: |w| lens(w, 0, |a, _| (a, a)).1,
		set: |w, v| lens(w, v, |_, x| (x, x)).0,
	}

	## A line of the panel. `item` is the text of one entity, "" for a number.
	Probe(w) :: { name : Str, value : w -> Str, item : w, U64 -> Str }

	number : Str, (w -> F32) -> Debug.Probe(w)
	number = |name, read| { name, value: |w| read(w).to_str(), item: |_, _| "" }

	## The count of a store, and the text of one of its entities (`show`), in the order of the
	## store.
	entities : Str, (w -> Store(e)) -> Debug.Probe(w)
	entities = |name, read| {
		name,
		value: |w| read(w).len().to_str(),
		item: |w, index| read(w).fold(
			{ at: 0.U64, found: "" },
			|{ at, found }, _, entity| { at: at + 1, found: if (at == index) Str.inspect(entity) else found },
		).found,
	}

	## What the tools can see. Make it a top-level constant, as `Game.Spec`.
	Spec(w) : { probes : List(Debug.Probe(w)), knobs : List(Debug.Knob(w)), groups : List(Str) }

	## The counters of the last turn, from the report `FrameStats` of a check host. A release
	## host sends none.
	Counts : { allocs : U32, bytes : U32, largest : U32, cpu_ns : U64 }

	## `gap_ns`: the time since the frame before.
	Facts : { gap_ns : U64, stats : [NoStats, Stats(Debug.Counts)] }

	## One entry of a step in the table. The counts are sums over `runs` turns, but `largest` is
	## the largest request of any of them.
	Row : { name : Str, runs : U64, allocs : U64, bytes : U64, largest : U32, cpu_ns : U64 }

	State :: {
		open : Bool,
		chosen : U64,
		selected : [None, At(U64, U64)],
		groups : U64,
		gap_ns : U64,
		last : [NoStats, Stats(Debug.Counts)],
		run : [Off, On({ rounds_left : U64, pending : [Nothing, Idle, Entry(U64)], after : Game.Mode })],
		rows : List(Debug.Sum),
		idle : Debug.Sum,
	}

	## The sums of one row.
	Sum : { runs : U64, allocs : U64, bytes : U64, largest : U32, cpu_ns : U64 }

	## Closed, with nothing measured.
	new : Game.Spec(w, i, ev, c, x) -> Debug.State
	new = |spec| {
		open: False,
		chosen: 0,
		selected: None,
		groups: 0,
		gap_ns: 0,
		last: NoStats,
		run: Off,
		rows: List.repeat(no_runs, Game.names(spec).len()),
		idle: no_runs,
	}

	## A closed panel of no game, for a model before `new`. It allocates nothing.
	none : Debug.State
	none = { open: False, chosen: 0, selected: None, groups: 0, gap_ns: 0, last: NoStats, run: Off, rows: [], idle: no_runs }

	is_open : Debug.State -> Bool
	is_open = |s| s.open

	## Open or close the panel. A profile stops at the close, and the game gets the mode that the
	## profile was given.
	toggle : Debug.State, Game.State(w, i, ev, c) -> (Debug.State, Game.State(w, i, ev, c))
	toggle = |state, game| {
		{ open, chosen, selected, groups, gap_ns, last, run, rows, idle } = state
		restored = match run {
			On({ after, .. }) => Game.set_mode(game, after)
			Off => game
		}
		({ open: !open, chosen, selected, groups, gap_ns, last, run: Off, rows, idle }, restored)
	}

	## Open the panel and measure `rounds` steps. The table of the last profile goes away. At the
	## end, and at a close before it, the game gets the mode `after`, usually `Run`.
	profile : Debug.State, U64, Game.Mode -> Debug.State
	profile = |state, rounds, after| {
		{ open: _, chosen, selected, groups, gap_ns, last, run: _, rows, idle: _ } = state
		{
			open: True,
			chosen,
			selected,
			groups,
			gap_ns,
			last,
			run: if (rounds == 0) Off else On({ rounds_left: rounds, pending: Nothing, after }),
			rows: cleared(rows, 0),
			idle: no_runs,
		}
	}

	profiling : Debug.State -> Bool
	profiling = |s| s.run != Off

	## One turn, before `Game.step`: take the counts of the turn before, and set the mode of the
	## game for the step that comes. Call it in each turn that steps the game. A closed panel
	## gives both back as they are.
	turn : Debug.State, Game.State(w, i, ev, c), Debug.Facts -> (Debug.State, Game.State(w, i, ev, c))
	turn = |state, game, facts|
		if !state.open {
			(state, game)
		} else {
			measured(state, game, facts)
		}

	# ---- knobs, entities and groups

	## The knob that `nudge` changes moves by `steps` in the list, and wraps.
	select : Debug.State, Debug.Spec(w), I32 -> Debug.State
	select = |state, tools, steps| {
		{ open, chosen, selected, groups, gap_ns, last, run, rows, idle } = state
		n = tools.knobs.len()
		next = if (n == 0) 0 else (chosen.to_i64_wrap() + steps.to_i64()).mod_by(n.to_i64_wrap()).to_u64_wrap()
		{ open, chosen: next, selected, groups, gap_ns, last, run, rows, idle }
	}

	## Change the selected knob by `steps` steps of its setting.
	nudge : Debug.State, Debug.Spec(w), Game.State(w, i, ev, c), I32 -> Game.State(w, i, ev, c)
	nudge = |state, tools, game, steps|
		match tools.knobs.get(state.chosen) {
			Ok(k) => with_knob(game, k, |v| k.setting.nudge(v, steps))
			Err(_) => game
		}

	## Set the knob of this name, inside its limits. An unknown name does nothing.
	set : Debug.Spec(w), Game.State(w, i, ev, c), Str, F32 -> Game.State(w, i, ev, c)
	set = |tools, game, name, value|
		match tools.knobs.keep_if(|k| k.setting.name == name).get(0) {
			Ok(k) => with_knob(game, k, |_| k.setting.clamp(value))
			Err(_) => game
		}

	## Show the text of entity `index` of the probe `probe`.
	show_entity : Debug.State, U64, U64 -> Debug.State
	show_entity = |state, probe, index| {
		{ open, chosen, selected: _, groups, gap_ns, last, run, rows, idle } = state
		{ open, chosen, selected: At(probe, index), groups, gap_ns, last, run, rows, idle }
	}

	## Switch a group of debug drawing on or off, by its place in `groups`. At most 64 groups.
	toggle_group : Debug.State, U64 -> Debug.State
	toggle_group = |state, group| {
		{ open, chosen, selected, groups, gap_ns, last, run, rows, idle } = state
		{ open, chosen, selected, groups: groups.bitwise_xor((1.U64).shl_wrap(group.to_u8_wrap())), gap_ns, last, run, rows, idle }
	}

	## Whether the game draws the group: only while the panel is open.
	shows : Debug.State, U64 -> Bool
	shows = |state, group| state.open and state.groups.shr_wrap(group.to_u8_wrap()).bitwise_and(1) == 1

	## The groups that the game draws, a bit for each place in `groups`. 0 while the panel is closed.
	drawn_groups : Debug.State -> U64
	drawn_groups = |state| if (state.open) state.groups else 0

	# ---- what was measured

	## The table of the last profile, one row for each name of `Game.names`.
	table : Debug.State, Game.Spec(w, i, ev, c, x) -> List(Debug.Row)
	table = |state, spec| Game.names(spec).map_with_index(|name, i| {
		sum = state.rows.get(i) ?? no_runs
		{ name, runs: sum.runs, allocs: sum.allocs, bytes: sum.bytes, largest: sum.largest, cpu_ns: sum.cpu_ns }
	})

	## The entry of a step that allocates most: the one with the largest request above the base,
	## then with the most bytes above it. A copy of a store is one large request.
	worst : Debug.State, Game.Spec(w, i, ev, c, x) -> Try(Str, [NoneAllocates])
	worst = |state, spec| {
		base = state.idle
		found = Debug.table(state, spec).fold(
			{ name: "", largest: 0, bytes: 0 },
			|best, row| {
				largest = if (row.largest > base.largest) row.largest - base.largest else 0
				bytes = above(row.bytes, row.runs, base.bytes, base.runs)
				if (largest > best.largest or (largest == best.largest and bytes > best.bytes)) { name: row.name, largest, bytes } else best
			},
		)
		if (found.bytes > 0 or found.largest > 0) Ok(found.name) else Err(NoneAllocates)
	}

	## The lines of the panel, none while it is closed. While a profile runs they are one
	## constant line, so that the panel does not change what it measures.
	lines : Debug.State, Debug.Spec(w), Game.Spec(w, i, ev, c, x), Game.State(w, i, ev, c) -> List(Str)
	lines = |state, tools, spec, game|
		if !state.open {
			[]
		} else if state.run != Off {
			["profiling"]
		} else {
			all_lines(state, tools, spec, game)
		}

	## The drawing function of the panel, for `Draw.paint` with the phase `Screen`:
	## `{ lines, ink }`, where `ink` is an ink of the book, such as that of `Book.tiny`. A dark
	## band behind each line keeps it readable over the game.
	paint : Pen, { lines : List(Str), ink : Book.InkId } -> Pen
	paint = |pen, { lines: text, ink }| {
		style = { ink, size: 14, unit: Px, colour: 0xFFFF_FFFF, align: Start }
		paint_from(pen, text, style, 0)
	}
}

paint_from : Pen, List(Str), Pen.Style, U64 -> Pen
paint_from = |pen, lines, style, i|
	match lines.get(i) {
		Ok(line) => {
			y = 20 + 18 * i.to_f32()
			# A character of the tiny font is 0.6 of its size wide.
			w = line.count_utf8_bytes().to_f32() * style.size * 0.6 + 12
			banded = pen.sprite({ image: Book.white, w, h: 18, tint: 0xC000_0000 }, { x: 6 + w / 2, y: y - 5, angle: 0 })
			paint_from(banded.dangerous_str(line, style, { x: 12, y, z: 0 }), lines, style, i + 1)
		}
		Err(_) => pen
	}

no_runs : Debug.Sum
no_runs = { runs: 0, allocs: 0, bytes: 0, largest: 0, cpu_ns: 0 }

cleared : List(Debug.Sum), U64 -> List(Debug.Sum)
cleared = |rows, i| if (i < rows.len()) cleared(rows.set(i, no_runs) ?? [], i + 1) else rows

added : Debug.Sum, Debug.Counts -> Debug.Sum
added = |{ runs, allocs, bytes, largest, cpu_ns }, c| {
	runs: runs + 1,
	allocs: allocs + c.allocs.to_u64(),
	bytes: bytes + c.bytes.to_u64(),
	largest: largest.max(c.largest),
	cpu_ns: cpu_ns + c.cpu_ns,
}

# The mean of `bytes` over `runs` turns, less the mean of the base.
above : U64, U64, U64, U64 -> U64
above = |bytes, runs, base_bytes, base_runs| {
	mean = if (runs == 0) 0 else bytes // runs
	base = if (base_runs == 0) 0 else base_bytes // base_runs
	if (mean > base) mean - base else 0
}

with_knob : Game.State(w, i, ev, c), Debug.Knob(w), (F32 -> F32) -> Game.State(w, i, ev, c)
with_knob = |{ user, events, cues, engine }, k, f| {
	value = (k.get)(user)
	{ user: (k.set)(user, f(value)), events, cues, engine }
}

measured : Debug.State, Game.State(w, i, ev, c), Debug.Facts -> (Debug.State, Game.State(w, i, ev, c))
measured = |state, game, { gap_ns, stats }| {
	{ open, chosen, selected, groups, gap_ns: smoothed, last: _, run, rows, idle } = state
	gap = if (smoothed == 0) gap_ns else (7 * smoothed + gap_ns) // 8
	at = Game.phase(game)
	entries = rows.len()
	match run {
		Off => ({ open, chosen, selected, groups, gap_ns: gap, last: stats, run: Off, rows, idle }, game)
		On({ rounds_left, pending, after }) => {
			# The counts are of the turn before. An entry ran if the game moved past it.
			(rows2, idle2, rounds, measured_one) = match pending {
				Idle => (rows, with_counts(idle, stats), rounds_left, Base)
				Entry(k) => if (at == (k + 1) % entries) {
					row = rows.get(k) ?? no_runs
					(rows.set(k, with_counts(row, stats)) ?? [], idle, if (k + 1 == entries) rounds_left - 1 else rounds_left, Ran)
				} else {
					(rows, idle, rounds_left, Held)
				}
				Nothing => (rows, idle, rounds_left, Held)
			}
			if rounds == 0 {
				({ open, chosen, selected, groups, gap_ns: gap, last: stats, run: Off, rows: rows2, idle: idle2 }, Game.set_mode(game, after))
			} else {
				# Before each step one turn runs nothing.
				(next, stepped) = if (at == 0 and measured_one != Base) {
					(Idle, Game.set_mode(game, Paused))
				} else {
					(Entry(at), Game.set_mode(game, Phases(1)))
				}
				({ open, chosen, selected, groups, gap_ns: gap, last: stats, run: On({ rounds_left: rounds, pending: next, after }), rows: rows2, idle: idle2 }, stepped)
			}
		}
	}
}

with_counts : Debug.Sum, [NoStats, Stats(Debug.Counts)] -> Debug.Sum
with_counts = |sum, stats|
	match stats {
		Stats(c) => added(sum, c)
		NoStats => { ..sum, runs: sum.runs + 1 }
	}

all_lines : Debug.State, Debug.Spec(w), Game.Spec(w, i, ev, c, x), Game.State(w, i, ev, c) -> List(Str)
all_lines = |state, tools, spec, game| {
	gap = state.gap_ns
	head = [
		if (gap == 0) "no frame yet" else "frame ${(gap // 1000).to_str()} us, ${(1000000000 // gap).to_str()} fps",
		match state.last {
			Stats(c) => "turn: ${c.allocs.to_str()} allocs, ${c.bytes.to_str()} bytes, largest ${c.largest.to_str()}, ${(c.cpu_ns // 1000).to_str()} us"
			NoStats => "turn: no counters in this build"
		},
		"step ${Game.tick(game).to_str()}, ${if (Game.held(game)) "held" else "running"}",
	]
	knobs = tools.knobs.map_with_index(|k, i| {
		mark = if (i == state.chosen) ">" else " "
		"${mark} ${k.setting.name} ${(k.get)(game.user).to_str()} [${k.setting.lo.to_str()}, ${k.setting.hi.to_str()}]"
	})
	probes = tools.probes.map(|p| "${p.name} ${(p.value)(game.user)}")
	entity = match state.selected {
		At(probe, index) => match tools.probes.get(probe) {
			Ok(p) => ["${p.name} ${index.to_str()}: ${(p.item)(game.user, index)}"]
			Err(_) => []
		}
		None => []
	}
	groups = tools.groups.map_with_index(|name, i| "[${if (Debug.shows(state, i)) "x" else " "}] ${name}")
	rows = Debug.table(state, spec).keep_if(|row| row.runs > 0 and row.bytes > 0).map(
		|row| "${row.name}: ${(row.allocs // row.runs).to_str()} allocs, ${(row.bytes // row.runs).to_str()} bytes, largest ${row.largest.to_str()}",
	)
	verdict = match Debug.worst(state, spec) {
		Ok(name) => ["allocates most: ${name}"]
		Err(_) => []
	}
	head.concat(knobs).concat(probes).concat(entity).concat(groups).concat(rows).concat(verdict)
}

# ------------------------------------------------------------ tests

Dot := { x : F32 }.{
	pose : Dot -> Store.Pose
	pose = |d| { x: d.x, y: 0, angle: 0 }

	alive : Dot -> Bool
	alive = |_| True
}

Cue := [Silence].{
	index : Cue -> U64
	index = |_| 0
}

W : { dots : Store(Dot), wind : F32 }

dots : Game.Lens(W, Store(Dot), b, c)
dots = |w, b, f| {
	(a, c) = f(w.dots, b)
	({ ..w, dots: a }, c)
}

wind : Game.Lens(W, F32, b, c)
wind = |w, b, f| {
	(a, c) = f(w.wind, b)
	({ ..w, wind: a }, c)
}

test_spec : Game.Spec(W, {}, {}, Cue, {})
test_spec = {
	step_ns: 10000000,
	max_steps: 1,
	events: 0,
	cues: { room: 0, window: 0 },
	stores: [Game.store("dots", dots)],
	phases: [Game.each("move", dots, |d, _| { ..d, x: d.x + 1 }), Game.run("rules", |g, _| g)],
	huds: [],
	merge: |a, _| a,
}

St : Game.State(W, {}, {}, Cue)

test_tools : Debug.Spec(W)
test_tools = {
	probes: [Debug.entities("dots", |w| w.dots), Debug.number("wind", |w| w.wind)],
	knobs: [Debug.knob(Setting.new("wind", 0, 10), wind), Debug.knob(Setting.new("still", 0, 1), wind)],
	groups: ["paths", "colliders"],
}

start : {} -> St
start = |_| {
	(store, _) = Store.with_capacity(2).spawn({ x: 3 })
	Game.start(test_spec, { dots: store, wind: 1 })
}

counts : U32, U32 -> Debug.Facts
counts = |allocs, largest| { gap_ns: 16000000, stats: Stats({ allocs, bytes: allocs * 100 + largest, largest, cpu_ns: 2000 }) }

# A host that counts 1 allocation of 48 bytes for a turn, and 2 allocations with a larger one in
# the entry `bad` of the step, the largest in the first round. `bad == 50` stands for a host
# without counters. `before` is the entry that the turn before ran.
drive : Debug.State, St, U64, [Idle, Entry(U64)], U64 -> (Debug.State, St)
drive = |state, game, bad, before, turns|
	if turns == 0 {
		(state, game)
	} else {
		facts = match before {
			Entry(k) => if (k == bad) counts(2, if (turns > 25) 9000 else 8000) else counts(1, 48)
			Idle => counts(1, 48)
		}
		reported = if (bad == 50) { gap_ns: 16000000, stats: NoStats } else facts
		(state2, game2) = Debug.turn(state, game, reported)
		entry = Game.phase(game2)
		stepped = Game.step(test_spec, game2, { now_ns: 1000, first: {}, later: {} }, {}).0
		ran = if (Game.phase(stepped) != entry) Entry(entry) else Idle
		drive(state2, stepped, bad, ran, turns - 1)
	}

profiled : U64 -> (Debug.State, St)
profiled = |bad| drive(Debug.profile(Debug.new(test_spec), 3, Run), start({}), bad, Idle, 30)

expect Game.names(test_spec) == ["start", "move", "rules", "sweep"]

# The entry that allocates is named, for each of the entries of a step.
expect Debug.worst(profiled(1).0, test_spec) == Ok("move")
expect Debug.worst(profiled(2).0, test_spec) == Ok("rules")
expect Debug.worst(profiled(3).0, test_spec) == Ok("sweep")
expect Debug.worst(profiled(99).0, test_spec) == Err(NoneAllocates)

# Each entry ran 3 times. A step is 4 turns of one entry and a turn of nothing, so the game did
# 3 steps, and after that it runs as before.
expect {
	(state, game) = profiled(1)
	!Debug.profiling(state) and Debug.table(state, test_spec).map(|r| r.runs) == [3, 3, 3, 3]
		and Game.tick(game) >= 3 and Debug.is_open(state)
}

# The profile ran one entry in each turn: after 3 rounds the dots moved by 3.
expect {
	(state, game) = drive(Debug.profile(Debug.new(test_spec), 3, Paused), start({}), 99, Idle, 16)
	after = Game.step(test_spec, game, { now_ns: 900000000, first: {}, later: {} }, {}).0
	!Debug.profiling(state) and game.user.dots.fold(0, |k, _, d| k + d.x) == 6 and Game.steps(after) == 0
}

# A new profile starts with an empty table.
expect Debug.table(Debug.profile(profiled(1).0, 3, Run), test_spec).map(|r| r.runs) == [0, 0, 0, 0]

# Without counters the entries run, and no entry is named.
expect {
	(state, _) = profiled(50)
	Debug.table(state, test_spec).map(|r| r.runs) == [3, 3, 3, 3] and Debug.worst(state, test_spec) == Err(NoneAllocates)
}

# An entry that did not run, here because the game did not step, is not counted.
expect {
	(state, game) = drive(Debug.profile(Debug.new(test_spec), 3, Run), start({}), 99, Idle, 2)
	(state2, game2) = Debug.turn(state, game, counts(9, 9000))
	(state3, _) = Debug.turn(state2, game2, counts(9, 9000))
	Debug.table(state3, test_spec).map(|r| r.runs) == [1, 0, 0, 0]
}

# While a profile runs, the panel has one constant line.
expect {
	(state, game) = drive(Debug.profile(Debug.new(test_spec), 3, Run), start({}), 99, Idle, 3)
	Debug.lines(state, test_tools, test_spec, game) == ["profiling"]
}

# The groups of an open panel, and of a closed one. The panel of no game is closed.
expect {
	(state, g) = open_panel({})
	on = Debug.toggle_group(Debug.toggle_group(state, 0), 2)
	Debug.drawn_groups(on) == 5 and Debug.drawn_groups(Debug.toggle(on, g).0) == 0 and !Debug.is_open(Debug.none)
}

# A close in the middle of a profile gives the mode back.
expect {
	(state, game) = drive(Debug.profile(Debug.new(test_spec), 3, Steps(2)), start({}), 99, Idle, 2)
	(closed, game2) = Debug.toggle(state, game)
	stepped = Game.step(test_spec, game2, { now_ns: 2000, first: {}, later: {} }, {}).0
	!Debug.is_open(closed) and !Debug.profiling(closed) and Game.steps(stepped) == 2
}

# A closed panel changes nothing and has no lines.
expect {
	g = start({})
	(state, g2) = Debug.turn(Debug.new(test_spec), g, counts(5, 5))
	(opened, g3) = Debug.toggle(state, g2)
	Debug.lines(state, test_tools, test_spec, g2) == [] and !Debug.shows(Debug.toggle_group(state, 0), 0)
		and Game.tick(g2) == Game.tick(g) and Debug.lines(opened, test_tools, test_spec, g3).contains("turn: no counters in this build")
}

open_panel : {} -> (Debug.State, St)
open_panel = |_| Debug.toggle(Debug.new(test_spec), start({}))

# Knobs: the selected one moves by steps of its setting, and both ends stop it.
expect {
	(state, g) = open_panel({})
	g2 = Debug.nudge(state, test_tools, g, 2)
	g3 = Debug.nudge(state, test_tools, g2, 100)
	g4 = Debug.set(test_tools, g3, "wind", -3)
	other = Debug.select(state, test_tools, -1)
	g2.user.wind == 2 and g3.user.wind == 10 and g4.user.wind == 0 and Debug.set(test_tools, g4, "nope", 5).user.wind == 0
		and Debug.nudge(other, test_tools, g4, 4).user.wind == 0.2
}

expect {
	(state, _) = open_panel({})
	one = Debug.toggle_group(state, 1)
	Debug.shows(one, 1) and !Debug.shows(one, 0) and !Debug.shows(Debug.toggle_group(one, 1), 1)
}

# The lines: the counters, the knobs, the probes, one entity and the groups.
expect {
	(state, g) = open_panel({})
	(state2, g2) = Debug.turn(Debug.show_entity(Debug.toggle_group(state, 0), 0, 0), g, counts(2, 300))
	Debug.lines(state2, test_tools, test_spec, g2) == [
		"frame 16000 us, 62 fps",
		"turn: 2 allocs, 500 bytes, largest 300, 2 us",
		"step 0, running",
		"> wind 1 [0, 10]",
		"  still 1 [0, 1]",
		"dots 1",
		"wind 1",
		"dots 0: { x: 3 }",
		"[x] paths",
		"[ ] colliders",
	]
}

expect {
	(state, g) = open_panel({})
	Debug.lines(state, test_tools, test_spec, g).contains("turn: no counters in this build")
}

expect {
	(state, g) = profiled(1)
	text = Debug.lines(state, test_tools, test_spec, g)
	text.contains("allocates most: move") and text.contains("move: 2 allocs, 8533 bytes, largest 9000")
}
