## What the keys, the mouse and a gamepad do. `Keys.rocl` binds them. The camera actions have
## axes, so their indexes are below 8.
Act := [Pan, Zoom, Turn, Select, Order, Add, Stop, Hold, Line, Column, Square, Group1, Group2, Group3, Group4, Keep, Menu].{
	index : Act -> U64
	index = |act| match act {
		Pan => 0
		Zoom => 1
		Turn => 2
		Select => 8
		Order => 9
		Add => 10
		Stop => 11
		Hold => 12
		Line => 13
		Column => 14
		Square => 15
		Group1 => 16
		Group2 => 17
		Group3 => 18
		Group4 => 19
		Keep => 20
		Menu => 21
	}
}
