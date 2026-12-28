# Mutants of the package packages/gltf: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/gltf"

MUTANTS = [
    # Bake.roc
    ("the order of the files counts", "Bake.roc", "sorted = files.sort_with(|a, b| order_of(a.path.to_utf8(), b.path.to_utf8()))", "sorted = files"),
    ("a sprite larger than the page", "Bake.roc", "pixels.width > page.to_u64() or pixels.height > page.to_u64()", "Bool.False"),
    ("two assets with one name", "Bake.roc", "|(a, b)| a.name == b.name", "|(_, _)| Bool.False"),
    ("a clip starts at key 0", "Bake.roc", "first_key: ($pools.keys.len() // 16).to_u32_wrap()", "first_key: 0"),
    ("a model starts at vertex 0", "Bake.roc", "first_vertex: (if (m.row.skinned) skinned.len() // 28 else vertices.len() // 20).to_u32_wrap()", "first_vertex: 0"),
    ("a model starts at material 0", "Bake.roc", "first_material: (materials.len() // 48).to_u32_wrap()", "first_material: 0"),
    ("a model starts at index 0", "Bake.roc", "first_index: (indices.len() // 4).to_u32_wrap()", "first_index: 0"),
    ("all masks have one bit", "Bake.roc", "value: Mask((1.U32).shl_wrap(i.to_u8_wrap()))", "value: Mask(1)"),
    ("the joints have no masks", "Bake.roc", "g.bitwise_or(k.bit) else g", "g else g"),
    ("the times of a marker do not change the hash", "Bake.roc", 'Ok("marker ${name} ${Str.join_with(marks.map(|m| "${m.clip.to_str()}:${m.at.to_bits().to_str()}"), " ")}")', 'Ok("marker ${name}")'),
    ("a socket has no place in the hash", "Bake.roc", "[m.name].concat(m.sockets.map(Names.value))", "[m.name]"),
    ("the index does not see the sheets of sprites", "Bake.roc", "sheets: textures.sheets.concat(atlas.sheets)", "sheets: textures.sheets"),
    ("the sprites start at sheet 0", "Bake.roc", "textures.sheets.len().to_u32_wrap(), textures.files", "0, textures.files"),
    ("the pictures are always in file 1", "Bake.roc", "if (mesh_bytes.is_empty()) 0 else 1", "1"),
    # Gltf.roc
    ("a kit keeps the place of a node", "Gltf.roc", "a3: 0 - at.x", "a3: 0"),
    ("a clip keeps its suffix", "Gltf.roc", "if (loops) Str.from_utf8(last.to_utf8().drop_last(5)) ?? last else last", "last"),
    ("the suffix does not loop", "Gltf.roc", "in_file = short.loops or", "in_file ="),
    ("the options cannot make a loop", "Gltf.roc", "c.?loops ?? in_file", "in_file"),
    ("a marker behind the end", "Gltf.roc", "m.at >= 0 and m.at <= seconds", "m.at >= 0"),
    ("the radius is that of the rest pose", "Gltf.roc", "row.radius, |r, c| r.max(rounded_up(Clips.radius(c.poses, bones, reach)))", "row.radius, |r, _| r"),
    ("glass throws a shadow", "Gltf.roc", "casts: coated.kind != 2", "casts: Bool.True"),
    ("two sides are drawn as one", "Gltf.roc", "has_holes or mixed or two_sided", "has_holes or mixed"),
    ("one_sided does nothing", "Gltf.roc", "two_sided = !one_sided and", "two_sided ="),
    ("a damaged picture is stored", "Gltf.roc", "Png.check(image.bytes)?", "_ = Png.check(image.bytes)"),
    ("the scale does nothing", "Gltf.roc", "start = Space.scaling(size)", "start = Space.scaling(1)"),
    # Clips.roc
    ("a loop ends in its last key", "Clips.roc", "steps == 0 or (loops and $k == steps)", "steps == 0"),
    ("the times can go back", "Clips.roc", "t >= 0 and t > $last", "t >= 0"),
    ("a step is a line", "Clips.roc", "Step => Glb.at(values, i, c)", "Step => Glb.at(values, i, c) + t"),
    ("the tangents do not count the seconds", "Clips.roc", "out = Glb.at(values, 3 * i + 2, c) * gap", "out = Glb.at(values, 3 * i + 2, c)"),
    ("the tangent into a key is lost", "Clips.roc", " + (t3 - t2) * in_", " + 0 * in_"),
    ("a key counts only after its time", "Clips.roc", "Glb.at(times, $i + 1, 0) <= time", "Glb.at(times, $i + 1, 0) < time - 0.5"),
    ("the unit of a joint is lost", "Clips.roc", "Ok({ ..p, s: p.s * unit })", "Ok(p)"),
    # Mesh.roc
    ("a mirror keeps the triangles", "Mesh.roc", "turned = Space.determinant(to_model) < 0", "turned = Bool.False"),
    ("a strip does not alternate", "Mesh.roc", "if (t % 2 == 1 and c < 2) t + 1 - c else t + c", "t + c"),
    ("a fan is a strip", "Mesh.roc", "_ => if (c == 0) 0 else t + c", "_ => t + c"),
    ("indices past the vertices", "Mesh.roc", "Err(outside)\n\t\t}\n\t\told", "Ok(($order, $corners))\n\t\t}\n\t\told"),
    ("an unlimited room", "Mesh.roc", "points.count > room.vertices or 3 * triangles > room.corners", "Bool.False"),
    ("the lower half of the normals", "Mesh.roc", "if (n.z >= 0) (x, y) else", "if (n.z >= -2) (x, y) else"),
    ("weights do not add to 255", "Mesh.roc", ".plus_wrap(error.shl_wrap(lead))", ""),
    ("flat normals point inwards", "Mesh.roc", "z: ux * vy - uy * vx", "z: uy * vx - ux * vy"),
    # Glb.roc
    ("an accessor outside of its view", "Glb.roc", "stride > 252 or start + stride * (count - 1) + size * width > part.len", "Bool.False"),
    ("a view outside of the file", "Glb.roc", "if (start + len > doc.bin.len())", "if (Bool.False)"),
    ("an unknown extension", "Glb.roc", "!known_extensions.contains(name)", "Bool.False"),
    ("shorts are not signed", "Glb.roc", "part_of(signed((U16.from_le_bytes(v.bytes, from + 2 * c) ?? 0).to_f64(), 32768)", "part_of(((U16.from_le_bytes(v.bytes, from + 2 * c) ?? 0).to_f64())"),
    ("sparse accessors are read as zeros", "Glb.roc", '!a.get("sparse").is_null()', "Bool.False"),
    # Bones.roc, Scene.roc, Coat.roc
    ("two skins share one rest place", "Bones.roc", "} else if is_same(old.rest, rest) {", "} else if Bool.True {"),
    ("a deep scene", "Scene.roc", "max_levels = 512", "max_levels = 100000"),
    ("the strength of light", "Coat.roc", "part(light, k, 0) * part([strength], 0, 1)", "part(light, k, 0)"),
    ("the coordinates do not move", "Coat.roc", "c: x, d:", "c: 0, d:"),
    # Png.roc, Sheets.roc, Atlas.roc, Sounds.roc, Names.roc
    ("a wrong checksum", "Png.roc", "if is_needed and crc(", "if Bool.False and crc("),
    ("a PNG without an end", "Png.roc", 'if (!$is_whole) Err(Refused("the PNG file is cut")) else if', "if"),
    ("small textures stay small", "Sheets.roc", "Map(p) if p.width != width or p.height != height =>", "Map(p) if p.width > width =>"),
    ("occlusion is in green", "Sheets.roc", "if (i % 4 == 0) b.rgba.get(i) ?? 255 else own", "if (i % 4 == 1) b.rgba.get(i) ?? 255 else own"),
    ("too many textures to change", "Sheets.roc", "if (work <= 67_108_864)", "if (work >= 0)"),
    ("equal materials get two layers", "Sheets.roc", "if (list.contains(s)) list else list.append(s)", "list.append(s)"),
    ("a new shelf starts too late", "Atlas.roc", "if $shelf.width + w > room and", "if $shelf.width > room and"),
    ("a new page starts too late", "Atlas.roc", "$used + h > page", "$used > page"),
    ("a name can be a word of Roc", "Names.roc", "words.contains(name)", "Bool.False"),
    ("a WAV with a wrong length", "Sounds.roc", "len.min(bytes.len() - $at - 8)", "len"),
]
