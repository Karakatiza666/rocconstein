import draw.Pen
import math.Math
import rb.Store
import text.Book

## What the ground does under the pointer, for the author of a map: the speed there and the layer that gives it, the
## triangles or cells around it, and the way from a point to a point. It is drawn over the picture, for each camera.
##
## ```roc
## source : Survey.Source(W)
## source = {
##     layers: |w, at| w.ground.explain(w.ground.spot(Ground.nowhere, at), at, 0),
##     pace: |w, at| w.ground.pace(w.ground.spot(Ground.nowhere, at), at, 0),
##     name: |w, at, layer, kind| if (layer == "areas") name_of(w.map.at(at)) else kind.to_str(),
##     faces: |w| w.ground.triangles(0).map(|t| { points: [t.a, t.b, t.c], percent: t.percent }),
##     way: |w, from, to| Ways.path(w.ground, { from, goal: to, class: 0 }).map_ok(|p| p.points) ?? [],
## }
## ```
##
## `faces` and `way` run once for each call of `look`, so call `look` in a turn and `paint` in the picture. In a
## game with `boink dev`, put the calls behind `DevMode.only`: then a release build has no byte of them.
Survey := {
	at : [Nowhere, At(P)],
	ends : [NoEnds, From(P), Both(P, P)],
	are_faces_on : Bool,
	lines : List(Str),
	faces : List(Face),
	way : List(P),
}.{

	## A point of the map in metres.
	P : { x : F32, z : F32 }

	## A triangle or a cell with the percent of the full speed on it.
	Face : { points : List(P), percent : U32 }

	Layer : { layer : Str, kind : U32, percent : U32, only : Bool }

	Source(w) : {
		layers : w, P -> List(Layer),
		pace : w, P -> F32,
		name : w, P, Str, U32 -> Str,
		faces : w -> List(Face),
		way : w, P, P -> List(P),
	}

	new : {} -> Survey
	new = |{}| { at: Nowhere, ends: NoEnds, are_faces_on: False, lines: [], faces: [], way: [] }

	with_faces : Survey, Bool -> Survey
	with_faces = |s, are_faces_on| { ..s, are_faces_on }

	## A click: the start of a way, then its end. The next one starts another way.
	mark : Survey, P -> Survey
	mark = |s, p|
		match s.ends {
			From(a) => { ..s, ends: Both(a, p) }
			_ => { ..s, ends: From(p) }
		}

	## Asks the ground at the point under the pointer. `reach`: the faces with a corner at most so far from it.
	look : Survey, Source(w), w, [Nowhere, At(P)], F32 -> Survey
	look = |s, source, world, at, reach| {
		near = |p| match at {
			At(m) => (p.x - m.x).abs() <= reach and (p.z - m.z).abs() <= reach
			Nowhere => False
		}
		lines = match at {
			At(p) => words(source, world, p)
			Nowhere => []
		}
		faces = if (s.are_faces_on and at != Nowhere) (source.faces)(world).keep_if(|f| f.points.any(near)) else []
		way = match s.ends {
			Both(a, b) => (source.way)(world, a, b)
			_ => []
		}
		{ ..s, at, lines, faces, way }
	}

	## The sentences at the pointer, the speed first.
	said : Survey -> List(Str)
	said = |s| s.lines

	## Draws in the phase `Screen`. `pixel`: the CSS pixel of a point, or an error behind the camera.
	paint : Survey, Pen, Book.InkId, (P -> Try({ x : F32, y : F32 }, [Behind])) -> Pen
	paint = |s, pen, ink, pixel| {
		edge = |to, a, b, width, tint|
			match (pixel(a), pixel(b)) {
				(Ok(p), Ok(q)) => line(to, p, q, width, tint)
				_ => to
			}
		ring = |to, points, width, tint| points.fold_with_index(to, |p, a, i| edge(p, a, points.get((i + 1) % points.len()) ?? a, width, tint))
		on_faces = s.faces.fold(pen, |p, f| ring(p, f.points, 1, colour(f.percent)))
		with_way = s.way.fold_with_index(
			on_faces,
			|p, a, i| match s.way.get(i + 1) {
				Ok(b) => edge(p, a, b, 3, 0xFF_FFFFFF)
				Err(_) => p
			},
		)
		dots = match s.ends {
			NoEnds => []
			From(a) => [a]
			Both(a, b) => [a, b]
		}
		with_dots = dots.fold(
			with_way,
			|p, a| match pixel(a) {
				Ok(at) => p.disc({ image: Book.white, w: 10, h: 10, tint: 0xFF40_D6FF }, { x: at.x, y: at.y, angle: 0 })
				Err(Behind) => p
			},
		)
		match s.at {
			At(p) =>
				match pixel(p) {
					Ok(at) => s.lines.fold_with_index(with_dots, |to, text, i| to.dangerous_str(text, { ink, size: 13, unit: Px, colour: 0xFFFF_FFFF, align: Start }, { x: at.x + 16, y: at.y + 14 + i.to_f32() * 16, z: 0 }))
					Err(Behind) => with_dots
				}
			Nowhere => with_dots
		}
	}
}

