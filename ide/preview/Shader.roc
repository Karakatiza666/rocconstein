## What a WGSL file offers, for the preview: its entry points and its bindings. The compiler of the
## device says whether the file is right.
Shader :: [].{

	## One line for each entry point and each binding, in the order of the text.
	facts : Str -> List(Str)
	facts = |source| {
		text = without_comments(source)
		stages = ["compute", "vertex", "fragment"].join_map(|stage| text.split_on("@${stage}").drop_first(1).map(|after| entry(stage, after)))
		stages.concat(text.split_on("@group(").drop_first(1).map(binding))
	}

	## The text for the compiler. The entry point `check` makes it read the whole file with no need of
	## a pipeline that fits the others. It is at the end, so the lines of the file keep their numbers.
	checked : Str -> Str
	checked = |source| "${source}\n@compute @workgroup_size(1) fn ${check}() {}\n"

	## The name of the entry point of `checked`.
	check : Str
	check = "preview_of_the_ide"

	## The line and the sentence of a message of the compiler. Line 0: the message names none.
	problem : Str -> { line : U64, text : Str }
	problem = |message| {
		lines = message.split_on("\n").map(|l| l.trim()).keep_if(|l| l != "")
		place = lines.find_first(|l| l.contains("wgsl:")) ?? ""
		digits = (place.split_on("wgsl:").get(1) ?? "").to_utf8().keep_until(|b| b < '0' or b > '9')
		# The last line with "error: " is the inner one: "Shader '' parsing error: expected `;`".
		inner = lines.find_last(|l| l.contains("error: ")) ?? (lines.first() ?? "")
		sentence = if (inner.contains("error: ")) Str.join_with(inner.split_on("error: ").drop_first(1), "error: ") else inner
		{ line: U64.from_str(Str.from_utf8_lossy(digits)) ?? 0, text: sentence.trim() }
	}
}

entry : Str, Str -> Str
entry = |stage, after| {
	head = after.split_on("{").first() ?? ""
	name = ((head.split_on("fn ").get(1) ?? "").split_on("(").first() ?? "").trim()
	size = (head.split_on("@workgroup_size(").get(1) ?? "").split_on(")").first() ?? ""
	if (size == "") "${stage} ${name}" else "${stage} ${name}, workgroup ${size}"
}

binding : Str -> Str
binding = |after| {
	head = after.split_on(";").first() ?? ""
	group = head.split_on(")").first() ?? ""
	number = (head.split_on("@binding(").get(1) ?? "").split_on(")").first() ?? ""
	declared = (head.split_on("var").drop_first(1) |> Str.join_with("var")).split_on("\n").map(|l| l.trim()) |> Str.join_with(" ")
	"group ${group.trim()}, binding ${number.trim()}: ${declared.trim()}"
}

# Comments of `//` and `/* */`. Those of the second kind can be inside each other.
without_comments : Str -> Str
without_comments = |source| {
	bytes = source.to_utf8()
	var $out = List.with_capacity(bytes.len())
	var $depth = 0.U64
	var $is_line = False
	var $i = 0.U64
	while $i < bytes.len() {
		b = bytes.get($i) ?? 0
		pair = (b, bytes.get($i + 1) ?? 0)
		if $is_line {
			if b == '\n' {
				$is_line = False
				$out = $out.append(b)
			}
			$i = $i + 1
		} else if pair == ('/', '*') {
			$depth = $depth + 1
			$i = $i + 2
		} else if $depth > 0 {
			if pair == ('*', '/') {
				$depth = $depth - 1
				$i = $i + 2
			} else {
				$i = $i + 1
			}
		} else if pair == ('/', '/') {
			$is_line = True
			$i = $i + 2
		} else {
			$out = $out.append(b)
			$i = $i + 1
		}
	}
	Str.from_utf8_lossy($out)
}

expect without_comments("a // @compute\nb /* x /* y */ @vertex */ c") == "a \nb  c"

expect Shader.facts("// @compute fn no() {}\n@group(0) @binding(1) var<storage, read> items : array<f32>;\n@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) id : vec3u) {}\n@fragment\nfn paint() -> @location(0) vec4f { return vec4f(1); }") == [
	"compute main, workgroup 8, 8",
	"fragment paint",
	"group 0, binding 1: <storage, read> items : array<f32>",
]

expect Shader.problem("Validation Error\n\nCaused by:\n  Shader '' parsing error: expected ';'\n    ┌─ wgsl:12:5\n") == { line: 12, text: "expected ';'" }
