# The IDE of rocconstein

A desktop app for the files of a game: a list of the sources and the assets, a code editor, an outline of the items, the problems, the world of a level, and a preview of assets. It also starts and stops the game. It is built with [Boink](https://github.com/Karakatiza666/roc-boink) on its DVUI platform.

```sh
ide/run.sh path/to/game     # builds the IDE the first time, and opens the folder
ide/build.sh                # builds it again
ide/test.sh                 # the tests, with no window
```

The world is drawn with the GPU, so the IDE needs a driver for Vulkan. Without one it says so and ends.

`boink check` runs after each save. Without `run.sh`, the IDE looks for `boink` in `PATH`, or takes the path in `BOINK`. `ROC` is the path of the Roc compiler, when `boink` does not find it.

## Files

| File | What it has |
| --- | --- |
| `session/` | the package of the documents, the selection and the history. It is pure, so its tests need no window |
| `State.roc` | the model of the window, and what the window shows of it |
| `Work.roc` | what reads and writes: files, `boink check`, the game that runs, the watch on the folder, the stored state |
| `Command.roc` | the list of all commands with their keys |
| `Window.boink`, `ide.css` | the window |
| `world/` | the package of the world panel: the camera, the handles, what a click hits, and the edit of a drag. It is pure too |
| `World.boink`, `Scene.roc`, `Rows.roc` | the panel, its picture, and the run of the level with `roc` |
| `Inspector.boink`, `world/Fields.roc` | the values of the selected item |
| `Table.boink`, `world/Grid.roc` | the table view |
| `Cells.roc` | what both ask about a value |
| `Preview.boink`, `Previews.roc`, `Stands.roc` | the panel for an asset, what it reads from files, and what it draws with the GPU |
| `Packs.roc` | loads the packs of the game into the library of `Scene.roc`, for both panels |
| `preview/` | the package of the preview: what the panel is about, the bitmaps, the names in the packs and the facts of a shader. It is pure too |

## Rules of the text

- One selection. The selection is the caret of the active file. The selected item is the innermost item at the caret. A click in the outline moves the caret, and so does a click in another panel.
- One history. Edits of the text and of a panel are steps of one history, over all files. It stays after a save. When the next step to undo is in a file that is not the active one, the first Ctrl+Z only shows it, and the second one takes it back.
- No text is lost. A closed tab keeps its text. 400 ms after an edit, a copy of all unsaved text goes to the data folder of the app, and the next start offers it. A save first reads the file, and does not write over a change of another program.
- Two windows on one folder share that copy, so the last one that writes it wins. Open a folder once.

## Run and Stop

Run (F5) starts `boink dev` in the folder of the game. A web game opens in your browser after its first good build, and a desktop game opens its own window. Stop (Shift+F5, or the same button) ends the game and its server.

| The button | Meaning |
| --- | --- |
| Run | no game runs |
| Stop (starts) | the first build runs |
| Stop (runs) | the game runs |
| Stop (failed) | the last build failed, or the game crashed. Repair the text and save |
| Run (failed) | `boink dev` ended by itself. The line at the top says why |

- The game takes only saved text. Run saves all files first. When a file cannot be saved, for example because another program changed it, the game does not start, and the line at the top names the file. After that, each save (Ctrl+S) goes to the game. An edit that is not saved does not.
- F5 while the game runs starts no second server. It opens the page again.
- The page has the first free port from 8788 to 8807. When all are in use, the line at the top says so.
- The errors of a build are in the list of problems with their places. A crash of the game is there too. It has a place when it comes from `crash "text"` in a file of the game and the text is written there as a whole. Any other crash, such as an overflow, has no place, because Roc does not tell it.
- When you close the window of a desktop game, the game is stopped.
- The IDE ends the game when it opens another folder, when it ends, and also when it crashes. It stops no program that it did not start.

## The world

The panel shows the level of the active `.rocl` file: the constant with the type `Level.Built(...)`, else the first one with the type `Level(...)`. When a file without a level is active, the last level stays.

| To | Do |
| --- | --- |
| select an item | click it in the world, in the outline or in the text. All its things get an orange outline |
| move it | drag a red (x), green (y) or blue (z) handle, or the green square for the ground |
| turn it | drag the ring. The item needs a `.turn(Y, 0)` in its line |
| turn the camera | drag beside the things, or with the right button |
| move the camera | drag with the middle button, or with Shift |
| come nearer | turn the wheel |
| look at the selected item | F6, `Go to` |
| look from the front, the side, the top | Alt+1, Alt+2, Alt+3 |
| hide the markers and the names | F7 |
| change the grid: 0.5, 1, off, 0.1 | the button `Grid` |

- A drag writes only the numbers of the `.at` or the `.turn` of that line, and it is one step to undo. The caret goes to the number.
- One line can make many things. An item in a `for` has gray handles, and a sentence says which line to change, as in "`post` is in the `for` of line 29. Change line 31 to move it." The same holds for a part of a prefab, for an item with no `.at`, and for a number that is code, as `.at(x, 0, 3)`. A click on the sentence goes to that place.
- A level with 1,000 lines moves with frames under 33 ms. The frame that opens such a file, or shows its world first, can take 45 ms.
- Things move at once, also at an undo and while you type a number. 100 ms after the last edit, `roc` computes the level again, with the texts of the editor. Its files are in `.boink/world` of the game.
- While the text has an error, the last good world stays, and a sentence names the line. The items that the error does not reach still move.
- The IDE does not have the code of the game, so it cannot ask how a `Kind` looks. A thing shows its own `Look`, else the shape of its body. A body of a kind has a color of that kind, and a thing with no shape is a dot with an arrow. The names of the kinds and of the items are beside them.
- The level runs with the packages in the header of `app.roc` or `main.roc` beside it. `save` must be one of them.

### A map of areas

A file with the type `Areas(...)` shows as a map from above, x to the right and z down.

| To | Do |
| --- | --- |
| select an area | click it, or its item in the outline or the text. It gets its points, its center line and its true edge |
| move a point, or the whole area | drag the point, or the area between its points |
| add a point | drag the small dot in the middle of a side |
| remove a point | select it, then Alt+Delete or the button |
| see the selected area, or the whole map | F6, `Go to` |
| come nearer, move the map | turn the wheel, drag beside the areas |

- The map follows during a drag, and the text and the file change once, at the drop. Only the numbers of that point change, and it is one step to undo. The running game takes the file, and undo gives it the old one.
- An area in a `for`, and a point that is code, as `(x + 4, 30)`, have no handles. A sentence says which line to change.
- With a fault, such as an outline that crosses itself, the panel shows the line and the file stays as it is, so the game keeps the last good map.
- With unsaved text of yours in the same file, a drag changes the text and not the file.

## The inspector

The panel below the world has the values in the text of the selected item, one row for each call.

| Value in the text | Field |
| --- | --- |
| a number, as in `hut(4)` or `{ hp: 3 }` | an input. Enter, or a click elsewhere, writes it as you typed it. Drag its name to the side to change it |
| a color, a number with 8 hex digits | a button that opens a color picker. The first two digits, the transparency, stay |
| a tag with no payload, as `Y` or `Kind.Start` | a list of the tags of that type |
| all else, as `h / 2`, a name or a text | the code and its line. A click goes there |

- A change replaces the bytes of that value and no others. A drag is one step to undo, and so are the colors of one press in the picker.
- A drag uses the grid of the world for `.at` and `.turn`, and the last digit of the number for all others. A whole number stays whole.
- A value in a `for` or in a prefab is there once, so its change moves all the things that the line makes.
- The tags are known for `Bool`, the axis of `.turn`, the kind of a body, and a type in the same file. Another tag is shown as code.
- The names of the values come from the engine's calls, from the record, or from the prefab in the same file. Another call with more than one value has `1`, `2`, ...
- When a value is wrong for the game, as 1.5 for a `U32`, the last good world stays and the sentence below it names the line.

## The table view

The tab `Table` (Ctrl+3) shows the items of the active `.rocl` file that call one name, such as all the `unit` of `Rule.unit({ .. })`, as rows. The buttons above choose the name. There is one column for each value: the fields of a record, as `hp` and `cost.food`, and the values of the calls after the first one, as `at.x`.

- A cell is a field of the inspector. It writes only the bytes of its literal, and it is one step to undo.
- A value that is code, as `&hall`, `10 * 6` or a list, is shown with its line. A click goes there.
- A click on the name of a row selects the item.
- A row with the name of a model of a pack, or an item that names one, shows the model below the grid, with its clips. See "The preview".

## The preview

The panel shows the asset file that you click in the list, else the asset that the selected item names, as `Props.crate`, or that has its name, else the prefab that it calls.

| Kind | What the panel shows |
| --- | --- |
| `.png`, `.jpg` | the picture, its size, and squares behind its transparent parts. A small picture grows and a large one shrinks in whole steps |
| `.ttf`, `.otf`, `.woff2` | lines of text in three sizes |
| `.wav`, `.ogg`, `.mp3`, `.flac` | the length, and a button that plays it |
| `.wgsl` | the entry points and the bindings, and what the compiler of the GPU says, 300 ms after the last edit. The text is in the editor |
| `.glb` | the model on the GPU. A file with more models or with clips has a button for each. Drag to turn it, use the wheel to come nearer |
| a call as `hut(4)` in a level | the things of the prefab with these arguments |

- Models come from the packs that `boink check` leaves in `.boink/app` of the game, so the panel shows what the game gets, and needs one check first (F9). The world panel draws the models of the same packs.
- A file that changes on the disk shows anew. A change of a file in the packs also starts a check.
- A damaged file shows a sentence with its name and the reason.
- Other threads read and decode, and the window gets a bitmap of at most 384 pixels on a side. Files above 256 MB have no preview.

## A new panel

A panel is a component with the bind `session`, which it reads and writes (`session = session.select_item(path, item)`). It needs no change of the other panels.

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
