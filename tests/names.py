#!/usr/bin/env python3
# Every name in code marks of the docs exists in the code. Usage:
#   python3 -I tests/names.py [--self-test]
# The docs are each README.md of this repository and, of the roc-boink checkout at .tmp/roc-boink,
# the design document of the engine and the README of packages/rocco. The code is every file of the
# two repositories that is not Markdown, less its comment lines.
#
# | In code marks | It passes when |
# |---|---|
# | a path or file name | the file or folder is in one of the two repositories |
# | `Module.name` | a module or type of that name defines `name` |
# | any other word, option or command | the word is in the code, or in a Roc block of the same doc |
#
# Fenced blocks are not read: `tests/docs.py` and the compiler have them.
import glob, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BOINK = os.path.join(ROOT, ".tmp", "roc-boink")
BOINK_DOCS = ("docs/design/*-boink-design.md", "packages/rocco/README.md")
EXTENSIONS = "roc|md|py|sh|json|toml|txt|zst|wgsl|scm|mjs|js|css|html|zig|tsv|boink|rocl|glb|png|jpg|wav|tex|wasm"
# Names that a doc makes up for an app: the modules that the asset plugin writes and their members,
# a field of an example, and the file names of the art that a plugin reads.
EXAMPLES = {"Art", "Hero", "Castle", "Props", "Vale", "door_to", "Armature", "ui_main_font"}
# The magic bytes of two file formats, the parts of the compiler, and names that a doc gives as not built.
EXAMPLES |= {"Yard", "Yard.built", "Kind.Start"}
EXAMPLES |= {"RPAK", "RSAV", "List.with_capacity", "Lint.system", "Lint.gpu"}
# Files that a build or a user writes, or that lie in another project, so neither repository has them.
MADE = {".boink/app", ".boink/world", "dist/VERSION", "roc-boink/rocco", "DIR2", "Knight.glb", "Font.ttf", "ui/Main", "0_0.png", "X_Z.png"}
MADE |= {"addons/kaykit_character_pack_adventures/Characters/gltf/Knight.glb"}
# The game that the README makes, and files of a roc-boink release.
MADE |= {"Coins.roc", "header-build.roc", "header-game.roc"}
MADE |= {"art/castle/walls/brick.glb", "art/coin.png", "art/music.flac", "art/hero/hero.glb", "art/vale/ground.png"}


def git_files(root):
    out = subprocess.run(["git", "-C", root, "ls-files", "-z", "--cached", "--others", "--exclude-standard"], capture_output=True, check=True).stdout
    return [p for p in out.decode().split("\0") if p and os.path.isfile(os.path.join(root, p))]


def code_of(text):
    return "\n".join(line for line in text.split("\n") if not line.lstrip().startswith(("#", "//")))


class Code:
    def __init__(self, roots):
        self.paths = set()
        self.words = set()
        self.modules = {}
        self.text = []
        for root in roots:
            for rel in git_files(root):
                parts = rel.split("/")
                for i in range(len(parts)):
                    self.paths.add("/".join(parts[i:]))
                    self.paths.add("/".join(parts[: i + 1]))
                    self.paths.add(parts[i])
                if rel.endswith(".md") or os.path.getsize(os.path.join(root, rel)) > 2_000_000:
                    continue
                with open(os.path.join(root, rel), "rb") as f:
                    text = f.read()
                if b"\0" in text[:4096]:
                    continue
                text = code_of(text.decode("utf-8", "replace"))
                self.words.update(re.findall(r"[A-Za-z_]\w*", text))
                self.text.append(text)
                if rel.endswith((".roc", ".rocl")):
                    self.modules.setdefault(parts[-1].rsplit(".", 1)[0], []).append(text)
                    for name in re.findall(r"^\s*([A-Z]\w*)(?:\([^)]*\))?\s*:{1,3}=?", text, re.M):
                        self.modules.setdefault(name, []).append(text)
        self.all = "\n".join(self.text)

    def defines(self, module, name):
        n = re.escape(name)
        form = re.compile(rf"(?:^\s*|[{{,(|]\s*){n}(?:\([^)]*\))?\s*(?:\??:|=(?!=))", re.M)
        return any(form.search(text) for text in self.modules.get(module, []))


