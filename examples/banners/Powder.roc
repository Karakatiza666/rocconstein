import core.Encoder
import core.GpuDevice
import particles.Particles
import rb.Cues
import stage.Stage
import Cue
import World

## The smoke and the flash of each shot, and the fires of the towns. It lives on the GPU and moves with the frames of the
## picture, so it is no part of the state of the battle.
Powder := [NotMade, Made(Powder.Gpu)].{
	Fx : Particles(GpuDevice.Buffer, Encoder.Pipeline)

	Gpu : { fx : Powder.Fx, art : Particles.Handles }

	## A place that smokes, `wide` metres wide, and with `flames` burns too.
	Fire : { x : F32, y : F32, z : F32, wide : F32, flames : Bool }

	## A gun fires, a shell bursts, or a ball hits the ground. (`dx`, `dz`) is the way of the shot.
	Burst : { x : F32, y : F32, z : F32, dx : F32, dz : F32, what : [Muzzle, Blast, Dust] }

	config : Particles.Config
	config = { ..Particles.config(24576, styles), gravity: { x: 0, y: 1, z: 0 } }

	none : {} -> Powder
	none = |{}| NotMade

	new : Powder.Gpu -> Powder
	new = |gpu| Made(gpu)

	## One frame of `dt` seconds. `cues` has the shots of all its steps, and `fires` the places that get a
	## puff in this frame. `seed` is another number in each frame.
	step : Powder, Encoder, Cues(Cue), List(Powder.Fire), List(Powder.Burst), U32, F32 -> (Powder, Encoder)
	step = |powder, pen, cues, fires, bursts, seed, dt|
		match powder {
			NotMade => (NotMade, pen)
			Made({ fx, art }) => {
				(fx1, l1) = cues.fold(
					(fx, pen),
					|(f, l), news| match news {
						Start({ id, what: Shot(shot), .. }) => fired(f, l, shot, id)
						_ => (f, l)
					},
				)
				(fx2, l2) = fires.fold_with_index((fx1, l1), |(f, l), fire, i| burned(f, l, fire, seed.times_wrap(640).plus_wrap(i.to_u32_wrap())))
				(fx3, l3) = bursts.fold_with_index((fx2, l2), |(f, l), b, i| burst(f, l, b, seed.times_wrap(1280).plus_wrap(i.to_u32_wrap())))
				(fx4, l4) = fx3.step(l3, dt)
				(Made({ fx: fx4, art }), l4)
			}
		}

	draw : Stage, Powder -> Stage
	draw = |stage, powder|
		match powder {
			NotMade => stage
			Made({ fx, art }) => Particles.draw(stage, art, fx, Blend(0))
		}
}

styles : List(Particles.Style)
styles = [
	# The cloud: it leaves the muzzle fast, stops, grows and rises.
	{ ..Particles.style, young: { size: 0.5, colour: 0xB8F0_F2F4 }, old: { size: 3.6, colour: 0x00D8_DCE0 }, gravity: 0.12, drag: 2.2, bounce: 0 },
	# The flash.
	{ ..Particles.style, young: { size: 0.9, colour: 0xFF80_D0FF }, old: { size: 0.3, colour: 0x0020_60FF }, adds: True, light: 3, gravity: 0, stretch: 0.03, bounce: 0 },
	# The smoke of a fire: dark, wide and slow.
	{ ..Particles.style, young: { size: 1.1, colour: 0x9030_3438 }, old: { size: 5, colour: 0x0060_6468 }, gravity: 0.25, drag: 0.8, bounce: 0 },
	# Its flames.
	{ ..Particles.style, young: { size: 1.2, colour: 0xD008_70FF }, old: { size: 0.3, colour: 0x0010_30E0 }, adds: True, light: 2, gravity: 0.5, bounce: 0 },
	# Earth that a ball or a shell throws up. It falls back.
	{ ..Particles.style, young: { size: 0.35, colour: 0xFF30_4860 }, old: { size: 0.25, colour: 0x0030_4860 }, gravity: -9, drag: 0.4, bounce: 0 },
	# The cloud of a gun.
	{ ..Particles.style, young: { size: 1.2, colour: 0xC8F0_F2F4 }, old: { size: 6.5, colour: 0x00D8_DCE0 }, gravity: 0.15, drag: 1.8, bounce: 0 },
]

fired : Powder.Fx, Encoder, World.Shot, U32 -> (Powder.Fx, Encoder)
fired = |fx, list, shot, seed| {
	at = { x: shot.x, y: shot.y, z: shot.z }
	toward = { x: shot.dx, y: 0.06, z: shot.dz }
	(fx1, l1) = fx.emit(list, { at, toward, spread: 0.22, speed: { min: 1.5, max: 7 }, life: { min: 2.2, max: 6 }, style: 0, count: 4, seed })
	fx1.emit(l1, { at, toward, spread: 0.1, speed: { min: 3, max: 8 }, life: { min: 0.05, max: 0.12 }, style: 1, count: 2, seed: seed.plus_wrap(7919) })
}

burned : Powder.Fx, Encoder, Powder.Fire, U32 -> (Powder.Fx, Encoder)
burned = |fx, list, fire, seed| {
	at = { x: fire.x, y: fire.y, z: fire.z }
	toward = { x: 0.25, y: 1, z: 0.1 }
	(fx1, l1) = fx.emit(list, { at, toward, spread: 0.2 + 0.1 * fire.wide, speed: { min: 0.8, max: 2 }, life: { min: 3, max: 6 }, style: 2, count: 2, seed })
	if (fire.flames) fx1.emit(l1, { at, toward: { x: 0, y: 1, z: 0 }, spread: 0.5, speed: { min: 1, max: 3 }, life: { min: 0.4, max: 0.9 }, style: 3, count: 5, seed: seed.plus_wrap(7919) }) else (fx1, l1)
}

burst : Powder.Fx, Encoder, Powder.Burst, U32 -> (Powder.Fx, Encoder)
burst = |fx, list, b, seed| {
	at = { x: b.x, y: b.y + 0.2, z: b.z }
	sky = { x: 0.2 * b.dx, y: 1, z: 0.2 * b.dz }
	puff = |(f, l), style, toward, spread, speed, life, count, salt| f.emit(l, { at, toward, spread, speed, life, style, count, seed: seed.plus_wrap(salt) })
	match b.what {
		Muzzle => {
			toward = { x: b.dx, y: 0.08, z: b.dz }
			(fx, list)
				|> puff(5, toward, 0.3, { min: 2, max: 12 }, { min: 2.5, max: 7 }, 16, 0)
				|> puff(1, toward, 0.12, { min: 6, max: 16 }, { min: 0.06, max: 0.16 }, 8, 7919)
		}
		Blast =>
			(fx, list)
				|> puff(4, sky, 0.8, { min: 4, max: 11 }, { min: 0.8, max: 1.9 }, 24, 0)
				|> puff(2, sky, 0.7, { min: 1, max: 4 }, { min: 1.5, max: 4 }, 10, 7919)
				|> puff(3, sky, 0.9, { min: 2, max: 7 }, { min: 0.1, max: 0.3 }, 10, 104729)
		Dust => (fx, list) |> puff(4, sky, 0.5, { min: 2, max: 6 }, { min: 0.5, max: 1.2 }, 8, 0)
	}
}
