import core.Game
import core.Hash
import core.Store
import cpu.Inline
import math.Camera
import math.Math
import math.Quat
import math.Random
import math.Vec3
import net.Room
import phys.Phys
import phys.Sim
import snapshots.Cells
import snapshots.Draft
import snapshots.Row
import snapshots.Seen
import snapshots.Snapshots
import Hall

## The rules of prop hunt over the network. The machine of the owner runs them, with the physics of the
## props. A hider looks like a large crate and is a row of the same table as the real ones, so the
## machine of a hunter cannot tell them apart. What a player does not see is not sent to them.
Round :: [].{

	Role : [Hunter, Hider]

	## A prop or the crate of a hider. `number`: its number in the states, on a machine that does not run
	## the rules. `kind`: the shape and the size (`Round.spec_of`). `seat`: that of a hider, and `nobody`
	## for a prop. Only the owner knows it.
	Thing := { number : U32, kind : U32, seat : U32, body : Phys.Body, x : F32, y : F32, z : F32, qx : F32, qy : F32, qz : F32, qw : F32 }.{
		pose3 : Round.Thing -> Store.Pose3
		pose3 = |t| { x: t.x, y: t.y, z: t.z, qx: t.qx, qy: t.qy, qz: t.qz, qw: t.qw }

		alive : Round.Thing -> Bool
		alive = |_| True
	}

	## The figure of a player or of the computer, at the owner. The others have the hunters that they see.
	## `calm`: the steps of a hider since it was found. `shot`: the last one.
	Figure := { number : U32, seat : U32, role : Round.Role, at : Hall.Motion, body : Phys.Body, calm : U32, shot : Round.Shot }.{
		pose3 : Round.Figure -> Store.Pose3
		pose3 = |f| Round.standing(f.at)

		alive : Round.Figure -> Bool
		alive = |_| True
	}

	## `count`: the shots of this figure. `what`: what the last one hit, at the place.
	Shot : { count : U32, what : [Nothing, Wrong, Found], x : F32, y : F32, z : F32 }

	## The points of a seat, which all may see.
	Score := { number : U32, seat : U32, role : Round.Role, points : U32 }.{
		pose : Round.Score -> Store.Pose
		pose = |_| { x: 0, y: 0, angle: 0 }

		alive : Round.Score -> Bool
		alive = |_| True
	}

	Me : { role : Round.Role, at : Hall.Motion, shot : Round.Shot }

	## `sim`, `figures`: of the owner. `secret`: decides the places of the props. No other machine gets it.
	## `things`, `hunters`, `board`, `me`: what this player sees. At the owner, `things` has all of them.
	## `own`: the figure of this player, for the picture between two steps. `view` belongs to the machine:
	## the keys, the camera.
	World(v) : {
		sim : Sim(Inline),
		figures : Store(Round.Figure),
		secret : U64,
		tick : U64,
		things : Store(Round.Thing),
		hunters : Store(Round.Figure),
		board : Store(Round.Score),
		me : Round.Me,
		own : Store(Round.Figure),
		line : Snapshots,
		view : v,
	}

	step_ns : U64
	step_ns = 16_666_667

	## Count `rules` up with each change of the rules or of what a state holds.
	conf : Snapshots.Conf
	conf = { rules: 1, step_ns: Round.step_ns, every: 3, behind_ms: 100, back_ms: 500, most: 1200 }

	line : {} -> Snapshots
	line = |{}| Snapshots.new(Round.conf)

	nobody : U32
	nobody = 0xFFFF

	## The first seat of the computer. Players have 0 to 15.
	first_bot : U32
	first_bot = 100

	## The computer plays hiders until there are so many.
	least_hiders : U64
	least_hiders = 3

	prop_count : U64
	prop_count = 40

	## The kind that a hider has: a large crate.
	crate : U32
	crate = 6

	size_of : Round.Role -> Hall.Size
	size_of = |role|
		match role {
			Hunter => { side: 0.35, half: 0.85, speed: 4.5 }
			Hider => { side: 0.55, half: 0.55, speed: 3.5 }
		}

	eye_of : Hall.Motion, Round.Role -> Vec3.Vec3
	eye_of = |at, role| {
		x: at.x,
		y: at.y + (
			match role {
				Hunter => 0.6
				Hider => 0.5
			}
		),
		z: at.z,
	}

	## Half of the height over the floor for each kind. There are 9: box, ball and capsule, each small,
	## middle and large.
	spec_of : U32 -> { shape : Phys.Shape, half : F32, r : F32 }
	spec_of = |kind| {
		s = 0.25 + 0.15 * (kind // 3 % 3).to_f32()
		match kind % 3 {
			0 => { shape: Box({ hx: s, hy: s, hz: s }), half: s, r: s }
			1 => { shape: Sphere({ r: s }), half: s, r: s }
			_ => { shape: Capsule({ r: 0.6 * s, half: 0.8 * s }), half: 1.4 * s, r: s }
		}
	}

	standing : Hall.Motion -> Store.Pose3
	standing = |at| {
		q = Quat.from_yaw(at.yaw)
		{ x: at.x, y: at.y, z: at.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }
	}

	at_line : Game.Lens(Round.World(v), Snapshots, b, c)
	at_line = |w, b, f| {
		(a, c) = f(w.line, b)
		({ ..w, line: a }, c)
	}

	at_things : Game.Lens(Round.World(v), Store(Round.Thing), b, c)
	at_things = |w, b, f| {
		(a, c) = f(w.things, b)
		({ ..w, things: a }, c)
	}

	at_hunters : Game.Lens(Round.World(v), Store(Round.Figure), b, c)
	at_hunters = |w, b, f| {
		(a, c) = f(w.hunters, b)
		({ ..w, hunters: a }, c)
	}

	at_figures : Game.Lens(Round.World(v), Store(Round.Figure), b, c)
	at_figures = |w, b, f| {
		(a, c) = f(w.figures, b)
		({ ..w, figures: a }, c)
	}

	at_own : Game.Lens(Round.World(v), Store(Round.Figure), b, c)
	at_own = |w, b, f| {
		(a, c) = f(w.own, b)
		({ ..w, own: a }, c)
	}

	at_board : Game.Lens(Round.World(v), Store(Round.Score), b, c)
	at_board = |w, b, f| {
		(a, c) = f(w.board, b)
		({ ..w, board: a }, c)
	}

	## The world before a match, and that of a player who does not run the rules.
	empty : Snapshots, v -> Round.World(v)
	empty = |own_line, view| {
		sim: Sim.start(sim_config, Inline.new([])) ?? crash "the world does not take this config",
		figures: Store.with_capacity3(24),
		secret: 0,
		tick: 0,
		things: Store.with_capacity3(64),
		hunters: Store.with_capacity3(16),
		board: Store.with_capacity(24),
		me: { role: Hunter, at: nowhere, shot: no_shot },
		own: Store.with_capacity3(1),
		line: own_line,
		view,
	}

	## The world of a match that starts. `own_line`: from `Snapshots.begin`.
	world : Snapshots, v -> Round.World(v)
	world = |own_line, view| {
		w = Round.empty(own_line, view)
		if (own_line.is_owner()) Round.furnished({ ..w, secret: own_line.room().secret() }) else w
	}

	## The hall and the props, at places that follow from `secret`.
	furnished : Round.World(v) -> Round.World(v)
	furnished = |w| {
		walls = Hall.blocks.fold(w.sim, |s, k| s.add(wall_spec(k)).0)
		filled = List.repeat({}, Round.prop_count).fold_with_index(
			{ sim: walls, things: w.things },
			|acc, _, i| {
				kind = (i % 9).to_u32_wrap()
				{ half, r, .. } = Round.spec_of(kind)
				at = free_place(w.secret, i, { side: r, half, speed: 0 }, |_| False)
				turned = { ..at, yaw: chance(w.secret, i, 3).between(-3.1, 3.1) }
				(sim, body) = acc.sim.add(body_spec(kind, Dynamic, Round.standing(turned)))
				match body {
					Ok(b) => { sim, things: acc.things.spawn3(thing_of(b, kind, Round.nobody, Round.standing(turned))).0 }
					Err(_) => { sim, things: acc.things }
				}
			},
		)
		{ ..w, sim: filled.sim.gate().0, things: filled.things }
	}

	## `pad`: what the player of this machine does. The look of it is the whole angle.
	spec : (Round.World(v), i -> Hall.Pad) -> Game.Spec(Round.World(v), i, {}, {}, x)
	spec = |pad| {
		step_ns: Round.step_ns,
		max_steps: 6,
		events: 0,
		cues: { room: 4, window: 4 },
		stores: [Game.store3("things", Round.at_things), Game.store3("hunters", Round.at_hunters), Game.store3("figures", Round.at_figures), Game.store3("own", Round.at_own), Game.store("board", Round.at_board)],
		phases: [
			Snapshots.phase("line", Round.at_line, { pad, write, read, act, shows, apply, mine, own }),
			Game.run("computer", |g, _| if (g.read(|w| runs(w))) computers(g) else g),
			Game.run("physics", |g, _| if (g.read(|w| runs(w))) g.edit(pushed) else g),
			Game.run("points", |g, _| if (g.read(|w| runs(w))) g.edit(counted) else g),
			Game.run("own", |g, _| g.edit(drawn)),
		],
		huds: [Game.hud("news", |w| news(w))],
		merge: |_, later| later,
	}

	figure_of : Round.World(v), U32 -> Try(Round.Figure, [NotFound])
	figure_of = |w, seat| w.figures.fold(Err(NotFound), |found, _, f| if (f.seat == seat) Ok(f) else found)

	## A pad as numbers and back, for tests.
	pad_row : Hall.Pad -> List(I32)
	pad_row = |p| write(Row.empty, p).done()
}

G(v) : Game.World(Round.World(v), {}, {})

nowhere : Hall.Motion
nowhere = { x: 0, y: 0.85, z: -9, vy: 0, yaw: 0, pitch: 0, cool: 0 }

no_shot : Round.Shot
no_shot = { count: 0, what: Nothing, x: 0, y: 0, z: 0 }

# `keep`: more steps than `back_ms` has.
sim_config : Phys.Config
sim_config = { ..Phys.config(96), keep: 32 }

# Layer 1: props and hiders. Layer 2: hunters. Layer 4: the hall. A shot goes through hunters.
shot_mask : U32
shot_mask = 5

reach : F32
reach = 40

# A hider gets a point for each 10 s in which nobody finds it.
calm_steps : U32
calm_steps = 600

pose_of : Store.Pose3 -> Phys.Pose
pose_of = |p| { x: p.x, y: p.y, z: p.z, qx: p.qx, qy: p.qy, qz: p.qz, qw: p.qw }

wall_spec : Hall.Block -> Phys.Spec
wall_spec = |k| { kind: Static, shape: Box({ hx: k.hx, hy: k.hy, hz: k.hz }), material: 0, layer: 4, mask: 7, report: False, bullet: False, at: { ..Phys.identity, x: k.x, y: k.y, z: k.z } }

body_spec : U32, Phys.Kind, Store.Pose3 -> Phys.Spec
body_spec = |kind, moves, at| { kind: moves, shape: Round.spec_of(kind).shape, material: 0, layer: 1, mask: 7, report: False, bullet: False, at: pose_of(at) }

hunter_spec : Store.Pose3 -> Phys.Spec
hunter_spec = |at| { kind: Kinematic, shape: Capsule({ r: 0.35, half: 0.5 }), material: 0, layer: 2, mask: 7, report: False, bullet: False, at: pose_of(at) }

thing_of : Phys.Body, U32, U32, Store.Pose3 -> Round.Thing
thing_of = |body, kind, seat, p| { number: 0, kind, seat, body, x: p.x, y: p.y, z: p.z, qx: p.qx, qy: p.qy, qz: p.qz, qw: p.qw }

chance : U64, U64, U32 -> Random
chance = |secret, key, salt| Random.at({ seed: secret.bitwise_xor(secret.shr_zf_wrap(32)).to_u32_wrap(), key: key.to_u32_wrap(), salt })

# A place on the floor that is in no wall and that `avoids` accepts. The places follow from `secret`.
free_place : U64, U64, Hall.Size, (Vec3.Vec3 -> Bool) -> Hall.Motion
free_place = |secret, key, size, avoids| {
	y = size.half
	try_place = |i| {
		wide = Hall.half - size.side - 0.1
		{ ..nowhere, x: chance(secret, key * 64 + i, 1).between(-wide, wide), y, z: chance(secret, key * 64 + i, 2).between(-wide, wide) }
	}
	var $i = 0.U64
	var $at = try_place(0)
	while $i < 63 and (Hall.is_blocked_at($at.x, $at.y, $at.z, size) or avoids({ x: $at.x, y: $at.y, z: $at.z })) {
		$i = $i + 1
		$at = try_place($i)
	}
	$at
}

runs : Round.World(v) -> Bool
runs = |w| w.line.is_owner() and w.line.room().stage() == Playing

# ------------------------------------------------------------ pads

angle_per : F32
angle_per = 2000

write : Row, Hall.Pad -> Row
write = |row, p| {
	flags = (if (p.jump) 1 else 0) + (if (p.fire) 2 else 0) + (if (p.lock) 4 else 0)
	row.real(p.fwd, 100).real(p.side, 100).real(p.yaw, angle_per).real(p.pitch, angle_per).num(flags)
}

read : Cells -> Hall.Pad
read = |cells| {
	(fwd, r1) = cells.real(100)
	(side, r2) = r1.real(100)
	(yaw, r3) = r2.real(angle_per)
	(pitch, r4) = r3.real(angle_per)
	(flags, _) = r4.num()
	{ fwd, side, yaw, pitch, jump: flags % 2 == 1, fire: flags // 2 % 2 == 1, lock: flags // 4 % 2 == 1 }
}

# ------------------------------------------------------------ the rules, at the owner

act : G(v), U64, Snapshots.Said(Hall.Pad) -> G(v)
act = |g, seat64, said| {
	seat = seat64.to_u32_wrap()
	match said {
		Came(player) => filled_up(joined(g, seat, role_for(g, player.pick)))
		Left => filled_up(left(g, seat))
		Pad({ pad, ago }) => played(g, seat, pad, ago)
	}
}

# `pick` of the card: 1 a hunter, 2 a hider, and else what the match needs: one hunter for two hiders.
role_for : G(v), U32 -> Round.Role
role_for = |g, pick|
	match pick {
		1 => Hunter
		2 => Hider
		_ => {
			(hunters, hiders) = g.read(|w| w.figures.fold((0.U64, 0.U64), |(a, b), _, f| if (f.seat >= Round.first_bot) (a, b) else if (f.role == Hunter) (a + 1, b) else (a, b + 1)))
			if (hunters * 2 <= hiders) Hunter else Hider
		}
	}

joined : G(v), U32, Round.Role -> G(v)
joined = |g, seat, role|
	g.edit(
		|w| {
			size = Round.size_of(role)
			at = hidden_place(w, role, size)
			(sim, body) = w.sim.add(if (role == Hunter) hunter_spec(Round.standing(at)) else body_spec(Round.crate, Kinematic, Round.standing(at)))
			match body {
				Ok(b) => {
					figures = w.figures.spawn3({ number: 0, seat, role, at, body: b, calm: 0, shot: no_shot }).0
					things = if (role == Hider) w.things.spawn3(thing_of(b, Round.crate, seat, Round.standing(at))).0 else w.things
					{ ..w, sim, figures, things, board: w.board.spawn({ number: 0, seat, role, points: 0 }).0 }
				}
				Err(_) => { ..w, sim }
			}
		},
	)

left : G(v), U32 -> G(v)
left = |g, seat|
	g.edit(
		|w|
			match Round.figure_of(w, seat) {
				Ok(f) => { ..w, sim: w.sim.remove(f.body), figures: w.figures.drop_if(|o| o.seat == seat), things: w.things.drop_if(|t| t.seat == seat), board: w.board.drop_if(|s| s.seat == seat) }
				Err(_) => w
			},
	)

# The computer hides until there are enough hiders, and leaves when players hide.
filled_up : G(v) -> G(v)
filled_up = |g| {
	(all, bots) = g.read(|w| w.figures.fold((0.U64, []), |(n, l), _, f| if (f.role == Hider) (n + 1, if (f.seat >= Round.first_bot) l.append(f.seat) else l) else (n, l)))
	free = [0.U32, 1, 2].map(|i| Round.first_bot + i).find_first(|s| !bots.contains(s))
	match (free, bots.last()) {
		(Ok(seat), _) if all < Round.least_hiders => filled_up(joined(g, seat, Hider))
		(_, Ok(seat)) if all > Round.least_hiders => filled_up(left(g, seat))
		_ => g
	}
}

# A place that no hunter sees, for a hider who comes or was found.
hidden_place : Round.World(v), Round.Role, Hall.Size -> Hall.Motion
hidden_place = |w, role, size| {
	key = 1000 + w.tick * 4 + w.figures.len()
	eyes = w.figures.fold([], |l, _, f| if (f.role == Hunter) l.append(Round.eye_of(f.at, Hunter)) else l)
	free_place(w.secret, key, size, |at| role == Hider and eyes.any(|e| Hall.sees(e, at, size.side)))
}

# The shot counts against the hall as the player saw it, `ago` steps before.
played : G(v), U32, Hall.Pad, U64 -> G(v)
played = |g, seat, pad, ago|
	match g.read(|w| Round.figure_of(w, seat)) {
		Err(_) => g
		Ok(f) => {
			fires = f.role == Hunter and Hall.fires(f.at, pad)
			moved = { ..f, at: Hall.moved(f.at, pad, Round.size_of(f.role)) }
			if fires {
				hit = g.read(|w| shot(w, f.at, pad, ago))
				struck(with_figure(g, { ..moved, shot: { ..hit.shot, count: f.shot.count + 1 } }), seat, hit)
			} else {
				with_figure(g, moved)
			}
		}
	}

with_figure : G(v), Round.Figure -> G(v)
with_figure = |g, f| g.over(Round.at_figures, |s| s.each({}, |o, _| if (o.seat == f.seat) f else o))

shot : Round.World(v), Hall.Motion, Hall.Pad, U64 -> { shot : Round.Shot, seat : U32 }
shot = |w, at, pad, ago| {
	dir = Camera.forward(pad.yaw.max(-4).min(4), pad.pitch.max(-Hall.max_pitch).min(Hall.max_pitch))
	eye = Round.eye_of(at, Hunter)
	now = w.sim.view_step()
	view = if (now > ago) now - ago else now
	ask = { what: Ray({ dx: dir.x, dy: dir.y, dz: dir.z, len: reach }), from: { ..Phys.identity, x: eye.x, y: eye.y, z: eye.z }, mask: shot_mask, at: Now }
	match w.sim.ray_at(view, ask) {
		Ok(Hit(h)) =>
			match w.things.fold(Err(NoThing), |found, _, t| if (t.body == h.body) Ok(t.seat) else found) {
				Ok(seat) => { shot: { count: 0, what: if (seat == Round.nobody) Wrong else Found, x: h.x, y: h.y, z: h.z }, seat }
				Err(NoThing) => { shot: { count: 0, what: Nothing, x: h.x, y: h.y, z: h.z }, seat: Round.nobody }
			}
		_ => { shot: no_shot, seat: Round.nobody }
	}
}

# A hider gives 3 points and hides again. A prop costs one.
struck : G(v), U32, { shot : Round.Shot, seat : U32 } -> G(v)
struck = |g, hunter, hit|
	match hit.shot.what {
		Nothing => g
		Wrong => g.over(Round.at_board, |s| s.each({}, |b, _| if (b.seat == hunter and b.points > 0) { ..b, points: b.points - 1 } else b))
		Found => hides_again(g.over(Round.at_board, |s| s.each({}, |b, _| if (b.seat == hunter) { ..b, points: b.points + 3 } else b)), hit.seat)
	}

# The crate comes back as a new thing, so no number says that it is the one from before.
hides_again : G(v), U32 -> G(v)
hides_again = |g, seat|
	g.edit(
		|w|
			match Round.figure_of(w, seat) {
				Err(_) => w
				Ok(f) => {
					at = { ..hidden_place(w, Hider, Round.size_of(Hider)), yaw: f.at.yaw }
					figures = w.figures.each({}, |o, _| if (o.seat == seat) { ..o, at, calm: 0 } else o)
					things = w.things.drop_if(|t| t.seat == seat).spawn3(thing_of(f.body, Round.crate, seat, Round.standing(at))).0
					{ ..w, figures, things }
				}
			},
	)

# The computer walks to a place, turns the crate and stands still for some seconds.
computers : G(v) -> G(v)
computers = |g| {
	seats = g.read(|w| w.figures.fold([], |l, _, f| if (f.seat >= Round.first_bot) l.append(f) else l))
	(secret, tick) = g.read(|w| (w.secret, w.tick))
	seats.fold(
		g,
		|g1, f| {
			(turn, at) = ((tick + f.seat.to_u64() * 211) // 700, (tick + f.seat.to_u64() * 211) % 700)
			goal = |salt| chance(secret, turn * 8 + f.seat.to_u64(), salt).between(-10, 10)
			(dx, dz) = (goal(11) - f.at.x, goal(12) - f.at.z)
			walks = at < 180 and dx * dx + dz * dz > 0.2
			pad = if (walks) { ..Hall.idle, fwd: 1, yaw: Math.atan2({ x: dz, y: dx }) } else { ..Hall.idle, lock: True }
			played(g1, f.seat, pad, 0)
		},
	)
}

# One step of the props. The figures push them. A prop that left the hall comes back.
pushed : Round.World(v) -> Round.World(v)
pushed = |w| {
	driven = w.figures.fold(w.sim, |s, _, f| s.drive(f.body, Place(pose_of(Round.standing(f.at)))))
	lost = w.things.fold([], |l, id, t| if (t.seat == Round.nobody and (t.y < -1 or t.y > 6)) l.append({ body: t.body, key: id.key() }) else l)
	caught = lost.fold(driven, |s, { body, key }| s.drive(body, Place(pose_of(Round.standing(free_place(w.secret, w.tick + key, Round.size_of(Hider), |_| False))))))
	sim = caught.seal({}).0.take({}).gate().0
	things = w.things.each(
		{},
		|t, _|
			match sim.pose(t.body) {
				Ok(p) => { ..t, x: p.x, y: p.y, z: p.z, qx: p.qx, qy: p.qy, qz: p.qz, qw: p.qw }
				Err(_) => t
			},
	)
	{ ..w, sim, things }
}

# The points of the hiders, and what the owner sees of the own figure.
counted : Round.World(v) -> Round.World(v)
counted = |w| {
	figures = w.figures.each({}, |f, _| if (f.role == Hider) { ..f, calm: f.calm + 1 } else f)
	calm = figures.fold([], |l, _, f| if (f.role == Hider and f.calm > 0 and f.calm % calm_steps == 0) l.append(f.seat) else l)
	board = if (calm.is_empty()) w.board else w.board.each({}, |b, _| if (calm.contains(b.seat)) { ..b, points: b.points + 1 } else b)
	me = figures.fold(w.me, |m, _, f| if (f.seat == 0) { role: f.role, at: f.at, shot: f.shot } else m)
	{ ..w, figures, board, me, tick: w.tick + 1 }
}

drawn : Round.World(v) -> Round.World(v)
drawn = |w| {
	me = { number: 0, seat: 0, role: w.me.role, at: w.me.at, body: Phys.Body.make(0, 0), calm: 0, shot: w.me.shot }
	{ ..w, own: if (w.own.len() == 0) w.own.spawn3(me).0 else w.own.each({}, |_, _| me) }
}

# ------------------------------------------------------------ what a seat may see

place_per : F32
place_per = 256

# The height is coarse: a prop at rest and a hider would differ by less than a millimetre, and that
# would tell them apart.
height_per : F32
height_per = 40

role_number : Round.Role -> U32
role_number = |role| if (role == Hunter) 1 else 2

shows : Round.World(v), U64, Draft -> Draft
shows = |w, seat64, d| {
	seat = seat64.to_u32_wrap()
	me = Round.figure_of(w, seat) ?? { number: 0, seat, role: Hunter, at: nowhere, body: Phys.Body.make(0, 0), calm: 0, shot: no_shot }
	eye = Round.eye_of(me.at, me.role)
	what = match me.shot.what {
		Nothing => 0
		Wrong => 1
		Found => 2
	}
	d
		.value(
			|row| {
				at = me.at
				place = row.exact(at.x).exact(at.y).exact(at.z).exact(at.vy).exact(at.yaw).exact(at.pitch).num(at.cool)
				place.num(role_number(me.role)).num(me.shot.count).num(what).real(me.shot.x, 100).real(me.shot.y, 100).real(me.shot.z, 100)
			},
		)
		.store(w.board, |_, _| True, |row, b| row.num(b.seat).num(role_number(b.role)).num(b.points))
		.store(w.things, |_, t| t.seat != seat and Hall.sees(eye, { x: t.x, y: t.y, z: t.z }, Round.spec_of(t.kind).r), thing_row)
		.store(w.figures, |_, f| f.role == Hunter and f.seat != seat and Hall.sees(eye, { x: f.at.x, y: f.at.y, z: f.at.z }, 0.6), |row, f| row.num(f.seat).pose3(Round.standing(f.at), place_per))
}

# A hider is a row like that of a prop.
thing_row : Row, Round.Thing -> Row
thing_row = |row, t| row.num(t.kind).real(t.y, height_per).pose3({ x: t.x, y: 0, z: t.z, qx: t.qx, qy: t.qy, qz: t.qz, qw: t.qw }, place_per)

# ------------------------------------------------------------ the machine of another player

# A thing that goes further than this in one state was put there.
far : F32
far = 2

role_of : U32 -> Round.Role
role_of = |n| if (n == 2) Hider else Hunter

mine : Round.World(v), Seen -> Round.World(v)
mine = |w, seen|
	match seen.value(0) {
		Err(NotSeen) => w
		Ok(cells) => {
			(x, r1) = cells.exact()
			(y, r2) = r1.exact()
			(z, r3) = r2.exact()
			(vy, r4) = r3.exact()
			(yaw, r5) = r4.exact()
			(pitch, r6) = r5.exact()
			(cool, r7) = r6.num()
			(role, r8) = r7.num()
			(count, r9) = r8.num()
			(what, r10) = r9.num()
			(hit_x, r11) = r10.real(100)
			(hit_y, r12) = r11.real(100)
			(hit_z, _) = r12.real(100)
			shot_what = match what {
				0 => Nothing
				1 => Wrong
				_ => Found
			}
			{ ..w, me: { role: role_of(role), at: { x, y, z, vy, yaw, pitch, cool }, shot: { count, what: shot_what, x: hit_x, y: hit_y, z: hit_z } } }
		}
	}

own : Round.World(v), Hall.Pad -> Round.World(v)
own = |w, pad| { ..w, me: { ..w.me, at: Hall.moved(w.me.at, pad, Round.size_of(w.me.role)) } }

apply : Round.World(v), Seen -> Round.World(v)
apply = |w, seen| {
	board = seen.store(1, w.board, |b| b.number, score_seen)
	things = seen.store3(2, w.things, |t| t.number, thing_seen)
	hunters = seen.store3(3, w.hunters, |h| h.number, hunter_seen)
	{ ..w, board, things, hunters, tick: w.tick + 1 }
}

score_seen : [New(U32), Old(Round.Score)], Cells -> Round.Score
score_seen = |was, cells| {
	number = match was {
		New(n) => n
		Old(b) => b.number
	}
	(seat, r1) = cells.num()
	(role, r2) = r1.num()
	(points, _) = r2.num()
	{ number, seat, role: role_of(role), points }
}

thing_seen : [New(U32), Old(Round.Thing)], Cells -> Round.Thing
thing_seen = |was, cells| {
	number = match was {
		New(n) => n
		Old(t) => t.number
	}
	(kind, r1) = cells.num()
	(y, r2) = r1.real(height_per)
	(p, _) = r2.pose3(place_per, far)
	{ ..thing_of(Phys.Body.make(0, 0), kind, Round.nobody, { ..p, y }), number }
}

hunter_seen : [New(U32), Old(Round.Figure)], Cells -> Round.Figure
hunter_seen = |was, cells| {
	number = match was {
		New(n) => n
		Old(h) => h.number
	}
	(seat, r1) = cells.num()
	(p, _) = r1.pose3(place_per, far)
	yaw = 2 * Math.atan2({ x: p.qw, y: p.qy })
	{ number, seat, role: Hunter, at: { ..nowhere, x: p.x, y: p.y, z: p.z, yaw }, body: Phys.Body.make(0, 0), calm: 0, shot: no_shot }
}

news : Round.World(v) -> U64
news = |w| {
	h = Hash.start.u64(w.line.news()).u32(w.me.shot.count).u32(role_number(w.me.role))
	w.board.fold(h, |sum, _, b| sum.u32(b.seat).u32(b.points)).done()
}
