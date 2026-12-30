import Binding

## A set of bindings that is on or off (`Mapper.turn_on`). `Bindings.new` takes the contexts
## lowest first: a higher one takes its sources from the lower ones, and the first one is always
## on. A `modal` context hides every lower context while it is on (a pause menu).
##
## ```roc
## { name: "menu", modal: True, bindings: [Binding.on(Back, Key(Escape)).pressed()] }
## ```
Context(a) := { name : Str, modal : Bool, bindings : List(Binding(a)) }.{
	new : Str -> Context(a)
	new = |name| { name, modal: False, bindings: [] }

	modal : Context(a) -> Context(a)
	modal = |c| { name: c.name, modal: True, bindings: c.bindings }

	## Add an item. `line` is its line in the source file.
	own : Context(a), U32, item -> Context(a) where [item.to_context_part : item -> Binding(a)]
	own = |c, line, item| { name: c.name, modal: c.modal, bindings: c.bindings.append(item.to_context_part().at_line(line)) }
}
