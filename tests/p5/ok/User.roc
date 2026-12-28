import draw.Pen
import rb.Store
import text.Book

## What a draw function may do: write a sprite. This one must check.
User :: [].{
	draw : Pen, Store.Pose -> Pen
	draw = |pen, at| pen.sprite({ image: Book.white, w: 4, h: 4, tint: 0xFFFF_FFFF }, at)
}
