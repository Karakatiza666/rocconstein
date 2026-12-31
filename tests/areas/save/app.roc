# The save of an `areas` map through MsgPack, as a section of `save` writes it: a changed kind
# with a name in it and laid areas with owned ones. The words are the length in bytes and 1
# when the map that is read back answers as the one that was saved. Run by tests/areas/run.sh.
app [main!] {
	areas: "../../../packages/areas/main.roc",
	msgpack: "https://github.com/Karakatiza666/roc-msgpack/releases/download/0.2.0/E6yMhatM66Dj56HTe7vbwK8dFng3hW2DaT8PmB3Z11Mk.tar.zst",
	pf: platform "../../determinism/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../packages/scene/main.roc",
}

import pf.Out
import areas.Areas
import msgpack.MsgPack
import scene.Ref

Kind : [Floor, Alarm({ opens : Ref }), Water]

main! : U32 => {}
main! = |seed| {
	map : Areas.Built(Kind)
	map = Areas.new({ side: 64, below: Floor }).add([Areas.circle(Water, 20, 20, 4).named(Ref.of("pond"))]).build()
	played = map.set(Ref.of("pond"), Alarm({ opens: Ref.of("pond") })).lay(Areas.line(Water, 2, [(4, 40), (50, 40)]).round(4).add([Areas.outline(Floor, [(8, 38), (12, 38), (12, 42)])]))
	bytes = MsgPack.encode(played.saved())
	Out.emit!(bytes.len())
	read : Try(Areas.Saved(Kind), _)
	read = MsgPack.parse(bytes)
	match read {
		Ok(saved) =>
			match map.restore(saved) {
				Ok(again) => Out.emit!(if (again.at({ x: 20, z: 20 }) == played.at({ x: 20, z: 20 }) and again.len() == played.len() and seed >= 0) 1 else 2)
				Err(_) => Out.emit!(3)
			}
		Err(_) => Out.emit!(4)
	}
}
