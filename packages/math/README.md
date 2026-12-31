# math

Vectors, quaternions, poses, matrices, a camera with its culling planes and pointer rays, std140 packers, and `sin`, `cos`, `atan2`, `sqrt`. `Random` gives the random number of a key:

```roc
dice = |salt| Random.at({ seed: tick, key: soldier, salt })
hits = dice(1).unit() < 0.3          # 0 to 1
harm = 5 + dice(2).below(6)          # 5 to 10
```

The same key gives the same number, so the world holds no state for it, and the order of the soldiers does not matter.

## Limits

| Limit | Value |
| --- | --- |
| `sin`, `cos` | `abs(x)` at most 16777216 (2^24); NaN outside it |
| `atan2` | every pair without NaN |
| Error of `sin`, `cos`, `atan2` | at most 0.501 ulp; `sqrt` is correctly rounded |
| `Random` | 32 bits for a key of three `U32`. Two keys can have the same number. Not for secrets |
| Camera pitch | at most 1.55 radians up or down |

## Determinism

`Math`, `Random` and the vector types give the same bits on every target. They call no platform libm and use no fused multiply-add.
