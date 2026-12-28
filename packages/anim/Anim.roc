import assets.Handle

## Which clips an animated entity plays: a clip, the clip that fades out behind it, and one
## overlay for a part of the skeleton. It is a plain value of the entity. A step computes it
## with no reads of a `Library`, so all machines have the same one, and a save or a rollback
## keeps it.
##
## ```roc
## # In the step of an entity
## anim = (if (hero.speed > 0.5) hero.anim.play_paced(Hero.run, { speed: hero.speed, fade: 0.2 }) else hero.anim.play(Hero.idle, 0.3)).advance(c.dt)
## if anim.passed(Hero.footstep) { .. }
## ```
##
## Call `advance` once in each step, and ask `passed` after it.
Anim :: {
	base : Anim.Layer,
	from : Anim.Layer,
	over : Anim.Layer,
	fade : Anim.Weight,
	lift : Anim.Weight,
	mask : U32,
}.{
	is_eq : _
	encoder_for : _
	parser_for : _

	# A clip, `time` seconds after its start. `was` is the time before the last `advance`, and
	# `moved` how far that went, less than 0 backwards. Clip 0 is no clip.
	Layer : { clip : U32, seconds : F32, loops : Bool, speed : F32, time : F32, was : F32, moved : F32 }

	# A weight from 0 to 1, the weight before the last `advance`, and its change in a second.
	Weight : { now : F32, was : F32, rate : F32 }

	## A clip at a moment between two steps, with its weight.
	Sample : { clip : U32, time : F32, weight : F32 }

	## What to draw: `from` is mixed into `base` by its weight. `over` then covers both on the
	## joints of `mask`. A sample of weight 0 is not needed.
	Shown : { base : Anim.Sample, from : Anim.Sample, over : Anim.Sample, mask : U32 }

	start : Handle.Clip -> Anim
	start = |clip| { base: layer(clip, 0), from: no_layer, over: no_layer, fade: full, lift: none, mask: 0 }

	## Play `clip` from its start, and fade to it in `seconds`. It does nothing while `clip` is
	## the current clip, so a step can call it each time. In a fade, the clip with the larger
	## weight is the one that fades out, and the other one disappears.
	play : Anim, Handle.Clip, F32 -> Anim
	play = |a, clip, seconds| if (clip.id == a.base.clip) a else change(a, layer(clip, 0), seconds)

	## `play`, but `clip` starts at the same part of its length as the current clip. Then the
	## feet of a walk and a run stay together.
	play_synced : Anim, Handle.Clip, F32 -> Anim
	play_synced = |a, clip, seconds|
		if clip.id == a.base.clip {
			a
		} else {
			part = if (a.base.seconds > 0) a.base.time / a.base.seconds else 0
			first = part * clip.seconds
			# A product that is rounded up to the length is the start of a loop.
			change(a, layer(clip, if (clip.loops and first >= clip.seconds) 0 else first), seconds)
		}

	## `play_synced` for a clip that walks or runs, at the speed that keeps its feet on the
	## ground. `speed` is the speed over the ground in units of the model for each second, so
	## divide it by the scale of the model. Less than 0 plays the clip backwards. A clip with no
	## `pace` plays at its own speed.
	play_paced : Anim, Handle.Clip, { speed : F32, fade : F32 } -> Anim
	play_paced = |a, clip, { speed, fade }| {
		pace = clip.?pace ?? 0
		a.play_synced(clip, fade).at_speed(if (pace > 0) speed / pace else 1)
	}

	## `play` from the start, also when `clip` is the current clip.
	restart : Anim, Handle.Clip, F32 -> Anim
	restart = |a, clip, seconds| change(a, layer(clip, 0), seconds)

	## The speed of the current clip. 1 is its own speed, and less than 0 plays it backwards.
	at_speed : Anim, F32 -> Anim
	at_speed = |a, speed| { ..a, base: { ..a.base, speed } }

	## Play `clip` on the joints of `mask` only. It covers the other clips, with a fade of `fade`
	## seconds. A clip that does not loop fades out in its last `fade` seconds and then leaves.
	## It does nothing while `clip` is the overlay and does not fade out. Another overlay is
	## replaced without a fade between the two.
	overlay : Anim, Handle.Clip, { mask : Handle.Mask, fade : F32 } -> Anim
	overlay = |a, clip, o|
		if clip.id == a.over.clip and a.lift.rate > 0 {
			a
		} else {
			now = a.lift.now
			{ ..a, over: layer(clip, 0), mask: o.mask.groups, lift: { now, was: now, rate: rate_of(o.fade) } }
		}

	## Fade the overlay out in `seconds`.
	end_overlay : Anim, F32 -> Anim
	end_overlay = |a, seconds|
		if a.over.clip == 0 {
			a
		} else {
			{ ..a, lift: { ..a.lift, rate: 0 - rate_of(seconds) } }
		}

	has_overlay : Anim -> Bool
	has_overlay = |a| a.over.clip != 0

	## The clips `dt` seconds later.
	advance : Anim, F32 -> Anim
	advance = |a, dt| {
		# An overlay leaves one step after its weight is 0, so that `passed` sees its last markers.
		gone = a.lift.now <= 0 and a.lift.rate < 0
		over = if (gone) no_layer else moved_by(a.over, dt)
		lift = if (gone) none else a.lift
		rate = if over.clip != 0 and !over.loops and (over.seconds - over.time) * lift.rate <= over.speed {
			0 - lift.rate.abs()
		} else {
			lift.rate
		}
		{
			base: moved_by(a.base, dt),
			from: if (a.fade.now >= 1) no_layer else moved_by(a.from, dt),
			over,
			fade: weight_by(a.fade, dt),
			lift: weight_by({ ..lift, rate }, dt),
			mask: a.mask,
		}
	}

	## Whether the last `advance` passed a mark of `marker`, in the current clip or in the
	## overlay. Each mark counts once, also at the end of a loop. A mark at the end of a clip
	## that does not loop counts when the clip ends.
	passed : Anim, Handle.Marker -> Bool
	passed = |a, marker| any_passed(a.base, a.over, marker.marks, 0)

	## Whether the current clip does not loop and has come to its end.
	ended : Anim -> Bool
	ended = |a| !a.base.loops and a.base.time >= a.base.seconds

	## The seconds from the start of the current clip.
	time : Anim -> F32
	time = |a| a.base.time

	## The clips at the part `alpha` of the way from the last step to this one.
	shown : Anim, F32 -> Anim.Shown
	shown = |a, alpha| {
		fade = weight_at(a.fade, alpha)
		{ base: sample(a.base, alpha, 1), from: sample(a.from, alpha, 1 - fade), over: sample(a.over, alpha, weight_at(a.lift, alpha)), mask: a.mask }
	}
}

