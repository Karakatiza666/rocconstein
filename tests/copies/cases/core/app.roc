app [Model, main] {
	core: "../../../../packages/core/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import Field
import Forms

# The cases of `core`, in the order of bounds.txt. A turn is `frames` frames.
#
# | Case | Name | What a frame runs |
# | --- | --- | --- |
# | 0 to 3 | step1, step4, step5, step8 | the world of Field.roc with so many steps |
# | 4 | phases | one entry of a step (`Phases(1)`) |
# | 5 | keep | `Game.one` and `Rewind.keep` |
# | 6, 7 | back4, back8 | the same, then back 4 or 8 steps and all of them again |
# | 8 | handlers | the handler forms that an author writes |
# | 9 | calm | `each_out` with numbers only, and with nothing, next to the events |
# | 10 | captured | each phase constructor and hook with a closure that holds values |
# | 11 | built | the same, with the spec built in each turn: its 2 lists |
# | 12 | solid | stores in 3D |
# | 13 | near | `Near.fill`, `fill3` and `fold` |
# | 14 | storm | an event that answers itself for ever |
# | 15, 16 | worldfold, worldfold2 | a fold with the world as the start value: worldfold copies (the control of this check), worldfold2 does not with nightly-2026-12-28 |

Model : { field : Field.Model, forms : Forms.Model }

main : App(Model)
main = App.{ cases: 17, init, turn }

frames : U64
frames = 25

init : U64, U64 -> Model
init = |case, n| { field: Field.start(if (case < 8) n else 1), forms: Forms.start(if (case < 8) 1 else n) }

turn : Model, U64 -> Model
turn = |{ field, forms }, case|
	if case < 8 {
		{ field: field_turn(field, case, frames), forms }
	} else if case == 11 {
		{ field, forms: forms_turn(forms, Forms.built(forms.now.to_f32() / 1000000000, 7), frames) }
	} else {
		spec = match case {
			8 => Forms.handlers
			9 => Forms.calm
			10 => Forms.captured
			12 => Forms.solid
			13 => Forms.near
			14 => Forms.storm
			15 => Forms.world_fold
			_ => Forms.world_fold_other
		}
		# A step of the control copies the store once for each entity.
		{ field, forms: forms_turn(forms, spec, if (case >= 15) 1 else frames) }
	}

field_turn : Field.Model, U64, U64 -> Field.Model
field_turn = |m, case, left|
	if left == 0 {
		m
	} else {
		next = match case {
			0 => Field.clocked(m, 1)
			1 => Field.clocked(m, 4)
			2 => Field.clocked(m, 5)
			3 => Field.clocked(m, 8)
			4 => Field.phase(m)
			5 => Field.kept(m, 0)
			6 => Field.kept(m, 4)
			_ => Field.kept(m, 8)
		}
		field_turn(next, case, left - 1)
	}

forms_turn : Forms.Model, Forms.Spec, U64 -> Forms.Model
forms_turn = |m, spec, left| if (left == 0) m else forms_turn(Forms.frame(m, spec), spec, left - 1)
