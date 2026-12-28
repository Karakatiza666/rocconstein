## text: the images, fonts and texts that a game draws in its picture. `Book` turns a constant
## into requests for the text engine of the host, and the answers into cells, inks and runs of
## glyphs. `draw` draws them. The package imports no platform. A built-in pixel font and
## gamepad icons need no host.
package
	[Book]
	{
		assets: "../assets/main.roc",
		roc: "nightly-2026-12-16-0107675",
	}
