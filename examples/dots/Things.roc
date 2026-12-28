import draw.Pen
import rb.Game
import rb.Store
import rb.Timer
import text.Book
import Words

## The entities of the game. The field is 960 by 540 units with y down, and a texel of the art is
## 2 units.
Things :: [].{

	field : { width : F32, height : F32 }
	field = { width: 960, height: 540 }

	## The largest radius of a rock.
	largest : F32
	largest = 30

	## The next random number (xorshift). `n` is not 0.
	next : U32 -> U32
	next = |n| {
		a = n.bitwise_xor(n.shl_wrap(13))
		b = a.bitwise_xor(a.shr_zf_wrap(17))
		b.bitwise_xor(b.shl_wrap(5))
	}

	Ship := { x : F32, y : F32, lean : F32, loaded : Timer, safe : Timer, flown : F32, here : Bool }.{
		new : Ship
		new = { x: 480, y: 450, lean: 0, loaded: Timer.at(0), safe: Timer.at(0), flown: 0, here: True }

		pose : Ship -> Store.Pose
		pose = |s| { x: s.x, y: s.y, angle: s.lean }

		alive : Ship -> Bool
		alive = |s| s.here

		draw : Ship, Pen, Store.Pose -> Pen
		draw = |s, pen, at| {
			# After a hit the ship blinks.
			shown = s.flown <= 0 or (s.flown * 10).to_u64_wrap() % 2 == 0
			if (shown) pen.sprite({ image: Words.ship, w: 32, h: 32, tint: 0xFFFF_FFFF }, at) else pen
		}

		step : Ship, { x : F32, y : F32 }, F32 -> Ship
		step = |s, to, dt| {
			..s,
			x: (s.x + to.x * 330 * dt).max(20).min(Things.field.width - 20),
			y: (s.y - to.y * 330 * dt).max(60).min(Things.field.height - 20),
			lean: s.lean + (to.x * 0.25 - s.lean) * 0.2,
			flown: (s.flown - dt).max(0),
		}

		fired : Ship, Game.Ctx(i) -> Ship
		fired = |s, c| { ..s, loaded: Timer.after(c, 0.13) }

		hurt : Ship, Game.Ctx(i) -> Ship
		hurt = |s, c| { ..s, safe: Timer.after(c, 2), flown: 2 }

		lost : Ship -> Ship
		lost = |s| { ..s, here: False }
	}

	Shot := { x : F32, y : F32 }.{
		new : F32, F32 -> Shot
		new = |x, y| { x, y }

		pose : Shot -> Store.Pose
		pose = |s| { x: s.x, y: s.y, angle: 0 }

		alive : Shot -> Bool
		alive = |s| s.y > 0

		draw : Shot, Pen, Store.Pose -> Pen
		draw = |_, pen, at| pen.sprite({ image: Words.bolt, w: 10, h: 18, tint: 0xFFFF_FFFF }, at)

		step : Shot, F32 -> Shot
		step = |s, dt| { ..s, y: s.y - 700 * dt }

		spent : Shot -> Shot
		spent = |s| { ..s, y: -1 }
	}

	Size := [Large, Medium, Small].{
		side : Size -> F32
		side = |size|
			match size {
				Large => 64
				Medium => 40
				Small => 24
			}

		radius : Size -> F32
		radius = |size| size.side() * 0.45

		points : Size -> U64
		points = |size|
			match size {
				Large => 20
				Medium => 50
				Small => 100
			}

		health : Size -> U32
		health = |size|
			match size {
				Large => 40
				Medium => 20
				Small => 8
			}

		image : Size -> Book.Image
		image = |size|
			match size {
				Large => Words.rock_large
				Medium => Words.rock_medium
				Small => Words.rock_small
			}
	}

	Rock := { x : F32, y : F32, dx : F32, dy : F32, angle : F32, spin : F32, size : Size, health : U32, jumped : Bool }.{
		## The rock `i` of `n` in a wave.
		fall : U64, U64, U32 -> Rock
		fall = |i, n, dice| {
			x: (i.to_f32() + 0.2 + 0.6 * part(dice)) * Things.field.width / n.to_f32(),
			y: -40 - 160 * part(Things.next(dice)),
			dx: spread(dice // 7) * 30,
			dy: 45 + 40 * part(dice // 3),
			angle: 0,
			spin: spread(dice // 5) * 1.5,
			size: Large,
			health: Size.Large.health(),
			jumped: False,
		}

		## One of the two pieces of a larger rock.
		piece : { x : F32, y : F32, dice : U32, size : Size }, U64 -> Rock
		piece = |{ x, y, dice, size }, i| {
			side = if (i == 0) -1 else 1
			a = Things.next(dice + i.to_u32_wrap())
			{ x: x + side * size.radius(), y, dx: side * (30 + 60 * part(a)), dy: 40 + 90 * part(a // 3), angle: part(a // 5) * 6, spin: side * 2, size, health: size.health(), jumped: False }
		}

		pose : Rock -> Store.Pose
		pose = |r| { x: r.x, y: r.y, angle: r.angle }

		alive : Rock -> Bool
		alive = |r| r.health > 0

		# A rock that came in again at another side is drawn at its place now. Between the last
		# two steps it would cross the field.
		draw : Rock, Pen, Store.Pose -> Pen
		draw = |r, pen, at| {
			side = r.size.side()
			pen.sprite({ image: r.size.image(), w: side, h: side, tint: 0xFFFF_FFFF }, if (r.jumped) r.pose() else at)
		}

		step : Rock, Game.Ctx(i) -> Rock
		step = |r, c| {
			edge = r.size.side() / 2
			(x, crossed) = around(r.x + r.dx * c.dt, edge, Things.field.width)
			(y, fell) = around(r.y + r.dy * c.dt, edge + 160, Things.field.height - 160 + edge)
			{ ..r, x, y, angle: r.angle + r.spin * c.dt, jumped: crossed or fell }
		}

		hit : Rock, U32 -> Rock
		hit = |r, damage| { ..r, health: r.health.minus_saturated(damage), dy: r.dy * 0.9 }
	}

	Spark := { x : F32, y : F32, dx : F32, dy : F32, left : F32, colour : U32 }.{
		burst : { x : F32, y : F32, dice : U32, colour : U32 }, U64 -> Spark
		burst = |{ x, y, dice, colour }, i| {
			a = Things.next(dice + i.to_u32_wrap() * 7919)
			b = Things.next(a)
			{ x, y, dx: spread(a) * 170, dy: spread(b) * 170, left: 0.3 + 0.5 * part(a // 3), colour }
		}

		pose : Spark -> Store.Pose
		pose = |s| { x: s.x, y: s.y, angle: 0 }

		alive : Spark -> Bool
		alive = |s| s.left > 0

		draw : Spark, Pen, Store.Pose -> Pen
		draw = |s, pen, at| {
			side = 2 + 5 * s.left
			pen.sprite({ image: Book.white, w: side, h: side, tint: s.colour }, at)
		}

		step : Spark, Game.Ctx(i) -> Spark
		step = |s, c| { ..s, x: s.x + s.dx * c.dt, y: s.y + s.dy * c.dt, dx: s.dx * 0.97, dy: s.dy * 0.97, left: s.left - c.dt }
	}

	## The number that a hit shows. Numbers of different hits rise in different directions, so that
	## each of them can be read.
	Pop := { x : F32, y : F32, dx : F32, left : F32, damage : U32 }.{
		new : F32, F32, U32 -> Pop
		new = |x, y, damage| { x, y, dx: ((damage * 7) % 5).to_f32() * 30 - 60, left: 0.7, damage }

		pose : Pop -> Store.Pose
		pose = |p| { x: p.x, y: p.y, angle: 0 }

		alive : Pop -> Bool
		alive = |p| p.left > 0

		draw : Pop, Pen, Store.Pose -> Pen
		draw = |p, pen, at| {
			big = p.damage > 9
			fade = (p.left * 4).min(1)
			colour = (if (big) 0x0034_AEFE else 0x00FF_FFFF) + (fade * 255).to_u32_wrap().shl_wrap(24)
			pen.number({ value: p.damage.to_i64(), decimals: 0, plus: False }, { ink: Words.bold, size: if (big) 30 else 18, unit: World, colour, align: Middle }, { x: at.x, y: at.y, z: 0 })
		}

		step : Pop, Game.Ctx(i) -> Pop
		step = |p, c| { ..p, x: p.x + p.dx * c.dt, y: p.y - 60 * c.dt, left: p.left - c.dt }
	}

	Star := { x : F32, y : F32, depth : F32, jumped : Bool }.{
		new : U32, U32 -> Star
		new = |a, b| { x: part(a) * Things.field.width, y: part(b) * Things.field.height, depth: 0.15 + 0.85 * part(a // 3) * part(b // 3), jumped: False }

		pose : Star -> Store.Pose
		pose = |s| { x: s.x, y: s.y, angle: 0 }

		alive : Star -> Bool
		alive = |_| True

		draw : Star, Pen, Store.Pose -> Pen
		draw = |s, pen, at| {
			side = 1 + 1.6 * s.depth
			tint = (60 + 180 * s.depth).to_u32_wrap().shl_wrap(24) + 0x00FF_DDCC
			pen.sprite({ image: Book.white, w: side, h: side, tint }, if (s.jumped) s.pose() else at)
		}

		step : Star, Game.Ctx(i) -> Star
		step = |s, c| {
			(y, jumped) = around(s.y + 70 * s.depth * c.dt, 2, Things.field.height)
			{ ..s, y, jumped }
		}
	}
}

# A place that comes in at the other side when it is `edge` outside, and whether it did.
around : F32, F32, F32 -> (F32, Bool)
around = |at, edge, length|
	if at > length + edge {
		(at - length - 2 * edge, True)
	} else if at < -edge {
		(at + length + 2 * edge, True)
	} else {
		(at, False)
	}

# 0 to 1.
part : U32 -> F32
part = |dice| (dice % 4096).to_f32() / 4095

# -1 to 1.
spread : U32 -> F32
spread = |dice| 2 * part(dice) - 1
