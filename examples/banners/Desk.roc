import rb.Store
import Deed
import Rule
import Stats
import Tables
import Town
import Work

## The panel of a player as plain values: his goods, what he selected, and a card for all that it can
## do. Each page draws it with its own elements. A page asks for something with a text, `Card.ask`,
## which `Desk.press` reads, because `Frame.tell!` takes a text.
Desk :: [].{

	Good : { name : Str, have : U32 }

	## `price` is all that it costs, and `why` says what is missing.
	Card : { ask : Str, name : Str, price : Str, state : [Can, Short, Locked, Known], why : Str, sort : [Building, Unit, Lesson, Command] }

	Board : {
		goods : List(Desk.Good),
		people : U32,
		room : U32,
		idle : U32,
		# What goes wrong in the town, in words.
		trouble : Str,
		title : Str,
		detail : Str,
		# Percent of its health, and of what it makes now.
		health : U32,
		work : Str,
		part : U32,
		cards : List(Desk.Card),
		# Gold for 100 of each good, at a market that is selected.
		market : List(Desk.Good),
	}

	## What the panel says of a selection that is not of the town.
	Told : { title : Str, detail : Str, health : U32, work : Str, part : U32, cards : List(Desk.Card) }

	Pick : [Nothing, House(Store.Id), People(List(Store.Id)), Squads(Str), Battery(Desk.Told)]

	Press : [Build(U32), Train(U32, U32), Learn(U32), Trade({ sell : U32, buy : U32, amount : U32 }), Army([Line, Column, Hollow, Stop, Hold]), Battery([Aim, Free, Hold]), Halt, Raze, Idle, Leave]

	empty : Desk.Board
	empty = { goods: [], people: 0, room: 0, idle: 0, trouble: "", title: "", detail: "", health: 0, work: "", part: 0, cards: [], market: [] }

	goods : List(Str)
	goods = ["Food", "Wood", "Stone", "Gold", "Iron", "Coal"]

	## `hint`: a line for the player that is above all others, such as why a building cannot stand here.
	board : Town.State, U32, Desk.Pick, Str -> Desk.Board
	board = |town, side, pick, hint|
		match town.sides.get(side.to_u64()) {
			Err(_) => Desk.empty
			Ok(mine) => {
				base = {
					..Desk.empty,
					goods: Desk.goods.map_with_index(|name, i| { name, have: Town.owned(town, side, i.to_u32_wrap()) }),
					people: mine.people,
					room: mine.room,
					idle: town.peasants.fold(0, |n, _, p| if (p.side == side and p.task == Idle) n + 1 else n),
					trouble: if (hint != "") hint else if (mine.hungry) "Your people are hungry" else if (mine.unpaid) "Your soldiers have no pay" else if (mine.people >= mine.room) "No room for more people: build a home" else "",
				}
				match pick {
					Nothing => base
					Squads(said) => { ..base, title: "Army", detail: said, cards: commands }
					Battery({ title, detail, health, work, part, cards }) => { ..base, title, detail, health, work, part, cards }
					People(ids) => with_people(base, town, side, mine.stats, ids)
					House(id) =>
						match town.houses.get(id) {
							Ok(h) => with_house(base, town, side, mine.stats, h)
							Err(_) => base
						}
				}
			}
		}

	## Read what a page asks for. Any other text is an error.
	press : Str -> Try(Desk.Press, [NoPress])
	press = |said| {
		number = |word| U32.from_str(word).map_err(|_| NoPress)
		match said.split_on(" ") {
			["build", kind] => Ok(Build(number(kind)?))
			["train", unit, count] => Ok(Train(number(unit)?, number(count)?))
			["learn", lesson] => Ok(Learn(number(lesson)?))
			["trade", sell, buy, amount] => Ok(Trade({ sell: number(sell)?, buy: number(buy)?, amount: number(amount)? }))
			["army", "line"] => Ok(Army(Line))
			["army", "column"] => Ok(Army(Column))
			["army", "square"] => Ok(Army(Hollow))
			["army", "stop"] => Ok(Army(Stop))
			["army", "hold"] => Ok(Army(Hold))
			["guns", "aim"] => Ok(Battery(Aim))
			["guns", "free"] => Ok(Battery(Free))
			["guns", "hold"] => Ok(Battery(Hold))
			["halt"] => Ok(Halt)
			["raze"] => Ok(Raze)
			["idle"] => Ok(Idle)
			["leave"] => Ok(Leave)
			_ => Err(NoPress)
		}
	}

	## The class of a card in a style sheet.
	state_class : Desk.Card -> Str
	state_class = |c|
		match c.state {
			Can => "can"
			Short => "short"
			Locked => "locked"
			Known => "known"
		}

	## Whether the player cannot press the card. A unit can wait in the queue until its price is there.
	is_off : Desk.Card -> Bool
	is_off = |c| c.state == Locked or (c.sort != Unit and c.state != Can)

	## The number of a good, for `trade`.
	goods_at : Str -> U64
	goods_at = |name| Desk.goods.find_first_index(|g| g == name) ?? 0

	## The name of a row of the rules for a person.
	named : U64 -> Str
	named = |row| {
		bytes = (Tables.rules.get(row).map_ok(|r| r.name) ?? "").to_utf8()
		Str.from_utf8_lossy(bytes.map_with_index(|b, i| if (b == 95) 32 else if (i == 0 and b >= 97 and b <= 122) b - 32 else b))
	}
}

