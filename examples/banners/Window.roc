import core.Ctx
import core.Lens
import core.View
import html.Html exposing [attr, attr_of, bool_of, class_of, each_with, el, on_click, show, text, text_of]
import rocco.Kit
import Desk
import Menu
import Realm
import War

## The war in a window of DVUI: the picture and the panel of `Desk`, with the elements of DVUI.
Window :: [].{

	Model : { kit : Realm.K, sell : U64, menu : Menu }

	kit : Lens(Window.Model, Realm.K)
	kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

	init! : War.Setup, Menu, Ctx(Window.Model) => Window.Model
	init! = |setup, menu, ctx| { kit: Kit.start!(ctx, Realm.spec(setup), Window.kit), sell: 0, menu }

	view : View(Window.Model)
	view =
		el(
			"window",
			[attr("title", "Banners"), attr("size", "1280 900"), attr("stylesheet", sheet)],
			[
				el("row", [attr("class", "goods")], [each_with(goods, |g| g.name, Window.kit, good), el("label", [attr("id", "people")], [text_of(|m| "People ${Realm.board(m.kit).people.to_str()} / ${Realm.board(m.kit).room.to_str()}")]), button("idle", "Idle", |m| tell(m, "idle")), show(|m| !m.menu.open, button("menu", "Menu", |m| { ..m, kit: Realm.halt(m.kit, True), menu: { ..m.menu, open: True } }))]),
				el("canvas", [attr("data-gpu", "banners"), attr("css", "width: 1264px; height: 640px")], []),
				el("label", [attr("id", "trouble")], [text_of(|m| if (!m.menu.open and Realm.result(m.kit.world()) != "") Realm.result(m.kit.world()) else Realm.board(m.kit).trouble)]),
				show(|m| m.menu.open, chooser),
				show(|m| !m.menu.open and Realm.board(m.kit).title != "", picked),
				el("label", [attr("id", "status")], [text_of(|m| Realm.status(m.kit))]),
			],
		)
}

Model : Window.Model

tell : Model, Str -> Model
tell = |m, said| { ..m, kit: Realm.told(m.kit, said) }

button : Str, Str, (Model -> Model) -> View(Model)
button = |id, name, act| el("button", [attr("id", id), on_click(act)], [text(name)])

# The nations and the levels of `Menu`, and the start.
chooser : View(Model)
chooser =
	el(
		"column",
		[attr("class", "menu")],
		[
			el("row", [attr("class", "choices")], Menu.nations.map_with_index(|n, i| choice("${n.title}: ${Str.join_with(n.about, ", ")}", |m| m.nation == i, |m| { ..m, nation: i }))),
			el("row", [attr("class", "choices")], Menu.levels.map_with_index(|l, i| choice("${l.name}: ${l.about}", |m| m.level == i, |m| { ..m, level: i }))),
			el(
				"row",
				[attr("class", "choices")],
				[
					button("begin", "Begin the war", |m| { ..m, kit: Realm.begin(m.kit, Menu.setup(m.menu)), menu: Menu.began(m.menu) }),
					show(|m| !m.menu.shows, button("go-on", "Go on", |m| { ..m, kit: Realm.halt(m.kit, False), menu: { ..m.menu, open: False } })),
				],
			),
		],
	)

choice : Str, (Menu -> Bool), (Menu -> Menu) -> View(Model)
choice = |name, is_on, pick| el("button", [class_of(|m| if (is_on(m.menu)) "chosen" else ""), on_click(|m| { ..m, menu: pick(m.menu) })], [text(name)])

# The rows of the board. The game makes them, so nothing writes them here.
goods : Lens(Model, List(Desk.Good))
goods = Lens.new(|m| Realm.board(m.kit).goods, |m, _| m)

cards : Lens(Model, List(Desk.Card))
cards = Lens.new(|m| Realm.board(m.kit).cards, |m, _| m)

market : Lens(Model, List(Desk.Good))
market = Lens.new(|m| Realm.board(m.kit).market, |m, _| m)

good : View(Lens.Shared(Desk.Good, Realm.K))
good = el("label", [attr("class", "good")], [text_of(|p| "${p.local.name} ${p.local.have.to_str()}")])

