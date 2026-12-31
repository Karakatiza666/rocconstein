import assets.Handle
import assets.Look
import draw.Models
import math.Math
import rb.Store
import rocco.Show
import scene.Ref
import troops.Troop
import troops.Troops
import Foot
import Houses
import Land
import Powder
import Tables
import Things
import Town
import Work

## How the towns look: buildings that rise in a scaffold, burn and leave ruins, the fields of a mill,
## woods that get thinner, deposits, and peasants with their loads. It reads the state of the towns and
## keeps only what the picture needs, so no step reads it.
Village := {
	time : F32,
	# The buildings of the last frame. One that is gone leaves a ruin.
	known : List(Village.Known),
	ruins : List(Village.Ruin),
	fires : List(Powder.Fire),
	# The trees of the woods that peasants fell.
	trees : List(Village.Tree),
	full : List(U32),
}.{
	Known : { id : Store.Id, x : F32, z : F32, half : F32, stood : Bool }

	Ruin : { x : F32, z : F32, half : F32, age : F32 }

	## Tree `rank` of the wood `site` stands while more than `rank` 256ths of the wood are left.
	Tree : { site : U64, rank : U32, tree : Land.Tree }

	new : List(Work.Site) -> Village
	new = |sites| {
		time: 0,
		known: List.with_capacity(Town.max_houses),
		ruins: List.with_capacity(64),
		fires: List.with_capacity(128),
		trees: sites.fold_with_index([], |all, site, i| if (site.what == 1) grown(all, site, i) else all),
		full: sites.map(|s| s.left.max(1)),
	}

	## The seconds that a ruin stays.
	ruin_time : F32
	ruin_time = 90

	## One frame of `dt` seconds.
	step : Village, Town.State, F32 -> Village
	step = |{ time, known, ruins, fires, trees, full }, town, dt| {
		now = time + dt
		aged = if (ruins.is_empty()) ruins else ruins.map(|r| { ..r, age: r.age + dt }).keep_if(|r| r.age < Village.ruin_time)
		lost = known.fold(
			aged,
			|all, h| match town.houses.get(h.id) {
				Ok(_) => all
				Err(_) => if (h.stood) all.append({ x: h.x, z: h.z, half: h.half, age: 0 }) else all
			},
		)
		seen = town.houses.fold(known.clear(), |all, id, h| all.append({ id, x: h.x, z: h.z, half: h.half, stood: h.built * 4 > h.need }))
		# 8 puffs in a second.
		beat = |t| (t * 8).floor_to_u32_try() ?? 0
		burning = if (beat(now) == beat(time)) fires.clear() else town.houses.fold(fires.clear(), |all, id, h| lit(all, town, h, id.parts().slot + beat(now)))
		{ time: now, known: seen, ruins: lost, fires: burning, trees, full }
	}

	draw : Show, Village, Town.State -> Show
	draw = |s, v, town| peopled(s.models_with((v, town), placed), town)

	## The building of a row as it would stand at (x, z), for a preview. Green when it can stand there.
	ghost : Show, U32, U32, F32, F32, Bool -> Show
	ghost = |s, side, kind, x, z, fits|
		match shape_of(kind) {
			Ok(shape) => s.model(Look.model(if (side == 0) shape.v else shape.k).tint(if (fits) 0xFF90_FF90 else 0xFF60_60FF), stand(x, Land.height(x, z), z))
			Err(_) => s
		}

	tree : Models, Land.Tree -> Models
	tree = |models, t| models.one(Look.model(if (t.pine) Houses.pine_tree else Houses.broad_tree).scale(t.size), stand(t.x, Land.height(t.x, t.z), t.z))

	## The height of a building in metres, for the picture and the mouse.
	high : U32 -> F32
	high = |kind| shape_of(kind).map_ok(|s| s.high) ?? 3
}

Shape : { name : Str, v : Handle.Model, k : Handle.Model, high : F32 }

shapes : List(Shape)
shapes = [
	{ name: "hall", v: Houses.v_hall, k: Houses.k_hall, high: 8.6 },
	{ name: "home", v: Houses.v_home, k: Houses.k_home, high: 4 },
	{ name: "mill", v: Houses.v_mill, k: Houses.k_mill, high: 6.6 },
	{ name: "storehouse", v: Houses.v_storehouse, k: Houses.k_storehouse, high: 4.4 },
	{ name: "mine", v: Houses.v_mine, k: Houses.k_mine, high: 5.4 },
	{ name: "barracks", v: Houses.v_barracks, k: Houses.k_barracks, high: 4.8 },
	{ name: "stable", v: Houses.v_stable, k: Houses.k_stable, high: 4.6 },
	{ name: "foundry", v: Houses.v_foundry, k: Houses.k_foundry, high: 7.3 },
	{ name: "academy", v: Houses.v_academy, k: Houses.k_academy, high: 7 },
	{ name: "market", v: Houses.v_market, k: Houses.k_market, high: 4 },
	{ name: "harbor", v: Houses.v_harbor, k: Houses.k_harbor, high: 5 },
	{ name: "tower", v: Houses.v_tower, k: Houses.k_tower, high: 8 },
	{ name: "wall", v: Houses.v_wall, k: Houses.k_wall, high: 2.4 },
]