# What selected squads can do, with the key for it in place of a price.
commands : List(Desk.Card)
commands = [("line", "Line", "Key Z"), ("column", "Column", "Key C"), ("square", "Square", "Key V"), ("stop", "Stop", "Key X"), ("hold", "Hold", "Key H")]
	.map(|(ask, name, price)| { ask: "army ${ask}", name, price, state: Can, why: "", sort: Command })

raze : Desk.Card
raze = { ask: "raze", name: "Tear down", price: "Nothing comes back", state: Can, why: "", sort: Command }

with_people : Desk.Board, Town.State, U32, Stats, List(Store.Id) -> Desk.Board
with_people = |base, town, side, stats, ids| {
	sum = ids.fold(
		{ idle: 0.U32, food: 0.U32, wood: 0.U32, digs: 0.U32, builds: 0.U32, walks: 0.U32 },
		|n, id| match town.peasants.get(id) {
			Err(_) => n
			Ok(p) =>
				match p.task {
					Idle => { ..n, idle: n.idle + 1 }
					Farm(_) => { ..n, food: n.food + 1 }
					Chop(_) => { ..n, wood: n.wood + 1 }
					Dig(_) => { ..n, digs: n.digs + 1 }
					Raise(_) => { ..n, builds: n.builds + 1 }
					Walk => { ..n, walks: n.walks + 1 }
				}
		},
	)
	parts = [(sum.idle, "idle"), (sum.food, "in the fields"), (sum.wood, "at wood or stone"), (sum.digs, "in the mines"), (sum.builds, "building"), (sum.walks, "on the way")]
	detail = Str.join_with(parts.keep_if(|(n, _)| n > 0).map(|(n, what)| "${n.to_str()} ${what}"), ", ")
	count = ids.len()
	{ ..base, title: if (count == 1) "Peasant" else "${count.to_str()} peasants", detail, cards: cards_of(town, side, stats, "build", |r| r.what == IsHouse) }
}

