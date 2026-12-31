## What an entity does over time, as data: a patrol, a cut scene, the plan of a guard.
##
##     Job := [Walk(Phys.Pose), See, Shoot]
##
##     patrol : Do.Plan(Job)
##     patrol = Do.loop({}).steps([
##         Do.act(Job.Walk(cove.pose(names.post_a))),
##         Do.wait(2),
##         Do.first({}).steps([
##             Do.seq({}).steps([Do.act(Job.See), Do.act(Job.Shoot)]),
##             Do.act(Job.Walk(cove.pose(names.post_b))),
##         ]),
##     ]).build()
##
## `a` is a closed tag of the game, and the game runs each action itself (`Plan.run`). The entity
## keeps a `Do.Cursor`, which a save holds too.
##
## | Item | Does | Fails |
## | --- | --- | --- |
## | `act` | the action, until it is `Done` | when it answers `Failed` |
## | `wait` | nothing for some seconds | never |
## | `seq` | its steps in order | when a step fails, at once |
## | `first` | its steps in order, until one is done | when all of them fail |
## | `loop` | its steps in order, again and again | when a step fails, at once |
##
## `first` does not go back to an earlier step while a later one runs. An action that must give
## way, such as a walk of a guard who sees the player, answers `Failed` itself.
Do(a) :: { op : Do.Op(a), line : U32 }.{

	Op(a) := [Act(a), Wait(F32), Seq(List(Do(a))), First(List(Do(a))), Loop(List(Do(a)))]

	## A place in a plan: a row and a count of steps for each of 4 lanes. Only lane 0 is used.
	Cursor := { r0 : U32, t0 : U32, r1 : U32, t1 : U32, r2 : U32, t2 : U32, r3 : U32, t3 : U32 }.{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	## The answer of the game for an action in one step. `Busy`: go on in the next step.
	Answer : [Busy, Done, Failed]

	act : a -> Do(a)
	act = |a| { op: Act(a), line: 0 }

	## Seconds, rounded to whole steps when the plan runs.
	wait : F32 -> Do(a)
	wait = |seconds| if (seconds >= 0) { op: Wait(seconds), line: 0 } else crash "Do.wait(${seconds.to_str()}): a wait is 0 or more seconds"

	seq : {} -> Do(a)
	seq = |_| { op: Seq([]), line: 0 }

	first : {} -> Do(a)
	first = |_| { op: First([]), line: 0 }

	loop : {} -> Do(a)
	loop = |_| { op: Loop([]), line: 0 }

	## Add steps to a `seq`, `first` or `loop`.
	steps : Do(a), List(Do(a)) -> Do(a)
	steps = |d, more| match d.op {
		Seq(l) => { ..d, op: Seq(l.concat(more)) }
		First(l) => { ..d, op: First(l.concat(more)) }
		Loop(l) => { ..d, op: Loop(l.concat(more)) }
		_ => crash "${place(d.line)}an action or a wait has no steps. Put them into `seq`, `first` or `loop`"
	}

	## For a `.rocl` file: add an item of the source line `line`.
	own : Do(a), U32, c -> Do(a) where [c.to_do_part : c -> [DoPart(Do(a))]]
	own = |d, line, c| match c.to_do_part() {
		DoPart(step) => match d.op {
			Act(_) => crash "line ${line.to_str()}: the item above is an action, which has no steps. Put them into `seq`, `first` or `loop`"
			Wait(_) => crash "line ${line.to_str()}: the item above is a wait, which has no steps. Put them into `seq`, `first` or `loop`"
			_ => d.steps([{ ..step, line }])
		}
	}

	to_do_part : Do(a) -> [DoPart(Do(a))]
	to_do_part = |d| DoPart(d)

	## The same plan with other actions, such as the names of a level changed into poses.
	map : Do(a), (a -> b) -> Do(b)
	map = |d, f| {
		op = match d.op {
			Act(a) => Act(f(a))
			Wait(seconds) => Wait(seconds)
			Seq(l) => Seq(l.map(|s| s.map(f)))
			First(l) => First(l.map(|s| s.map(f)))
			Loop(l) => Loop(l.map(|s| s.map(f)))
		}
		{ op, line: d.line }
	}

	## The same plan, when `f` accepts each action. It stops at the line of the first one that it
	## does not accept, so that a plan of a `.rocl` file can be checked in a constant.
	checked : Do(a), (a -> Try({}, Str)) -> Do(a)
	checked = |d, f| {
		_ = match d.op {
			Act(a) =>
				match f(a) {
					Ok({}) => {}
					Err(why) => crash "${place(d.line)}${why}"
				}
			Wait(_) => {}
			Seq(l) | First(l) | Loop(l) => l.map(|step| step.checked(f)).fold({}, |_, _| {})
		}
		d
	}

	## The plan as rows. Each row knows where to go when it is done and when it fails, so a step
	## of the game walks no tree.
	build : Do(a) -> Do.Plan(a)
	build = |d| {
		{ rows, entry } = put([{ op: End, next: 0, fail: 0 }, { op: Broken, next: 1, fail: 1 }], d, 0, 1)
		{ rows, entry }
	}

	Row(a) : { op : [Act(a), Wait(F32), Again, End, Broken], next : U32, fail : U32 }

	Plan(a) :: { rows : List(Do.Row(a)), entry : U32 }.{

		## The cursor of an entity that begins the plan.
		start : Do.Plan(a) -> Do.Cursor
		start = |plan| at_row(plan.entry)

		## One step of the game for one entity. Call it from the step of the entity
		## (`Game.each_out`):
		##
		##     (g2, out2, brain) = patrol.run(g.brain, { dt: ctx.dt, facts: player_at }, g, out, act)
		##     ({ ..g2, brain }, out2)
		##
		## `act` runs an action. It gets `facts`, what the entity can know of the world, and `ran`,
		## the steps that this action has run before. When an action is done, the next one begins
		## in the same step, at most 8 in one step. A loop ends the step when it begins again.
		run : Do.Plan(a), Do.Cursor, { dt : F32, facts : f }, e, o, (e, o, a, { facts : f, ran : U32 } -> (e, o, Do.Answer)) -> (e, o, Do.Cursor)
		run = |plan, cursor, { dt, facts }, e, o, act_of| hop(plan, cursor, dt, facts, e, o, act_of, 8)

		## `Failed`: a step failed and nothing caught it. The cursor stays there. A loop never ends
		## in another way.
		state : Do.Plan(a), Do.Cursor -> [Runs, Ended, Failed]
		state = |_, cursor| match cursor.r0 {
			0 => Ended
			1 => Failed
			_ => Runs
		}
	}
}

at_row : U32 -> Do.Cursor
at_row = |row| { r0: row, t0: 0, r1: 0, t1: 0, r2: 0, t2: 0, r3: 0, t3: 0 }

hop : Do.Plan(a), Do.Cursor, F32, f, e, o, (e, o, a, { facts : f, ran : U32 } -> (e, o, Do.Answer)), U32 -> (e, o, Do.Cursor)
hop = |plan, cursor, dt, facts, e, o, act_of, left| if left == 0 {
	(e, o, cursor)
} else {
	match plan.rows.get(cursor.r0.to_u64()) {
		Ok({ op, next, fail }) => match op {
			Act(a) => {
				(e2, o2, answer) = act_of(e, o, a, { facts, ran: cursor.t0 })
				match answer {
					Busy => (e2, o2, { ..cursor, t0: cursor.t0 + 1 })
					Done => hop(plan, { ..cursor, r0: next, t0: 0 }, dt, facts, e2, o2, act_of, left - 1)
					Failed => hop(plan, { ..cursor, r0: fail, t0: 0 }, dt, facts, e2, o2, act_of, left - 1)
				}
			}
			Wait(seconds) => if cursor.t0 >= steps_of(seconds, dt) {
				hop(plan, { ..cursor, r0: next, t0: 0 }, dt, facts, e, o, act_of, left - 1)
			} else {
				(e, o, { ..cursor, t0: cursor.t0 + 1 })
			}
			Again => (e, o, { ..cursor, r0: next, t0: 0 })
			End => (e, o, cursor)
			Broken => (e, o, cursor)
		}
		# A save of a plan that was longer.
		Err(_) => (e, o, plan.start())
	}
}

steps_of : F32, F32 -> U32
steps_of = |seconds, dt| (seconds / dt + 0.5).floor_to_u32_try() ?? 0xFFFF_FFFF

place : U32 -> Str
place = |line| if (line == 0) "" else "line ${line.to_str()}: "

# Add the rows of `d`, which go to `next` when it is done and to `fail` when it fails.
put : List(Do.Row(a)), Do(a), U32, U32 -> { rows : List(Do.Row(a)), entry : U32 }
put = |rows, d, next, fail| {
	here = rows.len().to_u32_wrap()
	match d.op {
		Act(a) => { rows: rows.append({ op: Act(a), next, fail }), entry: here }
		Wait(seconds) => { rows: rows.append({ op: Wait(seconds), next, fail }), entry: here }
		Seq(l) => {
			some(l, d.line)
			put_seq(rows, l, next, fail)
		}
		First(l) => {
			some(l, d.line)
			put_first(rows, l, next, fail)
		}
		Loop(l) => {
			some(l, d.line)
			# The row `Again` stands before the steps, because the last step needs its number.
			inner = put_seq(rows.append({ op: Again, next: here, fail }), l, here, fail)
			{ rows: inner.rows.set(here.to_u64(), { op: Again, next: inner.entry, fail }) ?? crash "Do.build", entry: inner.entry }
		}
	}
}

some : List(Do(a)), U32 -> {}
some = |l, line| if (l.is_empty()) crash "${place(line)}`seq`, `first` and `loop` need at least one step" else {}

# The steps from the last to the first, because each needs the entry of the one after it.
put_seq : List(Do.Row(a)), List(Do(a)), U32, U32 -> { rows : List(Do.Row(a)), entry : U32 }
put_seq = |rows, l, next, fail| match l {
	[] => { rows, entry: next }
	[.. as before, last] => {
		made = put(rows, last, next, fail)
		put_seq(made.rows, before, made.entry, fail)
	}
}

put_first : List(Do.Row(a)), List(Do(a)), U32, U32 -> { rows : List(Do.Row(a)), entry : U32 }
put_first = |rows, l, next, fail| match l {
	[] => { rows, entry: fail }
	[.. as before, last] => {
		made = put(rows, last, next, fail)
		put_first(made.rows, before, next, made.entry)
	}
}

# ------------------------------------------------------------ tests

Job := [Say(Str), Busy(U32), Fail]

# `n` steps of a plan. A step gives the jobs that it ran, and with them the number of steps that
# the job ran before.
told : Do.Plan(Job), U64 -> (List(List((Str, U32))), Do.Cursor)
told = |plan, n| {
	List.repeat({}, n).fold(
		([], plan.start()),
		|(all, cursor), _| {
			(ran, {}, cursor2) = plan.run(cursor, { dt: 0.016666667, facts: "f" }, [], {}, job_step)
			(all.append(ran), cursor2)
		},
	)
}

job_step : List((Str, U32)), {}, Job, { facts : Str, ran : U32 } -> (List((Str, U32)), {}, Do.Answer)
job_step = |l, o, job, { facts, ran }| match job {
	Say(text) => (l.append((text, ran)), o, Done)
	Busy(n) => (l.append(("busy", ran)), o, if (ran >= n) Done else Busy)
	Fail => (l.append((facts, ran)), o, Failed)
}

say : Str -> Do(Job)
say = |text| Do.act(Job.Say(text))

words : Do(Job), U64 -> List(List(Str))
words = |d, n| told(Do.build(d), n).0.map(|step| step.map(|(text, _)| text))

ends : Do(Job), U64 -> [Runs, Ended, Failed]
ends = |d, n| {
	plan = Do.build(d)
	plan.state(told(plan, n).1)
}

expect words(Do.seq({}).steps([say("a"), say("b")]), 2) == [["a", "b"], []]

# The step in which an action is done starts the next one.
expect told(Do.seq({}).steps([Do.act(Job.Busy(2)), say("a")]).build(), 4).0 == [[("busy", 0)], [("busy", 1)], [("busy", 2), ("a", 0)], []]

expect ends(Do.seq({}).steps([Do.act(Job.Busy(2)), say("a")]), 2) == Runs and ends(say("a"), 1) == Ended and ends(Do.act(Job.Fail), 1) == Failed

expect words(Do.seq({}).steps([say("a"), Do.act(Job.Fail), say("b")]), 2) == [["a", "f"], []] and ends(Do.seq({}).steps([say("a"), Do.act(Job.Fail), say("b")]), 1) == Failed

expect words(Do.first({}).steps([Do.act(Job.Fail), say("b"), say("c")]), 2) == [["f", "b"], []] and ends(Do.first({}).steps([Do.act(Job.Fail), Do.act(Job.Fail)]), 1) == Failed

# A failure in a `seq` goes to the next choice of the `first` around it.
expect words(Do.first({}).steps([Do.seq({}).steps([say("a"), Do.act(Job.Fail), say("b")]), say("c")]), 1) == [["a", "f", "c"]]

# A loop starts again in the next step, and ends when a step fails.
expect words(Do.loop({}).steps([say("a"), say("b")]), 3) == [["a", "b"], ["a", "b"], ["a", "b"]] and ends(Do.loop({}).steps([say("a")]), 5) == Runs

expect words(Do.first({}).steps([Do.loop({}).steps([say("a"), Do.act(Job.Fail)]), say("c")]), 2) == [["a", "f", "c"], []]

# Two seconds are 120 steps of 1/60 s. A wait of 0 takes no step.
expect {
	spoke = words(Do.seq({}).steps([Do.wait(2), say("a")]), 122)
	spoke.map(|l| l.len()).fold_with_index([], |at, n, i| if (n > 0) at.append(i) else at) == [120] and words(Do.seq({}).steps([Do.wait(0), say("a")]), 1) == [["a"]]
}

expect steps_of(2, 0.016666667) == 120 and steps_of(2, 0.033333333) == 60 and steps_of(0.005, 0.016666667) == 0 and steps_of(0.01, 0.016666667) == 1

# At most 8 changes of the action in one step. The rest comes in the next one.
expect words(Do.seq({}).steps(List.repeat(say("a"), 10)), 3).map(|l| l.len()) == [8, 2, 0]

# A cursor of a longer plan starts again.
expect {
	plan = Do.build(Do.act(Job.Busy(9)))
	(ran, {}, cursor) = plan.run({ ..plan.start(), r0: 77, t0: 5 }, { dt: 1, facts: "" }, [], {}, job_step)
	ran == [] and cursor == plan.start()
}

# A save holds the cursor.
expect {
	cursor = told(Do.seq({}).steps([say("a"), Do.act(Job.Busy(9))]).build(), 4).1
	back : Try(Do.Cursor, [InvalidJson(Str)])
	back = Json.parse(Json.to_str_try(cursor) ?? crash "the cursor cannot be saved")
	back == Ok(cursor) and cursor.t0 == 4
}

expect words(
	Do.loop({}).own(2, Do.wait(1)).own(3, say("a")).steps([say("b")]).map(
		|job| match job {
			Say(text) => Job.Say("${text}!")
			_ => job
		},
	),
	61,
).keep_if(|l| !l.is_empty()) == [["a!", "b!"]]

expect Do.seq({}).own(3, say("a")).checked(|_| Ok({})).build().rows.len() == 3

# `map` keeps the tree and the waits.
expect {
	tree = Do.seq({}).steps([Do.first({}).steps([Do.act(1.U32), Do.act(2)]), Do.loop({}).steps([Do.wait(3), Do.act(4)])])
	rows = Do.build(tree.map(|n| n + 10)).rows
	acts = rows.fold(
		[],
		|l, r| match r.op {
			Act(n) => l.append(n)
			_ => l
		},
	)
	acts.fold(0, |a, n| a + n) == 37 and rows.len() == 7
}
