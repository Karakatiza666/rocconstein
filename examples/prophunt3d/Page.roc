import core.Lens
import core.View
import html.Html exposing [attr, el, on_click, on_input, prop_of, show, text, text_of]
import rocco.Kit
import Hunt
import Words

## The page around the hall, for the browser and for the desktop: the way into a room, the players and
## their points.
Page :: [].{

	Model : { kit : Hunt.HuntKit, name : Str, room : Str, relay : Str, pick : U32 }

	kit : Lens(Page.Model, Hunt.HuntKit)
	kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

	## `relay`: its address. On the web, `/relay` is the relay that also gave this page.
	init : Hunt.HuntKit, Str -> Page.Model
	init = |new, relay| { kit: new, name: "Ann", room: "hall", relay, pick: 0 }

	view : View(Page.Model)
	view =
		el(
			"div",
			[attr("id", "panel")],
			[
				el("p", [attr("id", "status")], [text_of(|m| Words.status(m.kit))]),
				show(|m| Words.stage(m.kit) == Door, door),
				show(|m| Words.stage(m.kit) == Lobby, lobby),
				show(|m| Words.stage(m.kit) == Match, button("quit", "Leave", leave)),
				el("p", [attr("id", "seats")], [text_of(|m| Words.seats(m.kit))]),
				el("p", [attr("id", "report")], [text_of(|m| Words.report(m.kit))]),
			],
		)
}

Model : Page.Model

button : Str, Str, (Model -> Model) -> View(Model)
button = |id, name, act| el("button", [attr("id", id), on_click(act)], [text(name)])

field : Str, Str, (Model -> Str), (Model, Str -> Model) -> View(Model)
field = |id, name, get, set| el("p", [], [text(name), el("input", [attr("id", id), prop_of("value", get), on_input(|said, m| set(m, said))], [])])

over_kit : Model, (Hunt.HuntKit -> Hunt.HuntKit) -> Model
over_kit = |m, f| { ..m, kit: f(m.kit) }

door : View(Model)
door =
	el(
		"div",
		[attr("id", "door")],
		[
			field("name", "Name ", |m| m.name, |m, said| { ..m, name: said }),
			field("room", "Room ", |m| m.room, |m, said| { ..m, room: said }),
			field("relay", "Relay ", |m| m.relay, |m, said| { ..m, relay: said }),
			el("p", [attr("id", "role")], [text_of(|m| "Play as ${Words.role(m.pick)} ")]),
			button("any", "Any", |m| { ..m, pick: 0 }),
			button("hunter", "Hunter", |m| { ..m, pick: 1 }),
			button("hider", "Hider", |m| { ..m, pick: 2 }),
			button("make", "New room", |m| enter(m, Make(16))),
			button("join", "Join", |m| enter(m, Join)),
			button("alone", "Play alone", |m| over_kit(m, |k| Hunt.alone(k, m.name, m.pick))),
		],
	)

enter : Model, [Make(U8), Join] -> Model
enter = |m, how| over_kit(m, |k| Hunt.room(k, |r| r.enter({ room: m.room, how }, { name: m.name, ready: False, pick: m.pick })))

leave : Model -> Model
leave = |m| over_kit(m, |k| Hunt.room(k, |r| r.leave()))

lobby : View(Model)
lobby =
	el(
		"div",
		[attr("id", "lobby")],
		[
			show(|m| m.kit.world().line.is_owner(), button("start", "Start", |m| over_kit(m, Hunt.start))),
			button("leave", "Leave", leave),
		],
	)
