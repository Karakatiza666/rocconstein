# Mutants of the copy check for the cases of `game` (tests/copies/mutants.py).
MUTANTS = [
    (
        'the store from before the step is read after it (kept in the turn)',
        'tests/copies/cases/game/app.roc',
        'draw(draw(sheet.clear(), g.user.rocks, alpha)',
        'draw(draw(sheet.clear(), game.user.rocks, alpha)',
    ),
    (
        'the rules keep the world from before a spawn',
        'tests/copies/cases/game/app.roc',
        '\tif g1.read(|w| w.rocks.len()) > 0 {\n\t\tg1\n',
        '\tif g1.read(|w| w.rocks.len()) > 0 {\n\t\tif (g.read(|w| w.shots.len()) == 7) g else g1\n',
    ),
]
