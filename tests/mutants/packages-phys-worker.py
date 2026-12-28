# Mutants of the package packages/phys-worker: each edit must make an expect of it fail (or crash it).
# Run by tests/mutants.py, which reads PACKAGE and MUTANTS. An entry is (name, file, old, new);
# old must occur exactly once in the file.
PACKAGE = "packages/phys-worker"

MUTANTS = [
    ("the mail of every port is read", "Port.roc", "if r.tag == id and", "if Bool.True and"),
    ("the mail of the other ports is read", "Port.roc", "if r.tag == id and", "if r.tag != id and"),
    ("the post goes to another port", "Port.roc", "pen.post(id, next.shl_wrap(step_bits).bitwise_or(step), batch)", "pen.post(0, next.shl_wrap(step_bits).bitwise_or(step), batch)"),
    ("the stamp is not the step", "Port.roc", "pen.post(id, next.shl_wrap(step_bits).bitwise_or(step), batch)", "pen.post(id, next.shl_wrap(step_bits).bitwise_or(step + 1), batch)"),
    ("the batch is not posted", "Port.roc", "pen.post(id, next.shl_wrap(step_bits).bitwise_or(step), batch)", "pen.post(id, next.shl_wrap(step_bits).bitwise_or(step), [])"),
    ("a loaded world has the number of the old one", "Port.roc", "Next(Setup(_), _) => world + 1", "Next(Setup(_), _) => world"),
    ("each post has a new world number", "Port.roc", "_ => world\n", "_ => world + 1\n"),
    ("the answers of an older world are read", "Port.roc", "if r.tag == id and r.stamp.shr_zf_wrap(step_bits) == world {", "if r.tag == id {"),
    ("a lost answer reads as done", "Port.roc", "status: r.status,", "status: 200,"),
    ("the arrival loses its stamp", "Port.roc", "stamp: r.stamp.bitwise_and(step_mask),", "stamp: 0,"),
    ("the arrival loses its offset", "Port.roc", "at: r.at,", "at: 0,"),
    ("the arrival loses its length", "Port.roc", "len: r.len }", "len: 0 }"),
    ("the service forgets its world", "Service.roc", "({ world: world2, out: out2, consts: bytes, forks: bounds }, got)", "({ world, out: out2, consts: bytes, forks: bounds }, got)"),
    ("resume drops an answer", "Service.roc", "CpuWorld.resume(world, pending, answers, out)", "CpuWorld.resume(world, pending, answers.drop_first(1), out)"),
    ("begin does not clear the answer", "Service.roc", "CpuWorld.begin(world, batch, out.clear(), bounds)", "CpuWorld.begin(world, batch, out, bounds)"),
    ("a lane has no meshes", "Service.roc", "CpuWorld.lane(Mesh.table(Mesh.decode(bytes) ?? []))", "CpuWorld.lane(Mesh.table([]))"),
    ("the answers pile up", "Service.roc", "world.run(batch, out.clear())", "world.run(batch, out)"),
    ("the meshes of the start are dropped", "Service.roc", "Ok(meshes) => Ok(Service.of(meshes))", "Ok(_) => Ok(Service.of([]))"),
    ("bad start bytes are accepted", "Service.roc", 'Err(_) => Err("phys: the start bytes are not a mesh list")', "Err(_) => Ok(Service.of([]))"),
    ("the start bytes hold no mesh", "Service.roc", "else Mesh.encode(meshes)", "else []"),
]
