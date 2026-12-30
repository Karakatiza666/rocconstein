# The IDE of rocconstein

A desktop app for the files of a game: a list of the `.rocl` and `.roc` files, a code editor, an outline of the items, the problems, and places for the world and for a preview of assets. It is built with [Boink](https://github.com/Karakatiza666/roc-boink) on its DVUI platform.

```sh
ide/run.sh path/to/game     # builds the IDE the first time, and opens the folder
ide/build.sh                # builds it again
ide/test.sh                 # the tests, with no window
```

`boink check` runs after each save. Without `run.sh`, the IDE looks for `boink` in `PATH`, or takes the path in `BOINK`. `ROC` is the path of the Roc compiler, when `boink` does not find it.

## Files

| File | What it has |
| --- | --- |
| `session/` | the package of the documents, the selection and the history. It is pure, so its tests need no window |
| `State.roc` | the model of the window, and what the window shows of it |
| `Work.roc` | what reads and writes: files, `boink check`, the watch on the folder, the stored state |
| `Command.roc` | the list of all commands with their keys |
| `Window.boink`, `ide.css` | the window |
| `World.boink`, `Preview.boink` | the panels for the world of the game and for an asset. Both are empty now |

## Rules of the text

- One selection. The selection is the caret of the active file. The selected item is the innermost item at the caret. A click in the outline moves the caret, and so does a click in another panel.
- One history. Edits of the text and of a panel are steps of one history, over all files. It stays after a save. When the next step to undo is in a file that is not the active one, the first Ctrl+Z only shows it, and the second one takes it back.
- No text is lost. A closed tab keeps its text. 400 ms after an edit, a copy of all unsaved text goes to the data folder of the app, and the next start offers it. A save first reads the file, and does not write over a change of another program.
- Two windows on one folder share that copy, so the last one that writes it wins. Open a folder once.

## A new panel

A panel is a component with the bind `session`, which it reads and writes (`session = session.select_item(path, item)`). `World.boink` and `Preview.boink` are the places for the first two. It needs no change of the other panels.

| A panel wants | Call |
| --- | --- |
| the open files | `session.documents()`. `Document` has `path`, `text`, `revision` and more. `items` is `Items(doc)` for a `.rocl` file, with the `Doc` of the package `rocl` |
| the file that the author looks at | `session.active()` |
| the selected item | `session.selected()`: `Ok({ path, item })`, where `item` is a number in `Doc.items(doc)` |
| to select an item | `session.select_item(path, item)` |
| to change text | `session.edit(label, changes, joins)`. Each change is a file and an `Editor.Edit`. The files must be open |
| to know that its picture is old | compare `revision` of the document with the one of the picture |

- `label` says what the step did, for example ``moved `lamp` in Yard.rocl``. The window shows it at an undo.
- A drag gives `Drag(key)` as `joins` for each of its edits, so that they are one step. Call `session.pause()` when it ends.
- The offsets of an edit are bytes. `Doc.items(doc)` has the bytes of each item: `at + piece.head` to `at + piece.end`.
- A panel changes only literal text that it can point to. For all else it moves the caret there.
