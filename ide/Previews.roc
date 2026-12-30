import core.Asset
import core.Audio
import core.Gpu
import core.GpuDevice
import core.Io
import core.TextRaster
import core.Writer
import dvui.Asset as WindowAsset
import pf.Desktop
import pf.File
import preview.Bitmap
import preview.Shader
import preview.Target
import session.Session

## Reads the asset that the author looks at, for the preview panel: pictures, fonts, sounds and WGSL.
## The other threads of the host decode, and the window gets a small bitmap, so a large file does not
## stop it.
Previews :: [].{

	## | Field | Meaning |
	## |---|---|
	## | `chosen` | the asset file that the author clicked, and the selected row of the outline at that time. It counts until another row is selected |
	## | `target` | the asset that the panel is about, `State.target` |
	## | `stamp` | grows when the file on the disk changes |
	## | `model`, `motion` | the names of the model and the clip that the author picked in a model file |
	## | `clip` | the sound in the mixer, 0 for none |
	## | `number` | how many bitmaps and fonts there were |
	State : { chosen : { path : Str, beside : Str }, target : Target, stamp : U64, model : Str, motion : Str, shown : Shown, clip : U32, is_playing : Bool, number : U64 }

	Shown : [
		Empty,
		Waits(Str),
		Failed(Str),
		Picture({ name : Str, width : U64, height : U64, facts : Str }),
		Sound({ facts : Str, ms : U64 }),
		Wgsl({ facts : List(Str), line : U64, problem : Str }),
	]

	start : State
	start = { chosen: { path: "", beside: "" }, target: Nothing, stamp: 0, model: "", motion: "", shown: Empty, clip: 0, is_playing: False, number: 0 }

	## Changes when the preview is old.
	key : State, Session -> Str
	key = |preview, session| {
		text = match preview.target {
			Wgsl(path) => session.document(path).map_ok(|d| d.revision.to_str()) ?? ""
			_ => ""
		}
		"${Str.inspect(preview.target)} ${preview.stamp.to_str()} ${text}"
	}

	read! : Str, Session, Io({}), Writer(State) => Try({}, [Canceled])
	read! = |root, session, io, preview| {
		quiet!(io, preview)
		result = match preview.read!(|p| p.target) {
			File({ path, kind: Picture }) | Named({ from: path, kind: Image, .. }) => {
				say!(preview, path)
				picture!(io, root, path, preview)
			}
			File({ path, kind: Font }) | Named({ from: path, kind: Font, .. }) => {
				say!(preview, path)
				font!(io, root, path, preview)
			}
			File({ path, kind: Sound }) | Named({ from: path, kind: Sound, .. }) => {
				say!(preview, path)
				sound!(io, root, path, preview)
			}
			Wgsl(path) => {
				# The author types.
				io.sleep!(300)?
				wgsl!(io, session.document(path).map_ok(|d| d.text) ?? "")
			}
			_ => Ok(Empty)
		}
		shown = match result {
			Ok(made) => made
			Err(No(why)) => Failed(why)
			Err(Canceled) => return Err(Canceled)
		}
		preview.write!(|p| { ..p, shown })
		Ok({})
	}

	## Plays the sound or ends it, as `is_playing` says. The end of the sound changes it back.
	play! : Io({}), Writer(State) => Try({}, [Canceled])
	play! = |io, preview| {
		p = preview.read!(|now| now)
		match (Audio.open!(io, []), p.shown) {
			(Ok(audio), Sound({ ms, .. })) =>
				if p.is_playing {
					audio.send!(words([1, 0x0014_0001, voice, p.clip, 0, 2, 0, 0, 0, one, one, 0, 0, 0, 0, 0, 128, 0, 0, 0, 0]))
					io.sleep!(ms)?
					preview.write!(|now| { ..now, is_playing: False })
				} else {
					audio.send!(stop)
				}
			_ => {}
		}
		Ok({})
	}
}

