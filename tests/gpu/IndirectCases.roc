import rbgpu.Cpu
import rbgpu.Rg
import rbgpu.Words
import Rec

## The case of an indirect pass of `gpu`: a pass appends the slots whose value is a multiple of
## 3 to an event stream, `Rg.groups_kernel` turns the count into workgroups, and an `Indirect`
## pass writes `2 slot + 1` for each event. A tally counts the invocations that ran, so the GPU
## must take the workgroups of the words, as the CPU does. The order of an `Append` stream is
## loose: the case compares the out stream, the tally and the params, not the event stream.
IndirectCases :: [].{}

capacity : U32
capacity = 256

lines : List(Str) -> Str
lines = |ls| Str.join_with(ls, "\n")

emit_source : Str
emit_source = lines([
	"@group(0) @binding(0) var<storage, read> values : array<u32>;",
	"@group(0) @binding(1) var<storage, read_write> count : array<atomic<u32>>;",
	"@group(0) @binding(2) var<storage, read_write> items : array<u32>;",
	"@compute @workgroup_size(64)",
	"fn main(@builtin(global_invocation_id) gid : vec3<u32>) {",
	"  let i = gid.x;",
	"  if (i >= arrayLength(&values)) {",
	"    return;",
	"  }",
	"  if (values[i] % 3u == 0u) {",
	"    let k = atomicAdd(&count[0], 1u);",
	"    if (k < arrayLength(&items)) {",
	"      items[k] = i;",
	"    }",
	"  }",
	"}",
])

emit_twin : Rg.Twin
emit_twin = |d, windows| {
	values = windows.get(0) ?? []
	n = values.len() // 4
	(count, items) = Words.each(
		d.groups,
		d.workgroup,
		(windows.get(1) ?? [], windows.get(2) ?? []),
		|(c, its), id| {
			i = id.x.to_u64()
			if i < n and Words.get(values, 4 * i) % 3 == 0 {
				k = Words.get(c, 0)
				(Words.set(c, 0, k + 1), if (4 * k.to_u64() < its.len()) Words.set(its, 4 * k.to_u64(), id.x) else its)
			} else {
				(c, its)
			}
		},
	)
	[values, count, items]
}

use_source : Str
use_source = lines([
	"@group(0) @binding(0) var<storage, read> count : array<u32>;",
	"@group(0) @binding(1) var<storage, read> items : array<u32>;",
	"@group(0) @binding(2) var<storage, read_write> out : array<u32>;",
	"@group(0) @binding(3) var<storage, read_write> tally : array<atomic<u32>>;",
	"@compute @workgroup_size(64)",
	"fn main(@builtin(global_invocation_id) gid : vec3<u32>) {",
	"  atomicAdd(&tally[0], 1u);",
	"  let k = gid.x;",
	"  if (k >= min(count[0], arrayLength(&items))) {",
	"    return;",
	"  }",
	"  let s = items[k];",
	"  out[s] = 2u * s + 1u;",
	"}",
])

use_twin : Rg.Twin
use_twin = |d, windows| {
	count = windows.get(0) ?? []
	items = windows.get(1) ?? []
	n = Words.get(count, 0).to_u64().min(items.len() // 4)
	(out, tally) = Words.each(
		d.groups,
		d.workgroup,
		(windows.get(2) ?? [], windows.get(3) ?? []),
		|(o, t), id| {
			t2 = Words.set(t, 0, Words.get(t, 0) + 1)
			k = id.x.to_u64()
			if k < n {
				s = Words.get(items, 4 * k)
				(Words.set(o, 4 * s.to_u64(), 2 * s + 1), t2)
			} else {
				(o, t2)
			}
		},
	)
	[count, items, out, tally]
}

kernel_of : Str, List(([Read, ReadWrite, Surface], U32)), Rg.Twin -> Rg.Kernel
kernel_of = |source, bindings, twin| {
	gpu: { contract: 1, source, entry: "main", workgroup: 64, bindings: bindings.map_with_index(|(access, stride), i| { slot: i.to_u32_wrap(), access, stride }) },
	twin,
}

kernels : List(Rg.Kernel)
kernels = [
	kernel_of(emit_source, [(Read, 4), (ReadWrite, 4), (ReadWrite, 4)], emit_twin),
	Rg.groups_kernel({ workgroup: 64, most: capacity }),
	kernel_of(use_source, [(Read, 4), (Read, 4), (ReadWrite, 4), (ReadWrite, 4)], use_twin),
]

# Streams: 0 values, 1 out, 2 tally. Params window 1: the workgroup words.
spec : Rg.Spec
spec = {
	capacity,
	streams: [{ stride: 4, doubled: Bool.False }, { stride: 4, doubled: Bool.False }, { stride: 4, doubled: Bool.False }],
	params_windows: 2,
	events: [{ stride: 4, cap: capacity, form: Append }],
	reads: [],
	latency: Fixed(1),
	max_steps: 1,
	stall_frames: 30,
	tag: 9,
}

graph : Rg.Graph
graph = {
	kernels,
	passes: [
		{ kernel: 0, binds: [Fixed(0), Count(0), Items(0)], items: Slots, repeat: 1 },
		Rg.groups_pass(1, Count(0), 1),
		{ kernel: 2, binds: [Count(0), Items(0), Fixed(1), Fixed(2)], items: Indirect({ window: 1, most: capacity }), repeat: 1 },
	],
}

# Steps with these values: (i * mul + add) % 97 for slot i.
case : Str, List({ mul : U32, add : U32 }) -> Str
case = |name, steps| {
	r = Cpu.start(spec, graph) ?? crash "start"
	ids = r.store.handles()
	# The buffers that the case compares: out, tally and params (handles 2, 3, 4).
	compared = ids.drop_first(1).take_first(3)
	var $store = r.store
	var $rec = Rec.new(r.cpu)
	var $frames = []
	for v in steps {
		pen = $store.put_range($rec, 0, 0, capacity)
		var $p = pen
		var $i = 0.U32
		while $i < capacity {
			$p = $p.u32(($i * v.mul + v.add) % 97)
			$i = $i + 1
		}
		(s, rec) = $store.step(r.compiled, $p)
		$store = s
		$frames = $frames.append(rec.frame(compared))
		$rec = rec.cleared()
	}
	cpu = $rec.executor()
	Rec.case({ name: "indirect ${name}", faults: cpu.faults().len(), kernels, buffers: Rec.zeroed(cpu, ids), frames: $frames, extra: "" })
}

expect {
	dbg case("a third, then all, then none", [{ mul: 7, add: 1 }, { mul: 0, add: 3 }, { mul: 0, add: 1 }])
	Bool.True
}
