import phys.Hash
import scene.Ref
import scene.Table
import Nation
import Rule

## The numbers of one side, which a step reads. They are made from the tables when a match begins:
## one row for each row of the rules, in the same order, with what the nation changes. A lesson
## writes into the rows that it changes. So a step reads `stats.row(kind)` and looks into no table.
Stats :: {
	rows : List(Stats.Row),
	# The name of each row, to carry a match over changed rules.
	names : List(Str),
	# Percent on what peasants bring, in the order of `Rule.Resource`.
	yields : List(U32),
	gains : List(List(Rule.Gain)),
	era : U32,
	nation : Str,
}.{
	encoder_for : _
	parser_for : _


	## The steps of a second.
	rate : F32
	rate = 20

	## In `owner` and `needs`: no row.
	none : U64
	none = 0xFFFF_FFFF

	Price : { food : U32, wood : U32, stone : U32, gold : U32, iron : U32, coal : U32 }

	## Times are in steps. `owner`: the building or unit that the row belongs to. `open`: the nation
	## has it. `count`: the buildings of this row that stand, or 1 for a learned lesson. `gathers`
	## has bit 1 << n for resource number n.
	Row : {
		what : [IsUnit, IsHouse, IsLesson],
		owner : U64,
		needs : U64,
		open : Bool,
		count : U32,
		ticks : U32,
		cost : Stats.Price,
		hp : U32,
		speed : F32,
		sight : U32,
		moves : Rule.Moves,
		melee : U32,
		shield : U32,
		harm : U32,
		near : F32,
		far : F32,
		reload : U32,
		shot_iron : U32,
		shot_coal : U32,
		through : U32,
		area : F32,
		eats : U32,
		pay : U32,
		capture : Bool,
		side : U32,
		room : U32,
		gathers : U32,
		trades : Bool,
		floats : Bool,
	}

	## The numbers of a side of the nation `nation`.
	new : Table.Built(Rule.Kind), Table.Built(Nation.Row), Ref -> Try(Stats, Str)
	new = |rules, nations, nation| {
		root = match nations.find(nation) {
			Ok(n) => n
			Err(Unknown) => return Err("there is no nation `${nation.text()}`")
		}
		list = rules.rows()
		var $rows = List.with_capacity(list.len())
		var $gains = List.with_capacity(list.len())
		for item in list {
			$rows = $rows.append(row_of(rules, item))
			$gains = $gains.append(
				match item.value {
					Lesson(l) => l.gives
					_ => []
				},
			)
		}
		for change in nations.rows() {
			if change.owner == Row(root) {
				$rows = changed(rules, $rows, change.value)
			}
		}
		Ok({ rows: $rows, names: list.map(|x| x.name), yields: List.repeat(0, 6), gains: $gains, era: 1, nation: nation.text() })
	}

	len : Stats -> U64
	len = |stats| stats.rows.len()

	row : Stats, U64 -> Try(Stats.Row, [NoRow])
	row = |stats, at| stats.rows.get(at).map_err(|_| NoRow)

	## The number of the row with this name, such as for an order of the computer.
	number : Stats, Ref -> Try(U64, [Unknown])
	number = |stats, ref| {
		name = ref.text()
		stats.names.find_first_index(|n| n == name).map_err(|_| Unknown)
	}

	era : Stats -> U32
	era = |stats| stats.era

	## Percent more of a resource that peasants bring.
	yield : Stats, Rule.Resource -> U32
	yield = |stats, resource| stats.yields.get(resource_number(resource)) ?? 0

	## Whether the side can now train, build or learn this row: its nation has it, the row that it
	## `needs` is there, the building that trains or teaches it stands, and a lesson is not learned.
	can : Stats, U64 -> Bool
	can = |stats, at| match stats.rows.get(at) {
		Ok(r) => r.open and stats.has(r.needs) and (r.what == IsHouse or stats.has(stats.house_of(r.owner))) and (r.what != IsLesson or r.count == 0)
		Err(_) => False
	}

	## A building stands, or a lesson is learned.
	finish : Stats, U64 -> Stats
	finish = |stats, at| match stats.rows.get(at) {
		Ok(r) if r.what == IsHouse or (r.what == IsLesson and r.count == 0) => {
			counted = { ..stats, rows: stats.rows.set(at, { ..r, count: r.count + 1 }) ?? [] }
			(counted.gains.get(at) ?? []).fold(counted, learned)
		}
		_ => stats
	}

	## A building falls.
	lose : Stats, U64 -> Stats
	lose = |stats, at| match stats.rows.get(at) {
		Ok(r) if r.what == IsHouse and r.count > 0 => { ..stats, rows: stats.rows.set(at, { ..r, count: r.count - 1 }) ?? [] }
		_ => stats
	}

	## The numbers from new tables with the buildings and lessons of `stats`, for rules that change
	## while a match runs. A row that the new rules do not have is dropped.
	again : Stats, Table.Built(Rule.Kind), Table.Built(Nation.Row) -> Try(Stats, Str)
	again = |stats, rules, nations| {
		var $next = Stats.new(rules, nations, Ref.of(stats.nation))?
		var $i = 0
		for r in stats.rows {
			match $next.number(Ref.of(stats.names.get($i) ?? "?")) {
				Ok(n) => {
					var $k = 0.U32
					while $k < r.count {
						$next = $next.finish(n)
						$k = $k + 1
					}
				}
				Err(Unknown) => {}
			}
			$i = $i + 1
		}
		Ok($next)
	}

	## A hash of all numbers. Two machines with equal rules, nations and lessons have equal hashes,
	## so they can compare them before a match.
	hash : Stats -> U64
	hash = |stats| {
		start = stats.yields.fold(Hash.word(Hash.start, stats.era), Hash.word)
		stats.rows.fold(start, hash_row)
	}

	has : Stats, U64 -> Bool
	has = |stats, at| at == Stats.none or (stats.rows.get(at).map_ok(|r| r.count > 0) ?? False)

	# A lesson of a unit is taught by the building of the unit.
	house_of : Stats, U64 -> U64
	house_of = |stats, owner| match stats.rows.get(owner) {
		Ok(r) if r.what == IsUnit => r.owner
		_ => owner
	}
}

