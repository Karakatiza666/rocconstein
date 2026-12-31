import assets.Handle

## What an entity of a crowd looks like and does: a figure in a colour, a clip, and the clip that
## fades out behind it. It is a plain value of the entity. A clip has the time when it
## started, so a step writes a troop only when the clip changes. `now` is the time of the step in
## seconds, `c.tick.to_f32() * c.dt`, and all machines have the same one.
##
## ```roc
## # In the step of an entity
## troop = if (man.speed > 0.1) man.troop.play_paced(Foot.walk, { speed: man.speed, now, fade: 0.2 }) else man.troop.play(Foot.stand, { now, fade: 0.2 })
## ```
Troop :: {
	model : U32,
	colour : U32,
	now : Troop.Layer,
	was : Troop.Layer,
	# When the clip `now` was chosen, and the seconds until it is alone.
	turned : F32,
	fade : F32,
}.{
	is_eq : _
	encoder_for : _
	parser_for : _

	# A clip that was at its start at the time `since`, if it always had the speed `rate`. Clip 0
	# is no clip.
	Layer : { clip : U32, seconds : F32, loops : Bool, since : F32, rate : F32 }

	## A figure whose clip started at the time `now`. A crowd in which each figure has another start
	## does not move like one man: `now - 0.37 * number`.
	start : Handle.Model, Handle.Clip, F32 -> Troop
	start = |figure, clip, now| { model: figure.id, colour: 0xFFFF_FFFF, now: layer(clip, now, 1), was: no_layer, turned: now, fade: 0 }

	## The colour of the team (0xAABBGGRR, the alpha has no effect). It multiplies the
	## vertices of the figure as far as their attribute `_TEAM` says.
	team : Troop, U32 -> Troop
	team = |t, colour| { ..t, colour }

	## The same clip and time on another figure of the same file.
	as_figure : Troop, Handle.Model -> Troop
	as_figure = |t, figure| { ..t, model: figure.id }

	## Play `clip` from its start, and fade to it in `fade` seconds, at most 2.5. It does nothing
	## while `clip` is the current clip, so a step can call it each time.
	play : Troop, Handle.Clip, { now : F32, fade : F32 } -> Troop
	play = |t, clip, { now, fade }| if (clip.id == t.now.clip) t else change(t, layer(clip, now, 1), now, fade)

	## `play`, but `clip` starts at the same part of its length as the current clip, and at the speed that keeps its
	## feet on the ground. `speed` is the speed over the ground in metres for each second. A clip
	## with no `pace` has its own speed. The clip has one of 255 speeds, in steps of 1/32, so a small change of
	## the speed changes nothing.
	play_paced : Troop, Handle.Clip, { speed : F32, now : F32, fade : F32 } -> Troop
	play_paced = |t, clip, { speed, now, fade }| {
		pace = clip.?pace ?? 0
		rate = if (pace > 0) whole((speed / pace * 32 + 0.5).max(1).min(255)) / 32 else 1
		if clip.id == t.now.clip {
			if rate == t.now.rate {
				t
			} else {
				# The clip goes on from where it is.
				since = now - at_time(t.now, now) / rate
				{ ..t, now: { ..t.now, since, rate } }
			}
		} else {
			part = if (t.now.seconds > 0) at_time(t.now, now) / t.now.seconds else 0
			change(t, layer(clip, now - part * clip.seconds / rate, rate), now, fade)
		}
	}

	## `play` from the start, also when `clip` is the current clip.
	restart : Troop, Handle.Clip, { now : F32, fade : F32 } -> Troop
	restart = |t, clip, { now, fade }| change(t, layer(clip, now, 1), now, fade)

	## The seconds of the current clip at the time `now`.
	time : Troop, F32 -> F32
	time = |t, now| at_time(t.now, now)

	## Whether the current clip does not loop and has come to its end.
	ended : Troop, F32 -> Bool
	ended = |t, now| !t.now.loops and (now - t.now.since) * t.now.rate >= t.now.seconds

	## Whether the current clip came to `at` seconds in the step of `dt` seconds that ends at
	## `now`, for a shot or a blow. It is true in one step of each pass.
	passed : Troop, F32, { now : F32, dt : F32 } -> Bool
	passed = |t, at, { now, dt }| {
		end = (now - t.now.since) * t.now.rate
		start_ = end - dt * t.now.rate
		if t.now.loops and t.now.seconds > 0 {
			# The number of passes up to a moment.
			turns = |x| whole((x - at) / t.now.seconds)
			end >= at and turns(end) > turns(start_)
		} else {
			start_ < at and at <= end
		}
	}

	## For the package only: the current clip and the one that fades out, each with its time at the
	## start of the fade.
	parts : Troop -> { model : U32, colour : U32, turned : F32, fade : F32, now : Troop.Part, was : Troop.Part }
	parts = |t| { model: t.model, colour: t.colour, turned: t.turned, fade: t.fade, now: part_of(t.now, t.turned), was: if (t.fade > 0) part_of(t.was, t.turned) else part_of(no_layer, 0) }

	Part : { clip : U32, time : F32, rate : F32, once : Bool }
}

