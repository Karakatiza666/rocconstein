import anim.Anim
import assets.Library
import assets.Look
import core.Io
import core.Writer
import preview.Names
import session.Check
import session.Session
import world.Shown
import Previews
import Rows
import Scene
import State

## What the preview draws with the GPU: the models of the packs, and prefabs.
Stands :: [].{

	## A model of a pack with the models and the clips of the same file. `NoClip`: it stands still.
	Choice : { model : Names.Name, models : List(Names.Name), clips : List(Names.Name), clip : [NoClip, Clip(Names.Name)] }

	choice : State.Packs, Previews.State -> Try(Choice, [NoModel])
	choice = |packs, preview| {
		target = preview.target
		(from, wanted) = match target {
			File({ path, kind: Model }) => (path, preview.model)
			Named({ from: path, kind: Model, name, .. }) => (path, name)
			Named({ from: path, kind: Clip(_), .. }) => (path, preview.model)
			_ => return Err(NoModel)
		}
		same = packs.names.keep_if(|n| n.from == from)
		models = same.keep_if(|n| n.kind == Model)
		clips = same.keep_if(is_clip)
		named = match target {
			Named({ name, kind: Clip(_), .. }) => name
			_ => preview.motion
		}
		model = models.find_first(|n| n.name == wanted) ?? (models.first().map_err(|_| NoModel)?)
		clip = match clips.find_first(|n| n.name == named) {
			Ok(n) => Clip(n)
			Err(_) => NoClip
		}
		Ok({ model, models, clips, clip })
	}

	## Changes when the picture is old.
	key : State.Packs, Previews.State, List(Check.Report), Scene, Session -> Str
	key = |packs, preview, others, scene, session| {
		text = match preview.target {
			Prefab({ path, .. }) => session.document(path).map_ok(|d| d.revision.to_str()) ?? ""
			_ => ""
		}
		"${Str.inspect(preview.target)} ${preview.model} ${preview.motion} ${Library.hash(scene.library).to_str()} ${status(packs, preview, others, scene)} ${text}"
	}

	show! : { packs : State.Packs, preview : Previews.State, others : List(Check.Report), session : Session, root : Str }, Io({}), Writer(Scene.World) => Try({}, [Canceled])
	show! = |{ packs, preview, others, session, root }, io, world| {
		scene = world.read!(|w| w.scene)
		focus = match preview.target {
			Prefab({ path, call, level }) => {
				# The author types.
				io.sleep!(100)?
				match Rows.prefab!(session, root, { path, call, level }, scene.known(), io) {
					Ok(things) => if (things.any(is_drawn)) Asset(Scene.stand(things, Still)) else Says("`${call}` gives no thing with a look.")
					Err(No(why)) => Says("`${call}` has no picture. ${why}")
					Err(Canceled) => return Err(Canceled)
				}
			}
			Unused(name) => Says("The file does not call `${name}`, so the preview has no arguments for it. Write a call in a level.")
			_ =>
				match (Stands.choice(packs, preview), status(packs, preview, others, scene)) {
					(Ok({ model, clip, .. }), "") => {
						ball = match (scene.known())(model.id) {
							Loaded(radius) => radius
							NotLoaded => 1
						}
						centre = scene.library.bounds({ id: model.id }).map_ok(|b| b.centre) ?? { x: 0, y: 0, z: 0 }
						# The middle of the model is at the origin, so that a turn goes around it.
						at = { x: -centre.x, y: -centre.y, z: -centre.z, qx: 0, qy: 0, qz: 0, qw: 1 }
						thing = { number: 0, owner: Level, line: 0, at, drawn: Model(Look.model({ id: model.id })), shape: Ball(ball), label: model.name }
						stand = Scene.stand([thing], motion(clip))
						# The ball fills the height of the picture.
						Asset({ ..stand, eye: { ..stand.eye, target: { x: 0, y: 0, z: 0 }, away: (ball * 2.4).max(0.05) } })
					}
					(_, why) => Says(why)
				}
		}
		world.write!(|w| { ..w, focus })
		Ok({})
	}
}

is_drawn : Shown -> Bool
is_drawn = |s|
	match s.drawn {
		Model(_) => True
		_ => False
	}

is_clip : Names.Name -> Bool
is_clip = |n|
	match n.kind {
		Clip(_) => True
		_ => False
	}

motion : [NoClip, Clip(Names.Name)] -> [Still, Plays(Anim)]
motion = |clip|
	match clip {
		Clip({ id, kind: Clip({ seconds, .. }), .. }) => Plays(Anim.start({ id, seconds: F32.from_bits(seconds), loops: True }))
		_ => Still
	}

# Why there is no picture of a model, `""` when there is one or when the target is no model.
status : State.Packs, Previews.State, List(Check.Report), Scene -> Str
status = |packs, preview, others, scene| {
	path = match preview.target {
		File({ path: file, kind: Model }) => file
		Named({ from, kind: Model, .. }) => from
		Named({ from, kind: Clip(_), .. }) => from
		_ => return ""
	}
	match others.find_first(|r| r.path == path and r.is_error) {
		# The last line names the plugin.
		Ok(report) => return "${path}: ${report.text.split_on("\n").keep_if(|l| l != "" and !l.starts_with("The plugin ")).last() ?? report.title}"
		Err(_) => {}
	}
	if packs.trouble != "" {
		return packs.trouble
	}
	match (scene.gpu, Stands.choice(packs, preview)) {
		(NoGpu(why), _) => "There is no GPU for the picture: ${why}."
		(_, Err(NoModel)) => "${path} is in no pack yet. Check the game (F9): the preview draws the models of its packs."
		(_, Ok({ model, .. })) =>
			match scene.library.state({ id: model.id // 65536, ids: 0 }) {
				Ready => ""
				Failed(why) => "The pack of ${model.name} did not load: ${why}."
				_ => "Loads ${model.name}."
			}
	}
}
