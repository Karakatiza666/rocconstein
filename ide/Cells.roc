import core.Input
import dvui.Color
import world.Fields

## What the inspector and the table view ask about a value.
Cells :: [].{

	is_number : Fields.Field -> Bool
	is_number = |field|
		match field.value {
			Number(_) => True
			_ => False
		}

	is_code : Fields.Field -> Bool
	is_code = |field|
		match field.value {
			Code => True
			_ => False
		}

	is_color : Fields.Field -> Bool
	is_color = |field|
		match field.value {
			Color(_) => True
			_ => False
		}

	tags : Fields.Field -> List(Str)
	tags = |field|
		match field.value {
			Tag(all) => all
			_ => []
		}

	# The engine has red in the lowest byte. The screen shows the color without its transparency.
	rgba : Fields.Field -> Color
	rgba = |field| {
		part = |c, by| c.shr_zf_wrap(by).bitwise_and(255).to_u8_wrap()
		match field.value {
			Color(c) => Rgba(part(c, 0), part(c, 8), part(c, 16), 255)
			_ => Default
		}
	}

	x_of : Input.PointerEvent -> F64
	x_of = |e| e.x
}
