import lockstep.Lockstep
import rb.Game
import Battle
import Cue
import Order
import War

## The war over a network, or alone with a replay: the orders of all seats run in the same step on
## each machine by `Lockstep`. A seat that leaves is taken by a computer. The world keeps the
## `Lockstep(Order)` of this machine, and the caller says where.
##
## The owner of the room starts the match with `room.start_value(match)`, a `War.Match`, and each
## machine reads it with `room.started_value()`. Seat n of the room plays side n, and the computers
## have the seats after those of the room.
Online :: [].{

	phases : Game.Lens(War.W(v), Lockstep(Order), Lockstep.Ask, Lockstep.Answer) -> List(Game.Phase(War.W(v), i, Battle.Ev, Cue, x))
	phases = |at_line| [Lockstep.phase("net", at_line, { act: obeyed, prints })].concat(War.phases)

	## For a save of a match that one player goes on with: a computer takes the seat of each other
	## player. `seat`: his own, as for the `solo_value` of his line.
	alone_at : War.W(v), U64 -> War.W(v)
	alone_at = |w, seat| w.rest.war.setup.seats.fold_with_index(
		w,
		|acc, s, i| if (i != seat and s.plays == Person) War.taken_over(acc, i) else acc,
	)

	## What all machines must have the same.
	prints = |w, p| {
		war = w.rest.war
		p.store("men", w.battle.army.men, |h, m| h.f32(m.x).f32(m.z).u32(m.hp.to_u32_wrap()))
			.store("squads", w.battle.army.squads, |h, s| h.f32(s.x).f32(s.z).f32(s.morale).u32(s.men))
			.store("peasants", war.town.peasants, |h, q| h.f32(q.x).f32(q.z).u32(q.hp.to_u32_wrap()).u32(q.carry))
			.store("houses", war.town.houses, |h, o| h.u32(o.built).u32(o.hp.to_u32_wrap()).u32(o.side).u32(o.paid))
			.store("guns", war.guns.guns, |h, g| h.f32(g.x).f32(g.z).u32(g.hp.to_u32_wrap()).u32(g.side).u32(g.left))
			.value("stock", |h| war.town.stock.fold(h, |sum, n| sum.u32(n)))
	}
}

# The order of a seat joins those of the step. What another machine says is not trusted: a place
# must be a number, and `Orders` and `Town` check the rest.
obeyed = |g, seat, said|
	match said {
		Order(order) if is_sound(order) =>
			g.over(
				whole,
				|w| {
					talk = w.battle.talk
					if seat < w.rest.war.teams.len() {
						{ ..w, battle: { ..w.battle, talk: { ..talk, orders: talk.orders.append({ side: seat.to_u32_wrap(), order }) } } }
					} else {
						w
					}
				},
			)
		Order(_) => g
		Left => g.over(whole, |w| War.taken_over(w, seat))
	}

whole : Game.Lens(War.W(v), War.W(v), b, c)
whole = |w, b, f| f(w, b)

is_sound : Order -> Bool
is_sound = |order| {
	real = |p| p.x - p.x == 0 and p.z - p.z == 0
	match order {
		March({ at, front, .. }) => real(at) and real(front)
		Town(Build({ x, z, .. })) | Town(Go({ x, z, .. })) => real({ x, z })
		Guns({ deed, .. }) =>
			match deed {
				March(p) | SetUp(p) | Fire(p) => real(p)
				_ => True
			}
		_ => True
	}
}
