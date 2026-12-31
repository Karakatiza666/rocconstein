#!/usr/bin/env python3
"""A copy of an example with only the pages of one of its programs.

    scripts/app-tree.py examples/banners/android.roc     prints the path of the app in the copy

boink compiles each .boink file in the folder of an app, and a page for the browser has elements that
a phone or a window does not have. The copy is in .tmp/app-tree and leaves out the .boink files that the
program does not import. Its packages are links, so the paths of the header stay.
"""
import pathlib
import re
import shutil
import sys

root = pathlib.Path(__file__).resolve().parent.parent
app = pathlib.Path(sys.argv[1]).resolve()
example = app.parent.relative_to(root)
tree = root / ".tmp/app-tree" / f"{example.name}-{app.stem}"

imported = set()
left = [app]
while left:
    text = left.pop().read_text()
    for name in re.findall(r"^\s*import ([A-Z]\w*)", text, re.M):
        for file in (app.parent / f"{name}.roc", app.parent / f"{name}.boink"):
            if file.exists() and file not in imported:
                imported.add(file)
                left.append(file)

shutil.rmtree(tree, ignore_errors=True)
(tree / example.parent).mkdir(parents=True)
for part in ("packages", "plugins", ".tmp"):
    (tree / part).symlink_to(root / part)
shutil.copytree(app.parent, tree / example, ignore=shutil.ignore_patterns("dist", ".boink"))
for page in app.parent.glob("*.boink"):
    if page.is_file() and page not in imported:
        (tree / example / page.name).unlink()
print(tree / example / app.name)
