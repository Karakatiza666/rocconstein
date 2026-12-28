import draw.Pen
import draw.Key
import stage.Stage

## Takes the bytes of a pen with a key of its own: draw does not expose `Key`.
User :: [].{
	steal : Pen -> Stage.Bytes
	steal = |pen| pen.done(Key.make({}))
}
