## A site's row: its closure's captured variables (Scope.free_in), each
## with its type and what kind of value it is, and the site's class.
##   easy:   every capture is plain data.
##   medium: a capture's type holds the code type (the closure's result's
##           element, `Assembly.Statement`), and it is a local definition,
##           which would move into the emitter's arm; its own free variables
##           are followed, recursively, and said.
##   hard:   a capture is a function, has no type, or holds code and is a
##           parameter or a pattern's; or the closure sits inside a helper
##           closure (`arithmetic = |operation| ...`); or it was not found.
import Scope
import Sites
import Typing
import lib.Tree

Inventory := [].{

	## A capture: its name, its type as the checker writes it (`?` for
	## none), and what kind of value that is.
	Capture : { name : Str, type : Str, kind : [Data, Code, Function, Untyped] }

	## One site's row.
	Row : {
		path : Str,
		line : U64,
		function : Str,
		closure : Str,
		in_place : Bool,
		helpers : List(Str),
		captures : List(Inventory.Capture),
		moved : List(Str),
		moved_all_easy : Bool,
		class : Str,
		class_by_captures : Str,
		reasons : List(Str),
		binding : Str,
		code_type : Str,
	}

	## The row of a site of the file at `path`.
	row_of : { path : Str, nodes : List(Tree.Node), types : Typing.Types }, Sites.Site -> Inventory.Row
	row_of = |file, site| {
		closure_text = match site.closure {
			InPlace(_) => "in place"
			Named({ names, place }) => "named ${Str.join_with(names, " -> ")} (line ${Tree.node_at(file.nodes, place).line.to_str()})"
			Unresolved(why) => "unresolved: ${why}"
		}
		binding = match site.closure {
			Named({ names, .. }) => names.first() ?? ""
			_ => site.helpers.last() ?? ""
		}
		base = {
			path: file.path,
			line: site.line,
			function: site.function,
			closure: closure_text,
			in_place: match site.closure {
				InPlace(_) => Bool.True
				_ => Bool.False
			},
			helpers: site.helpers,
			captures: [],
			moved: [],
			moved_all_easy: Bool.True,
			class: "hard",
			class_by_captures: "hard",
			reasons: [],
			binding: if binding.starts_with("<") {
				""
			} else {
				binding
			},
			code_type: "",
		}
		match Sites.lambda_of(site.closure) {
			Err(_) => { ..base, reasons: [closure_text] }
			Ok(lambda) => {
				code_type = code_type_of(file, site.call)
				look = { file, top: site.top, code_type }
				uses = Scope.free_in(file.nodes, { inside: lambda, top: site.top })
				captures = uses.map(|use| capture_of(look, use))
				var $reasons = []
				var $moved = []
				var $all_easy = Bool.True
				var $holds_code = Bool.False
				for capture in captures {
					when = |kind| capture.kind == kind
					if when(Function) {
						$reasons = $reasons.append("`${capture.name}` is a function")
					} else if when(Untyped) {
						$reasons = $reasons.append("`${capture.name}` has no type")
					} else if when(Code) {
						$holds_code = Bool.True
					}
				}
				for use in uses {
					if capture_of(look, use).kind == Code {
						followed = moved_of(look, use, [])
						if followed.movable {
							$moved = $moved.concat(followed.lines)
							$all_easy = $all_easy and followed.all_easy
						} else {
							$reasons = $reasons.append("`${use.name}` holds code and is a parameter or a pattern's")
						}
					}
				}
				by_captures = if !($reasons.is_empty()) {
					"hard"
				} else if $holds_code {
					"medium"
				} else {
					"easy"
				}
				nested = site.helpers.map(|helper| "inside closure `${helper}`")
				class = if nested.is_empty() {
					by_captures
				} else {
					"hard"
				}
				{ ..base, captures, moved: $moved, moved_all_easy: $all_easy, class, class_by_captures: by_captures, reasons: $reasons.concat(nested), code_type }
			}
		}
	}
}

## What a lookup needs: the file, the top-level function's lambda, and the
## code type.
Look : { file : { path : Str, nodes : List(Tree.Node), types : Typing.Types }, top : U64, code_type : Str }

