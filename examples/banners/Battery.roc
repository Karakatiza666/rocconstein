import assets.Handle
import assets.Look
import draw.Marks
import draw.Models
import rb.Store
import Desk
import Guns
import Houses
import Land
import Order
import Powder
import Stats
import Things
import Town

## How the guns look and what the panel says of them: the models, the balls in the air, the smoke of a
## gun and the earth that a shell throws up, and the words and cards of the selected ones.
Battery :: [].{

	## The guns, the shots that fly, and the step of the picture with the part of the next one.
	draw : Models, (Guns.Park, U32), F32 -> Models
	draw = |models, (park, tick), alpha| {
		stood = park.guns.fold_drawn3(alpha, models, |all, _, g, at| all.one(Look.model(model_of(g)), at))
		now = tick.to_f32() + alpha
		park.shots.fold(stood, |all, s| if (s.lands > tick and s.fired <= tick) all.one(Look.model(Houses.ball).scale(if (s.kind == Howitzer) 1.4 else 1), in_air(s, now)) else all)
	}

	## What the shots of the steps after `from`, up to `to`, do in the picture.
	bursts : Guns.Park, U32, U32 -> List(Powder.Burst)
	bursts = |park, from, to| {
		is_new = |step| step > from and step <= to
		park.shots.fold(
			[],
			|all, s| {
				(x, z) = (s.tx - s.x, s.tz - s.z)
				far = (x * x + z * z).sqrt().max(0.01)
				(dx, dz) = (x / far, z / far)
				muzzle = if (is_new(s.fired)) all.append({ x: s.x + 1.2 * dx, y: Land.height(s.x, s.z) + 1, z: s.z + 1.2 * dz, dx, dz, what: Muzzle }) else all
				if (is_new(s.lands)) muzzle.append({ x: s.tx, y: Land.height(s.tx, s.tz), z: s.tz, dx, dz, what: if (s.area > 0) Blast else Dust }) else muzzle
			},
		)
	}

	## The selected guns: a ring under each one, and how far one alone can fire.
	marked : Marks, Store(Guns.Gun), List(Store.Id), List(Stats), F32, U32 -> Marks
	marked = |marks, guns, ids, stats, alpha, colour| {
		rings = guns.fold_drawn3(alpha, marks, |all, id, _, at| if (ids.contains(id)) all.ring({ x: at.x, y: at.y, z: at.z }, { x: 0, y: 1, z: 0 }, 1.7, colour) else all)
		match ids {
			[id] =>
				match guns.get(id) {
					Ok(g) if g.state != Wreck => {
						row = row_of(stats, g)
						around = |all, r| if (r > 0) all.draped(Land.height, { x: g.x, z: g.z }, 0, { x: r, z: r }, Ring, colour.bitwise_and(0x00FF_FFFF).bitwise_or(0x7000_0000)) else all
						around(around(rings, row.far), row.near)
					}
					_ => rings
				}
			_ => rings
		}
	}

	## The panel for these guns. `aims`: the next click is the place to fire at.
	told : Store(Guns.Gun), List(Store.Id), List(Stats), Bool -> Desk.Told
	told = |guns, ids, stats, aims| {
		all = ids.fold(
			[],
			|so_far, id| match guns.get(id) {
				Ok(g) => so_far.append(g)
				Err(_) => so_far
			},
		)
		words = all.map(why_text)
		kinds = words.fold([], |so_far, word| if (so_far.contains(word)) so_far else so_far.append(word))
		detail = match kinds {
			[one] => one
			many => Str.join_with(many.map(|word| "${words.count_if(|w| w == word).to_str()}: ${word}"), ", ")
		}
		commands = [
			{ ask: "guns aim", name: "Fire at", price: if (aims) "Click on the place" else "Then click on the place", state: if (aims) Known else Can, why: "", sort: Command },
			card("free", "Fire freely", "At the nearest enemy"),
			card("hold", "Hold fire", "Saves iron and coal"),
		]
		base = { title: title_of(all), detail, health: 0, work: "", part: 0, cards: commands }
		match all {
			[g] => {
				shown = { ..base, detail: "${detail}. Crew ${g.crew.to_str()} of 3", health: percent(g.hp.max(0).to_f32() / row_of(stats, g).hp.max(1).to_f32()) }
				if g.state == Set and g.left > 0 {
					{ ..shown, work: "Loading", part: percent(g.loaded()) }
				} else {
					shown
				}
			}
			_ => base
		}
	}
}

