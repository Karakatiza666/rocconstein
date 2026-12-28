import Script
import Sheet

## Reads the JSON file that msdf-atlas-gen writes next to its picture.
Msdf :: [].{

	## The glyphs of the texts of the request, one character each, as places in the picture. A
	## character that the file does not have gets an empty box. The size and the distance range of
	## the file must be `px` and twice `spread` of the request.
	sheet : Str, Sheet.Request -> Try(Sheet.Data, [BadMetrics(Str)])
	sheet = |json, r| {
		file = parse(json)?
		atlas = file.atlas
		if atlas.size != r.px.to_f32() {
			return Err(BadMetrics("the file has ${atlas.size.to_str()} pixels per em and the font ${r.px.to_str()}"))
		}
		if atlas.distanceRange != 2 * r.spread.to_f32() {
			return Err(BadMetrics("the file has a distance range of ${atlas.distanceRange.to_str()} and the font a spread of ${r.spread.to_str()}"))
		}
		glyphs = r.texts.map(
			|text| {
				code = Script.code_points(text).first() ?? 0
				match file.glyphs.find_first(|g| (g.?unicode ?? 0) == code) {
					Ok(g) => glyph_of(atlas, g.advance, g.?planeBounds ?? nothing, g.?atlasBounds ?? nothing)
					Err(_) => glyph_of(atlas, 0, nothing, nothing)
				}
			},
		)
		kerns = (file.?kerning ?? []).map(|k| { left: Script.str_of([k.?unicode1 ?? 0]), right: Script.str_of([k.?unicode2 ?? 0]), advance: k.advance * atlas.size })
		Ok({ width: atlas.width, height: atlas.height, ascent: file.metrics.ascender * atlas.size, descent: 0 - file.metrics.descender * atlas.size, glyphs, kerns })
	}
}

Bounds : { left : F32, bottom : F32, right : F32, top : F32 }

Atlas : { distanceRange : F32, size : F32, width : U32, height : U32, yOrigin : Str }

File : {
	atlas : Atlas,
	metrics : { ascender : F32, descender : F32 },
	glyphs : List({ unicode ?: U32, advance : F32, planeBounds ?: Bounds, atlasBounds ?: Bounds }),
	kerning ?: List({ unicode1 ?: U32, unicode2 ?: U32, advance : F32 }),
}

nothing : Bounds
nothing = { left: 0, bottom: 0, right: 0, top: 0 }

parse : Str -> Try(File, [BadMetrics(Str)])
parse = |json| {
	read : Try(File, _)
	read = Json.parse(json)
	match read {
		Ok(file) => Ok(file)
		Err(_) => Err(BadMetrics("not a metrics file of msdf-atlas-gen"))
	}
}

# The bounds lie on texel centres, so a box has whole texels around them.
glyph_of : Atlas, F32, Bounds, Bounds -> Sheet.Glyph
glyph_of = |atlas, advance, plane, at| {
	if at.right <= at.left {
		return { x: 0, y: 0, w: 0, h: 0, left: 0, top: 0, advance: advance * atlas.size }
	}
	# Rows from the top.
	(top, bottom) = if (atlas.yOrigin == "bottom") (atlas.height.to_f32() - at.top, atlas.height.to_f32() - at.bottom) else (at.top, at.bottom)
	(x, y) = (whole(at.left), whole(top))
	(right, low) = ((at.right.ceiling_to_u32_try() ?? 0).min(atlas.width), (bottom.ceiling_to_u32_try() ?? 0).min(atlas.height))
	{ x, y, w: right - x.min(right), h: low - y.min(low), left: plane.left * atlas.size - (at.left - x.to_f32()), top: plane.top * atlas.size + (top - y.to_f32()), advance: advance * atlas.size }
}

whole : F32 -> U32
whole = |n| n.floor_to_u32_try() ?? 0

# ------------------------------------------------------------ tests

metrics : Str
metrics =
	\\{"atlas":{"type":"mtsdf","distanceRange":4,"distanceRangeMiddle":0,"size":32,"width":64,"height":32,"yOrigin":"bottom"},
	\\"metrics":{"emSize":1,"lineHeight":1.2,"ascender":0.75,"descender":-0.25,"underlineY":-0.1},
	\\"glyphs":[{"unicode":32,"advance":0.25},
	\\{"unicode":65,"advance":0.5,"planeBounds":{"left":-0.0625,"bottom":-0.0625,"right":0.5,"top":0.75},"atlasBounds":{"left":2.5,"bottom":1.5,"right":20.5,"top":27.5}}],
	\\"kerning":[{"unicode1":65,"unicode2":32,"advance":-0.125}]}

request : Sheet.Request
request = { family: "", weight: 400, px: 32, spread: 2, ink: Colour, texts: ["A", " ", "B"], pairs: [] }

expect match Msdf.sheet(metrics, request) {
	Ok(s) =>
		(s.width, s.height, s.ascent, s.descent) == (64, 32, 24, 8)
			and s.glyphs == [
				{ x: 2, y: 4, w: 19, h: 27, left: -2.5, top: 24.5, advance: 16 },
				{ x: 0, y: 0, w: 0, h: 0, left: 0, top: 0, advance: 8 },
				{ x: 0, y: 0, w: 0, h: 0, left: 0, top: 0, advance: 0 },
			]
			and s.kerns == [{ left: "A", right: " ", advance: -4 }]
	Err(_) => False
}

# With the origin at the top, the rows of the file are the rows of the picture.
expect match Msdf.sheet(metrics.replace_each("\"bottom\"}", "\"top\"}").replace_each("\"bottom\":1.5,\"right\":20.5,\"top\":27.5", "\"bottom\":27.5,\"right\":20.5,\"top\":1.5"), request) {
	Ok(s) => s.glyphs.map(|g| (g.y, g.h)) == [(1, 27), (0, 0), (0, 0)]
	Err(_) => False
}

expect [Msdf.sheet("{}", request), Msdf.sheet(metrics, { ..request, px: 48 }), Msdf.sheet(metrics, { ..request, spread: 3 })].all(
	|t| match t {
		Err(BadMetrics(_)) => True
		Ok(_) => False
	},
)
