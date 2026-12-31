# Mutants of the copy check for the cases of `game-bodies` (tests/copies/mutants.py).
MUTANTS = [
    (
        'Inline.take reads the result bytes after the clear of its writer',
        'packages/phys-cpu/Inline.roc',
        '({ world, out: out.clear(), arrivals: arrivals.clear() }, acc2)',
        'cleared = out.clear()\n\t\t({ world, out: cleared, arrivals: if (src.u32_at(0) == 0xFFFF_FFFF) arrivals else arrivals.clear() }, acc2)',
    ),
    (
        'Slots.remove makes a new list of slots',
        'packages/phys/Slots.roc',
        '({ slots: slots2, ring: ring2, head, count: count + 1, used, delay }, True)',
        '({ slots: slots2.fold(List.with_capacity(slots2.len()), |l, e2| l.append(e2)), ring: ring2, head, count: count + 1, used, delay }, True)',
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
