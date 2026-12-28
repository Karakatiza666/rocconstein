import Cues
import Events
import Store

## What a step tells others: events for the simulation, cues for the outside.
Out(ev, c) := { events : Events(ev), cues : Cues(c), who : Store.Id }.{

	new : { events : U64, cues : { room : U64, window : U64 } } -> Out(ev, c)
	new = |room| { events: Events.with_capacity(room.events), cues: Cues.new(room.cues), who: Store.Id.none }

	emit : Out(ev, c), ev -> Out(ev, c)
	emit = |{ events, cues, who }, ev| { events: events.emit(ev), cues, who }

	## A cue of this entity.
	cue : Out(ev, c), c -> Out(ev, c) where [c.index : c -> U64]
	cue = |{ events, cues, who }, what| { events, cues: cues.put(who.key(), what), who }

	## A cue of another entity, or of nothing (0).
	cue_of : Out(ev, c), U64, c -> Out(ev, c) where [c.index : c -> U64]
	cue_of = |{ events, cues, who }, from, what| { events, cues: cues.put(from, what), who }

	## The entity whose step runs.
	me : Out(ev, c) -> Store.Id
	me = |out| out.who

	## Engine.
	of : Out(ev, c), Store.Id -> Out(ev, c)
	of = |{ events, cues, who: _ }, id| { events, cues, who: id }
}
