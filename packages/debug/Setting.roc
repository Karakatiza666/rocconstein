## A number with a name and limits, such as a knob of the debug panel or a setting of a menu:
## `Setting.new("gravity", 0, 20)`.
Setting := { name : Str, lo : F32, hi : F32, step : F32 }.{

	## A step is a twentieth of the span.
	new : Str, F32, F32 -> Setting
	new = |name, lo, hi| { name, lo, hi, step: (hi - lo) / 20 }

	## The same setting with another step.
	by : Setting, F32 -> Setting
	by = |r, step| { ..r, step }

	clamp : Setting, F32 -> F32
	clamp = |r, v| if (v < r.lo) r.lo else if (v > r.hi) r.hi else v

	## `value` moved by `steps` steps, inside the limits.
	nudge : Setting, F32, I32 -> F32
	nudge = |r, value, steps| r.clamp(value + r.step * steps.to_f32())

	## Where `value` lies between the limits, from 0 to 1, for a slider.
	fraction : Setting, F32 -> F32
	fraction = |r, value| if (r.hi > r.lo) (r.clamp(value) - r.lo) / (r.hi - r.lo) else 0
}

expect Setting.new("g", 0, 20).nudge(19, 3) == 20
expect Setting.new("g", 0, 20).nudge(1, -3) == 0
expect Setting.new("g", 0, 20).nudge(10, 2) == 12
expect Setting.new("g", 0, 10).by(0.5).nudge(1, 3) == 2.5
expect Setting.new("g", 10, 20).fraction(15) == 0.5 and Setting.new("g", 3, 3).fraction(3) == 0
