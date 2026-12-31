import live.Live
import rb.Game
import input.Actions
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import save.Save
import scene.Ref
import scene.Table
import Act
import Aim
import Banners
import Battery
import Battle
import Cue
import Desk
import Foot
import Houses
import Nation
import Objects
import Order
import Rival
import Rule
import Sounds
import Tables
import Town
import View
import Village
import Voices
import War
import World

## The whole game: a war of two towns, with the view of `Banners` and the panel of `Desk`. The person has
## the first side.
Realm :: [].{

	W : War.W(Banners.Rest)

	K : Kit(Realm.W, Act, Battle.Ev, Cue)

	spec : War.Setup -> Kit.Spec(Realm.W, Act, Battle.Ev, Cue)
	spec = |setup| {
		canvas: "banners",
		picture: Banners.picture,
		keys: Banners.keys,
		game,
		start: |_| Realm.fresh(setup),
		told: Realm.told,
		view: Realm.view,
		show: Realm.show,
		models: Kit.draw_models,
		packs: Kit.packs([Foot.pack, Houses.pack, Sounds.pack]),
		library: Banners.library,
		sounds: |speakers, library, cues| speakers.take_with(library, cues, Voices.of),
		passes: |{ battle, rest: { war, own } }, pen, eye, cues| {
			(v, pen1) = own.view.smoke(pen, eye, cues)
			({ battle, rest: { war, own: { ..own, view: v } } }, pen1)
		},
		objects: Kit.objects({ of: |w| w.rest.own.view.gpu, put: |w, gpu| over_own(w, |own| { ..own, view: { ..own.view, gpu } }), make!: Objects.make! }),
		troops: Kit.troops({ figures: 10240, fallen: World.bodies }),
		stream: Banners.ground,
		no_gpu: Kit.run_without_gpu,
		live: Live.tables({
			tables: [
				Live.table("Rules.rows", |w| w.rest.own.rules, |w, rules| counted(w, rules, w.rest.own.nations)),
				Live.table("Nations.rows", |w| w.rest.own.nations, |w, nations| counted(w, w.rest.own.rules, nations)),
				Live.table("Shapes.rows", |w| w.rest.own.shapes, |w, shapes| Ok(over_own(w, |own| { ..own, shapes }))),
				Live.table("Maps.rows", |w| w.rest.own.maps, |w, maps| Ok(over_own(w, |own| { ..own, maps }))),
				Live.table("Plans.rows", |w| w.rest.own.plans, |w, plans| Ok(planned(w, w.rest.own.levels, plans))),
			],
			sections: |{}| [Save.part("tick", |w| w.battle.base.tick, |w, _| Ok(w))],
			rejoin: |{}| [],
		}),
	}

	fresh : War.Setup -> Realm.W
	fresh = |setup| War.start(setup, { ..Banners.resting(View.new(0, { at: War.starts.first() ?? { x: 256, z: 256 }, far: 60, sites: War.sites })), levels: setup.levels })

	## End this war and begin another one.
	begin : Realm.K, War.Setup -> Realm.K
	begin = |k, setup| Kit.mode(Kit.play(k, Realm.spec(setup), Realm.fresh(setup)), Run)

	## The war stands still under the menu.
	halt : Realm.K, Bool -> Realm.K
	halt = |k, stands| Kit.mode(k, if (stands) Paused else Run)

	## A text of the panel.
	told : Realm.K, Str -> Realm.K
	told = |k, said|
		match Desk.press(said) {
			Err(NoPress) => k
			Ok(asked) => {
				{ battle, rest: { war, own } } = k.game.user
				(mayor, orders) = match asked {
					Army(what) => (own.view.mayor, own.view.command(what))
					_ => own.view.mayor.press(war.town, own.view.side, asked)
				}
				user = { battle: ordered(battle, own.view.side, orders), rest: { war, own: { ..own, view: { ..own.view, mayor } } } }
				{ ..k, game: { ..k.game, user } }
			}
		}

	view : Realm.W, Actions(Act), Kit.Eye -> Realm.W
	view = |{ battle, rest: { war, own } }, acts, eye| {
		{ rules, nations, shapes, maps, plans, sides, view: v, trees, levels } = own
		(v1, said) = View.step(v, battle, Towns(war.town, war.guns), acts, eye)
		{ battle: ordered(battle, v1.side, said), rest: { war, own: { rules, nations, shapes, maps, plans, sides, view: v1, trees, levels } } }
	}

	show : Realm.W, Show -> Show
	show = |{ battle, rest: { war, own } }, s| {
		mayor = own.view.mayor
		Banners.scene(
			s,
			battle,
			own,
			|lit| {
				drawn = Village.draw(lit, mayor.village, war.town).models_with((war.guns, battle.base.tick), Battery.draw)
				match mayor.placing {
					Placing({ kind, x, z, fits, .. }) if x > 0 => Village.ghost(drawn, own.view.side, kind, x, z, fits == Ok({}))
					_ => drawn
				}
			},
		)
	}

	## What the panel shows.
	board : Realm.K -> Desk.Board
	board = |k| k.world().rest.own.view.mayor.board

	status : Realm.K -> Str
	status = |k| {
		w = Kit.world(k)
		Banners.status_of(k, w.battle.base.tick, w.rest.war.town.sides.map(|s| s.stats))
	}

	## How the war ended for the player, or an empty text.
	result : Realm.W -> Str
	result = |w| match War.winner(w) {
		Goes => ""
		Nobody => "Both towns have fallen"
		Won(side) => if (side == w.rest.own.view.side) "The land is yours" else "Your town has fallen"
	}
}

