## The pictures of the texts of one request, as the host or a built-in source gives them.
Sheet :: [].{

	## What a text engine draws: `texts` in the font `family`, with `px` pixels of one em and
	## `spread` pixels around the ink. The record is `TextRaster.Request` of roc-boink.
	## `pairs` are neighbours of single characters whose kerning the book wants. A text of more
	## than one character in `texts` is drawn with the kerning of its font.
	Request : { family : Str, weight : U32, px : U32, spread : U32, ink : [Field, Colour], texts : List(Str), pairs : List(Sheet.Pair) }

	## Two characters that follow each other in a text.
	Pair : { left : Str, right : Str }

	## The box of one text in the sheet, with its `spread`. `left`, `top`: from the pen on the
	## baseline to the left and top side of the box in pixels, y up. `advance`: the way of the pen.
	Glyph : { x : U32, y : U32, w : U32, h : U32, left : F32, top : F32, advance : F32 }

	## A correction of the space between two neighbours, in pixels.
	Kern : { left : Str, right : Str, advance : F32 }

	## The fields of `TextRaster.Sheet` without the pixels. `kerns` has the pairs of the request
	## that are not 0.
	Data : { width : U32, height : U32, ascent : F32, descent : F32, glyphs : List(Sheet.Glyph), kerns : List(Sheet.Kern) }
}
