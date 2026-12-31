import core.Ctx
import core.Lens
import core.View
import flock.Herd
import html.Html exposing [attr, el, on_click, on_input, prop_of, show, text, text_of]
import lockstep.Lockstep
import net.Room
import rocco.Kit
import Meadow
import Words

## The page around the meadow, for the browser and for DVUI: the way into a room, the players, the
## pause, and the replay.
Page :: [].{

	Model : { kit : Meadow.MeadowKit, name : Str, room : Str, relay : Str }

	kit : Lens(Page.Model, Meadow.MeadowKit)
	kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

	## `relay`: its address. On the web, `/relay` is the relay that also gave this page.
	init : Meadow.MeadowKit, Str -> Page.Model
	init = |new, relay| { kit: new, name: "Ann", room: "meadow", relay }

	view : View(Page.Model)
	view =
		el(
			"div",
			[attr("id", "panel")],
			[
				el("p", [attr("id", "status")], [text_of(|m| Words.status(m.kit))]),
				show(|m| is_out(m), door),
				show(|m| stage(m) == Lobby, lobby),
				show(|m| stage(m) == Playing, match_view),
				el("p", [attr("id", "seats")], [text_of(|m| Words.seats(m.kit))]),
				el("p", [attr("id", "report")], [text_of(|m| Words.report(m.kit))]),
			],
		)
}

Model : Page.Model

stage : Model -> Room.Stage
stage = |m| m.kit.world().line.room().stage()

is_out : Model -> Bool
is_out = |m|
	m.kit.status == Ready and (
		match stage(m) {
			Off => True
			Over(_) => True
			_ => False
		}
	)

is_replay : Model -> Bool
is_replay = |m| m.kit.world().line.room().role() == Shows

is_net : Model -> Bool
is_net = |m| m.kit.world().line.room().role() == Net

button : Str, Str, (Model -> Model) -> View(Model)
button = |id, name, act| el("button", [attr("id", id), on_click(act)], [text(name)])

field : Str, Str, (Model -> Str), (Model, Str -> Model) -> View(Model)
field = |id, name, get, set| el("p", [], [text(name), el("input", [attr("id", id), prop_of("value", get), on_input(|said, m| set(m, said))], [])])

over_kit : Model, (Meadow.MeadowKit -> Meadow.MeadowKit) -> Model
over_kit = |m, f| { ..m, kit: f(m.kit) }

over_line : Model, (Lockstep(Herd.Order) -> Lockstep(Herd.Order)) -> Model
over_line = |m, f| over_kit(m, |k| Meadow.line(k, f))

door : View(Model)
door =
	el(
		"div",
		[attr("id", "door")],
		[
			field("name", "Name ", |m| m.name, |m, said| { ..m, name: said }),
			field("room", "Room ", |m| m.room, |m, said| { ..m, room: said }),
			field("relay", "Relay ", |m| m.relay, |m, said| { ..m, relay: said }),
			button("make", "New room", |m| enter(m, Make(4))),
			button("join", "Join", |m| enter(m, Join)),
			button("alone", "Play alone", |m| over_kit(m, |k| Meadow.alone(k, m.name))),
			show(|m| !m.kit.world().view.last.is_empty(), button("watch", "Watch the last match", |m| over_kit(m, Meadow.watch))),
		],
	)

enter : Model, [Make(U8), Join] -> Model
enter = |m, how| over_kit(m, |k| Meadow.room(k, |r| r.enter({ room: m.room, how }, { name: m.name, ready: False, pick: 0 })))

lobby : View(Model)
lobby =
	el(
		"div",
		[attr("id", "lobby")],
		[
			button("ready", "Ready", |m| over_kit(m, |k| Meadow.room(k, |r| r.card({ name: m.name, ready: True, pick: 0 })))),
			show(|m| m.kit.world().line.room().first() == Ok(m.kit.world().line.room().me()), button("start", "Start", |m| over_kit(m, Meadow.start))),
			button("leave", "Leave", |m| over_kit(m, |k| Meadow.room(k, |r| r.leave()))),
		],
	)

match_view : View(Model)
match_view =
	el(
		"div",
		[attr("id", "match")],
		[
			el("button", [attr("id", "pause"), on_click(|m| over_line(m, |l| l.pause(l.look().pause == Runs)))], [text_of(|m| if (m.kit.world().line.look().pause == Runs) "Pause" else "Go on")]),
			show(|m| !is_net(m), el("span", [], [speed("slow", "1x", 100), speed("fast", "2x", 200), speed("faster", "3x", 300)])),
			show(|m| is_replay(m), el("span", [], [button("again", "From the start", |m| over_kit(m, Meadow.watch)), button("jump", "10 s ahead", |m| over_line(m, |l| l.jump(l.look().turn + 10 * 1000000000 // (Herd.step_ns * Herd.turn))))])),
			show(|m| is_net(m) and Words.is_waiting(m.kit), button("go_alone", "Go on without the others", |m| over_line(m, |l| l.go_alone()))),
			button("quit", "Leave", |m| over_kit(m, |k| Meadow.room(k, |r| r.leave()))),
		],
	)

speed : Str, Str, U64 -> View(Model)
speed = |id, name, percent| button(id, name, |m| over_line(m, |l| l.at_speed(percent)))