ordered : World.State, U32, List(Order) -> World.State
ordered = |battle, side, said| if (said.is_empty()) battle else { ..battle, talk: { ..battle.talk, orders: said.fold(battle.talk.orders, |all, order| all.append({ side, order })) } }

over_own : Realm.W, (Banners.Rest -> Banners.Rest) -> Realm.W
over_own = |{ battle, rest: { war, own } }, f| { battle, rest: { war, own: f(own) } }

# The numbers of both sides, made again from new tables, also for the men who fight now.
counted : Realm.W, Table.Built(Rule.Kind), Table.Built(Nation.Row) -> Try(Realm.W, Str)
counted = |w, rules, nations| {
	{ battle, rest: { war, own } } = w
	var $sides = List.with_capacity(war.town.sides.len())
	for side in war.town.sides {
		$sides = $sides.append({ ..side, stats: side.stats.again(rules, nations)? })
	}
	arms = World.arms_of_all($sides.map(|s| s.stats))
	Ok({ battle: { ..battle, base: { ..battle.base, arms } }, rest: { war: { ..war, town: { ..war.town, sides: $sides } }, own: { ..own, rules, nations } } })
}

# The computers go on with what they remember and follow the new plans.
planned : Realm.W, List([Person, Easy, Normal, Hard]), Table.Built(Aim) -> Realm.W
planned = |w, levels, plans| {
	{ battle, rest: { war, own } } = w
	minds = war.minds.map_with_index(
		|mind, i| {
			stats = (war.town.sides.get(i) ?? crash "a computer has no side").stats
			number = |name| stats.number(Ref.of(name)) ?? crash "the rules have no ${name}"
			level = match levels.get(i) ?? Person {
				Normal => "normal"
				Hard => "hard"
				_ => "easy"
			}
			{ ..mind, plan: Rival.plan(plans, level, number) }
		},
	)
	{ battle, rest: { war: { ..war, minds }, own: { ..own, plans } } }
}

game : Game.Spec(Realm.W, Actions(Act), Battle.Ev, Cue, RoccoFrame.Lent)
game = {
	step_ns: Battle.step_ns,
	max_steps: 4,
	events: 4,
	cues: { room: Battle.cue_room, window: 0 },
	stores: War.stores,
	phases: War.phases,
	huds: [Game.hud("steps", |w| w.battle.base.tick.to_u64()), Game.hud("ended", |w| if (War.winner(w) == Goes) 0 else 1)],
	merge: Actions.merge,
}
