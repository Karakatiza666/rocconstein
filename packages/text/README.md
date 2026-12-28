# text

The images, fonts and texts of a game picture. A game declares them in one constant, a `Book.Spec`, and names them by ids. A wrong name is a compile error that lists the names of the spec. The package `draw` draws the ids.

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
2. Call `Book.build` with the sheets and the sizes of the pictures.
3. Make the GPU objects with `Draw.kit` of `draw`.
4. Upload the pixels to the places in `Built.sheets` and `Built.pictures`.

For another language, run the task again with another `text_of`.

A text that is known only at run time, such as the name of a player, goes into a label slot: `label_job`, then `label_put`, then an upload and a write to the buffer of the cells.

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
| Inks | 255 |
| A text | one line, 127 em, one `{n}` |
| Outline and soft edge of an ink | together not wider than `spread` / `px` em |
| Kerning | only fonts from a `File`. A host draws each character alone |
| A text that is drawn whole | takes a cell of its own, with the width of the text |
| Lines with letters of both directions | the parts around `{..}` go in one direction, that of the first letter |
| Decimal separator | always a point |
| Labels | a name that does not fit gets fewer texels: `label_put` gives the size for the next try |

`widths.txt` has texts and their widths from a browser. A test lays them out and compares. `tests/text/widths.mjs` writes the file.

## Determinism

The texts are output only. The widths depend on the fonts of the device, so no game state may read a `Book`.