# Only one sound plays at a time.
voice : U32
voice = 1

stop : List(U8)
stop = words([1, 0x0005_0003, voice, 0, 0, 30])

one : U32
one = (1.F32).to_bits()

words : List(U32) -> List(U8)
words = |list| list.fold([], |bytes, w| w.to_u64().append_le_bytes_to(bytes, 4) ?? bytes)

# Ends the sound of the last preview and frees it.
quiet! : Io({}), Writer(Previews.State) => {}
quiet! = |io, preview| {
	clip = preview.read!(|p| p.clip)
	if clip != 0 {
		match Audio.open!(io, []) {
			Ok(audio) => {
				audio.send!(stop)
				audio.free!({ id: clip, ns: 0, channels: 0 })
			}
			Err(_) => {}
		}
		preview.write!(|p| { ..p, clip: 0, is_playing: False })
	}
}

say! : Writer(Previews.State), Str => {}
say! = |preview, path| preview.write!(|p| { ..p, shown: Waits("Reads ${path}.") })

# The longest side of a bitmap in the window.
most_pixels : U64
most_pixels = 384

picture! : Io({}), Str, Str, Writer(Previews.State) => Try(Previews.Shown, [Canceled, No(Str)])
picture! = |io, root, path, preview|
	with_file!(
		io,
		root,
		path,
		"a picture",
		|file, size| {
			pixels = Asset.pixels!(io, { ..Asset.whole(file), codec: Picture })?
			bitmap = Bitmap.of_picture({ width: pixels.width.to_u64(), height: pixels.height.to_u64(), rgba: pixels.rgba }, most_pixels)
			scale = match bitmap.scale {
				Same => ""
				Up(n) => ", shown ${n.to_str()} times as large"
				Down(n) => ", shown at 1/${n.to_str()} of its size"
			}
			Ok(shown_bitmap!(preview, bitmap, "${pixels.width.to_str()} x ${pixels.height.to_str()} pixels, ${size}${scale}"))
		},
	)

font! : Io({}), Str, Str, Writer(Previews.State) => Try(Previews.Shown, [Canceled, No(Str)])
font! = |io, root, path, preview|
	with_file!(
		io,
		root,
		path,
		"a font",
		|file, size| {
			# A name of its own for each version of the file.
			family = "preview ${preview.read!(|p| p.number).to_str()}"
			TextRaster.font!(io, family, Asset.whole(file))?
			var $sheets = []
			for (px, texts) in samples {
				sheet = TextRaster.raster!(io, { family, weight: 400, px, spread: Bitmap.spread, ink: Field, texts, pairs: [] })?
				distances = Asset.bytes!(io, sheet.pixels)
				Asset.close!(io, sheet.pixels.file)
				$sheets = $sheets.append({
					width: sheet.width.to_u64(),
					distances: distances?,
					lines: sheet.glyphs.map(|g| { x: g.x.to_u64(), y: g.y.to_u64(), w: g.w.to_u64(), h: g.h.to_u64() }),
				})
			}
			Ok(shown_bitmap!(preview, Bitmap.of_text($sheets), size))
		},
	)

samples : List((U32, List(Str)))
samples = [
	(56, ["AaBbGg 123"]),
	(26, ["ABCDEFGHIJKLMNOPQRSTU", "VWXYZ abcdefghijklmno", "pqrstuvwxyz 0123456789", "äöüßéèçñøå .,:;!?&%()[]"]),
	(15, ["The quick brown fox jumps over the lazy dog.", "Score: 1280"]),
]

sound! : Io({}), Str, Str, Writer(Previews.State) => Try(Previews.Shown, [Canceled, No(Str)])
sound! = |io, root, path, preview|
	with_file!(
		io,
		root,
		path,
		"a sound",
		|file, size| {
			audio = Audio.open!(io, [])?
			clip = audio.load!(Asset.whole(file), Auto)?
			preview.write!(|p| { ..p, clip: clip.id })
			ms = clip.ns // 1000000
			channels = match clip.channels {
				1 => "mono"
				2 => "stereo"
				n => "${n.to_str()} channels"
			}
			Ok(Sound({ facts: "${seconds(ms)} s, ${channels}, ${size}", ms }))
		},
	)

