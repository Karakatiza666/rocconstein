import draw.Pen
import flock.Herd
import input.Actions
import input.Binding
import input.Bindings
import input.Gesture
import lockstep.Lockstep
import math.Math
import net.Room
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoNet
import rocco.Show
import sound.Sound
import sound.Speakers
import stage.Stage
import text.Book
import Art

## The match of `Herd` on one machine: its keys, what a player sees, and the answer to an order in the
## same frame, long before the order runs.
Meadow :: [].{

	## The answer to an order: a ring at the place and a sound. It lives in the `view` of the world.
	Mark := { x : F32, y : F32, left : F32 }.{
		pose : Meadow.Mark -> Store.Pose
		pose = |m| { x: m.x, y: m.y, angle: 0 }

		alive : Meadow.Mark -> Bool
		alive = |m| m.left > 0

		voice : Meadow.Mark -> Speakers.Voice
		voice = |_| Voice(yes, { gain: 1, pitch: 1 })
	}

	## What only this player sees. `last`: the replay of the match that ended.
	View : { marks : Store(Meadow.Mark), gesture : Gesture, last : List(U8), wait : Meadow.Wait }

	## How long the orders of this player waited, from the frame of the click to the frame of the step.
	## `order`: the one that did not run yet. `last_ms` is 0 before the first one.
	Wait : { order : [Ran, Waits({ x : F32, y : F32, ns : U64 })], last_ms : U64, most_ms : U64 }

	W : Herd.World(Meadow.View)

	Act := [Stay, Pause].{
		index : Meadow.Act -> U64
		index = |a|
			match a {
				Stay => 0
				Pause => 1
			}
	}

	MeadowKit : Kit(Meadow.W, Meadow.Act, {}, Herd.Cue)

	spec : Kit.Spec(Meadow.W, Meadow.Act, {}, Herd.Cue)
	spec = { ..plain, control }

	## Change the line of this player: enter a room, start, leave, pause.
	line : Meadow.MeadowKit, (Lockstep(Herd.Order) -> Lockstep(Herd.Order)) -> Meadow.MeadowKit
	line = |k, f| over(k, |w| { ..w, line: f(w.line) })

	## Say something to the room.
	room : Meadow.MeadowKit, (Room -> Room) -> Meadow.MeadowKit
	room = |k, f| Meadow.line(k, |l| l.over_room(f))

	## Start the match for all in the room, or with the computer.
	start : Meadow.MeadowKit -> Meadow.MeadowKit
	start = |k| Meadow.room(k, |r| r.start(bytes_of(r.now())) ?? r)

	alone : Meadow.MeadowKit, Str -> Meadow.MeadowKit
	alone = |k, name| Meadow.room(k, |r| r.solo({ name, pick: 0 }, bytes_of(r.now())))

	## Watch the last match, from its start.
	watch : Meadow.MeadowKit -> Meadow.MeadowKit
	watch = |k| {
		w = k.world()
		bytes = if (w.line.room().role() == Shows) w.line.replay_bytes() else w.view.last
		Meadow.line(k, |l| Herd.line({}).replay(bytes) ?? l)
	}

	## The colour of a seat.
	colour : U64 -> U32
	colour = |seat| [0xFF4B_7BF5, 0xFFF5_8B3C, 0xFF48_C774, 0xFFD6_5CE0].get(seat % 4) ?? 0xFFFF_FFFF
}

yes : Sound
yes = Sound.of(Art.yes).gain(0.5).vary(0.08)

W : Meadow.W

MeadowKit : Meadow.MeadowKit

# The spec that `control` gives to `Kit.play`.
plain : Kit.Spec(Meadow.W, Meadow.Act, {}, Herd.Cue)
plain = {
	canvas: "herd",
	picture: { ..Stage.flat, clear: { r: 0.29, g: 0.44, b: 0.2, a: 1 } },
	keys: Bindings.new(
		[("stay", Stay), ("pause", Pause)],
		[{ name: "herd", modal: False, bindings: [Binding.on(Stay, Key(KeyS)).pressed(), Binding.on(Pause, Key(KeyP)).pressed()] }],
	),
	game: Herd.spec({}),
	start: |_| Herd.empty(Herd.line({}), fresh([])),
	show,
	packs: Kit.packs([Art.pack]),
	view: see,
	net: RoccoNet.part({ room: |w| w.line.room(), over_room: |w, f| { ..w, line: w.line.over_room(f) }, frame }),
}

fresh : List(U8) -> Meadow.View
fresh = |last| { marks: Store.with_capacity(8), gesture: Gesture.new(Gesture.tuning), last, wait: { order: Ran, last_ms: 0, most_ms: 0 } }

frame : W, U64 -> (W, RoccoNet.Drive)
frame = |w, now| {
	line = w.line.frame(now)
	({ ..w, line }, line.drive())
}

over : MeadowKit, (W -> W) -> MeadowKit
over = |k, f| { ..k, game: { ..k.game, user: f(k.game.user) } }

