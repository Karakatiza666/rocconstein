# refused: closing over a var
app [main!] {
	roc: "nightly-2026-12-28-23ebd0a",
}

main! = |_| {
	var $rows = [1.U64, 2]
	put = |x| $rows.set(0, x) ?? []
	$rows = put(7)
	Ok({})
}
