# Art of banners

All models are our own. `python3 -I make/figures.py` writes the figures and `python3 -I make/buildings.py` the buildings. The same script gives the same bytes. License: that of this repository.

| File | Content |
| --- | --- |
| `foot/foot.glb` | pikeman, musketeer, officer, drummer and peasant on 16 joints, with the clips stand, walk, run, march, aim, fire, reload, strike, fall, work and drum |
| `horse/horse.glb` | a rider with his horse, with the clips stand, walk, run, strike and fall |
| `houses/houses.glb` | 13 buildings for each nation (`v_` for Veldany, `k_` for Karsk), the sails of the mills, the scaffold and the ground of a building that is being built, rubble, a field, deposits, stones, trees and the loads of peasants |

Each figure has three levels of detail with at most 600, 192 and 50 triangles. The attribute `_TEAM` of a vertex says how much of the colour of the team it takes.

A building has at most 1,200 triangles.