no_layer : Anim.Layer
no_layer = { clip: 0, seconds: 0, loops: Bool.False, speed: 0, time: 0, was: 0, moved: 0 }

none : Anim.Weight
none = { now: 0, was: 0, rate: 0 }

full : Anim.Weight
full = { now: 1, was: 1, rate: 0 }

layer : Handle.Clip, F32 -> Anim.Layer
layer = |c, time| { clip: c.id, seconds: c.seconds, loops: c.loops, speed: 1, time, was: time, moved: 0 }

change : Anim, Anim.Layer, F32 -> Anim
change = |a, base, seconds| {
	from = if (a.fade.now >= 0.5) a.base else a.from
	{ ..a, base, from, fade: { now: 0, was: 0, rate: rate_of(seconds) } }
}

# The rate of a fade of 0 seconds.
at_once : F32
at_once = 10000

rate_of : F32 -> F32
rate_of = |seconds| if (seconds * at_once > 1) 1 / seconds else at_once

weight_by : Anim.Weight, F32 -> Anim.Weight
weight_by = |w, dt| {
	way = if (w.rate.abs() >= at_once and dt > 0) w.rate else w.rate * dt
	{ now: (w.now + way).min(1).max(0), was: w.now, rate: w.rate }
}

weight_at : Anim.Weight, F32 -> F32
weight_at = |w, alpha| w.was + (w.now - w.was) * alpha

moved_by : Anim.Layer, F32 -> Anim.Layer
moved_by = |l, dt| {
	way = l.speed * dt
	if l.loops {
		{ ..l, time: wrapped(l.time + way, l.seconds), was: l.time, moved: way }
	} else {
		time = (l.time + way).min(l.seconds).max(0)
		{ ..l, time, was: l.time, moved: time - l.time }
	}
}

# `time` in a loop: at least 0 and less than `length`.
wrapped : F32, F32 -> F32
wrapped = |time, length|
	if time >= 0 and time < length {
		time
	} else if length > 0 {
		turns = (time / length).to_i64_wrap()
		rest = time - turns.to_f32() * length
		up = if (rest < 0) rest + length else rest
		if (up < length) up else 0
	} else {
		0
	}

any_passed : Anim.Layer, Anim.Layer, List({ clip : U32, at : F32 }), U64 -> Bool
any_passed = |base, over, marks, i|
	match marks.get(i) {
		Err(_) => Bool.False
		Ok(mark) => crossed(base, mark) or crossed(over, mark) or any_passed(base, over, marks, i + 1)
	}

