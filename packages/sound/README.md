# sound

What a game wants to hear, as commands of the audio mixer of the host. The package imports no host. `finish` posts one list to the port of `Audio.open!` of roc-boink core.

| Module | Content |
| --- | --- |
| `Sound` | A sound of a pack with its manner of play, made as a constant |
| `Mix` | The buses of the mixer, a tree from the master bus |
| `Speakers` | The voices that play: cues of the simulation, sounds of entities, music, buses, the ear |

## Use

```roc
boom : Sound
boom = Sound.of(Props.boom).vary(0.1).near(4).far(200).priority(200)

# The cue type of the game says how each cue sounds.
Cue := [Boom({ x : F32, y : F32, z : F32 })].{
    index : Cue -> U64
    index = |_| 0

    sound : Cue -> Speakers.Say
    sound = |c| match c {
        Boom(at) => Say(boom, At3(at))
    }
}

# In the load task.
audio = Audio.open!(io, Mix.standard.bytes())?
speakers = Speakers.new({ voices: 64 }).on_port(audio.port())

# Each frame that draws.
(speakers2, pen2) = speakers
    .begin(clock)
    .hear3(camera)
    .take(library, state.cues)
    .batch3(library, 0, w.trucks, Game.alpha(state))
    .music(library, 0, Track(calm, { fade_ns: 1000000000, start: Now }))
    .bus(Effects, { gain: volume, lowpass_hz: 0, paused: False })
    .finish(pen)
```

`camera` is the `math.Camera` that the picture uses (`Deep(camera)` of `stage`). A 2D game calls `hear_picture`: the picture is 40 units wide for the sounds, whatever the unit of the plane, so `near` and `far` count in these units. `hear2` takes the places as they are.

A game whose rules also run on a server or in tests keeps the sounds out of its cue type: `.take_with(library, state.cues, |cue| ..)` has the function `sound` apart.

`clock` joins the times of the frame, the audio words of `Frame.Input` and the tick of the game. `pen` is any value with `post : p, U32, U64, List(U8) -> p`, such as the `Encoder` of roc-boink core. The adapter `roc-boink/rocco` does both.

## Voices

| Kind | Starts | Ends |
| --- | --- | --- |
| Cue (`take`) | `lead` after the end of its step, one step by default | with the clip, or when a rollback takes the cue back |
| Entity (`batch`, `batch3`) or `hold`, with `loop` | when the clip is loaded and the mixer runs | when nothing names it, or past `far` |
| Entity or `hold`, without `loop` | once | with the clip, or when nothing names it. It plays again after a frame that does not name it |
| Music (`music`) | when the clip is loaded | at a change of the deck, with a crossfade |

- A cue never loops. `Sound.loop` counts for named sounds and music.
- The identity of a cue is that of `Cues`, so a rollback that repeats its steps changes nothing.
- The table has room for the `voices` of `new`. When it is full, a voice gives way: the lowest priority, then the quietest, then the oldest. A new cue takes the place of an equal voice. A new named voice must be a quarter louder, so two entities do not take turns.
- `Sound.limit`, distance, pan, filters and fades are the work of the mixer.
- A new `epoch` of the mixer sends the loops, the music, the buses and the ear again. It does not repeat other sounds.

## Buses

`Mix.standard` has the master bus 0, `Effects` 1, `Music` 2 (gain 0.6), `Voice` 3 and `Ui` 4. A game with other buses builds a tree with `Mix.Bus.feed`. A name of a bus, as in `Mix.Bus.new.called("weather")`, gives the bus for a sound: `Sound.of(Props.rain).on(mix.bus("weather"))`. Without a name it is `Bus(n)`. A bus has the number of its place in the tree, where a bus comes before the buses that feed it.

## Golden lists

[`golden.txt`](golden.txt) has one command list per line: a name and the bytes. The tests of this package compare them with what `Speakers` and `Mix` post, and the tests of a mixer can read the same file.

## Limits

| Limit | Value |
| --- | --- |
| Voices of one `Speakers` | 1,024 |
| Music decks | 4 |
| Buses that `Speakers.bus` can set | 32 |
| Stores of `batch` | 63 tags |
| Named sounds that have ended and are still named | 1,024. Past this, an ended sound keeps its place in the table, and can start again when another takes it |
| Search of a voice by its entity | linear in the voices of the table |

Allocations per frame after the first frames: 0, with 64 voices and 1,000 or 10,000 entities that have a voice (`tests/copies/cases/sound`, x64 and wasm32).

## Determinism

`Speakers` only reads the world. It lives outside it and is not part of a snapshot. Its changes of gain and pitch (`Sound.vary`) come from the identity of the voice, so a repeated step sounds the same. A simulation step must not read the audio words of a frame, because they differ between machines.
