app [Model, main] {
	coast: "coast/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	navmesh: "../../packages/navmesh/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
}

import coast.Coast
import core.App
import core.Ctx
import core.Lens
import core.View
import html.Html exposing [attr, attr_of, class_of, each, el, on_click, on_pointer, text]
import navmesh.Ground
import navmesh.Ways

# Men, ships and hovercraft on one map (coast/Coast.roc). A click orders the chosen class to a point. The buttons
# change the border of land and sea.
Shape : { id : Str, class : Str, x : Str, z : Str, r : Str, state : Str }

Model : {
	ground : Ground,
	ways : Ways,
	units : List(Coast.Unit),
	chosen : U32,
	bridge : Try(U32, [None]),
	pier : Try(U32, [None]),
	ice : Bool,
	# What the picture shows.
	shapes : List(Shape),
	houses : List({ id : Str, points : Str }),
	mark : { ship : Ground.Point, land : Ground.Point },
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| {
	ctx.latest!("steps", |io| steps!(io))
	ground = Coast.ground_of(Coast.mesh)
	row = |class, count, x, z, gap, goal| List.repeat(0.U64, count).map_with_index(|_, i| Coast.unit(ground, class, { x: x + (i % 6).to_f32() * gap, z: z + (i // 6).to_f32() * gap }, goal))
	units = row(Coast.man, 24, 40, 60, 2, { x: 60, z: 70 }).concat(row(Coast.ship, 3, 165, 40, 20, { x: 160, z: 280 })).concat(row(Coast.hover, 6, 126, 100, 4, { x: 122, z: 200 }))
	none = { x: -10, z: -10 }
	{ ground, ways: Ways.new({ slots: 16 }), units, chosen: Coast.ship, bridge: Err(None), pier: Err(None), ice: False, shapes: shapes(units), houses: [], mark: { ship: none, land: none } }
}

steps! = |io| {
	io.write!(stepped)
	io.sleep!(50)?
	steps!(io)
}

stepped : Model -> Model
stepped = |m| {
	(ways, units) = Coast.step(m.ways, m.ground, m.units)
	{ ..m, ways, units, shapes: shapes(units) }
}

shapes : List(Coast.Unit) -> List(Shape)
shapes = |units| units.map_with_index(
	|u, i| {
		(class, r) = if (u.class == Coast.man) ("man", "0.9") else if (u.class == Coast.ship) ("ship", "8") else ("hover", "1.6")
		{ id: i.to_str(), class, x: u.at.x.to_str(), z: u.at.z.to_str(), r, state: if (u.state == NoWay) " lost" else "" }
	},
)

# All units of the chosen class to a point.
ordered : Ground.Point, Model -> Model
ordered = |goal, m| {
	mark = if m.chosen == Coast.man {
		m.mark
	} else {
		ship = m.units.find_first(|u| u.class == Coast.ship).map_ok(|u| u.at) ?? goal
		m.ground.landing({ spot: Ground.nowhere, at: ship, class: Coast.ship }, { spot: Ground.nowhere, at: goal, class: Coast.man }) ?? m.mark
	}
	{ ..m, units: m.units.map(|u| if (u.class == m.chosen) { ..u, goal, state: Going } else u), mark }
}

# Build a house, or take it away when it stands.
toggled : Ground, Try(U32, [None]), List((F32, F32)), U32 -> (Ground, Try(U32, [None]))
toggled = |ground, stands, corners, kind| match stands {
	Ok(number) => (ground.clear(number), Err(None))
	Err(None) => {
		(next, number) = ground.build({ corners: corners.map(|(x, z)| { x, z }), kind })
		(next, Ok(number))
	}
}

bridge_at : List((F32, F32))
bridge_at = [(116, 147), (136, 147), (136, 153), (116, 153)]

pier_at : List((F32, F32))
pier_at = [(92, 20), (150, 20), (150, 26), (92, 26)]

with_houses : Model -> Model
with_houses = |m| {
	one = |stands, id, corners| if (stands.is_ok()) [{ id, points: points_of(corners) }] else []
	ice = if (m.ice) [{ id: "ice", points: "90,60 190,60 190,200 90,200" }] else []
	{ ..m, houses: ice.concat(one(m.bridge, "bridge", bridge_at)).concat(one(m.pier, "pier", pier_at)) }
}

points_of : List((F32, F32)) -> Str
points_of = |points| Str.join_with(points.map(|(x, z)| "${x.to_str()},${z.to_str()}"), " ")

shapes_lens : Lens(Model, List(Shape))
shapes_lens = Lens.new(|m| m.shapes, |m, f| { ..m, shapes: f(m.shapes) })

houses_lens : Lens(Model, List({ id : Str, points : Str }))
houses_lens = Lens.new(|m| m.houses, |m, f| { ..m, houses: f(m.houses) })

choice : Str, U32 -> View(Model)
choice = |name, class| el("button", [class_of(|m| if (m.chosen == class) "chosen" else ""), on_click(|m| { ..m, chosen: class })], [text(name)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			Html.title(|_| "Strait"),
			el("style", [], [text("svg { width: 640px; height: 640px; background: #3b6f94; display: block; margin: 8px 0 } .land { fill: #8fa867 } .house { fill: #cfe6ee; opacity: .8 } .man { fill: #222 } .ship { fill: #e8dcc0 } .hover { fill: #d9742b } .lost { opacity: .4 } .chosen { font-weight: bold } .mark { fill: #c22 }")]),
			el("p", [], [text("Choose who gets the order, then click on the map. The red points are the place to go ashore.")]),
			choice("Men", Coast.man),
			choice("Ships", Coast.ship),
			choice("Hovercraft", Coast.hover),
			el(
				"button",
				[
					on_click(
						|m| {
							(ground, bridge) = toggled(m.ground, m.bridge, bridge_at, Coast.bridge)
							with_houses({ ..m, ground, bridge })
						},
					),
				],
				[text("Bridge")],
			),
			el(
				"button",
				[
					on_click(
						|m| {
							(ground, pier) = toggled(m.ground, m.pier, pier_at, Coast.pier)
							with_houses({ ..m, ground, pier })
						},
					),
				],
				[text("Pier")],
			),
			el("button", [on_click(|m| with_houses({ ..m, ice: !m.ice, ground: m.ground.lay_on("ice", { x0: 90, z0: 60, x1: 190, z1: 200 }, if (m.ice) 0 else 1) }))], [text("Ice")]),
			el(
				"svg",
				[attr("viewBox", "0 0 320 320"), on_pointer(Click, |e, m| ordered({ x: (e.local.x / e.local.width * 320).to_f32_wrap(), z: (e.local.y / e.local.height * 320).to_f32_wrap() }, m))],
				Coast.lands.map(|points| el("polygon", [attr("class", "land"), attr("points", points_of(points))], [])).concat([
					each(houses_lens, |h| h.id, el("polygon", [attr("class", "house"), attr_of("points", |h| h.points)], [])),
					each(shapes_lens, |s| s.id, el("circle", [class_of(|s| "${s.class}${s.state}"), attr_of("cx", |s| s.x), attr_of("cy", |s| s.z), attr_of("r", |s| s.r)], [])),
					el("circle", [attr("class", "mark"), attr("r", "1.5"), attr_of("cx", |m| m.mark.ship.x.to_str()), attr_of("cy", |m| m.mark.ship.z.to_str())], []),
					el("circle", [attr("class", "mark"), attr("r", "1.5"), attr_of("cx", |m| m.mark.land.x.to_str()), attr_of("cy", |m| m.mark.land.z.to_str())], []),
				]),
			),
		],
	)