ticks_of : F32 -> U32
ticks_of = |seconds| (seconds * Stats.rate + 0.5).floor_to_u32_try() ?? 0xFFFF_FFFF

price : Rule.Cost -> Stats.Price
price = |c| { food: c.?food ?? 0, wood: c.?wood ?? 0, stone: c.?stone ?? 0, gold: c.?gold ?? 0, iron: c.?iron ?? 0, coal: c.?coal ?? 0 }

resource_number : Rule.Resource -> U64
resource_number = |resource|
	match resource {
		Food => 0
		Wood => 1
		Stone => 2
		Gold => 3
		Iron => 4
		Coal => 5
	}

empty : Stats.Row
empty = {
	what: IsUnit,
	owner: Stats.none,
	needs: Stats.none,
	open: True,
	count: 0,
	ticks: 0,
	cost: { food: 0, wood: 0, stone: 0, gold: 0, iron: 0, coal: 0 },
	hp: 0,
	speed: 0,
	sight: 0,
	moves: Foot,
	melee: 0,
	shield: 0,
	harm: 0,
	near: 0,
	far: 0,
	reload: 0,
	shot_iron: 0,
	shot_coal: 0,
	through: 0,
	area: 0,
	eats: 0,
	pay: 0,
	capture: False,
	side: 0,
	room: 0,
	gathers: 0,
	trades: False,
	floats: False,
}

row_of : Table.Built(Rule.Kind), Table.Flat(Rule.Kind) -> Stats.Row
row_of = |rules, item| {
	base = {
		..empty,
		owner: match item.owner {
			Table => Stats.none
			Row(n) => n
		},
		needs: match Rule.needs(item.value).first() {
			Ok(ref) => rules.find(ref) ?? Stats.none
			Err(_) => Stats.none
		},
	}
	match item.value {
		Unit(u) =>
			with_shot(
				{
					..base,
					what: IsUnit,
					ticks: ticks_of(u.seconds),
					cost: price(u.cost),
					hp: u.hp,
					speed: u.speed,
					sight: u.sight,
					moves: u.?moves ?? Foot,
					melee: u.?melee ?? 0,
					eats: u.?eats ?? 0,
					pay: u.?gold ?? 0,
					capture: u.?capture ?? False,
				},
				match u.?shot {
					Ok(s) => Some(s)
					Err(MissingField) => NoShot
				},
			)
		House(h) =>
			with_shot(
				{
					..base,
					what: IsHouse,
					ticks: ticks_of(h.seconds),
					cost: price(h.cost),
					hp: h.hp,
					side: h.side,
					room: h.?room ?? 0,
					gathers: (h.?gathers ?? []).fold(0, |mask, r| mask.bitwise_or(1.U32.shl_wrap(resource_number(r).to_u8_wrap()))),
					trades: h.?trades ?? False,
					floats: h.?floats ?? False,
				},
				match h.?shot {
					Ok(s) => Some(s)
					Err(MissingField) => NoShot
				},
			)
		Lesson(l) => { ..base, what: IsLesson, ticks: ticks_of(l.seconds), cost: price(l.cost) }
	}
}

