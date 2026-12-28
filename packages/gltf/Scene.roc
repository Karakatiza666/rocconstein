import Glb
import Space exposing [Mat, Turn, Vec]
import Tree

## The nodes of the scene that a file shows.
Scene :: { nodes : List(Scene.Node), order : List(U64) }.{

	## `parent` is `Scene.none` for a root. `local` is relative to the parent, and `move`, `turn`
	## and `scale` are its parts, which an animation replaces.
	Node : { name : Str, parent : U64, local : Mat, move : Vec, turn : Turn, scale : Vec, mesh : Tree, skin : Tree, children : List(U64), extras : Tree }

	none : U64
	none = U64.highest

	## The scene, with its nodes in an order where a parent comes before its children. Each node
	## must be there once.
	read : Glb.Doc -> Try(Scene, [Refused(Str)])
	read = |doc| {
		trees = doc.json.get("nodes").items()
		if trees.len() > 65536 {
			return Err(Refused("the file has more than 65536 nodes"))
		}
		var $nodes = List.with_capacity(trees.len())
		for tree in trees {
			one = node_of(tree, $nodes.len())?
			$nodes = $nodes.append(one)
		}
		shown = doc.json.get("scene").whole() ?? 0
		scenes = doc.json.get("scenes").items()
		roots = if (scenes.is_empty()) roots_of($nodes) else wholes((scenes.get(shown) ?? Null).get("nodes"))
		walk($nodes, roots)
	}

	node : Scene, U64 -> Scene.Node
	node = |s, i| s.nodes.get(i) ?? no_node

	order : Scene -> List(U64)
	order = |s| s.order

	## The matrix of node `i` relative to its ancestor `above`, or to the scene for `none`.
	between : Scene, U64, U64 -> Mat
	between = |s, above, i| {
		var $m = Space.identity
		var $at = i
		while $at != above and $at != Scene.none {
			n = s.node($at)
			$m = Space.times(n.local, $m)
			$at = n.parent
		}
		$m
	}

	## The nearest of node `i` and its ancestors with a true value in `marks`, or `none`.
	nearest : Scene, List(Bool), U64 -> U64
	nearest = |s, marks, i| {
		var $at = i
		while $at != Scene.none and !(marks.get($at) ?? Bool.False) {
			$at = s.node($at).parent
		}
		$at
	}

	## Marks for `nearest` with only node `i`.
	nodes_marked : Scene, U64 -> List(Bool)
	nodes_marked = |s, i| s.nodes.map_with_index(|_, k| k == i)

	## The first node of the scene with this name.
	named : Scene, Str -> Try(U64, [NotFound])
	named = |s, name| s.order.find_first(|i| s.node(i).name == name)
}

# The largest depth of a tree of nodes. The work for a node grows with its depth.
max_levels : U64
max_levels = 512

no_node : Scene.Node
no_node = { name: "", parent: U64.highest, local: Space.identity, move: { x: 0, y: 0, z: 0 }, turn: { x: 0, y: 0, z: 0, w: 1 }, scale: { x: 1, y: 1, z: 1 }, mesh: Null, skin: Null, children: [], extras: Null }

wholes : Tree -> List(U64)
wholes = |tree| tree.items().map(|t| t.whole() ?? Scene.none)

node_of : Tree, U64 -> Try(Scene.Node, [Refused(Str)])
node_of = |tree, i| {
	name = tree.get("name").text() ?? "node ${i.to_str()}"
	wrong = |field| Refused("the ${field} of the node `${name}` is not a list of numbers")
	base = { ..no_node, name, mesh: tree.get("mesh"), skin: tree.get("skin"), children: wholes(tree.get("children")), extras: tree.get("extras") }
	if tree.get("matrix").is_null() {
		t = numbers(tree.get("translation"), [0, 0, 0]) ? |_| wrong("translation")
		r = numbers(tree.get("rotation"), [0, 0, 0, 1]) ? |_| wrong("rotation")
		s = numbers(tree.get("scale"), [1, 1, 1]) ? |_| wrong("scale")
		g = |list, k| list.get(k) ?? 0
		move = { x: g(t, 0), y: g(t, 1), z: g(t, 2) }
		turn = Space.unit({ x: g(r, 0), y: g(r, 1), z: g(r, 2), w: g(r, 3) })
		scale = { x: g(s, 0), y: g(s, 1), z: g(s, 2) }
		Ok({ ..base, local: Space.of_parts(move, turn, scale), move, turn, scale })
	} else {
		m = numbers(tree.get("matrix"), List.repeat(0, 16)) ? |_| wrong("matrix")
		local = Space.of_columns(|k| m.get(k) ?? 0)
		# An animated node has parts and no matrix, so these parts only matter for a file that
		# breaks this rule.
		p = Space.to_place(local) ?? Space.here
		Ok({ ..base, local, move: { x: p.x, y: p.y, z: p.z }, turn: { x: p.qx, y: p.qy, z: p.qz, w: p.qw }, scale: { x: p.s, y: p.s, z: p.s } })
	}
}

numbers : Tree, List(F64) -> Try(List(F64), [Wrong])
numbers = |tree, other|
	if tree.is_null() {
		Ok(other)
	} else {
		list = tree.items().keep_oks(|t| t.number())
		if (list.len() == other.len() and list.all(|n| n.abs() < 1000000000)) Ok(list) else Err(Wrong)
	}

roots_of : List(Scene.Node) -> List(U64)
roots_of = |nodes| {
	marks = nodes.fold(List.repeat(Bool.True, nodes.len()), |list, n| n.children.fold(list, |l, c| if (c < l.len()) l.set(c, Bool.False) ?? [] else l))
	marks.map_with_index(|is_root, i| if (is_root) i else Scene.none).keep_if(|i| i != Scene.none)
}

# Depth first. A node that comes twice has two parents or is its own ancestor.
walk : List(Scene.Node), List(U64) -> Try(Scene, [Refused(Str)])
walk = |before, roots| {
	var $nodes = before
	var $order = List.with_capacity(before.len())
	var $levels = List.repeat(0.U64, before.len())
	var $stack = roots.rev().map(|i| (i, Scene.none))
	while !$stack.is_empty() {
		(i, parent) = $stack.last() ?? (Scene.none, Scene.none)
		$stack = $stack.drop_last(1)
		n = $nodes.get(i) ? |_| Refused("the scene names a node that does not exist")
		if ($levels.get(i) ?? 0) != 0 {
			return Err(Refused("the node `${n.name}` is in the scene twice"))
		}
		level = 1 + (if (parent == Scene.none) 0 else $levels.get(parent) ?? 0)
		if level > max_levels {
			return Err(Refused("the scene has more than 512 nodes inside each other"))
		}
		$levels = $levels.set(i, level) ?? []
		$nodes = $nodes.set(i, { ..n, parent }) ?? []
		$order = $order.append(i)
		if $stack.len() + n.children.len() > 65536 {
			return Err(Refused("a node is in the scene twice"))
		}
		$stack = n.children.fold_rev($stack, |c, s| s.append((c, i)))
	}
	Ok({ nodes: $nodes, order: $order })
}