with_house : Desk.Board, Town.State, U32, Stats, Town.House -> Desk.Board
with_house = |base, town, side, stats, h| {
	kind = h.kind.to_u64()
	whole = stats.row(kind).map_ok(|r| r.hp) ?? 1
	seen = { ..base, title: Desk.named(kind), health: percent(h.hp.max(0).to_u32_wrap(), whole) }
	if h.side != side {
		{ ..seen, detail: "Of the enemy" }
	} else if !h.done() {
		{ ..seen, work: "Being built", part: percent(h.built, h.need), cards: [raze] }
	} else {
		ticks = |row| stats.row(row).map_ok(|r| r.ticks) ?? 1
		(work, part) =
			if h.making != Stats.none {
				many = if (h.left > 9999) "without end" else "${h.left.to_str()} to come"
				("${Desk.named(h.making)}, ${many}", percent(h.paid, ticks(h.making)))
			} else if h.lesson != Stats.none {
				("Learns: ${Desk.named(h.lesson)}", percent(h.learned, ticks(h.lesson)))
			} else {
				("", 0)
			}
		units = cards_of(town, side, stats, "train", |r| r.what == IsUnit and r.owner == kind)
		# A lesson of a unit is taught where the unit is trained.
		lessons = cards_of(town, side, stats, "learn", |r| r.what == IsLesson and stats.house_of(r.owner) == kind)
		trades = stats.row(kind).map_ok(|r| r.trades) ?? False
		{ ..seen, detail: crew_text(town, side, h), work, part, cards: units.concat(lessons).append(raze), market: if (trades) town.prices.map_with_index(|p, i| { name: Desk.goods.get(i) ?? "", have: p }) else [] }
	}
}

crew_text : Town.State, U32, Town.House -> Str
crew_text = |town, side, h| {
	is_it = |id| town.houses.get(id).map_ok(|x| x.x == h.x and x.z == h.z) ?? False
	crew = town.peasants.fold(
		0.U32,
		|n, _, p| match p.task {
			Farm(id) if p.side == side and is_it(id) => n + 1
			Dig(id) if p.side == side and is_it(id) => n + 1
			_ => n
		},
	)
	if h.deposit != 0 {
		"${crew.to_str()} of ${Town.crew.to_str()} miners, ${low(h.deposit.to_u64())}"
	} else if crew > 0 {
		"${crew.to_str()} of ${Town.crew.to_str()} farmers"
	} else {
		""
	}
}

low : U64 -> Str
low = |good| (Desk.goods.get(good) ?? "").with_ascii_lowercased()

percent : U32, U32 -> U32
percent = |part, whole| (part.to_u64() * 100 // whole.max(1).to_u64()).min(100).to_u32_wrap()

cards_of : Town.State, U32, Stats, Str, (Stats.Row -> Bool) -> List(Desk.Card)
cards_of = |town, side, stats, verb, wanted| {
	var $cards = []
	var $row = 0.U64
	while $row < stats.len() {
		match stats.row($row) {
			Ok(r) if r.open and wanted(r) => {
				$cards = $cards.append(card(town, side, stats, verb, $row, r))
			}
			_ => {}
		}
		$row = $row + 1
	}
	$cards
}

card : Town.State, U32, Stats, Str, U64, Stats.Row -> Desk.Card
card = |town, side, stats, verb, row, r| {
	costs = [r.cost.food, r.cost.wood, r.cost.stone, r.cost.gold, r.cost.iron, r.cost.coal]
	missing = goods_text(
		costs.map_with_index(
			|n, i| {
				have = Town.owned(town, side, i.to_u32_wrap())
				if (n > have) n - have else 0
			},
		),
	)
	(state, why) =
		if r.what == IsLesson and r.count > 0 {
			(Known, "Known")
		} else if !stats.can(row) {
			(Locked, "Needs: ${Desk.named(r.needs)}")
		} else if missing != "" {
			(Short, "Missing: ${missing}")
		} else {
			(Can, "")
		}
	sort = match r.what {
		IsHouse => Building
		IsUnit => Unit
		IsLesson => Lesson
	}
	{ ask: "${verb} ${row.to_str()}", name: Desk.named(row), price: goods_text(costs), state, why, sort }
}

goods_text : List(U32) -> Str
goods_text = |numbers| Str.join_with(numbers.map_with_index(|n, i| (n, i)).keep_if(|(n, _)| n > 0).map(|(n, i)| "${n.to_str()} ${low(i)}"), ", ")
