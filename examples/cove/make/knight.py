# Makes art/knight/knight.glb and art/knight/sword.glb from the character of KayKit (CC0, see
# art/README.md). It keeps the body, the helmet, the cape, one sword and the clips of CLIPS, and
# drops the nodes that only the animator needs.
# Usage: python3 -I make/knight.py Knight.glb
import hashlib, json, os, struct, sys

SHA256 = "60428e3abc09ba83e595d256e3af8c5c976b46cdae599f0802fc82b4a3445168"
CLIPS = ["Idle", "Walking_A", "Running_A", "1H_Melee_Attack_Slice_Diagonal", "Jump_Idle"]
HELD = ["1H_Sword_Offhand", "Badge_Shield", "Rectangle_Shield", "Round_Shield", "Spike_Shield", "1H_Sword", "2H_Sword"]
SIZES = {5121: 1, 5123: 2, 5125: 4, 5126: 4}
PARTS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def read_glb(path):
    raw = open(path, "rb").read()
    if hashlib.sha256(raw).hexdigest() != SHA256:
        sys.exit("Knight.glb is another file than the one in art/README.md")
    size = struct.unpack("<I", raw[12:16])[0]
    return json.loads(raw[20 : 20 + size]), raw[28 + size :]


class Writer:
    """A new file with the parts of an old one."""

    def __init__(self, doc, data):
        self.doc, self.data = doc, data
        self.views, self.accessors, self.body = [], [], b""
        self.known = {}

    def view(self, part):
        self.body += b"\0" * (-len(self.body) % 4)
        self.views.append({"buffer": 0, "byteOffset": len(self.body), "byteLength": len(part)})
        self.body += part
        return len(self.views) - 1

    def bytes_of(self, number):
        a = self.doc["accessors"][number]
        view = self.doc["bufferViews"][a["bufferView"]]
        width = SIZES[a["componentType"]] * PARTS[a["type"]]
        assert view.get("byteStride", width) == width
        start = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        return self.data[start : start + a["count"] * width]

    def keep(self, number, change=lambda b: b):
        part = change(self.bytes_of(number))
        key = (part, self.doc["accessors"][number]["type"])
        if key not in self.known:
            a = {k: v for k, v in self.doc["accessors"][number].items() if k not in ("bufferView", "byteOffset")}
            self.accessors.append({**a, "bufferView": self.view(part)})
            self.known[key] = len(self.accessors) - 1
        return self.known[key]

    def mesh(self, number, change=lambda b: b):
        m = self.doc["meshes"][number]
        prims = [{**p, "indices": self.keep(p["indices"]), "attributes": {k: self.keep(v, change if k == "JOINTS_0" else lambda b: b) for k, v in p["attributes"].items()}} for p in m["primitives"]]
        return {"name": m["name"], "primitives": prims}

    def save(self, path, rest):
        v = self.doc["bufferViews"][self.doc["images"][0]["bufferView"]]
        picture = self.view(self.data[v["byteOffset"] : v["byteOffset"] + v["byteLength"]])
        out = {
            "asset": {"version": "2.0", "copyright": "Kay Lousberg, CC0 1.0"},
            "scene": 0,
            "materials": self.doc["materials"],
            "textures": self.doc["textures"],
            "samplers": self.doc["samplers"],
            "images": [{**self.doc["images"][0], "bufferView": picture}],
            "accessors": self.accessors,
            "bufferViews": self.views,
            "buffers": [{"byteLength": len(self.body)}],
            **rest,
        }
        text = json.dumps(out, separators=(",", ":")).encode()
        text += b" " * (-len(text) % 4)
        body = self.body + b"\0" * (-len(self.body) % 4)
        with open(path, "wb") as f:
            f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(text) + len(body)))
            f.write(struct.pack("<I4s", len(text), b"JSON") + text)
            f.write(struct.pack("<I4s", len(body), b"BIN\0") + body)
        print(path, os.path.getsize(path), "bytes")


def knight(doc, data, path):
    w = Writer(doc, data)
    nodes = doc["nodes"]
    animator = lambda n: "IK" in n["name"] or n["name"].startswith("control-")
    old = [i for i, n in enumerate(nodes) if not animator(n) and n["name"] not in HELD]
    new = {o: i for i, o in enumerate(old)}
    joints = [j for j in doc["skins"][0]["joints"] if j in new]
    slot = {doc["skins"][0]["joints"].index(j): i for i, j in enumerate(joints)}
    moved = lambda b: bytes(slot.get(j, 0) for j in b)
    matrices = lambda b: b"".join(b[64 * o : 64 * o + 64] for o in slot)
    inverse = w.keep(doc["skins"][0]["inverseBindMatrices"], matrices)
    w.accessors[inverse]["count"] = len(joints)
    meshes, kept = [], []
    for o in old:
        n = dict(nodes[o])
        if "mesh" in n:
            meshes.append(w.mesh(n["mesh"], moved))
            n["mesh"] = len(meshes) - 1
        inner = [new[c] for c in n.pop("children", []) if c in new]
        kept.append({**n, **({"children": inner} if inner else {})})
    animations = []
    for a in doc["animations"]:
        if a["name"] not in CLIPS:
            continue
        channels, samplers = [], []
        for c in a["channels"]:
            o = c["target"]["node"]
            if o not in new:
                continue
            s = a["samplers"][c["sampler"]]
            samplers.append({**s, "input": w.keep(s["input"]), "output": w.keep(s["output"])})
            channels.append({"sampler": len(samplers) - 1, "target": {**c["target"], "node": new[o]}})
        animations.append({"name": a["name"], "channels": channels, "samplers": samplers})
    skin = {"name": "Rig", "joints": [new[j] for j in joints], "inverseBindMatrices": inverse}
    top = [new[i] for i in doc["scenes"][0]["nodes"]]
    w.save(path, {"scenes": [{"nodes": top}], "nodes": kept, "meshes": meshes, "skins": [skin], "animations": animations})


def sword(doc, data, path):
    w = Writer(doc, data)
    node = next(n for n in doc["nodes"] if n["name"] == "1H_Sword")
    # The place of the sword in the hand is part of its model, so that the socket is the hand.
    w.save(path, {"scenes": [{"nodes": [0]}], "nodes": [{**node, "mesh": 0}], "meshes": [w.mesh(node["mesh"])]})


art = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../art/knight")
source = read_glb(sys.argv[1])
knight(*source, os.path.normpath(os.path.join(art, "knight.glb")))
sword(*source, os.path.normpath(os.path.join(art, "sword.glb")))