words : Survey.Source(w), w, Survey.P -> List(Str)
words = |source, world, p| {
	layers = (source.layers)(world, p)
	percent = |part| ((part * 100 + 0.5).floor_to_u32_try() ?? 0).to_str()
	first = "${percent((source.pace)(world, p))} % of the full speed"
	# A row with `only` replaces the others. Else the lowest one slows most.
	least = layers.fold(100.U32, |low, l| low.min(l.percent))
	has_only = layers.any(|l| l.only)
	[first].concat(
		layers.map(
			|l| {
				gives = if (has_only) l.only else l.percent == least and least < 100
				"${l.layer}: ${(source.name)(world, p, l.layer, l.kind)} ${l.percent.to_str()} %${if (gives) " gives the speed" else ""}"
			},
		),
	)
}

# Red where nobody goes, yellow where it is slow, green at full speed and blue above it.
colour : U32 -> U32
colour = |percent| if (percent == 0) 0xC030_30FF else if (percent < 100) 0xA030_C8FF else if (percent == 100) 0x7050_D050 else 0xA0FF_A040

line : Pen, { x : F32, y : F32 }, { x : F32, y : F32 }, F32, U32 -> Pen
line = |pen, a, b, width, tint| {
	(dx, dy) = (b.x - a.x, b.y - a.y)
	place : Store.Pose
	place = { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, angle: Math.atan2({ x: dx, y: dy }) }
	pen.sprite({ image: Book.white, w: Math.sqrt(dx * dx + dy * dy), h: width, tint }, place)
}

# ------------------------------------------------------------ tests

# Mud below x = 10 with snow on it, and a road from x = 20 on.
sample : Survey.Source(U32)
sample = {
	layers: |snow, at| [
		{ layer: "areas", kind: 0, percent: if (at.x < 10) 60 else 100, only: at.x >= 20 },
		{ layer: "snow", kind: snow, percent: 100 - snow, only: False },
	],
	pace: |snow, at| if (at.x >= 20) 1 else if (at.x < 10) 0.006 * (100 - snow).to_f32() else 1,
	name: |_, at, layer, kind| if (layer == "areas") (if (at.x < 10) "Mud" else "Road") else kind.to_str(),
	faces: |_| [{ points: [{ x: 0, z: 0 }, { x: 9, z: 0 }, { x: 0, z: 9 }], percent: 60 }, { points: [{ x: 50, z: 50 }, { x: 59, z: 50 }, { x: 50, z: 59 }], percent: 100 }],
	way: |_, a, b| [a, { x: a.x, z: b.z }, b],
}

expect Survey.new({}).look(sample, 10, At({ x: 5, z: 5 }), 20).said() == ["54 % of the full speed", "areas: Mud 60 % gives the speed", "snow: 10 90 %"]
expect Survey.new({}).look(sample, 10, At({ x: 25, z: 5 }), 20).said() == ["100 % of the full speed", "areas: Road 100 % gives the speed", "snow: 10 90 %"]
expect Survey.new({}).look(sample, 10, Nowhere, 20).said() == []

# Only the near faces, and only when they are on.
expect {
	count = |s, x| s.look(sample, 0, At({ x, z: x }), 10).faces.len()
	s = Survey.new({})
	(count(s, 5), count(s.with_faces(True), 5), count(s.with_faces(True), 30)) == (0, 1, 0)
}

# Two clicks make a way, and the third starts another one.
expect {
	(a, b) = ({ x: 1, z: 1 }, { x: 5, z: 9 })
	way = |s| s.look(sample, 0, Nowhere, 1).way.len()
	one = Survey.new({}).mark(a)
	(way(one), way(one.mark(b)), way(one.mark(b).mark(a))) == (0, 3, 0)
}
