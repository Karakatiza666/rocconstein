import assets.Library
import assets.Pack
import core.Asset
import core.Io
import core.Lens
import draw.Models
import pf.File
import preview.Names
import rocco.RoccoAssets
import rocco.RoccoGpu
import Scene
import State

## Loads the packs of the game into the library of the scene, for the world panel and the preview.
## `boink check` makes them, so the panels show what the game gets.
Packs :: [].{

	## Reads the index again and loads the packs that are new. Call it for a new folder and after each
	## `boink check`. It waits for the GPU objects of the scene.
	load! : Io(State.Model) => Try({}, [Canceled])
	load! = |io| {
		root = io.read!(|m| m.root)
		if root == "" {
			return Ok({})
		}
		_ = io.when!(
			|m|
				match m.world.scene.gpu {
					Loading => Err(Waits)
					_ => Ok({})
				},
		)?
		names = names!(io, "${root}/${folder}")?
		match File.read!(io, "${root}/${folder}/assets/${Pack.index_path}") {
			Err(Canceled) => Err(Canceled)
			# No check ran yet, or a damaged file stopped it. The packs of before stay.
			Err(_) => Ok({})
			Ok(bytes) => {
				taken = adopt(io.read!(|m| m.world.scene), bytes)
				trouble = match taken {
					Ok(_) => ""
					Err(why) => "The packs of the game are not readable: ${why}."
				}
				io.write!(
					|m| {
						library = adopt(m.world.scene, bytes) ?? m.world.scene.library
						{ ..m, packs: { names, trouble, branches: [] }, world: { ..m.world, scene: { ..m.world.scene, library } } }
					},
				)
				look_again!(io)
				match io.read!(|m| m.world.scene.gpu) {
					On(on) if trouble == "" => jobs!(io, root, on)
					_ => Ok({})
				}
			}
		}
	}
}

# Where `boink` puts what it makes of `app.roc`.
folder : Str
folder = ".boink/app"

names! : Io(State.Model), Str => Try(List(Names.Name), [Canceled])
names! = |io, dir| {
	entries = match File.list!(io, dir) {
		Ok(list) => list
		Err(Canceled) => return Err(Canceled)
		Err(_) => []
	}
	var $names = []
	for e in entries {
		if e.name.ends_with(".roc") {
			match File.read_text!(io, "${dir}/${e.name}") {
				Ok(text) => {
					$names = $names.concat(Names.read(text).map_ok(|p| p.names) ?? [])
				}
				Err(Canceled) => return Err(Canceled)
				Err(_) => {}
			}
		}
	}
	Ok($names)
}

# The library with the packs of the index, all wanted.
adopt : Scene, List(U8) -> Try(Library, Str)
adopt = |scene, bytes| {
	count = Pack.read_index(bytes).map_ok(|i| i.packs.len()) ? |BadIndex(why)| why
	library = match scene.library.indexed(bytes) {
		Ok(next) => next
		# The game has fewer packs than before.
		Err(Stale(_)) => scene.emptied().indexed(bytes) ? why_of
		Err(e) => return Err(why_of(e))
	}
	Ok(List.repeat({}, count).map_with_index(|_, i| i.to_u32_wrap() + 1).fold(library, |l, id| l.want({ owner: 1, pack: { id, ids: 0 }, priority: 1 })))
}

why_of : [Stale(Str), BadIndex(Str)] -> Str
why_of = |e|
	match e {
		Stale(why) => why
		BadIndex(why) => why
	}

# The world panel chooses its looks again.
look_again! : Io(State.Model) => {}
look_again! = |io| io.write!(|m| { ..m, world: { ..m.world, panel: m.world.panel.loaded(m.session, m.world.scene.known()) } })

on_scene : State.Model, (Scene -> Scene) -> State.Model
on_scene = |m, change| { ..m, world: { ..m.world, scene: change(m.world.scene) } }

branches : Lens(State.Model, List(RoccoAssets.Branch))
branches = Lens.new(|m| m.packs.branches, |m, f| { ..m, packs: { ..m.packs, branches: f(m.packs.branches) } })

# One job after the other: first the packs, then their large levels.
jobs! : Io(State.Model), Str, Scene.On => Try({}, [Canceled])
jobs! = |io, root, on| {
	screen = match RoccoGpu.open!(io, Scene.canvas) {
		Ok(opened) => opened
		Err(Canceled) => return Err(Canceled)
		Err(_) => return Ok({})
	}
	open! : Io(State.Model), Str => Try(Asset.File, Asset.Error)
	open! = |own, path|
		match File.read!(own, "${root}/${folder}/assets/${path}") {
			Ok(bytes) => Asset.of_bytes!(own, bytes)
			Err(Canceled) => Err(Canceled)
			Err(_) => Err(NotFound(path))
		}
	to : RoccoAssets.To(State.Model)
	to = { screen, config: on.config, sound: NoSound, handles: on.handles, sheet_kit: Models.sheet_kit, branches, open! }
	run_all!(io, to)
}

run_all! : Io(State.Model), RoccoAssets.To(State.Model) => Try({}, [Canceled])
run_all! = |io, to| {
	library = io.read!(|m| m.world.scene.library)
	match (library.next(), library.next_detail(1)) {
		(Ok(job), _) => {
			io.write!(|m| on_scene(m, |s| { ..s, library: s.library.begin(job) }))
			match RoccoAssets.run!(to, io, job) {
				Ok({ loaded, groups }) => show!(io, to, groups, |l| l.finish(job, Ok(loaded)))
				Err(why) => io.write!(|m| on_scene(m, |s| { ..s, library: s.library.finish(job, Err(why)) }))
			}
			look_again!(io)
			run_all!(io, to)
		}
		(Err(Nothing), Ok(job)) => {
			io.write!(|m| on_scene(m, |s| { ..s, library: s.library.begin_detail(job) }))
			sharp = match RoccoAssets.run_detail!(to, io, job) {
				Ok({}) => RoccoAssets.groups!(to, job.sheets, 0)
				Err(why) => Err(why)
			}
			match sharp {
				Ok(groups) => show!(io, to, groups, |l| l.finish_detail(job, Loaded))
				# The small levels stay.
				Err(_) => io.write!(|m| on_scene(m, |s| { ..s, library: s.library.finish_detail(job, Failed) }))
			}
			run_all!(io, to)
		}
		(Err(Nothing), Err(Nothing)) => Ok({})
	}
}

# Changes the library, and draws with the new textures from the same frame on.
show! : Io(State.Model), RoccoAssets.To(State.Model), RoccoAssets.Groups, (Library -> Library) => {}
show! = |io, to, groups, change| {
	old = match io.read!(|m| m.world.scene.gpu) {
		On({ handles, .. }) => groups.sheets.map(|s| Models.sheet_group(handles, s.sheet.slot)).keep_if(|id| id != 0)
		_ => []
	}
	io.write!(
		|m|
			on_scene(
				m,
				|s| {
					gpu = match s.gpu {
						On(on) => On({ ..on, handles: Models.with_sheets(on.handles, groups.sheets, groups.made) })
						other => other
					}
					{ ..s, gpu, library: change(s.library) }
				},
			),
	)
	RoccoAssets.free!(to.screen.device, old)
}
