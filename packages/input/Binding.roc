import Source

## One line of an input map: a source, the action it drives, and how.
##
## ```roc
## Binding.on(Jump, Key(Space))
## Binding.on(Save, Key(KeyS)).and_held(Key(ControlLeft)).pressed()
## Binding.on(Look, Stick(Right)).dead_zone(0.15, 0.95).curve(1.6).rate(3)
## Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) })
## ```
##
## The default trigger is "while down". A `Stick` has a dead zone of 0.15 to 0.95 unless
## `dead_zone` sets another. Modifiers run in call order.
Binding(a) :: {
	action : a,
	from : [One(Source.Source), Cross({ up : Source.Source, left : Source.Source, down : Source.Source, right : Source.Source })],
	also : List(Source.Source),
	needs : List(U64),
	when : Binding.Trigger,
	mods : List(Binding.Mod),
	rate : F32,
	line : U32,
}.{
	## Engine: when a binding gives its value. Times in ns.
	Trigger : [Down, Pressed, Released, Hold(U64), Tap(U64), DoubleTap(U64), Repeat(U64, U64)]

	## Engine: a change of the value (x, y).
	Mod : [DeadZone(F32, F32), Curve(F32), Scale(F32, F32), Swap]

	on : a, Source.Source -> Binding(a)
	on = |action, source| { action, from: One(source), also: [], needs: [], when: Down, mods: [], rate: 0, line: 0 }

	## Four buttons as one value on two axes. A diagonal has length 1.
	cross : a, { up : Source.Source, left : Source.Source, down : Source.Source, right : Source.Source } -> Binding(a)
	cross = |action, sources| { action, from: Cross(sources), also: [], needs: [], when: Down, mods: [], rate: 0, line: 0 }

	## In the step of a press only.
	pressed : Binding(a) -> Binding(a)
	pressed = |b| { ..b, when: Pressed }

	## In the step of a release only.
	released : Binding(a) -> Binding(a)
	released = |b| { ..b, when: Released }

	## From `ms` milliseconds after the press, while held.
	hold : Binding(a), U64 -> Binding(a)
	hold = |b, ms| { ..b, when: Hold(ms * 1000000) }

	## At a release that comes `ms` or less after the press.
	tap : Binding(a), U64 -> Binding(a)
	tap = |b, ms| { ..b, when: Tap(ms * 1000000) }

	## At a press that comes `ms` or less after the one before.
	double_tap : Binding(a), U64 -> Binding(a)
	double_tap = |b, ms| { ..b, when: DoubleTap(ms * 1000000) }

	## While down, with `pressed` again after `delay_ms` and then each `every_ms`.
	repeat : Binding(a), U64, U64 -> Binding(a)
	repeat = |b, delay_ms, every_ms| { ..b, when: Repeat(delay_ms * 1000000, every_ms.max(1) * 1000000) }

	## Only while the action `other` is down. It takes its source from no other binding.
	while_down : Binding(a), a -> Binding(a) where [a.index : a -> U64]
	while_down = |b, other| { ..b, needs: [other.index()] }

	## Only while `source` is held too (Shift+S, L1+South). In a context the binding with the most
	## held sources wins: Shift+S does not also fire S.
	and_held : Binding(a), Source.Source -> Binding(a)
	and_held = |b, source| { ..b, also: b.also.append(source) }

	## Radial: a length up to `inner` gives 0, from `outer` it gives 1.
	dead_zone : Binding(a), F32, F32 -> Binding(a)
	dead_zone = |b, inner, outer| { ..b, mods: b.mods.append(DeadZone(inner, outer)) }

	## The length to the power `e`. The direction stays.
	curve : Binding(a), F32 -> Binding(a)
	curve = |b, e| { ..b, mods: b.mods.append(Curve(e)) }

	scale : Binding(a), F32 -> Binding(a)
	scale = |b, k| { ..b, mods: b.mods.append(Scale(k, k)) }

	## A scale for each axis. -1 inverts it.
	scale2 : Binding(a), F32, F32 -> Binding(a)
	scale2 = |b, x, y| { ..b, mods: b.mods.append(Scale(x, y)) }

	## x and y change places: a key gives a value on y.
	swap : Binding(a) -> Binding(a)
	swap = |b| { ..b, mods: b.mods.append(Swap) }

	## Units per second: a level becomes motion (the value times `k` times the time of the frame),
	## so a stick and a mouse can share one look action and the game does not multiply by `dt`.
	rate : Binding(a), F32 -> Binding(a)
	rate = |b, k| { ..b, rate: k }

	## The item of `Context.own`.
	to_context_part : Binding(a) -> Binding(a)
	to_context_part = |b| b

	## Engine: the line in the `.rocl` file, for messages. 0 in Roc.
	at_line : Binding(a), U32 -> Binding(a)
	at_line = |b, line| { ..b, line }

	## Engine: what `Bindings.new` reads.
	parts : Binding(a) -> {
		action : a,
		from : [One(Source.Source), Cross({ up : Source.Source, left : Source.Source, down : Source.Source, right : Source.Source })],
		also : List(Source.Source),
		needs : List(U64),
		when : Binding.Trigger,
		mods : List(Binding.Mod),
		rate : F32,
		line : U32,
	}
	parts = |b| { action: b.action, from: b.from, also: b.also, needs: b.needs, when: b.when, mods: b.mods, rate: b.rate, line: b.line }
}