Look3 : { v : Handle.Model, k : Handle.Model, v_march : Handle.Model, k_march : Handle.Model }

cannon : Look3
cannon = { v: Houses.v_cannon, k: Houses.k_cannon, v_march: Houses.v_cannon_march, k_march: Houses.k_cannon_march }

howitzer : Look3
howitzer = { v: Houses.v_howitzer, k: Houses.k_howitzer, v_march: Houses.v_howitzer_march, k_march: Houses.k_howitzer_march }

model_of : Guns.Gun -> Handle.Model
model_of = |g| {
	look = if (g.kind == Howitzer) howitzer else cannon
	match (g.state, g.side) {
		(Wreck, _) => Houses.gun_wreck
		(March, 0) => look.v_march
		(March, _) => look.k_march
		(_, 0) => look.v
		_ => look.k
	}
}

# A ball flies flat and falls at its end. A shell goes up a third of its way.
in_air : Guns.Shot, F32 -> Store.Pose3
in_air = |s, now| {
	t = ((now - s.fired.to_f32()) / (s.lands - s.fired).max(1).to_f32()).max(0).min(1)
	(x, z) = (s.x + (s.tx - s.x) * t, s.z + (s.tz - s.z) * t)
	far = ((s.tx - s.x) * (s.tx - s.x) + (s.tz - s.z) * (s.tz - s.z)).sqrt()
	rise = if (s.kind == Howitzer) far * 0.33 * 4 * t * (1 - t) else 0
	(low, high) = (Land.height(s.tx, s.tz), Land.height(s.x, s.z) + 1)
	{ x, y: (high + (low - high) * t + rise).max(Land.height(x, z) + 0.15), z, qx: 0, qy: 0, qz: 0, qw: 1 }
}

row_of : List(Stats), Guns.Gun -> Stats.Row
row_of = |stats, g|
	match stats.get(g.side.to_u64()) {
		Ok(side) => side.row(g.row) ?? crash "a gun has no row in the rules"
		Err(_) => crash "a gun has no side"
	}

why_text : Guns.Gun -> Str
why_text = |g|
	if g.state == Setting and g.crew > 0 {
		"setting up"
	} else {
		match g.why {
			Ready => "ready"
			Loading => "loading"
			OnMarch => "on the march"
			NoCrew => "no crew, soldiers near it bring one"
			NoTarget => "no enemy in reach"
			TooNear => "the enemy is too near"
			Short => "no iron or coal for a shot"
			Held => "holds its fire"
		}
	}

title_of : List(Guns.Gun) -> Str
title_of = |all| {
	shells = all.count_if(|g| g.kind == Howitzer)
	balls = all.len() - shells
	part = |n, one, many| if (n == 0) [] else ["${n.to_str()} ${if (n == 1) one else many}"]
	match (balls, shells) {
		(1, 0) => "Cannon"
		(0, 1) => "Mortar"
		_ => Str.join_with(part(balls, "cannon", "cannons").concat(part(shells, "mortar", "mortars")), ", ")
	}
}

card : Str, Str, Str -> Desk.Card
card = |ask, name, price| { ask: "guns ${ask}", name, price, state: Can, why: "", sort: Command }

percent : F32 -> U32
percent = |part| (part.max(0).min(1) * 100).floor_to_u32_try() ?? 0

# ---- Tests

shot : Guns.Shot
shot = { kind: Howitzer, side: 0, x: 200, z: 200, tx: 240, tz: 200, fired: 10, lands: 30, harm: 1, through: 0, area: 4 }

# A shell is highest in the middle of its way, and starts and ends at the ground.
expect {
	y = |now| in_air(shot, now).y
	y(20) > y(10) + 8 and y(20) > y(30) + 8 and in_air(shot, 30).x == 240 and in_air(shot, 99).x == 240
}

# Each shot has one muzzle and one blast, in the frame whose steps have them.
expect {
	park = { ..Guns.new({}), shots: [shot] }
	kinds = |from, to| Battery.bursts(park, from, to).map(|b| b.what)
	(kinds(9, 10), kinds(10, 29), kinds(28, 30), kinds(0, 40)) == ([Muzzle], [], [Blast], [Muzzle, Blast])
}