# The steps of a clip divide its time into intervals that contain their lower end only. So each
# mark lies in one of them. The end of a loop is its start.
crossed : Anim.Layer, { clip : U32, at : F32 } -> Bool
crossed = |l, mark|
	if mark.clip != l.clip or l.moved == 0 {
		Bool.False
	} else {
		at = if (l.loops and mark.at >= l.seconds) 0 else mark.at
		(low, high) = if (l.moved > 0) (l.was, l.time) else (l.time, l.was)
		if l.loops and l.moved.abs() >= l.seconds {
			Bool.True
		} else if low > high {
			at >= low or at < high
		} else {
			# The end of a clip that does not loop belongs to its last interval.
			at >= low and (at < high or (!l.loops and high >= l.seconds))
		}
	}

sample : Anim.Layer, F32, F32 -> Anim.Sample
sample = |l, alpha, weight| {
	time = l.time - l.moved * (1 - alpha)
	{ clip: l.clip, time: if (l.loops) wrapped(time, l.seconds) else time, weight: if (l.clip == 0) 0 else weight }
}

# ------------------------------------------------------------ tests

walk : Handle.Clip
walk = { id: 65536, seconds: 1, loops: Bool.True }

run : Handle.Clip
run = { id: 65537, seconds: 0.5, loops: Bool.True }

fall : Handle.Clip
fall = { id: 65538, seconds: 1, loops: Bool.False }

wave : Handle.Clip
wave = { id: 65539, seconds: 1, loops: Bool.False }

arms : Handle.Mask
arms = { groups: 2 }

mark_at : Handle.Clip, F32 -> Handle.Marker
mark_at = |clip, at| { marks: [{ clip: clip.id, at }] }

# The animation after each of `n` steps of `dt`.
steps : Anim, U64, F32 -> List(Anim)
steps = |a, n, dt| {
	var $a = a
	var $list = []
	for _ in 0.U64..<n {
		$a = $a.advance(dt)
		$list = $list.append($a)
	}
	$list
}

after : Anim, U64, F32 -> Anim
after = |a, n, dt| steps(a, n, dt).last() ?? a

fired : Anim, Handle.Marker, U64, F32 -> U64
fired = |a, marker, n, dt| steps(a, n, dt).count_if(|s| s.passed(marker))

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.0001

# In 10.5 turns of a loop each mark fires once in each turn, with steps that do not divide the
# length. The marks at the start and at the end are the same.
expect {
	count = |at| fired(Anim.start(walk), mark_at(walk, at), 630, 1 / 60.F32 + 0.00001)
	[0, 0.0001, 0.25, 0.6, 0.9999, 1].map(count) == [11, 11, 11, 10, 10, 11]
}

# Backwards too.
expect {
	count = |at| fired(Anim.start(walk).at_speed(-1), mark_at(walk, at), 630, 1 / 60.F32 + 0.00001)
	[0, 0.25, 0.6, 0.9999, 1].map(count) == [10, 10, 11, 11, 10]
}

# Marks on the exact times of the steps.
expect [0, 0.25, 0.5, 0.75, 1].map(|at| fired(Anim.start(walk), mark_at(walk, at), 8, 0.25)) == [2, 2, 2, 2, 2]

# One step can pass the whole loop.
expect Anim.start(walk).advance(2.5).passed(mark_at(walk, 0.7)) and near(Anim.start(walk).advance(2.5).time(), 0.5) and near(Anim.start(walk).at_speed(-1).advance(2.25).time(), 0.75)

# A clip that does not loop fires each mark once, that at its end included, and stops.
expect {
	a = Anim.start(fall)
	[0, 0.5, 1].map(|at| fired(a, mark_at(fall, at), 20, 0.09)) == [1, 1, 1]
		and after(a, 20, 0.09).time() == 1 and after(a, 20, 0.09).ended() and !after(a, 11, 0.09).ended()
		and !after(Anim.start(walk), 20, 0.09).ended() and !Anim.start({ ..walk, seconds: 0 }).advance(0.1).ended()
}

# Nothing fires without a move, and a mark of another clip never does.
expect !Anim.start(walk).passed(mark_at(walk, 0)) and !Anim.start(walk).advance(0).passed(mark_at(walk, 0)) and fired(Anim.start(walk), mark_at(run, 0.1), 100, 0.03) == 0

# A marker has marks in several clips. Those of the clip that fades out do not count.
expect {
	foot = { marks: [{ clip: walk.id, at: 0.1 }, { clip: run.id, at: 0.35 }] }
	a = Anim.start(walk).play(run, 0.4)
	steps(a, 4, 0.1).map(|s| s.passed(foot)) == [False, False, False, True]
}

