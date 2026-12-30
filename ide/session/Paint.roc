import core.Editor
import rocl.Lex

## The colours of Roc and `.rocl` text, from the tokens of `rocl.Lex`.
Paint :: [].{

	spans : List(U8) -> List(Editor.Span)
	spans = |src| {
		var $spans = List.with_capacity(src.len() // 8)
		var $open = []
		var $at = 0
		while $at < src.len() {
			line = Lex.line(src, $at, $open)
			for token in line.tokens {
				match look(src, token) {
					Ok(l) => {
						$spans = $spans.append({ start: token.at, end: token.at + token.len, look: l })
					}
					Err(Plain) => {}
				}
			}
			$open = line.open
			$at = line.next
		}
		$spans
	}
}

look : List(U8), Lex.Token -> Try(Editor.Look, [Plain])
look = |src, token|
	match token.kind {
		Word =>
			if Lex.is_keyword(Str.from_utf8_lossy(Lex.bytes(src, token))) {
				Ok(Keyword)
			} else if src.get(token.at + token.len) == Ok('(') {
				Ok(Function)
			} else {
				Err(Plain)
			}
		Upper => Ok(Type)
		Number => Ok(Number)
		Text => Ok(String)
		Char => Ok(String)
		Comment => Ok(Comment)
		Op =>
			match src.get(token.at) {
				Ok('.') | Ok(',') if token.len == 1 => Err(Plain)
				_ => Ok(Operator)
			}
		Ref => Ok(Constant)
		Var => Ok(Constant)
		Open => Err(Plain)
		Close => Err(Plain)
	}

expect {
	src = "lamp = Thing.at(1, \"a\") # b".to_utf8()
	Paint.spans(src).map(|s| (s.start, s.end, s.look)) == [(5, 6, Operator), (7, 12, Type), (13, 15, Function), (16, 17, Number), (19, 22, String), (24, 27, Comment)]
}
