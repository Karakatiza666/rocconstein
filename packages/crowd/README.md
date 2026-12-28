# crowd

Flow fields to 1 to 4 goal sets and steering of agents along them, on the GPU.

## Limits

| Limit | Value |
| --- | --- |
| Agents | 8,192 |
| Field side | at most 256 cells |
| Neighbour cells | at most 65,536 |
| Neighbours | each agent tests at most 32 agents in each of 9 cells |
| Goal sets | 1 to 4 |
| New goals | settle over some steps; restart the field after a change of cells |

## Draw

`Streams.stream` of `draw` draws the agents from the stream of the store. The stream has two buffers. A load task makes a group (`Streams.stream_group`) for each buffer of `Steer.agent_buffers`. A frame takes the group of the buffer that `store.current(Steer.agents_stream(cfg))` names. `examples/crowd` shows both.

```roc
s2 = Streams.stream(s1, streams, handles, library, {
	group,
	offset: 0,
	count: agents,
	layout: Steer.layout(cfg),
	look: Look.capsule(0.3, 0.5, 0xFF28_96FF),
	casts: Bool.True,
	# The corner of the field in the world, and the height of the middle of an agent
	origin: { x: -96, y: 0.8, z: -72 },
})
```

An agent has no rotation, so a model that has a front does not turn to where it goes.

## Determinism

| Compared | `Field` | `Steer` |
| --- | --- | --- |
| Two runs on one GPU and driver | the same bits | the same bits |
| Two different GPUs | the same bits | not the same bits. The last bits differ, and the difference grows with the steps |
| A GPU and the CPU executor | the same bits | as for two GPUs. The bits are equal on SwiftShader, which rounds as the CPU does |

On every GPU, an agent stays in the field and below its speed limit. In `tests/gpu`, the agents on an AMD RDNA 3 GPU stay within 1 mm of the CPU for 40 steps. `Settle` reads one count back, with the latency of the config.

## Measured capacity

The count that fits 2 ms of GPU compute time per step on one AMD RDNA3 integrated GPU. See "Measured capacity" in the root README for the method.

| Item | Count | Scene and settings |
| --- | --- | --- |
| Agents, settled field | 8,192 in 0.5 ms (the limit) | `examples/crowd`: a grid of 192 by 144 cells, 8 relax passes |
| Agents, field relaxed each step | 8,192 in 1.2 ms (the limit) | the same |
