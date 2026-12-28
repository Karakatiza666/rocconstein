import draw.Pen
import stage.Stage

## Takes the bytes of a pen with a forged key: a record is not a `Key`.
User :: [].{
	steal : Pen -> Stage.Bytes
	steal = |pen| pen.done({})
}
