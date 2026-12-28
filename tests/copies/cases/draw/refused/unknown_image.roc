# refused: book: no image "cion". The spec has: coin, jump.
app [main] {
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
	text: "../../../../../packages/text/main.roc",
}

import pf.App
import text.Book

# The compiler runs a top-level constant, so a wrong name does not compile.
spec : Book.Spec
spec = { ..Book.tiny, images: [Book.picture("coin"), Book.icon("jump", ButtonA)] }

unknown : Book.Image
unknown = Book.image(spec, "cion")

main : App(U64)
main = App.{ cases: 1, init: |_, n| n, turn: |n, _| n + unknown.cell().to_u64() }
