import scene.Ref

## What the things of the depot are for the game.
Kind := [
	Start,
	Post,
	Guard({ from : Ref, to : Ref }),
	Gate,
	Crate({ hp : U32 }),
	Coin,
	Lamp,
].{
	encoder_for : _
	parser_for : _
}
