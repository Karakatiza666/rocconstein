import navgrid.Flows
import navgrid.Grid
import ranks.Ranks
import rb.Store
import troops.Troop
import Land

## The soldiers and the squads of a battle.
Things :: [].{

	## A gunner belongs to a gun and to no squad.
	Role : [Pike, Musket, Officer, Drummer, Gunner]

	## What a man does until the step `until`. `Ready` has no end.
	Duty : [Ready, Aiming, Firing, Loading, Striking]

	## `fx`, `fz`: the way he looks. `number`: his place in the squad (`Squad.shape`), or that of a
	## leader. `foe`: whom he fights, last seen at `foe_x`, `foe_z`.
	Man := {
		x : F32,
		y : F32,
		z : F32,
		fx : F32,
		fz : F32,
		side : U32,
		role : Things.Role,
		squad : Store.Id,
		number : U32,
		hp : I32,
		fled : Bool,
		duty : Things.Duty,
		until : U32,
		foe : Store.Id,
		foe_x : F32,
		foe_z : F32,
		troop : Troop,
	}.{
		encoder_for : _
		parser_for : _

		pose3 : Man -> Store.Pose3
		pose3 = |m| Things.stand_at(m.x, m.y, m.z, m.fx, m.fz)

		alive : Man -> Bool
		alive = |m| m.hp > 0 and !m.fled

		troop : Man -> Troop
		troop = |m| m.troop
	}

	Task : [Stand, March, Attack(Store.Id)]

	## The rows of `Shapes.rocl` that a player can order.
	Form : [Line, Column, Hollow]

	## A squad has a pose, and its men go to their places in `shape` around it. The other parts:
	##
	## - `number`: the row of the lists of the world that have one entry for each squad.
	## - `goal`, `front`: where it goes, and the way it looks when it is there.
	## - `men`, `whole`: the men now, and at the start.
	## - `morale`: 1 is calm. A squad breaks at `Squads.breaks` and runs.
	## - `foe`, `reach`: the squad of the nearest enemy, and how far that enemy is from the middle.
	## - `volley`, `rank`: the step of the last order to fire, and the rank that got it. `next` is
	##   the step of the next one.
	## - `lost`: the step of the last loss. `ragged`: the ranks have gaps.
	## - `met`: the step in which an enemy came close, for the computer.
	Squad := {
		number : U32,
		side : U32,
		role : Things.Role,
		x : F32,
		y : F32,
		z : F32,
		dx : F32,
		dz : F32,
		form : Things.Form,
		shape : Ranks.Shape,
		task : Things.Task,
		goal : Grid.Point,
		front : Grid.Point,
		route : Flows.Route,
		hold : Bool,
		moves : Bool,
		charges : Bool,
		men : U32,
		whole : U32,
		officer : Bool,
		drummer : Bool,
		morale : F32,
		broken : Bool,
		# How often it ran away.
		routs : U32,
		foe : Store.Id,
		reach : F32,
		volley : U32,
		rank : U32,
		next : U32,
		lost : U32,
		ragged : Bool,
		met : U32,
	}.{
		encoder_for : _
		parser_for : _

		pose3 : Squad -> Store.Pose3
		pose3 = |s| Things.stand_at(s.x, s.y, s.z, s.dx, s.dz)

		alive : Squad -> Bool
		alive = |s| s.men > 0

		pose : Squad -> Ranks.Pose
		pose = |s| { x: s.x, z: s.z, dx: s.dx, dz: s.dz }
	}

	## The numbers of the leaders, above every number of a shape.
	officer : U32
	officer = 1000

	drummer : U32
	drummer = 1001

	## The pose of a thing that stands at a point and looks along the unit vector (fx, fz).
	stand_at : F32, F32, F32, F32, F32 -> Store.Pose3
	stand_at = |x, y, z, fx, fz| {
		# Half of the angle from +z.
		qw = ((1 + fz).max(0) / 2).sqrt()
		if (qw < 0.001) { x, y, z, qx: 0, qy: 1, qz: 0, qw: 0 } else { x, y, z, qx: 0, qy: fx / (2 * qw), qz: 0, qw }
	}

	## The place of `number` in a squad. The officer walks behind the last rank and the drummer
	## beside him, so that they do not stand in the line of fire.
	place : Ranks.Shape, U32, Ranks.Pose -> Grid.Point
	place = |shape, number, pose|
		if number < Things.officer {
			Ranks.slot(shape, number, pose)
		} else {
			back = match shape {
				Block(b) => (b.ranks.to_f32() - 1) / 2 * b.rank + 2
				Square(_) => 0
			}
			right = if (number == Things.officer) -0.8 else 0.8
			{ x: pose.x - back * pose.dx - right * pose.dz, z: pose.z - back * pose.dz + right * pose.dx }
		}

	## The rank of a number, from the front. A leader has none.
	rank_of : Ranks.Shape, U32 -> U32
	rank_of = |shape, number|
		if number >= Things.officer {
			99
		} else {
			number // Things.files(shape)
		}

	## The numbers of one rank: a man with the number n has the man n + files behind him.
	files : Ranks.Shape -> U32
	files = |shape| match shape {
		Block(b) => b.files.max(1)
		Square(q) => (4 * q.files).max(1)
	}

	## Half of the width of the front in metres.
	half_width : Ranks.Shape -> F32
	half_width = |shape| match shape {
		Block(b) => b.files.to_f32() * b.file / 2
		Square(q) => q.files.to_f32() * q.file / 2 + q.ranks.to_f32() * q.rank
	}

	## Half of the way from its front to its rear in metres.
	half_depth : Ranks.Shape -> F32
	half_depth = |shape| match shape {
		Block(b) => b.ranks.to_f32() * b.rank / 2
		Square(_) => Things.half_width(shape)
	}

	## The colour of a side, 0xAABBGGRR.
	team : U32 -> U32
	team = |side|
		match side {
			0 => 0xFFC8_5028
			1 => 0xFF28_30C8
			2 => 0xFF30_A040
			_ => 0xFF20_C0E0
		}

	## The way from a start into the map, along x or z, toward the middle.
	facing : Grid.Point -> Grid.Point
	facing = |home| {
		(x, z) = (256 - home.x, 256 - home.z)
		if (z.abs() >= x.abs()) { x: 0, z: if (z > 0) 1 else -1 } else { x: if (x > 0) 1 else -1, z: 0 }
	}

	## An offset of `across` and `back` as a side at `home` sees it: `back` is away from the
	## middle, and a side in the south of the map has `across` along x.
	turned : Grid.Point, F32, F32 -> Grid.Point
	turned = |home, across, back| {
		f = Things.facing(home)
		{ x: 0 - f.z * across - f.x * back, z: f.x * across - f.z * back }
	}

	## The height of the land under a point.
	ground : Grid.Point -> F32
	ground = |p| Land.height(p.x, p.z)
}

# ---- Tests

# The quaternion turns +z to the way of the look.
expect {
	at = |fx, fz| Things.stand_at(0, 0, 0, fx, fz)
	east = at(1, 0)
	(east.qy - 0.70710677).abs() < 0.001 and (east.qw - 0.70710677).abs() < 0.001 and at(0, 1).qw == 1 and at(0, -1).qy == 1
}

expect {
	line = Block({ files: 24, ranks: 3, file: 0.9, rank: 1.2 })
	Things.rank_of(line, 47) == 1 and Things.rank_of(line, Things.officer) == 99 and Things.place(line, Things.officer, { x: 0, z: 0, dx: 0, dz: 1 }).z < -3
}
