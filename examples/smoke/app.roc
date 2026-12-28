app [Model, main] {
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	fluid: "../../packages/fluid/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	math: "../../packages/math/main.roc",
	particles: "../../packages/particles/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, text_of]
import fluid.Dye
import fluid.Smoke
import math.Math
import particles.Particles
import rocco.RoccoFrame
import rocco.RoccoGpu
import stage.Stage

# Smoke in a box, on a grid of 320 by 240 cells that lives on the GPU: two jets rise from the
# floor, and a drag of the pointer pushes the smoke and paints it (`Smoke` of `fluid`, drawn by
# `Dye`). Embers of `particles` rise with the jets and bounce off the walls of the box.

cols : U32
cols = 320

rows : U32
rows = 240

smoke_config : Smoke.Config
smoke_config = { ..Smoke.config(cols, rows), iterations: 30, drag: 0.4, fade: 0.5 }

step_dt : F32
step_dt = 0.016666668

Fx : Smoke(GpuDevice.Buffer, Encoder.Pipeline)

Embers : Particles(GpuDevice.Buffer, Encoder.Pipeline)

Scene : { fx : Fx, dye : Dye.Handles, embers : Embers, art : Particles.Handles }

# `held`: the pointer was down in the last frame, at (x, y) in cells.
Play : { stage : Stage, list : Encoder, sim : [Loading, On(Scene)], held : Bool, x : F32, y : F32, tick : U32 }

Model : { play : Play, note : Str }

# One pass into the canvas, with no depth and no light. The colour behind the smoke is `clear`.
picture : Stage.Config
picture = { ..Stage.flat, clear: { r: 0.02, g: 0.02, b: 0.05, a: 1 } }

# Embers in the units of the grid, where y goes down.
ember_config : Particles.Config
ember_config = {
	..Particles.config(512, [{ ..Particles.style, young: { size: 1.6 * k, colour: 0xFF60_D0FF }, old: { size: 0.4 * k, colour: 0x0020_40FF }, adds: True }]),
	space: Flat,
	gravity: { x: 0, y: -12 * k, z: 0 },
	radius: 1,
	walls: Walls({ low: { x: 0, y: 0, z: -5 }, high: { x: cols.to_f32(), y: rows.to_f32(), z: 5 } }),
}

main = App.{ init!, view, game: game_loop }

game_loop : Frame.Loop(Model)
game_loop = Frame.loop(
	{ surface: "board", at: "play", labels: ["tick"], ui_every_ns: RoccoFrame.ui_every_ns },
	Lens.new(|m| m.play, |m, f| { ..m, play: f(m.play) }),
	frame_step,
	out,
)

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.run!(|io| RoccoGpu.run!(io, load!, |m, note| { ..m, note }))
	{
		play: { stage: Stage.new(picture), list: Encoder.new({}), sim: Loading, held: False, x: 0, y: 0, tick: 0 },
		note: "",
	}
}

# The size of a jet and of a drag, in cells, follows the grid.
k : F32
k = rows.to_f32() / 96

# A jet at the floor that sways.
jet : F32, F32, F32, F32, F32 -> Smoke.Splat
jet = |x, sway, r, g, b| { x: x + 6 * k * sway, y: rows.to_f32() - 6 * k, radius: 6 * k, vx: 0.6 * k * sway, vy: -3 * k, r, g, b }

# A few embers from a jet.
ember : F32, U32 -> Particles.Burst
ember = |x, tick| {
	at: { x, y: rows.to_f32() - 8 * k, z: 0 },
	toward: { x: 0, y: -1, z: 0 },
	spread: 0.5,
	speed: { min: 30 * k, max: 70 * k },
	life: { min: 0.8, max: 2.0 },
	style: 0,
	count: 2,
	seed: tick,
}

# A drag pushes by the move of the pointer (cells per second) and paints.
drag : F32, F32, F32, F32 -> Smoke.Splat
drag = |x, y, from_x, from_y| { x, y, radius: 7 * k, vx: (x - from_x) / step_dt, vy: (y - from_y) / step_dt, r: 0.2, g: 0.25, b: 0.3 }