# The shape of each row of the rules.
by_row : List(Try(Shape, [NoShape]))
by_row = Tables.rules.rows().map_with_index(|_, row| shapes.find_first(|s| Tables.rules.find(Ref.of(s.name)) == Ok(row)).map_err(|_| NoShape))

shape_of : U32 -> Try(Shape, [NoShape])
shape_of = |kind| by_row.get(kind.to_u64()) ?? Err(NoShape)

mill_row : U32
mill_row = row_named("mill")

foundry_row : U32
foundry_row = row_named("foundry")

row_named : Str -> U32
row_named = |name| (Tables.rules.find(Ref.of(name)) ?? crash "the rules have no ${name}").to_u32_wrap()

grown : List(Village.Tree), Work.Site, U64 -> List(Village.Tree)
grown = |all, site, i| {
	count = (site.r * site.r * 0.5).floor_to_u32_try() ?? 0
	var $trees = all
	var $n = 0.U32
	while $n < count {
		# The points of a sunflower fill a disc evenly.
		(far, a) = (site.r * (($n.to_f32() + 0.5) / count.to_f32()).sqrt(), $n.to_f32() * 2.3999632)
		number = $n * 7919 + i.to_u32_wrap() * 104729
		(x, z) = (site.x + far * Math.cos(a), site.z + far * Math.sin(a))
		size = 0.75 + (number % 37).to_f32() / 80
		# The outer trees fall first.
		$trees = $trees.append({ site: i, rank: $n * 255 // count, tree: { x, z, size, pine: number % 5 < 2 } })
		$n = $n + 1
	}
	$trees
}

stand : F32, F32, F32 -> Store.Pose3
stand = |x, y, z| { x, y, z, qx: 0, qy: 0, qz: 0, qw: 1 }

placed : Models, (Village, Town.State), F32 -> Models
placed = |models, (v, town), _| {
	houses = town.houses.fold(models, |all, _, h| housed(all, h, town.houses, v.time))
	ruined = v.ruins.fold(houses, ruin)
	sites = town.sites.fold(ruined, sited)
	v.trees.fold(
		sites,
		|all, t| {
			left = town.sites.get(t.site).map_ok(|s| s.left) ?? 0
			full = v.full.get(t.site) ?? 1
			if (left // (full // 256 + 1) >= t.rank) Village.tree(all, t.tree) else all
		},
	)
}

housed : Models, Town.House, Store(Town.House), F32 -> Models
housed = |models, h, all, time|
	match shape_of(h.kind) {
		Err(_) => models
		Ok(shape) => {
			y = Land.height(h.x, h.z)
			part = h.built.to_f32() / h.need.max(1).to_f32()
			look = Look.model(if (h.side == 0) shape.v else shape.k)
			if h.done() {
				stood = models.one(look, stand(h.x, y, h.z))
				if (h.kind == mill_row) fields(milled(stood, h, y, time), h, all) else stood
			} else {
				# It comes out of the ground inside its scaffold.
				(wide, tall) = (2 * h.half + 0.5, (shape.high * 0.75).min(5.5))
				plot = { ..Look.model(Houses.plot), sx: 2 * h.half, sy: 2 * h.half, sz: 2 * h.half }
				poles = { ..Look.model(Houses.scaffold), sx: wide, sy: tall, sz: wide }
				rising = models.one(plot, stand(h.x, y, h.z)).one(poles, stand(h.x, y, h.z))
				if (part > 0.03) rising.one(look, stand(h.x, y - (1 - part.min(1)) * shape.high, h.z)) else rising
			}
		}
	}

# The sails turn about the middle of their axle.
milled : Models, Town.House, F32, F32 -> Models
milled = |models, h, y, time| {
	a = time * 0.45 + h.x
	(model, up_, out) = if (h.side == 0) (Houses.v_sails, 5.2, 2.15) else (Houses.k_sails, 4.7, 1.75)
	models.one(Look.model(model), { x: h.x, y: y + up_, z: h.z - out, qx: 0, qy: 0, qz: Math.sin(a), qw: Math.cos(a) })
}

# The fields lie around the mill where its peasants farm. No field lies under a building.
fields : Models, Town.House, Store(Town.House) -> Models
fields = |models, mill, houses|
	[(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)].fold(
		models,
		|all, (i, k)| {
			(x, z) = (mill.x + i * (mill.half + 2.9), mill.z + k * (mill.half + 2.9))
			is_free = Land.cost(x, z) == 1 and houses.fold(True, |so_far, _, h| so_far and ((h.x - x).abs() > h.half + 2 or (h.z - z).abs() > h.half + 2))
			if (is_free) all.one(Look.model(Houses.field), stand(x, Land.height(x, z), z)) else all
		},
	)

ruin : Models, Village.Ruin -> Models
ruin = |models, r| {
	wide = 2 * r.half
	# It sinks into the ground in its last seconds.
	gone = ((r.age - Village.ruin_time + 6) / 6).max(0)
	models.one({ ..Look.model(Houses.rubble), sx: wide, sy: wide * 0.8, sz: wide }, stand(r.x, Land.height(r.x, r.z) - gone * wide * 0.3, r.z))
}

sited : Models, Work.Site -> Models
sited = |models, s|
	if s.what == 1 or s.left == 0 {
		models
	} else {
		(model, wide) = if (s.what == 2) (Houses.boulders, 5.9) else if (s.what == 3) (Houses.ore_gold, 4.9) else if (s.what == 4) (Houses.ore_iron, 4.9) else (Houses.ore_coal, 4.9)
		models.one(Look.model(model).scale(s.r / wide), stand(s.x, Land.height(s.x, s.z), s.z))
	}

# ---- Fire

lit : List(Powder.Fire), Town.State, Town.House, U32 -> List(Powder.Fire)
lit = |all, town, h, n| {
	whole = town.sides.get(h.side.to_u64()).map_ok(|s| s.stats.row(h.kind.to_u64()).map_ok(|r| r.hp) ?? 1) ?? 1
	left = h.hp.max(0).to_f32() / whole.to_f32()
	y = Land.height(h.x, h.z)
	spot = |k| ((n * k % 17).to_f32() / 8 - 1) * h.half * 0.7
	if h.done() and left < 0.5 {
		all.append({ x: h.x + spot(5), y: y + Village.high(h.kind) * 0.6, z: h.z + spot(11), wide: h.half * 0.5, flames: left < 0.25 })
	} else if h.done() and h.kind == foundry_row and n % 3 == 0 {
		# The chimney of a foundry.
		all.append({ x: h.x - 1.7, y: y + 7.4, z: h.z + 1.4, wide: 0.3, flames: False })
	} else {
		all
	}
}

# ---- Peasants

peopled : Show, Town.State -> Show
peopled = |s, town| {
	{ stage, models, speakers, library, art, cells, alpha, size, device, groups, extra } = s.parts()
	({ grounds, crowds, panels }, place) = extra.take()
	view = stage.eye_of()
	loaded = town.peasants.fold_drawn3(alpha, models, |all, _, p, at| if (p.phase == Bring) all.one(Look.model(load_of(p.what)), shouldered(at)) else all)
	drawn = match crowds.replace(0, Troops.none) {
		Ok({ list, prev }) => list.set(0, town.peasants.fold_drawn3(alpha, prev, |all, _, p, at| all.one(library, view, troop_of(p), at))) ?? []
		Err(_) => crash "Village.draw: the spec of the kit has no `troops`"
	}
	Show.make({ stage, models: loaded, speakers, library, art, cells, alpha, size, device, groups, extra: place.put({ grounds, crowds: drawn, panels }) })
}

# His clip follows from what he does. The start of the clip is a number that stays while he does it,
# so that a crowd does not move as one man.
troop_of : Work.Peasant -> Troop
troop_of = |p| {
	since = -1 * ((p.to.x * 7 + p.to.z * 13).abs() - ((p.to.x * 7 + p.to.z * 13).abs().floor_to_u32_try() ?? 0).to_f32())
	man = Troop.start(Foot.peasant, Foot.stand, since).team(Things.team(p.side))
	if p.moves {
		man.play_paced(Foot.walk, { speed: 1.4, now: since, fade: 0 })
	} else if p.phase == Busy {
		man.play(Foot.work, { now: since, fade: 0 })
	} else {
		man
	}
}

load_of : U32 -> Handle.Model
load_of = |what| match what {
	0 => Houses.load_food
	1 => Houses.load_wood
	_ => Houses.load_stone
}

# The right shoulder of a figure that looks along +z is at -x.
shouldered : Store.Pose3 -> Store.Pose3
shouldered = |at| {
	(fx, fz) = (2 * at.qy * at.qw, 1 - 2 * at.qy * at.qy)
	{ ..at, x: at.x - 0.2 * fz, y: at.y + 1.6, z: at.z + 0.2 * fx }
}