# 1234 ms is "1.23".
seconds : U64 -> Str
seconds = |ms| {
	hundredths = (ms % 1000) // 10
	"${(ms // 1000).to_str()}.${if (hundredths < 10) "0" else ""}${hundredths.to_str()}"
}

wgsl! : Io({}), Str => Try(Previews.Shown, [Canceled, No(Str)])
wgsl! = |io, text| {
	facts = Shader.facts(text)
	match compile!(io, Shader.checked(text)) {
		Ok({}) => Ok(Wgsl({ facts, line: 0, problem: "" }))
		Err(Canceled) => Err(Canceled)
		Err(Invalid(why)) => {
			{ line, text: problem } = Shader.problem(why)
			Ok(Wgsl({ facts, line, problem }))
		}
		Err(e) => Err(No("The GPU cannot check the file: ${GpuDevice.message(e)}."))
	}
}

compile! : Io({}), Str => Try({}, GpuDevice.Error)
compile! = |io, source| {
	device = GpuDevice.open!(io)?
	pipeline = Gpu.on(device).pipeline!({ contract: 1, source, entry: Shader.check, workgroup: 1, bindings: [] })?
	device.free!(pipeline.id)
	Ok({})
}

shown_bitmap! : Writer(Previews.State), Bitmap, Str => Previews.Shown
shown_bitmap! = |preview, bitmap, facts| {
	# Two names in turn, so that the window drops the old picture.
	number = preview.read!(|p| p.number)
	asset = WindowAsset.from_bytes("preview ${(number % 2).to_str()}", bitmap.file)
	Desktop.add_assets!([asset])
	preview.write!(|p| { ..p, number: number + 1 })
	Picture({ name: asset.name(), width: bitmap.width, height: bitmap.height, facts })
}

# Opens a file of the game for `work!`, which gets its size as a text. `what`: "a picture".
with_file! : Io({}), Str, Str, Str, (Asset.File, Str => Try(Previews.Shown, Asset.Error)) => Try(Previews.Shown, [Canceled, No(Str)])
with_file! = |io, root, path, what, work!| {
	bytes = match File.read!(io, "${root}/${path}") {
		Ok(read) => read
		Err(Canceled) => return Err(Canceled)
		Err(NotFound(_)) => return Err(No("${path} is gone from the disk."))
		Err(TooLarge(_)) => return Err(No("${path} is larger than 256 MB."))
		Err(_) => return Err(No("${path} is not readable."))
	}
	if bytes.is_empty() {
		return Err(No("${path} is empty."))
	}
	result = match Asset.of_bytes!(io, bytes) {
		Ok(file) => {
			made = work!(file, size_text(bytes.len()))
			Asset.close!(io, file)
			made
		}
		Err(e) => Err(e)
	}
	match result {
		Ok(shown) => Ok(shown)
		Err(Canceled) => Err(Canceled)
		Err(Invalid(why)) => Err(No("${path} is not readable as ${what}: ${why.drop_prefix("picture: ").drop_prefix("font: ")}."))
		Err(e) => Err(No("${path} has no preview: ${Asset.message(e)}."))
	}
}

size_text : U64 -> Str
size_text = |bytes| if (bytes < 10240) "${bytes.to_str()} bytes" else if (bytes < 10485760) "${(bytes // 1024).to_str()} KB" else "${(bytes // 1048576).to_str()} MB"

expect [size_text(10239), size_text(10240), size_text(10485760)] == ["10239 bytes", "10 KB", "10 MB"]
expect [seconds(1234), seconds(60050), seconds(9)] == ["1.23", "60.05", "0.00"]