picked : View(Model)
picked =
	el(
		"row",
		[attr("class", "picked")],
		[
			el(
				"column",
				[attr("class", "facts")],
				[
					el("label", [attr("id", "title")], [text_of(|m| Realm.board(m.kit).title)]),
					el("label", [attr("id", "detail")], [text_of(|m| if (Realm.board(m.kit).health > 0) "${Realm.board(m.kit).detail} ${Realm.board(m.kit).health.to_str()} % sound" else Realm.board(m.kit).detail)]),
					show(
						|m| Realm.board(m.kit).work != "",
						el("column", [], [el("label", [attr("id", "work")], [text_of(|m| "${Realm.board(m.kit).work} (${Realm.board(m.kit).part.to_str()} %)")]), button("halt", "Stop", |m| tell(m, "halt"))]),
					),
				],
			),
			el("flow", [attr("class", "cards")], [each_with(cards, |c| c.ask, Window.kit, card)]),
			show(|m| !Realm.board(m.kit).market.is_empty(), el("column", [attr("class", "market")], [each_with(market, |g| g.name, whole, trade)])),
		],
	)

card : View(Lens.Shared(Desk.Card, Realm.K))
card =
	el(
		"row",
		[class_of(|p| "card ${Desk.state_class(p.local)}")],
		[
			el("button", [bool_of("disabled", |p| Desk.is_off(p.local)), attr_of("tooltip", |p| p.local.why), on_click(|p| asked(p, 1))], [text_of(|p| "${p.local.name}: ${if (p.local.why == "") p.local.price else p.local.why}")]),
			show(|p| p.local.sort == Unit, el("row", [], [more("+5", 5), more("No end", 4294967295)])),
		],
	)

more : Str, U32 -> View(Lens.Shared(Desk.Card, Realm.K))
more = |name, count| el("button", [bool_of("disabled", |p| Desk.is_off(p.local)), on_click(|p| asked(p, count))], [text(name)])

asked : Lens.Shared(Desk.Card, Realm.K), U32 -> Lens.Shared(Desk.Card, Realm.K)
asked = |{ local, shared }, count| { local, shared: Realm.told(shared, if (local.sort == Unit) "${local.ask} ${count.to_str()}" else local.ask) }

# What a row of the market changes: the good to give, and the game.
whole : Lens(Model, { sell : U64, kit : Realm.K })
whole = Lens.new(
	|m| { sell: m.sell, kit: m.kit },
	|m, f| {
		next = f({ sell: m.sell, kit: m.kit })
		{ ..m, sell: next.sell, kit: next.kit }
	},
)

trade : View(Lens.Shared(Desk.Good, { sell : U64, kit : Realm.K }))
trade =
	el(
		"row",
		[],
		[
			el("label", [attr("class", "good")], [text_of(|p| "${p.local.name} ${p.local.have.to_str()} gold${if (Desk.goods_at(p.local.name) == p.shared.sell) ", give this" else ""}")]),
			el("button", [on_click(|{ local, shared }| { local, shared: { ..shared, sell: Desk.goods_at(local.name) } })], [text("Give")]),
			el("button", [bool_of("disabled", |p| Desk.goods_at(p.local.name) == p.shared.sell), on_click(|{ local, shared }| { local, shared: { ..shared, kit: Realm.told(shared.kit, "trade ${shared.sell.to_str()} ${Desk.goods_at(local.name).to_str()} 100") } })], [text("Get")]),
		],
	)

sheet : Str
sheet =
	\\window { background: #1c1a17; color: #e9e1d0; padding: 8px; gap: 6px; }
	\\.goods { gap: 14px; align-items: center; }
	\\.picked { gap: 12px; }
	\\.facts { width: 200px; gap: 4px; }
	\\.cards { gap: 6px; width: 760px; }
	\\.card { gap: 2px; }
	\\.good { min-width: 80px; }
	\\button { color: #f1e8d4; background: #40362a; border: 1px solid #7d6a48; border-radius: 5px; padding: 4px 8px; font-size: 13px; }
	\\button:disabled { color: #978c78; background: #2b2620; }
	\\.menu { gap: 8px; }
	\\.choices { gap: 8px; }
	\\.chosen { background: #7a5f25; border-color: #ffd27a; }
	\\.short button { color: #ff9d7a; }
	\\.known button { border-color: #5f8a4a; }