frame_step : Play, Frame.Input -> Play
frame_step = |play, input| {
	{ stage, list, sim, held, x, y, tick } = play
	down = input.controls.button_down(Primary)
	at = input.controls.pointer()
	cx = at.x * cols.to_f32() / input.surface.width.max(1).to_f32()
	cy = at.y * rows.to_f32() / input.surface.height.max(1).to_f32()
	begun = stage.turn().begin(Field({ width: cols.to_f32(), height: rows.to_f32() }), RoccoFrame.size(input))
	empty = list.reset()
	match sim {
		Loading => { stage: begun.finish(), list: empty, sim: Loading, held: down, x: cx, y: cy, tick: tick + 1 }
		On({ fx, dye, embers, art }) => {
			sway = Math.sin(0.02 * tick.to_f32())
			left = 0.3 * cols.to_f32()
			right = 0.7 * cols.to_f32()
			(fx1, l1) = fx.splat(empty, jet(left, sway, 0.36, 0.14, 0.02))
			(fx2, l2) = fx1.splat(l1, jet(right, 0 - sway, 0.02, 0.17, 0.36))
			(fx3, l3) = if (down) fx2.splat(l2, drag(cx, cy, if (held) x else cx, if (held) y else cy)) else (fx2, l2)
			(stepped, l4) = fx3.step(l3, step_dt)
			(sparks1, l5) = embers.emit(l4, ember(if (tick % 2 == 0) left else right, tick))
			(sparks, l6) = sparks1.step(l5, step_dt)
			sheet = { at: { x: 0, y: 0, z: 0 }, right: { x: cols.to_f32(), y: 0, z: 0 }, down: { x: 0, y: rows.to_f32(), z: 0 }, gain: 1, cover: 0 }
			smoked = Dye.draw(begun, dye, stepped, Opaque, sheet)
			done = Particles.draw(smoked, art, sparks, Blend(0)).records(l6.bytes()).finish()
			{ stage: done, list: l6, sim: On({ fx: stepped, dye, embers: sparks, art }), held: down, x: cx, y: cy, tick: tick + 1 }
		}
	}
}

out : Play -> Frame.Out
out = |play| { commands: play.stage.commands(), changed: 1, run: Continue, on_arrival: False }

# The GPU objects: the stage, the smoke, the embers and what draws them.
load! : Io(Model) => Try({}, GpuDevice.Error)
load! = |io| {
	screen = RoccoGpu.open!(io, "board")?
	{ config, parts } = RoccoGpu.stage!(screen, picture)?
	compiler = Gpu.on(screen.device)
	smoke = match Smoke.new!(screen.device, compiler, smoke_config, |b| b.id) {
		Ok(made) => made
		Err(Failed(e)) => return Err(e)
		Err(Refused(_)) => return Err(Invalid("smoke refused"))
	}
	embers = match Particles.new!(screen.device, compiler, ember_config, |b| b.id) {
		Ok(made) => made
		Err(Failed(e)) => return Err(e)
		Err(Refused(_)) => return Err(Invalid("embers refused"))
	}
	pair = smoke.buffers()
	dye = Dye.handles(parts, RoccoGpu.make!(screen, Dye.kit(config, { a: pair.a.id, b: pair.b.id }))?)
	art = Particles.handles(parts, RoccoGpu.make!(screen, Particles.kit(config, ember_config, embers.ids()))?)
	on = On({ fx: smoke, dye, embers, art })
	io.write!(|m| { ..m, play: { ..m.play, stage: Stage.new(config).install(parts), sim: on } })
	Ok({})
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width: 100%; max-width: 800px; aspect-ratio: 4 / 3; display: block; touch-action: none")], []),
			el("p", [attr("id", "hud")], [Html.scope("play.tick", text_of(|m| "tick ${m.play.tick.to_str()}"))]),
			el("p", [attr("id", "note")], [Html.scope("note", text_of(|m| m.note))]),
		],
	)