## The code type: the element of the list the call returns, as the checker
## writes the call's type (`List(Assembly.Statement)` gives
## `Assembly.Statement`), or `""` when it gave none. The call's, not the
## closure's: a closure's own type is often the tag union its body builds.
code_type_of : { path : Str, nodes : List(Tree.Node), types : Typing.Types }, U64 -> Str
code_type_of = |file, lambda|
	match Typing.type_of(file.types, file.path, Tree.node_at(file.nodes, lambda), Expression) {
		Ok(written) => {
			result = written.split_on("-> ").last() ?? ""
			if result.starts_with("List(") and result.ends_with(")") {
				result.drop_prefix("List(").drop_suffix(")")
			} else {
				result
			}
		}
		Err(_) => ""
	}

## A use's capture: its type at the use, or else at its binder.
capture_of : Look, Scope.Use -> Inventory.Capture
capture_of = |look, use| {
	types = look.file.types
	at_use = Typing.type_of(types, look.file.path, Tree.node_at(look.file.nodes, use.place), Expression)
	at_binder = |{}| Typing.type_of(types, look.file.path, Tree.node_at(look.file.nodes, use.binder.place), Pattern)
	written = match at_use {
		Ok(found) => Ok(found)
		Err(_) => at_binder({})
	}
	match written {
		Ok(type) => { name: use.name, type, kind: kind_of(type, look.code_type) }
		Err(_) => { name: use.name, type: "?", kind: Untyped }
	}
}

## What kind of value a type is: a function's (an arrow anywhere in it), one
## holding the code type, or plain data.
kind_of : Str, Str -> [Data, Code, Function, Untyped]
kind_of = |type, code_type|
	if type.contains("->") or type.contains("=>") {
		Function
	} else if code_type != "" and holds_name(type, code_type) {
		Code
	} else {
		Data
	}

## Whether `type` names `name` whole: not as the start of a longer name.
holds_name : Str, Str -> Bool
holds_name = |type, name| {
	pieces = type.split_on(name)
	pieces.drop_first(1).any(
		|after| {
			next = after.to_utf8().first() ?? ' '
			!((next >= 'a' and next <= 'z') or (next >= 'A' and next <= 'Z') or (next >= '0' and next <= '9') or next == '_')
		},
	)
}

## A capture holding code followed into its definition: a line for it and
## for each capture of its own that holds code, whether every capture down
## the chain is plain data, and whether it can move at all (a definition,
## not a parameter or a pattern's).
moved_of : Look, Scope.Use, List(Str) -> { lines : List(Str), all_easy : Bool, movable : Bool }
moved_of = |look, use, seen|
	match use.binder.how {
		Definition(decl) => {
			nodes = look.file.nodes
			value = Tree.last_kid(Tree.node_at(nodes, decl))
			inner = Scope.free_in(nodes, { inside: value, top: look.top })
			var $parts = []
			var $lines = []
			var $all_easy = Bool.True
			for inner_use in inner {
				capture = capture_of(look, inner_use)
				when = |kind| capture.kind == kind
				if when(Data) {
					$parts = $parts.append(inner_use.name)
				} else if when(Code) and !(seen.contains(inner_use.name)) {
					$parts = $parts.append("${inner_use.name} (code)")
					deeper = moved_of(look, inner_use, seen.append(use.name))
					$lines = $lines.concat(deeper.lines)
					$all_easy = $all_easy and deeper.all_easy and deeper.movable
				} else {
					$parts = $parts.append("${inner_use.name} (${kind_word(capture.kind)})")
					$all_easy = Bool.False
				}
			}
			line = "${use.name} = {${Str.join_with($parts, ", ")}}"
			{ lines: [line].concat($lines), all_easy: $all_easy, movable: Bool.True }
		}
		_ => { lines: [], all_easy: Bool.False, movable: Bool.False }
	}

## A kind's word in a row.
kind_word : [Data, Code, Function, Untyped] -> Str
kind_word = |kind|
	match kind {
		Data => "data"
		Code => "code"
		Function => "function"
		Untyped => "no type"
	}
