import cpu.Inline
import phys.Phys
import phys.Sim
import phys.Wire

## For the tests of this package only, not exposed: an `Inline` world whose results come when the
## mail says so. It keeps the batches.
Slow :: { inner : Inline, batches : List(List(U8)) }.{

	## `Open`: all results that wait. `Shut`: none.
	Mail : [Open, Shut]

	start : Phys.Config -> Sim(Slow)
	start = |config| Sim.start(config, { inner: Inline.new([]), batches: [] }) ?? crash "refused"

	caps : Slow -> Phys.Caps
	caps = |b| b.inner.caps()

	send : Slow, p, U64, List(U8) -> (Slow, p)
	send = |b, pen, step, batch| {
		(inner, pen2) = b.inner.send(pen, step, batch)
		({ inner, batches: b.batches.append(batch) }, pen2)
	}

	take : Slow, Slow.Mail, a, (a, Wire.Arrival, Wire.Bytes -> a) -> (Slow, a)
	take = |b, mail, acc, f|
		if mail == Shut {
			(b, acc)
		} else {
			(inner, acc2) = b.inner.take({}, acc, f)
			({ ..b, inner }, acc2)
		}

	## The slots that each batch spawns and removes.
	changes : Sim(Slow) -> List({ added : List(U32), removed : List(U32) })
	changes = |sim| sim.backend_of().batches.map(|batch| changes_from(batch, Wire.first_record, { added: [], removed: [] }))
}

changes_from : List(U8), U64, { added : List(U32), removed : List(U32) } -> { added : List(U32), removed : List(U32) }
changes_from = |batch, at, found|
	match Wire.next(batch, at) {
		Next(Spawn(s), end) => changes_from(batch, end, { ..found, added: found.added.append(s.slot) })
		Next(Remove(r), end) => changes_from(batch, end, { ..found, removed: found.removed.append(r.slot) })
		Next(_, end) => changes_from(batch, end, found)
		_ => found
	}