# The seed of a match: each machine makes the same world from it.
bytes_of : U64 -> List(U8)
bytes_of = |now| [(now // 1000).to_u8_wrap(), (now // 256000).to_u8_wrap(), (now // 65536000).to_u8_wrap()]

# When the room starts the match, make its world. When a match is over, keep its replay.
control : MeadowKit, Actions(Meadow.Act) -> MeadowKit
control = |k, acts| {
	w = k.world()
	match w.line.room().started() {
		Ok({ bytes, players, .. }) => k.play(plain, world_of(bytes, players.map(|p| p.seat), w.line.begin(), fresh(w.view.last)))
		Err(NotStarted) =>
			match w.line.room().stage() {
				Over(_) if w.line.room().role() != Shows and !w.line.replay_bytes().is_empty() and w.view.last.len() != w.line.replay_bytes().len() =>
					over(k, |u| { ..u, view: { ..u.view, last: u.line.replay_bytes() } })
				Playing if acts.pressed(Pause) => Meadow.line(k, |l| l.pause(l.look().pause == Runs))
				Playing if acts.pressed(Stay) => Meadow.line(k, |l| l.give(Stay) ?? l)
				_ => k
			}
	}
}

# A match with one player has the computer in the next seat. A replay of it has the same players.
world_of : List(U8), List(U64), Lockstep(Herd.Order), Meadow.View -> W
world_of = |bytes, seats, line, view| {
	seed = bytes.fold(0, |sum, b| sum * 256 + b.to_u64())
	match seats {
		[only] => Herd.with_computer(Herd.world(seed, [only, only + 1], line, view), only + 1)
		_ => Herd.world(seed, seats, line, view)
	}
}

# ------------------------------------------------------------ what this player does and sees

# Once in each frame. A click sends the own sheep to the place. The order runs some turns later on all
# machines, so the mark and its sound come now.
see : W, Actions(Meadow.Act), Kit.Eye -> W
see = |w, _, eye| {
	(controls, gap_ns) = (eye.frame.controls, eye.frame.gap_ns)
	seconds = gap_ns.to_f32() / 1000000000
	{ gesture, event } = Gesture.step(w.view.gesture, controls, gap_ns)
	marks = w.view.marks.each(seconds, |m, dt| { ..m, left: m.left - dt }).drop_if(|m| m.left <= 0)
	wait = waited(w, gap_ns)
	w1 = { ..w, view: { ..w.view, gesture, marks, wait } }
	plays = w.line.room().stage() == Playing and w.line.room().role() != Shows
	match event {
		Tap({ at, .. }) if plays => {
			(x, y) = place(at, eye.frame.surface)
			match w1.line.give(Go({ first: 0, count: 200, x, y })) {
				Ok(line) if x >= 0 and x <= Herd.width and y >= 0 and y <= Herd.height => { ..w1, line, view: { ..w1.view, marks: w1.view.marks.spawn({ x, y, left: mark_s }).0, wait: { ..wait, order: Waits({ x, y, ns: 0 }) } } }
				_ => w1
			}
		}
		_ => w1
	}
}

# An order ran when the first sheep of this player has its place as the goal.
waited : W, U64 -> Meadow.Wait
waited = |w, gap_ns|
	match w.view.wait.order {
		Ran => w.view.wait
		Waits(order) => {
			ns = order.ns + gap_ns
			ms = ns // 1000000
			me = w.line.room().me()
			has_run = w.sheep.fold(False, |any, _, s| any or (s.seat.to_u64() == me and s.number == 0 and s.to_x == order.x and s.to_y == order.y))
			if (has_run) { order: Ran, last_ms: ms, most_ms: w.view.wait.most_ms.max(ms) } else { ..w.view.wait, order: Waits({ ..order, ns }) }
		}
	}

mark_s : F32
mark_s = 0.8

# The place of the meadow at a pixel of the surface.
place : { x : F32, y : F32 }, { width : U32, height : U32, .. } -> (F32, F32)
place = |at, surface| {
	(width, height) = (surface.width.to_f32(), surface.height.to_f32())
	scale = (width / Herd.width).min(height / Herd.height).max(0.001)
	((at.x - width / 2) / scale + Herd.width / 2, (at.y - height / 2) / scale + Herd.height / 2)
}

show : W, Show -> Show
show = |w, s| {
	alpha = s.alpha()
	s.eye(Field({ width: Herd.width, height: Herd.height }))
		.paint(Blend(1), w, |pen, all| marked(pen, all.view.marks))
		.paint(Blend(0), { w, alpha }, |pen, c| c.w.sheep.fold_drawn(c.alpha, pen, |p, _, one, at| sheep(p, c.w, one, at)))
		.voices(0, w.view.marks)
}

# A sheep of the own herd looks to the new mark at once, and walks when the order runs.
sheep : Pen, W, Herd.Sheep, Store.Pose -> Pen
sheep = |pen, w, one, at| {
	angle = match w.view.marks.fold(NoMark, |_, _, m| Newest(m)) {
		Newest(mark) if one.seat.to_u64() == w.line.room().me() and !Herd.is_wild(w, one.seat) => Math.atan2({ x: mark.x - at.x, y: mark.y - at.y })
		_ => at.angle
	}
	pen.disc({ image: Book.white, w: 13, h: 10, tint: Meadow.colour(one.seat.to_u64()) }, at)
		.disc({ image: Book.white, w: 10, h: 7.5, tint: 0xFFF0_F4F5 }, at)
		.disc({ image: Book.white, w: 4.5, h: 4, tint: 0xFF28_2A2E }, { x: at.x + Math.cos(angle) * 6, y: at.y + Math.sin(angle) * 6, angle })
}

marked : Pen, Store(Meadow.Mark) -> Pen
marked = |pen, marks|
	marks.fold(
		pen,
		|p, _, m| {
			size = 10 + 34 * m.left / mark_s
			p.disc({ image: Book.white, w: size, h: size, tint: 0xB0FF_FFFF }, m.pose()).disc({ image: Book.white, w: size - 4, h: size - 4, tint: 0xFF33_704A }, m.pose())
		},
	)