# A fade in the middle between two steps.
expect {
	s = after(Anim.start(walk), 3, 0.1).play(run, 0.4).advance(0.1).shown(0.5)
	s.base.clip == run.id and near(s.base.time, 0.05) and s.base.weight == 1 and s.from.clip == walk.id and near(s.from.time, 0.35) and near(s.from.weight, 0.875) and s.over.weight == 0
}

# The fade ends, and one step later the old clip is gone.
expect {
	a = after(Anim.start(walk).play(run, 0.4), 4, 0.125)
	near(a.shown(0).from.weight, 0.0625) and a.shown(1).from.weight == 0 and a.advance(0.125).shown(0).from.clip == 0
}

# A fade of 0 seconds ends in one step, also in a short one.
expect Anim.start(walk).play(run, 0).advance(0.00001).shown(1).from.weight == 0

# A change in a fade keeps the clip with the larger weight. The current clip stays as it is.
expect {
	from_after = |n| after(Anim.start(walk).play(run, 1), n, 0.1).play(fall, 1).shown(1).from.clip
	a = after(Anim.start(walk), 3, 0.1)
	from_after(4) == walk.id and from_after(6) == run.id and a.play(walk, 1) == a and a.play_synced(walk, 1) == a
		and a.restart(walk, 1).time() == 0 and near(a.restart(walk, 1).shown(1).from.time, 0.3)
}

# `play_synced` keeps the part of the length, `play` does not.
expect {
	a = after(Anim.start(walk), 3, 0.1)
	near(a.play_synced(run, 0.2).time(), 0.15) and a.play(run, 0.2).time() == 0 and near(a.play_synced(run, 0.2).play_synced(walk, 0.2).time(), 0.3)
}

# `play_paced` moves the feet as fast as the ground, for the current clip and for a new one. It
# keeps the part of the length. A clip without a pace has its own speed.
expect {
	paced = { ..walk, pace: 2.F32 }
	a = after(Anim.start(walk), 3, 0.1)
	time = |b| b.advance(0.1).time()
	near(time(a.play_paced(paced, { speed: 1, fade: 0.2 })), 0.35)
		and near(time(a.play_paced({ ..run, pace: 4 }, { speed: 8, fade: 0.2 })), 0.35)
		and near(time(a.play_paced(paced, { speed: -4, fade: 0.2 })), 0.1)
		and near(time(a.at_speed(3).play_paced(walk, { speed: 9, fade: 0.2 })), 0.4)
}

# A draw between two steps goes over the end of a loop.
expect {
	a = after(Anim.start(walk), 10, 0.095).advance(0.1)
	near(a.time(), 0.05) and near(a.shown(0.25).base.time, 0.975) and near(a.shown(0.75).base.time, 0.025)
}

# The time of a loop stays in its length, also for numbers that F32 rounds up to it.
expect [-0.00000001, 1, 0.999999999, -3, 7.25, -0.25].map(|t| wrapped(t, 1)) == [0, 0, 0, 0, 0.25, 0.75] and wrapped(3, 0) == 0

# An overlay fades in, fades out before its end and leaves.
expect {
	a = Anim.start(walk).overlay(wave, { mask: arms, fade: 0.25 })
	list = steps(a, 10, 0.125)
	list.map(|s| s.shown(1).over.weight) == [0.5, 1, 1, 1, 1, 0.5, 0, 0, 0, 0]
		and list.map(|s| s.has_overlay()) == [True, True, True, True, True, True, True, False, False, False]
		and a.advance(0.125).shown(1).mask == 2
}

# The markers of an overlay count, that at its end included.
expect {
	a = Anim.start(walk).overlay(wave, { mask: arms, fade: 0 })
	fired(a, mark_at(wave, 1), 20, 0.09) == 1 and fired(a, mark_at(wave, 0.5), 20, 0.09) == 1
}

# A looping overlay stays until `end_overlay`.
expect {
	a = after(Anim.start(walk).overlay(run, { mask: arms, fade: 0.1 }), 20, 0.1)
	b = a.end_overlay(0.2)
	a.shown(1).over.weight == 1 and near(after(b, 1, 0.1).shown(1).over.weight, 0.5) and !after(b, 4, 0.1).has_overlay()
		and a.overlay(run, { mask: arms, fade: 0.1 }) == a and Anim.start(walk).end_overlay(1) == Anim.start(walk)
}

# An overlay that fades out can start again, from the weight that it has.
expect {
	a = after(Anim.start(walk).overlay(wave, { mask: arms, fade: 0.5 }), 7, 0.1)
	b = a.overlay(wave, { mask: arms, fade: 0.5 })
	a.shown(1).over.weight < 0.9 and b.shown(1).over.time == 0 and b.shown(1).over.weight == a.shown(1).over.weight and b.advance(0.1).shown(1).over.weight > a.shown(1).over.weight
}