def spans(doc):
    plain = re.sub(r"^\s*(```|~~~).*?^\s*\1\s*$", "", doc, flags=re.M | re.S)
    return [s.replace("\\|", "|") for s in re.findall(r"`([^`\n]+)`", plain)]


def missing(code, doc, folders):
    local = set()
    for block in re.findall(r"^```roc\n(.*?)^```", doc, re.M | re.S):
        local.update(re.findall(r"[A-Za-z_]\w*", block))
    found = []
    for span in spans(doc):
        rest = span
        # Paths and file names. A part in angle brackets stands for any name.
        for path in re.findall(rf"(?<![\w.])((?:[\w.<>*-]+/)+[\w.<>*-]*|[\w<>*-]*\.(?:{EXTENSIONS})(?![\w(]))", span):
            rest = rest.replace(path, " ")
            clean = os.path.normpath(path.rstrip("/.")) if path.rstrip("/.") else ""
            if not clean or re.search(r"[<>*]", clean) or clean in MADE or "://" in span or re.fullmatch(r"\.\w+", path):
                continue
            here = any(os.path.exists(os.path.join(f, clean)) for f in folders)
            if not here and clean.lstrip("./") not in code.paths and clean not in code.words:
                found.append((span, path))
        rest = re.sub(r"\"[^\"]*\"|https?://\S+|<[^>]*>", " ", rest)
        # `Module.name`
        for module, name in re.findall(r"(?<![\w.])([A-Z]\w*)\.([A-Za-z_]\w*!?)", rest):
            if module in EXAMPLES or f"{module}.{name}" in EXAMPLES | MADE or name in local:
                continue
            if module not in code.modules or not code.defines(module, name.rstrip("!") + ("!" if name.endswith("!") else "")):
                found.append((span, f"{module}.{name}"))
        rest = re.sub(r"(?<![\w.])[A-Z]\w*\.[A-Za-z_]\w*!?", " ", rest)
        for option in re.findall(r"(?<![\w-])--[a-z][\w-]*", rest):
            if option not in code.all:
                found.append((span, option))
        rest = re.sub(r"(?<![\w-])--[a-z][\w-]*", " ", rest)
        for word in re.findall(r"(?<![\w])[A-Za-z_][A-Za-z_]\w*", rest):
            # A word that ends with `_` is the start of a name.
            if word.endswith("_") and any(w.startswith(word) for w in code.words):
                continue
            if word not in code.words and word not in local and word not in EXAMPLES and word not in MADE:
                found.append((span, word))
    return found


def check(code, docs):
    bad = []
    for root, rel, text in docs:
        folders = [os.path.join(root, os.path.dirname(rel)), root, ROOT, BOINK, os.path.join(ROOT, "examples")]
        for span, name in missing(code, text, folders):
            bad.append(f"{rel}: `{span}`: {name} is not in the code")
    return bad


def read(root, rel):
    with open(os.path.join(root, rel), encoding="utf-8") as f:
        return f.read()


def main(argv):
    if not os.path.isdir(BOINK):
        sys.exit("names: no roc-boink checkout at .tmp/roc-boink (scripts/fetch-roc-boink.sh)")
    code = Code([ROOT, BOINK])
    docs = [(ROOT, p, read(ROOT, p)) for p in git_files(ROOT) if os.path.basename(p) == "README.md"]
    found = [os.path.relpath(p, BOINK) for pattern in BOINK_DOCS for p in glob.glob(os.path.join(BOINK, pattern))]
    docs += [(BOINK, p, read(BOINK, p)) for p in found]
    bad = check(code, docs)
    if "--self-test" in argv:
        # One mutant: a function that no module has, in an otherwise correct text.
        right, wrong = "Call `Game.each` and `Store.with_capacity`.", "Call `Game.each_rock` and `Store.with_capacity`."
        if check(code, [(ROOT, "right.md", right)]) or not check(code, [(ROOT, "wrong.md", wrong)]):
            sys.exit("names self-test: the mutant `Game.each_rock` was not reported alone")
        print("names self-test: pass")
    if bad:
        sys.exit("\n".join(sorted(set(f"names: {b}" for b in bad))))
    print("names: pass")


if __name__ == "__main__":
    main(sys.argv[1:])