with_shot : Stats.Row, [Some(Rule.Shot), NoShot] -> Stats.Row
with_shot = |r, shot|
	match shot {
		Some(s) => {
			..r,
			harm: s.harm,
			near: s.near,
			far: s.far,
			reload: ticks_of(s.reload),
			shot_iron: s.?iron ?? 0,
			shot_coal: s.?coal ?? 0,
			through: s.?through ?? 0,
			area: s.?area ?? 0,
		}
		NoShot => r
	}

less : U32, U32 -> U32
less = |n, percent| (n.to_u64() * (100 - percent).to_u64() // 100).to_u32_wrap()

more : U32, U32 -> U32
more = |n, percent| (n.to_u64() * (100 + percent).to_u64() // 100).to_u32_wrap()

# Change the row with the name `ref`. A nation that names a row which the rules lost after a reload
# changes nothing.
update : Table.Built(Rule.Kind), List(Stats.Row), Ref, (Stats.Row -> Stats.Row) -> List(Stats.Row)
update = |rules, rows, ref, f|
	match rules.find(ref) {
		Ok(n) =>
			match rows.get(n) {
				Ok(r) => rows.set(n, f(r)) ?? []
				Err(_) => rows
			}
		Err(Unknown) => rows
	}

changed : Table.Built(Rule.Kind), List(Stats.Row), Nation.Row -> List(Stats.Row)
changed = |rules, rows, change|
	match change {
		Nation(_) => rows
		Without(ref) => update(rules, rows, ref, |r| { ..r, open: False })
		Cheaper(ref, p) =>
			update(rules, rows, ref, |r| { ..r, cost: { food: less(r.cost.food, p), wood: less(r.cost.wood, p), stone: less(r.cost.stone, p), gold: less(r.cost.gold, p), iron: less(r.cost.iron, p), coal: less(r.cost.coal, p) } })
		Faster(ref, p) => update(rules, rows, ref, |r| { ..r, ticks: less(r.ticks, p) })
		Tougher(ref, p) => update(rules, rows, ref, |r| { ..r, hp: more(r.hp, p) })
	}

# The row numbers of gains are looked up by name, so that they fit rules that changed.
learned : Stats, Rule.Gain -> Stats
learned = |stats, gain| {
	# Not `on`: `boink check` takes such a call for a handler of the view.
	for_row = |ref, f| match stats.number(ref) {
		Ok(n) =>
			match stats.rows.get(n) {
				Ok(r) => { ..stats, rows: stats.rows.set(n, f(r)) ?? [] }
				Err(_) => stats
			}
		Err(Unknown) => stats
	}
	match gain {
		Era => { ..stats, era: stats.era + 1 }
		Harm(ref, points) => for_row(ref, |r| if (r.harm > 0) { ..r, harm: r.harm + points } else { ..r, melee: r.melee + points })
		Melee(ref, points) => for_row(ref, |r| { ..r, melee: r.melee + points })
		Shield(ref, points) => for_row(ref, |r| { ..r, shield: r.shield + points })
		Reload(ref, percent) => for_row(ref, |r| { ..r, reload: less(r.reload, percent) })
		Yield(resource, percent) => {
			at = resource_number(resource)
			{ ..stats, yields: stats.yields.set(at, (stats.yields.get(at) ?? 0) + percent) ?? [] }
		}
	}
}

hash_row : U64, Stats.Row -> U64
hash_row = |h, r| {
	flag = |b| if (b) 1.U32 else 0
	what = match r.what {
		IsUnit => 0
		IsHouse => 1
		IsLesson => 2
	}
	moves = match r.moves {
		Foot => 0
		Horse => 1
		Wheels => 2
		Ship => 3
	}
	words = [what, r.owner.to_u32_wrap(), r.needs.to_u32_wrap(), flag(r.open), r.count, r.ticks, r.cost.food, r.cost.wood, r.cost.stone, r.cost.gold, r.cost.iron, r.cost.coal, r.hp, r.sight, moves, r.melee, r.shield, r.harm, r.reload, r.shot_iron, r.shot_coal, r.through, r.eats, r.pay, flag(r.capture), r.side, r.room, r.gathers, flag(r.trades), flag(r.floats)]
	[r.speed, r.near, r.far, r.area].fold(words.fold(h, Hash.word), Hash.f32)
}
