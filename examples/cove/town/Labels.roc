import Names
import draw.Pen
import text.Book

## The texts over heads: the book with the 200 names and what the guard calls, and how a text is
## written.
Labels :: [].{
	book : Book.Spec
	book = {
		..Book.tiny,
		fonts: Book.tiny.fonts.append({ name: "body", source: Host({ family: "Liberation Sans, DejaVu Sans, FreeSans, sans-serif", weight: 700, chars: FromWords }), px: 32, spread: 4 }),
		# A text is drawn twice, first with its outline. Each glyph is a quad of its own, so the
		# outline of a glyph would else cover the one before it, the more so where kerning brings them
		# closer. The outline stays well below `spread` / `px`: at that width the whole box of a small
		# glyph gets a tint.
		inks: Book.tiny.inks
			.append({ name: "edge", font: "body", outline: 0.08, outline_colour: 0xF000_0000, soft: 0, min_px: 13, max_px: 26 })
			.append({ name: "name", font: "body", outline: 0, outline_colour: 0, soft: 0, min_px: 13, max_px: 26 }),
		words: Names.all.append(call_text).map(|key| { key, font: "body" }),
	}

	## The name number `i`.
	name : U64 -> Book.Word
	name = |i| names.get(i) ?? call_word

	## Halt, in the three scripts.
	call : {} -> Book.Word
	call = |_| call_word

	white : Pen.Style
	white = { ink: Book.ink(Labels.book, "name"), size: 0.3, unit: World, colour: 0xFFFF_FFFF, align: Middle }

	yellow : Pen.Style
	yellow = { ..Labels.white, size: 0.45, colour: 0xFF40_E0FF }

	outlined : Pen, Book.Word, Pen.Style, Pen.At -> Pen
	outlined = |pen, word, style, at| pen.text(word, { ..style, ink: edge }, at).text(word, style, at)
}

call_text : Str
call_text = "Halt! قف! रुको!"

call_word : Book.Word
call_word = Book.word(Labels.book, call_text)

names : List(Book.Word)
names = Names.all.map(|key| Book.word(Labels.book, key))

edge : Book.InkId
edge = Book.ink(Labels.book, "edge")
