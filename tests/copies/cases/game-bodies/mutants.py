# Mutants of the copy check for the cases of `game-bodies` (tests/copies/mutants.py).
MUTANTS = [
    (
        'Inline.take reads the result bytes after the clear of its writer',
        'packages/phys-cpu/Inline.roc',
        '({ world, out: out.clear(), arrivals: arrivals.clear() }, acc2)',
        'cleared = out.clear()\n\t\t({ world, out: cleared, arrivals: if (src.u32_at(0) == 0xFFFF_FFFF) arrivals else arrivals.clear() }, acc2)',
    ),
    (
        'Slots.remove tests the whole value first, so each removal copies the lists',
        'packages/phys/Slots.roc',
        '\tremove = |all, key, step| {\n\t\t{ slots, ring,',
        '\tremove = |all, key, step| if (!all.live(key)) (all, False) else {\n\t\t{ slots, ring,',
    ),
    (
        'Owners.fill gets the store alone',
        'packages/game/Owners.roc',
        [
            ('Game.Lens(w, Owners(k), Store.Both(Store(e), {}), {}), (w', 'Game.Lens(w, Owners(k), Store(e), {}), (w'),
            ('{ r: g.read(all), q: {}, pad: [] }, |{ slots, filled: _ }, { r: store, .. }|', 'g.read(all), |{ slots, filled: _ }, store|'),
        ],
    ),
    (
        'the store stays in the record while the world changes',
        'packages/game/Bodies.roc',
        '|s, empty| (empty, s))',
        '|s, _| (s, s))',
    ),
    (
        'no message for a missing drive',
        'packages/game/Bodies.roc',
        'Followed => crash "${name}: the bodies were followed',
        'Followed if name == "" => crash "${name}: the bodies were followed',
    ),
    (
        'no message for a missing follow',
        'packages/game/Bodies.roc',
        'if stage == Driven {',
        'if stage == Driven and name == "" {',
    ),
    (
        'no message for a store that is not in stores',
        'packages/game/Bodies.roc',
        'Dead => crash',
        'Dead if name == "" => crash',
    ),
    (
        'no message without both phases',
        'packages/game/Tie.roc',
        'if n >= most_asks {',
        'if n >= 100 * most_asks {',
    ),
    (
        'no message for a missing fill',
        'packages/game/Owners.roc',
        'if !owners.filled {',
        'if !owners.filled and owners.slots.len() == 0 {',
    ),
]
