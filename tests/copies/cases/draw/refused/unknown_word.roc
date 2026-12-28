# refused: book: no word "glod". The spec has: gold, press.
app [main] {
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
	text: "../../../../../packages/text/main.roc",
}

import pf.App
import text.Book

# The compiler runs a top-level constant, so a wrong name does not compile.
spec : Book.Spec
spec = { ..Book.tiny, words: [{ key: "gold", font: "tiny" }, { key: "press", font: "tiny" }] }

unknown : Book.Word
unknown = Book.word(spec, "glod")

main : App(U64)
main = App.{ cases: 1, init: |_, n| n, turn: |n, _| n + unknown.index().to_u64() }
