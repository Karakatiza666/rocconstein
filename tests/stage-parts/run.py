# The cost of the optional parts of `Stage.Config` for a program that does not have them. This builds
# app.roc with the package `stage`, and again with each part taken out of the package. The wasm (code and
# data) may differ by the limit of the part.
# Usage: python3 -I tests/stage-parts/run.py [ROC], after `tests/copies/run.sh wasm32 stage`, which makes the
# host. Work files: .tmp/stage-parts/.
# A part that costs more breaks one of the rules at `VeilPart` and `Base` in Stage.roc. A new part of the
# config gets a function here.
import os, re, shutil, subprocess, sys

root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.chdir(root)
roc = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "tools/roc/roc")
work = os.path.join(".tmp", "stage-parts")


def swap(text, pattern, new):
    text, found = re.subn(pattern, new, text, flags=re.S)
    if found != 1:
        sys.exit(f"stage parts: NOT APPLIED: {found} times: {pattern[:100]}")
    return text


def without_veil(text):
    text = text[:text.index("\nsighted : Stage.Config")]
    text = swap(text, r"\n\t\tveil : \[NoVeil, Veil\(Stage\.VeilPart\)\],", "")
    text = swap(text, r"\n\t# The code comes with the cells.*?\n\t\t\}\)\n", "\n")
    text = swap(text, r"\n\t\tveil: NoVeil,", "")
    text = swap(text, r"\n\t\tcover = match c\.veil \{.*?\n\t\t\}\n", "\n")
    text = swap(text, r"\n\t\t\tveil: cover,", "")
    text = swap(text, r"\n\t\tmatch c\.veil \{\n\t\t\tVeil\(part\) => \(part\.kit\).*?\n\t\t\}\n", "\n\t\tshining\n")
    text = swap(text, r"veil: match c\.veil \{.*?\n\t\t\t\}", "veil: 0")
    text = swap(text, r"\n\tmatch c\.veil \{\n\t\tVeil\(part\) => \(part\.slots\).*?\n\t\}\n", "\n\tif (c.samples == 0) [] else shining\n")
    text = swap(text, r"after = match c\.veil \{.*?\n\t\t\t\t\t\}", "after = 0")
    text = swap(text, r"near_surface = match c\.veil \{.*?\n\t\}", "near_surface = surface_source")
    return swap(text, r"\n\tveil = match c\.veil \{.*?\n\t\}", "\n\tveil = no_cover")


def without_haze(text):
    text = text[:text.index("\nsighted : Stage.Config")]
    text = swap(text, r"\n\t\thaze : \[NoHaze, .*?\],", "")
    text = swap(text, r"\n\t\thaze: NoHaze,", "")
    text = swap(text, r"\n\t\thaze = match c\.haze \{.*?\n\t\t\}\n", "\n")
    text = swap(text, r"\n\t\t\thaze,", "")
    text = swap(text, r"\n\tHazePart : .*?surface: hazy_surface \}\)\n", "\n")
    return swap(text, r"surface = match c\.haze \{.*?\n\t\}\n", "surface = through_surface\n")


def without_through(text):
    text = text[:text.index("\nsighted : Stage.Config")]
    text = swap(text, r"\n\t\tthrough : \[NoThrough, .*?\],", "")
    text = swap(text, r"\n\t\tthrough: NoThrough,", "")
    text = swap(text, r"\n\t\tthrough = match c\.through \{.*?\n\t\t\}\n", "\n")
    text = swap(text, r"\n\t\t\tthrough,", "")
    text = swap(text, r"\n\tThroughPart : .*?model: model_through \}\)\n", "\n")
    text = swap(text, r"match Stage\.fit\(raw, raw\.caps\)\.through \{.*?\n\t\t\}\n", "text\n")
    return swap(text, r"\(lights, through_surface\) = match c\.through \{.*?\n\t\}\n", "(lights, through_surface) = (light_source, near_surface)\n")


def without_shine(text):
    text = text[:text.index("\nsighted : Stage.Config")]
    text = swap(text, r"\n\t\t## Reflections of the sky: .*?shine : \[NoShine, .*?\],", "")
    text = swap(text, r"\n\t\tshine: NoShine,", "")
    text = swap(text, r"\n\t\t\tshine: if .*? c\.shine,", "")
    text = swap(text, r"\n\t# The code comes with the value, as that of the veil\..*?map: map_of \}\)\n", "\n\tMap : { texture : U64, numbers : U64 }\n")
    text = swap(text, r"\n\t\tshining = match c\.shine \{.*?\n\t\t\}\n", "\n\t\tshining = made\n")
    text = swap(text, r"\n\tshining = match c\.shine \{.*?\n\t\}\n", "\n\tshining = lit_slots\n")
    text = swap(text, r"map: match c\.shine \{.*?\n\t\t\t\}", "map: no_map")
    return swap(text, r"sky = match c\.shine \{.*?\n\t\}\n", "sky = sky_source\n")


# The most bytes that each part costs a program without it.
parts = {"veil": (without_veil, 200), "haze": (without_haze, 200), "shine": (without_shine, 200), "through": (without_through, 200)}


def sections(wasm):
    data, at, sizes = open(wasm, "rb").read(), 8, {}
    while at < len(data):
        kind, size, shift = data[at], 0, 0
        while True:
            at += 1
            size |= (data[at] & 127) << shift
            shift += 7
            if data[at] < 128:
                break
        sizes[kind] = sizes.get(kind, 0) + size
        at += 1 + size
    return sizes[10] + sizes.get(11, 0)


def size_of(name, edit):
    d = os.path.join(work, name)
    shutil.rmtree(d, ignore_errors=True)
    shutil.copytree("packages", os.path.join(d, "packages"))
    shutil.copytree(os.path.join("tests", "copies"), os.path.join(d, "tests", "copies"), ignore=shutil.ignore_patterns("cases", "__pycache__"))
    shutil.copytree(os.path.join("tests", "stage-parts"), os.path.join(d, "tests", "stage-parts"))
    path = os.path.join(d, "packages", "stage", "Stage.roc")
    text = open(path).read()
    open(path, "w").write(edit(text))
    wasm = os.path.join(d, "app.wasm")
    r = subprocess.run([roc, "build", "-j1", "--opt=speed", "--no-cache", "--target=wasm32", "--output=" + wasm, os.path.join(d, "tests", "stage-parts", "app.roc")], capture_output=True, text=True)
    out = r.stdout + r.stderr
    if not os.path.exists(wasm) or re.search(r"\b[1-9]\d* errors?\b", out):
        sys.exit(out[-3000:] + f"\nstage parts: app.roc did not build ({name})")
    return sections(wasm)


whole = size_of("all", lambda text: text)
bad = 0
for name, (without, limit) in parts.items():
    cost = whole - size_of(name, without)
    bad += cost > limit
    print(f"{'PASS' if cost <= limit else 'FAIL'} stage parts: {name} costs a program without it {cost} of {whole} bytes (limit {limit})", flush=True)
shutil.rmtree(work, ignore_errors=True)
sys.exit(1 if bad else 0)
