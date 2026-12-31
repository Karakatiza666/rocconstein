app [main!] {
	input: "../../packages/input/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	scene: "../../packages/scene/main.roc",
}

import scene.Ref
import scene.Table
import Keys
import Maps
import Nations
import Plans
import Rules
import Shapes
import Stats

main! = |_| Ok({})

# 12 units, 13 buildings, 20 lessons, both nations, the shapes, two maps and three plans.
expect {
	count = |what| side("veldany").map_ok(|s| List.repeat({}, s.len()).map_with_index(|_, i| i).keep_if(|i| s.row(i).map_ok(|r| r.what == what) == Ok(True)).len())
	count(IsUnit) == Ok(12) and count(IsHouse) == Ok(13) and count(IsLesson) == Ok(20)
}

expect Shapes.built.rows().count_if(|r| r.owner == Table) == 3 and Maps.built.rows().count_if(|r| r.owner == Table) == 2 and Plans.built.rows().count_if(|r| r.owner == Table) == 3 and Keys.play.name == "play"

side : Str -> Try(Stats, Str)
side = |nation| Stats.new(Rules.built, Nations.built, Ref.of(nation))

row : Stats, Str -> Stats.Row
row = |stats, name| stats.number(Ref.of(name)).map_ok(|n| stats.row(n)) ?? Err(NoRow) ?? crash "no row ${name}"

number : Stats, Str -> U64
number = |stats, name| stats.number(Ref.of(name)) ?? crash "no row ${name}"

# A nation changes its own numbers.
expect {
	v = side("veldany") ?? crash "no side"
	k = side("karsk") ?? crash "no side"
	row(v, "musketeer").cost.food == 38 and row(k, "musketeer").cost.food == 45 and row(k, "pikeman").cost.food == 34
		and !row(v, "mercenary").open and !row(k, "dragoon").open and row(v, "cannon").hp == 312 and row(v, "new_era").ticks == 1920 and row(k, "new_era").ticks == 2400
}

expect side("nobody").is_err()

# A lesson needs its building, and changes the unit that it names. The second era opens dragoons.
expect {
	new = side("veldany") ?? crash "no side"
	pikes = number(new, "long_pikes")
	built = new.finish(number(new, "hall")).finish(number(new, "barracks"))
	learned = built.finish(pikes)
	!new.can(pikes) and built.can(pikes) and row(built, "pikeman").melee == 10 and row(learned, "pikeman").melee == 12 and !learned.can(pikes)
		and learned.finish(pikes).hash() == learned.hash() and learned.hash() != built.hash()
}

expect {
	new = side("veldany") ?? crash "no side"
	academy = new.finish(number(new, "barracks")).finish(number(new, "stable")).finish(number(new, "academy"))
	era = academy.finish(number(new, "new_era"))
	!academy.can(number(new, "dragoon")) and era.can(number(new, "dragoon")) and era.era() == 2 and academy.lose(number(new, "stable")).can(number(new, "rider")) == False
}

# A changed cost gives another hash, and the lessons of a match stay.
expect {
	dearer = Rules.built.resolve(
		|r, _|
			match r.value {
				Unit(u) => Unit({ ..u, hp: u.hp + 1 })
				other => other
			},
	)
	new = side("karsk") ?? crash "no side"
	learned = new.finish(number(new, "hall")).finish(number(new, "barracks")).finish(number(new, "long_pikes"))
	carried = learned.again(dearer, Nations.built) ?? crash "no numbers"
	row(carried, "pikeman").hp == 101 and row(carried, "pikeman").melee == 12 and row(carried, "barracks").count == 1 and carried.hash() != learned.hash()
}
