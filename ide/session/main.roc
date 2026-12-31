## session: what the IDE of rocconstein knows about the game that is open in it, with no window and
## no disk. All panels show one `Session`. ../README.md has the calls that a panel needs.
##
## | Module | Use |
## |---|---|
## | `Session` | the open documents, the one selection and the one history |
## | `Document` | the text of a file, what the disk has, its items and its problems |
## | `Outline` | the items of a `.rocl` file as rows, and the item at a caret |
## | `Paint` | the colours of a text |
## | `Check` | the reports of `boink check` as problems |
## | `Play` | the state of the game that runs beside the IDE, from the lines of `boink dev` |
package
	[Check, Document, Outline, Paint, Play, Session]
	{
		core: "../../.tmp/roc-boink/packages/core/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
		rocl: "../../.tmp/roc-boink/packages/rocl/main.roc",
	}
