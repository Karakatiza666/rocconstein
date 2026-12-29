import text.Book
import Art

## The images and texts of the game, in three languages.
Words :: [].{

	book : Book.Spec
	book = {
		..Book.tiny,
		images: [
			pixels("ship", Art.ship),
			pixels("bolt", Art.bolt),
			pixels("heart", Art.heart),
			pixels("rock_large", Art.rock_large),
			pixels("rock_medium", Art.rock_medium),
			pixels("rock_small", Art.rock_small),
			Book.icon("fire", ButtonA),
			Book.icon("a", ButtonA),
			Book.icon("b", ButtonB),
			Book.icon("cross", Cross),
			Book.icon("stick", Stick),
			Book.icon("menu", Menu),
		],
		fonts: [{ name: "bold", source: Host({ family: "system-ui, sans-serif", weight: 700, chars: FromWords }), px: 48, spread: 6 }],
		inks: [{ name: "bold", font: "bold", outline: 0.09, outline_colour: 0xFF25_1418, soft: 0, min_px: 0, max_px: 0 }],
		words: ["score", "wave", "help_keys", "help_pad", "help_touch"].map(|key| { key, font: "bold" }),
	}

	bold : Book.InkId
	bold = Book.ink(Words.book, "bold")

	score : Book.Word
	score = Book.word(Words.book, "score")

	wave : Book.Word
	wave = Book.word(Words.book, "wave")

	help_keys : Book.Word
	help_keys = Book.word(Words.book, "help_keys")

	help_pad : Book.Word
	help_pad = Book.word(Words.book, "help_pad")

	help_touch : Book.Word
	help_touch = Book.word(Words.book, "help_touch")

	ship : Book.Image
	ship = Book.image(Words.book, "ship")

	bolt : Book.Image
	bolt = Book.image(Words.book, "bolt")

	heart : Book.Image
	heart = Book.image(Words.book, "heart")

	rock_large : Book.Image
	rock_large = Book.image(Words.book, "rock_large")

	rock_medium : Book.Image
	rock_medium = Book.image(Words.book, "rock_medium")

	rock_small : Book.Image
	rock_small = Book.image(Words.book, "rock_small")

	## The button in `help_pad`. `Show.show_as` gives it the picture of `a`, `b` or `cross`.
	fire : Book.Image
	fire = Book.image(Words.book, "fire")

	a : Book.Image
	a = Book.image(Words.book, "a")

	b : Book.Image
	b = Book.image(Words.book, "b")

	cross : Book.Image
	cross = Book.image(Words.book, "cross")

	## The sign of the pause on a touch screen.
	menu : Book.Image
	menu = Book.image(Words.book, "menu")

	Language := [English, Arabic, Hindi].{
		is_eq : _

		## The language with this BCP 47 code. The default is English.
		of_code : Str -> Language
		of_code = |code|
			match code {
				"ar" => Arabic
				"hi" => Hindi
				_ => English
			}

		text : Language, Str -> Str
		text = |language, key|
			match language {
				English => Words.english(key)
				Arabic => arabic(key)
				Hindi => hindi(key)
			}
	}

	english : Str -> Str
	english = |key|
		match key {
			"score" => "Score {n}"
			"wave" => "Wave {n}"
			"help_keys" => "Arrows to move, Space to shoot 🚀"
			"help_pad" => "{stick} to move, {fire} to shoot 🚀"
			"help_touch" => "Drag left to move, hold right to shoot 🚀"
			"play" => "Play"
			"again" => "Play again"
			"resume" => "Resume"
			"paused" => "Paused"
			"over" => "Game over"
			_ => key
		}
}

arabic : Str -> Str
arabic = |key|
	match key {
		"score" => "النقاط {n}"
		"wave" => "الموجة {n}"
		"help_keys" => "الأسهم للحركة والمسافة للإطلاق"
		"help_pad" => "{stick} للحركة و {fire} للإطلاق"
		"help_touch" => "اسحب يسارًا للحركة واضغط يمينًا للإطلاق"
		"play" => "ابدأ"
		"again" => "العب مرة أخرى"
		"resume" => "متابعة"
		"paused" => "متوقف"
		"over" => "انتهت اللعبة"
		_ => key
	}

hindi : Str -> Str
hindi = |key|
	match key {
		"score" => "अंक {n}"
		"wave" => "लहर {n}"
		"help_keys" => "चलने के लिए तीर, दागने के लिए स्पेस"
		"help_pad" => "{stick} से चलें, {fire} से दागें"
		"help_touch" => "चलने के लिए बाएँ खींचें, दागने के लिए दाएँ दबाएँ"
		"play" => "खेलें"
		"again" => "फिर से खेलें"
		"resume" => "जारी रखें"
		"paused" => "रुका हुआ"
		"over" => "खेल समाप्त"
		_ => key
	}

pixels = |name, handle| Book.pixels(Book.packed(name, handle))
