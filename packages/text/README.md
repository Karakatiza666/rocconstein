# text

The images, fonts and texts of a game picture. A game declares them in one constant, a `Book.Spec`, and names them by ids. A wrong name is a compile error that lists the names of the spec. The package `draw` draws the ids.

The design of the renderer, its textures and shaders is in [docs/renderer.md](../../docs/renderer.md). A change of this package that touches them updates it.

## Use

```roc
words : Book.Spec
words = {
	..Book.tiny,
	images: [Book.picture("coin"), Book.icon("jump", ButtonA)],
	fonts: [{ name: "body", source: Host({ family: "system-ui, sans-serif", weight: 700, chars: FromWords }), px: 48, spread: 6 }],
	inks: [{ name: "hit", font: "body", outline: 0.1, outline_colour: 0xFF00_0000, soft: 0, min_px: 0, max_px: 0 }],
	words: [{ key: "gold", font: "body" }, { key: "press", font: "body" }],
}

gold : Book.Word
gold = Book.word(words, "gold")
```

`text_of` gives the text of a key in the language of the player, such as "Gold: {n}" or "Press {jump}". `{n}` is the place of a number, and any other name is an image of the spec. The ids do not depend on the language.

A load task makes the book:

1. Get the sheet and the pixels of each job of `Book.jobs(words, text_of)`. The docs of `Book.Job` say from where. When the host cannot draw text, use `Book.tiny_sheet`.
2. Call `Book.build` with the sheets, the sizes of the pictures and the index of the asset packs (`Pack.read_index` of `assets`, or `Book.no_packs`).
3. Make the GPU objects with `Draw.kit` of `draw`.
4. Upload the pixels to the places in `Built.sheets` and `Built.pictures`.
5. Load the images of asset packs, see below. The game can draw before they arrive.

For another language, run the task again with another `text_of`.

A text that is known only at run time, such as the name of a player, goes into a label slot: `label_job`, then `label_put`, then an upload and a write to the buffer of the cells.

## Kerning

`Book.jobs` puts the pairs of neighbours of the texts into the first request of each font (`Request.pairs`). The host answers their kerning, and `Book.build` moves the second character. A Latin pair costs about 4 bytes in the request and 4 bytes in the answer. It costs nothing in a turn, because the places of the characters are in the book. A font from a `File` has the kerning of its file. A label and a text drawn whole are shaped by the host with kerning.

## Pixel art

`Book.pixels(Book.picture("hero"))` gives each texel of an image a sharp edge, at any size, place and angle. The edge between two texels is one device pixel wide, so texels keep an equal size when a texel is no whole number of pixels, and they do not flicker when the camera moves. Drawn smaller than its texels, the image gets the smooth filter. Pixel art and smooth images can be in one batch.

## Images of asset packs

`Book.packed("rock", Props.rock)` names an image of a pack by the handle that the bake writes. It is drawn like any other image, in the same batch, also as a nine-slice, as pixel art (`Book.pixels`) and in a text. The sizes come from the index, so `build` does not wait for the pack. A white box with the tint and the size of the sprite stands for the image until its pixels arrive.

The book copies the layers of the sheets that have its images into its own pages, each layer once.

### What a loader does

For each part of `Built.packed`, in any order and also at the same time:

1. Open the file `path` of the assets.
2. Upload its range `from.at`, `from.len` with the codec `from.codec` to `place` in the texture array `pictures`, with no mip levels.
3. Then write each `record` of `cells` at the byte `at` to the buffer `cells` of `Draw.Handles`. This order matters, because the records replace the white boxes.

A part that fails leaves its boxes. The loader reports it and can run the part again. The pack needs no `Library.want`: a library would load its sheets a second time as textures for models.

### What a bake stores

| Rule | Reason |
| --- | --- |
| Images for sprites have sheets of their own, best in a pack with no models | a layer is copied as a whole, and a `Library` that loads the pack makes textures of the sheets |
| The variant `Plain` exists, as `Rgba8` or `Rgba8Srgb`. The book uses the bytes as they are | the page is `Rgba8` |
| Colours are sRGB with straight alpha | as PNG files have them |
| `levels` is 1, or the codec is `Picture` | the upload fills one rectangle |
| A sheet is not larger than `Spec.page`, 1,024 by default, and is cut to its images | its area is taken from the pages |
| No padding between images | the shader reads no texel outside of an image |

## Fonts

| Source | Characters | Emoji | Arabic, Hindi and others that join letters |
| --- | --- | --- | --- |
| `Host` | those of the fonts of the device | in colour | the text engine draws the whole text |
| `Pack` | those of the font, then as `Host` | in colour | as `Host` |
| `File` | those of the file | no | no |
| `Tiny` | ASCII. Any other character is a box | no | no |

`File` reads the JSON and the PNG of msdf-atlas-gen (type `msdf` or `mtsdf`). Its size must be `px`, and its distance range twice `spread`.

`Tiny` and the 21 icons are drawn for this project and are part of the package.

## Limits

| Limit | Value |
| --- | --- |
| A sheet or a picture | not larger than `Spec.page` x `Spec.page` texels |
| Images, labels and glyphs of a book | 65,535 |
| Images of a pack | their room in the pages stays taken for the life of the book |
| Inks | 255 |
| A text | one line, 127 em, one `{n}` |
| Outline and soft edge of an ink | together not wider than `spread` / `px` em. Drawn small, a glyph needs about 1 texel of `spread` left over, or its whole box gets a tint |
| Outline and kerning | each glyph is a quad of its own, so the outline of a glyph covers the one before it. For a clean outline, draw the text with an ink with the outline and then with an ink without it |
| Kerning | between two characters of a text that is drawn glyph by glyph, not across `{..}`, and not in `Pen.number` or `dangerous_str`. A text drawn whole has the kerning of the host. Ligatures are not drawn glyph by glyph |
| A text that is drawn whole | takes a cell of its own, with the width of the text |
| Lines with letters of both directions | the parts around `{..}` go in one direction, that of the first letter |
| Decimal separator | always a point |
| Labels | a name that does not fit gets fewer texels: `label_put` gives the size for the next try |

`widths.txt` has texts, their widths and their pairs from a browser with kerning on. A test lays them out and compares. `tests/text/widths.mjs` writes the file.

## Determinism

The texts are output only. The widths depend on the fonts of the device, so no game state may read a `Book`.
