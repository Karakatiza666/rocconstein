# The check of equal bits for the part of `troops` that is in a world: `Troop` and `Fallen`. 300 men
# walk, run, aim and fall, each at his own times. The hash of the times, the marks and the bodies of
# each second must be that of golden.txt on all targets.
#
#   SCENE=tests/troops/bits tests/determinism/run.sh x64 wasm32
app [main!] {
	troops: "../../../packages/troops/main.roc",
	rb: "../../../packages/core/main.roc",
	assets: "../../../packages/assets/main.roc",
	pf: platform "../../determinism/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.Out
import assets.Handle
import troops.Fallen
import troops.Troop

Man : { x : F32, z : F32, speed : F32, troop : Troop }

figure : Handle.Model
figure = { id: 3 }

walk : Handle.Clip
walk = { id: 1, seconds: 0.7, loops: Bool.True, pace: 1.3 }

run : Handle.Clip
run = { id: 2, seconds: 0.45, loops: Bool.True, pace: 3.7 }

aim : Handle.Clip
aim = { id: 3, seconds: 2.1, loops: Bool.True }

fall : Handle.Clip
fall = { id: 4, seconds: 1.1, loops: Bool.False }

dt : F32
dt = 0.05

man_of : U32, U64, F32 -> Man
man_of = |seed, i, now| {
	k = (seed.to_u64() + i * 37) % 101
	{ x: k.to_f32() * 0.37, z: (i % 13).to_f32() * 1.1, speed: 0.9 + k.to_f32() * 0.031, troop: Troop.start(figure, walk, now - k.to_f32() * 0.013) }
}

# What a man does depends on his number and the turn.
step : Man, U64, U64, F32 -> Man
step = |man, i, tick, now| {
	{ x, z, speed, troop } = man
	next = match (tick + i * 7) % 90 {
		0 => troop.play(aim, { now, fade: 0.3 })
		25 => troop.play_paced(walk, { speed, now, fade: 0.2 })
		50 => troop.play_paced(run, { speed: speed * 2.3, now, fade: 0.17 })
		70 => troop.play_paced(run, { speed: speed * 1.7, now, fade: 0 })
		_ => troop
	}
	{ x: x + speed * dt, z: z - speed * dt * 0.3, speed, troop: next }
}

mix : U64, F32 -> U64
mix = |h, v| h.bitwise_xor(v.to_bits().to_u64()).times_wrap(0x100_0000_01b3)

main! : U32 => {}
main! = |seed| {
	var $men = []
	var $i = 0.U64
	while $i < 300 {
		$men = $men.append(man_of(seed, $i, 0))
		$i = $i + 1
	}
	var $fallen = Fallen.new(128)
	var $hash = 0xcbf2_9ce4_8422_2325.U64
	var $tick = 1.U64
	while $tick <= 400 {
		now = $tick.to_f32() * dt
		var $n = 0.U64
		var $next = []
		for man in $men {
			moved = step(man, $n, $tick, now)
			parts = moved.troop.parts()
			$hash = mix(mix(mix($hash, moved.troop.time(now)), parts.was.time), parts.now.rate)
			$hash = if (moved.troop.passed(0.31, { now, dt })) mix($hash, 1) else $hash
			if ($tick * 3 + $n * 11) % 997 == 0 {
				$fallen = $fallen.add(moved.troop.play(fall, { now, fade: 0.1 }), { x: moved.x, y: 0.1, z: moved.z, qx: 0.1, qy: 0.7, qz: 0.05, qw: 0.705 })
				$next = $next.append(man_of(seed, $n + $tick, now))
			} else {
				$next = $next.append(moved)
			}
			$n = $n + 1
		}
		$men = $next
		$tick = $tick + 1
		if $tick % 50 == 0 {
			Out.emit!($hash)
			Out.emit!($fallen.count().to_u64())
			Out.emit!(hash_text(Json.to_str_try($fallen) ?? crash "the fallen cannot be saved"))
		}
	}
}

# A save has all bits of a body.
hash_text : Str -> U64
hash_text = |text| text.to_utf8().fold(0xcbf2_9ce4_8422_2325, |h, b| h.bitwise_xor(b.to_u64()).times_wrap(0x100_0000_01b3))
