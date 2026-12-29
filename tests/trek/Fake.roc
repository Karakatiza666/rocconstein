import assets.Library
import draw.Draw
import draw.Models
import rocco.Kit
import rocco.Show
import stage.Stage
import text.Book

## A loaded kit with no host and no packs, as tests/rocco/kit/Fake.roc of roc-boink makes it.
Fake :: [].{

	parts : Stage.Parts
	parts = { ..Stage.no_parts, target: 1, colour: 2, depth: 3, resolved: 4, atlas: 5, frame: 6, view_group: 7, lit_group: 8, records: 9, display: { pipeline: 10, group: 11 }, bloom: List.repeat({ target: 12, pipeline: 13, group: 14 }, 7) }

	## The GPU objects with invented handles.
	art : {} -> Show.Art
	art = |{}| {
		built = match Book.build(Book.tiny, |key| key, tiny_sheets, [], Book.no_packs) {
			Ok(b) => b
			Err(_) => crash "the tiny book"
		}
		pair = |n| { main: n, cast: n + 1 }
		Show.Art.make(
			{ vertices: 20, skinned: 21, indices: 22, materials: 23, joints: 24, keys: 25, poses: 26, pose: 27, posed: 28, sampler: 29, blank: 30, records: 9, kinds: [pair(31), pair(33), pair(35)], skinned_kinds: [pair(37), pair(39), pair(41)], plain: 43, sheets: [] },
			Draw.handles(Fake.parts, built, { pipelines: [50, 51], buffers: [52, 53], textures: [54, 55], samplers: [56], groups: [57] }),
		)
	}

	library : {} -> Library
	library = |{}| Library.new(Library.defaults).builtin(Models.built_in({}))

	port : U32
	port = 0x8000_0001

	## A kit as the load task leaves it, with this world.
	ready : Kit.Spec(w, a, ev, c), w -> Kit(w, a, ev, c)
	ready = |spec, w| {
		k = Kit.new(spec)
		Kit.play({ ..k, parts: k.parts.edit(|p| { ..p, stage: p.stage.install(Fake.parts), speakers: p.speakers.on_port(Fake.port) }), art: Fake.art({}), library: Fake.library({}), status: Ready }, spec, w)
	}
}

tiny_sheets : List(Book.Sheet)
tiny_sheets = Book.jobs(Book.tiny, |key| key).map(
	|job|
		match job {
			Tiny(request) => Book.tiny_sheet(request).sheet
			_ => crash "a job that is not tiny"
		},
)