layer : Handle.Clip, F32, F32 -> Troop.Layer
layer = |clip, since, rate| { clip: clip.id, seconds: clip.seconds, loops: clip.loops, since, rate }

no_layer : Troop.Layer
no_layer = { clip: 0, seconds: 0, loops: Bool.False, since: 0, rate: 1 }

change : Troop, Troop.Layer, F32, F32 -> Troop
change = |t, next, now, fade| { ..t, now: next, was: t.now, turned: now, fade: fade.max(0).min(2.5) }

# A clip that the troop turned to with a rate changed later has a time at that moment too, which it
# never showed. For a clip that ends, this time can be below 0.
part_of : Troop.Layer, F32 -> Troop.Part
part_of = |l, turned| { clip: l.clip, time: if (l.loops) at_time(l, turned) else (turned - l.since) * l.rate, rate: l.rate, once: !l.loops }

# The seconds of a clip at the time `now`: in a loop from 0 to its length, else at most its length.
at_time : Troop.Layer, F32 -> F32
at_time = |l, now| {
	all = (now - l.since) * l.rate
	if l.loops and l.seconds > 0 {
		rest = all - whole(all / l.seconds) * l.seconds
		if (rest < l.seconds) rest.max(0) else 0
	} else {
		all.max(0).min(l.seconds)
	}
}

# The largest whole number that is not above `x`.
whole : F32 -> F32
whole = |x| {
	cut = x.to_i64_wrap().to_f32()
	if (cut > x) cut - 1 else cut
}

# ---- Tests

man : Handle.Model
man = { id: 65536 }

walk : Handle.Clip
walk = { id: 65537, seconds: 2, loops: Bool.True, pace: 1.5 }

run : Handle.Clip
run = { id: 65538, seconds: 1, loops: Bool.True, pace: 4 }

fall : Handle.Clip
fall = { id: 65539, seconds: 1.5, loops: Bool.False }

is_near : F32, F32 -> Bool
is_near = |a, b| (a - b).abs() < 0.001

# A loop goes on in both directions, and a fall stays at its end.
expect {
	w = Troop.start(man, walk, 10)
	f = w.play(fall, { now: 13, fade: 0.1 })
	is_near(w.time(15.5), 1.5) and w.time(9) == 1 and f.time(20) == 1.5 and f.ended(14.5) and !f.ended(14.4) and !w.ended(100)
}

# `play` of the current clip changes nothing, and `restart` does.
expect {
	w = Troop.start(man, walk, 10)
	w.play(walk, { now: 11, fade: 0.2 }) == w and w.restart(walk, { now: 11, fade: 0.2 }).time(11) == 0
}

# A walk of double the speed has its feet at the same place in the moment of the change.
expect {
	slow = Troop.start(man, walk, 0).play_paced(walk, { speed: 1.5, now: 0, fade: 0 })
	fast = slow.play_paced(walk, { speed: 3, now: 0.5, fade: 0 })
	is_near(fast.time(0.5), 0.5) and is_near(fast.time(1), 1.5) and slow.play_paced(walk, { speed: 1.5, now: 0.7, fade: 0 }) == slow
}

# From the walk to the run at a quarter of both.
expect {
	r = Troop.start(man, walk, 0).play_paced(run, { speed: 4, now: 0.5, fade: 0.2 })
	p = r.parts()
	is_near(r.time(0.5), 0.25) and p.was.clip == walk.id and is_near(p.was.time, 0.5) and is_near(p.now.time, 0.25) and p.turned == 0.5 and is_near(p.fade, 0.2)
}

# A mark counts once in each loop, and once in a clip that ends.
expect {
	count = |t, steps| List.repeat({}, steps).map_with_index(|_, i| i).keep_if(|i| t.passed(0.5, { now: (i + 1).to_f32() * 0.1, dt: 0.1 })).len()
	count(Troop.start(man, walk, 0), 80) == 4 and count(Troop.start(man, fall, 0), 80) == 1 and count(Troop.start(man, walk, 0), 4) == 0
}

# A save keeps a troop.
expect {
	t = Troop.start(man, walk, 0).team(0xFF20_40C0).play(fall, { now: 3, fade: 0.1 })
	back : Try(Troop, [InvalidJson(Str)])
	back = Json.parse(Json.to_str_try(t) ?? crash "the troop cannot be saved")
	back == Ok(t) and t.as_figure({ id: 7 }).parts().model == 7
}
