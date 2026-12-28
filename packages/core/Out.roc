import Cues
import Events
import Store

## What the step of an entity (`Game.each_out`) can emit: events for the handlers of the game and
## cues for the outside. The step gets the value and gives it back:
##
##     if r.hp == 0 (r, out.emit(Died(out.me())).cue(Boom)) else (r, out)
Out(ev, c) := { events : Events(ev), cues : Cues(c), who : Store.Id }.{

	## An empty one with room, for the test of a step.
	new : { events : U64, cues : { room : U64, window : U64 } } -> Out(ev, c)
	new = |room| { events: Events.with_capacity(room.events), cues: Cues.new(room.cues), who: Store.Id.none }

	## An event for the next `Game.on` phase.
	emit : Out(ev, c), ev -> Out(ev, c)
	emit = |{ events, cues, who }, ev| { events: events.emit(ev), cues, who }

	## A cue of this entity.
	cue : Out(ev, c), c -> Out(ev, c) where [c.index : c -> U64]
	cue = |{ events, cues, who }, what| { events, cues: cues.put(who.key(), what), who }

	## A cue of another entity (`id.key()`), or of nothing (0).
	cue_of : Out(ev, c), U64, c -> Out(ev, c) where [c.index : c -> U64]
	cue_of = |{ events, cues, who }, from, what| { events, cues: cues.put(from, what), who }

	## The entity whose step runs.
	me : Out(ev, c) -> Store.Id
	me = |out| out.who

	## Engine: the same for the step of the entity `id`.
	of : Out(ev, c), Store.Id -> Out(ev, c)
	of = |{ events, cues, who: _ }, id| { events, cues, who: id }
}
