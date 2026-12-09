## A site's row: its closure's captured variables (Scope.free_in), each
## with its type (the declared one where a signature gives it, Declared, or
## else the checker's) and what kind of value it is, and the site's class.
##   easy:   every capture is plain data.
##   medium: a capture's type holds the code type (the element of the list
##           the call returns, `Assembly.Statement`), and it is a local
##           definition, which moves into the emitter's arm with it.
##   helper: a capture is a local helper function, which moves the same way.
##   hard:   a capture has no type, or holds code or is a function and is a
##           parameter or a pattern's (it can't move); or a definition that
##           would move captures, followed down, one of those; or the
##           closure was not found.
## A moving definition's own captures are followed down: each must be plain
## data or another local definition that moves. A closure inside a helper
## closure (`arithmetic = |operation| ...`) is said in a note, not classed.
import Aliases
import Declared
import Scope
import Sites
import Typing
import lib.Tree

Inventory := [].{

	## A capture: its name, its type (`?` for none), whether a signature
	## declares it, and what kind of value that is.
	Capture : { name : Str, type : Str, declared : Bool, kind : [Data, Code, Function, Untyped] }

	## One site's row. For the rewrite: the closure's lambda (0 when not
	## found), the call's arguments, the payload (the data captures of the
	## closure and of every definition that moves, each once), the definitions
	## that move, in the text's order, and the named closure's definitions.
	Row : {
		lambda : U64,
		arguments : List(U64),
		payload : List(Inventory.Capture),
		moved_decls : List(U64),
		named_decls : List(U64),
		path : Str,
		line : U64,
		function : Str,
		closure : Str,
		in_place : Bool,
		helpers : List(Str),
		captures : List(Inventory.Capture),
		moved : List(Str),
		class : Str,
		reasons : List(Str),
		binding : Str,
		code_type : Str,
	}

	## The row of a site of the file at `path`.
	## `declared_code` is the code type the called function's signature
	## gives, `""` for none.
	## `aliases` are the types the file can see (Aliases), by which a
	## capture's type is looked through for code and written as the file
	## can write it.
	row_of : { path : Str, nodes : List(Tree.Node), types : Typing.Types }, Aliases.Table, Sites.Site, Str -> Inventory.Row
	row_of = |file, aliases, site, declared_code| {
		closure_text = match site.closure {
			InPlace(_) => "in place"
			Named({ names, place, .. }) => "named ${Str.join_with(names, " -> ")} (line ${Tree.node_at(file.nodes, place).line.to_str()})"
			Unresolved(why) => "unresolved: ${why}"
		}
		binding = match site.closure {
			Named({ names, .. }) => names.first() ?? ""
			_ => site.helpers.last() ?? ""
		}
		base = {
			lambda: 0,
			arguments: site.arguments,
			payload: [],
			moved_decls: [],
			named_decls: match site.closure {
				Named({ decls, .. }) => decls
				_ => []
			},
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
			class: "hard",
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
				checked_code = code_type_of(file, site.call)
				code_type = if declared_code != "" {
					declared_code
				} else {
					checked_code
				}
				look = { file, aliases, top: site.top, code_types: [declared_code, checked_code].keep_if(|text| text != "") }
				uses = Scope.free_in(file.nodes, { inside: lambda, top: site.top })
				var $captures = []
				var $reasons = []
				var $moved = []
				var $has_code = Bool.False
				var $has_helper = Bool.False
				var $payload = []
				var $decls = []
				for use in uses {
					capture = capture_of(look, use)
					$captures = $captures.append(capture)
					if capture.kind == Data {
						$payload = with_capture($payload, capture)
					} else if capture.kind == Untyped {
						$reasons = $reasons.append(untyped_words(use.name, capture.type))
					} else if capture.kind != Data {
						followed = moved_of(look, use, [])
						if !(followed.movable) {
							$reasons = $reasons.append("`${use.name}` ${unmovable_words(capture.kind)}")
						} else if !(followed.blockers.is_empty()) {
							$reasons = $reasons.append("`${use.name}`'s definition captures ${Str.join_with(followed.blockers, ", ")}")
						} else {
							$moved = $moved.concat(followed.lines)
							$payload = followed.data.fold($payload, with_capture)
							$decls = followed.decls.fold($decls, |kept, decl| if kept.contains(decl) { kept } else { kept.append(decl) })
							$has_code = $has_code or capture.kind == Code
							$has_helper = $has_helper or capture.kind == Function
						}
					}
				}
				# A name the emitter's arm binds (a payload field, a moved
				# definition's) that the module binds too would shadow it there.
				module_names = top_names(file.nodes)
				arm_names = $payload.map(|capture| capture.name).concat($decls.join_map(|decl| names_bound(file.nodes, Tree.first_kid(Tree.node_at(file.nodes, decl)))))
				for clash in arm_names.keep_if(|name| module_names.contains(name)) {
					$reasons = $reasons.append("`${clash}` would shadow the module's `${clash}` in the emitter")
				}
				# A payload field that a moved definition binds again inside
				# (a helper's parameter) would be shadowed in the arm.
				inner_names = $decls.join_map(|decl| names_bound(file.nodes, Tree.last_kid(Tree.node_at(file.nodes, decl))))
				for clash in $payload.map(|capture| capture.name).keep_if(|name| inner_names.contains(name)) {
					$reasons = $reasons.append("`${clash}`, a payload field, is bound again inside a definition that moves")
				}
				$reasons = $reasons.concat(planner_words(file.nodes, [lambda].concat($decls), $captures))
				class = if !($reasons.is_empty()) {
					"hard"
				} else if $has_helper {
					"helper"
				} else if $has_code {
					"medium"
				} else {
					"easy"
				}
				{ ..base, lambda, payload: $payload, moved_decls: $decls.sort_with(|a, b| if a < b { Before } else if a > b { After } else { Same }), captures: $captures, moved: $moved, class, reasons: $reasons, code_type }
			}
		}
	}
}

## What a lookup needs: the file, the top-level function's lambda, and the
## code type.
Look : { file : { path : Str, nodes : List(Tree.Node), types : Typing.Types }, aliases : Aliases.Table, top : U64, code_types : List(Str) }

## The code type: the element of the list the call returns, as the checker
## writes the call's type (`List(Assembly.Statement)` gives
## `Assembly.Statement`), or `""` when it gave none. The call's, not the
## closure's: a closure's own type is often the tag union its body builds.
code_type_of : { path : Str, nodes : List(Tree.Node), types : Typing.Types }, U64 -> Str
code_type_of = |file, call|
	match Typing.type_of(file.types, file.path, Tree.node_at(file.nodes, call), Expression) {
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

## A use's capture: its declared type, or else the checker's at the use, or
## else the checker's at its binder.
capture_of : Look, Scope.Use -> Inventory.Capture
capture_of = |look, use| {
	types = look.file.types
	nodes = look.file.nodes
	at_use = |{}| Typing.type_of(types, look.file.path, Tree.node_at(nodes, use.place), Expression)
	at_binder = |{}| Typing.type_of(types, look.file.path, Tree.node_at(nodes, use.binder.place), Pattern)
	match Declared.type_of(nodes, use.binder, use.name) {
		Ok(type) => { name: use.name, type, declared: Bool.True, kind: kind_of(look.aliases, type, look.code_types) }
		Err(_) => {
			written = match at_use({}) {
				Ok(found) => Ok(found)
				Err(_) => at_binder({})
			}
			match written {
				Ok(type) => {
					kind = kind_of(look.aliases, type, look.code_types)
					# The checker's spelling, written as the file can write it.
					match Aliases.written(look.aliases, type) {
						Ok(named) => { name: use.name, type: named, declared: Bool.False, kind }
						Err(_) if kind == Data => { name: use.name, type: "${type}, which names a type out of the file's scope", declared: Bool.False, kind: Untyped }
						Err(_) => { name: use.name, type, declared: Bool.False, kind }
					}
				}
				Err(_) => { name: use.name, type: "?", declared: Bool.False, kind: Untyped }
			}
		}
	}
}

## What kind of value a type is: a function's (an arrow anywhere in it), one
## holding the code type, or plain data. The code type is given as the
## signature names it and as the checker writes it, since the checker spells
## out an alias of the same module (`[Mov(U64), Ret]` for `Statement`). The
## type is looked through its aliases, records and unions (Aliases.spelled),
## so a record holding statements (`LoweringBasics.Lowered`) holds code.
kind_of : Aliases.Table, Str, List(Str) -> [Data, Code, Function, Untyped]
kind_of = |aliases, type, code_types| {
	opened = Aliases.spelled_keeping(aliases, type, code_types)
	if type.contains("->") or type.contains("=>") {
		Function
	} else if code_types.any(|code_type| holds_name(type, code_type) or holds_name(opened, code_type)) {
		Code
	} else {
		Data
	}
}

## Why a closure's body, with the definitions that would move with it,
## belongs to the planner and not to an emitter that returns a list: it
## uses `return` or `?`, it refuses (`refusal`, `Refused`), or it matches
## while it captures the lowering state (a type named `State`): each a
## decision. A closure inside the body keeps its own.
planner_words : List(Tree.Node), List(U64), List(Inventory.Capture) -> List(Str)
planner_words = |nodes, roots, captures| {
	var $found = []
	for root in roots {
		last = Scope.last_below(nodes, root)
		var $place = root
		while $place <= last {
			node = Tree.node_at(nodes, $place)
			nested = Scope.ancestors(nodes, $place).any(|above| above != root and Scope.is_within(nodes, above, root) and Tree.node_at(nodes, above).kind == "e-lambda")
			raw = Tree.attribute(node, "raw")
			word = if nested {
				""
			} else if node.kind == "s-return" {
				"return"
			} else if node.kind == "e-question-suffix" {
				"?"
			} else if node.kind == "e-match" {
				"match"
			} else if (node.kind == "e-ident" and (raw == "refusal" or raw.ends_with(".refusal"))) or (node.kind == "e-tag" and raw == "Refused") {
				"refusal"
			} else {
				""
			}
			if word != "" and !($found.contains(word)) {
				$found = $found.append(word)
			}
			$place = $place + 1
		}
	}
	state = captures.find_first(|capture| holds_name(capture.type, "State"))
	$found.join_map(
		|word|
			match (word, state) {
				("return", _) => ["the body uses `return`, which an emitter returning a list can't take"]
				("?", _) => ["the body uses `?`, which an emitter returning a list can't take"]
				("refusal", _) => ["the body refuses (`refusal`, `Refused`): a decision for the planner"]
				("match", Ok(capture)) => ["the body matches while it captures the state (`${capture.name}`): a decision for the planner"]
				_ => []
			},
	)
}

## The names the module binds at its top level and in its block: each
## definition with no function or block around it.
top_names : List(Tree.Node) -> List(Str)
top_names = |nodes|
	nodes
		.map_with_index(|node, index| (node, index + 1))
		.keep_if(|(node, place)| node.kind == "s-decl" and !(Scope.ancestors(nodes, place).any(|above| Tree.node_at(nodes, above).kind == "e-lambda" or Tree.node_at(nodes, above).kind == "e-block")))
		.join_map(|(node, _)| names_bound(nodes, Tree.first_kid(node)))

## The names a pattern binds.
names_bound : List(Tree.Node), U64 -> List(Str)
names_bound = |nodes, pattern| {
	last = Scope.last_below(nodes, pattern)
	var $names = []
	var $place = pattern
	while $place <= last {
		match Scope.bound_name(nodes, $place) {
			Ok(name) => {
				$names = $names.append(name)
			}
			Err(_) => {}
		}
		$place = $place + 1
	}
	$names
}

## Why a capture with no type the file can write is hard.
untyped_words : Str, Str -> Str
untyped_words = |name, type|
	if type == "?" {
		"`${name}` has no type"
	} else {
		"`${name}`'s type is ${type}"
	}

## Whether `type` names the type `name` whole, by its last part, so a
## signature's bare `Statement` and the checker's `Assembly.Statement` both
## count; not inside a longer name (`Statements`, `MyStatement`). A
## same-named type of another module would count too.
holds_name : Str, Str -> Bool
holds_name = |type, name| {
	last = name.split_on(".").last() ?? name
	pieces = type.split_on(last)
	is_word = |byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9') or byte == '_'
	pieces
		.map_with_index(|piece, index| (piece, index))
		.drop_first(1)
		.any(
			|(after, index)| {
				before = (pieces.get(index - 1) ?? "").to_utf8().last() ?? ' '
				next = after.to_utf8().first() ?? ' '
				!(is_word(before)) and !(is_word(next))
			},
		)
}

## Why a capture of a kind that must move can't: it is no definition.
unmovable_words : [Data, Code, Function, Untyped] -> Str
unmovable_words = |kind|
	match kind {
		Function => "is a function, and a parameter, a pattern's or a `var`"
		_ => "holds code, and is a parameter, a pattern's or a `var`"
	}

## A capture that moves (code or a helper) followed into its definition: a
## line for it and for each definition it moves in turn; the captures down
## the chain that can't move (a function or code that is a parameter, one
## with no type); and whether it can move at all (a definition).
moved_of : Look, Scope.Use, List(Str) -> { lines : List(Str), blockers : List(Str), movable : Bool, data : List(Inventory.Capture), decls : List(U64) }
moved_of = |look, use, seen|
	match use.binder.how {
		Definition(decl) => {
			nodes = look.file.nodes
			value = Tree.last_kid(Tree.node_at(nodes, decl))
			inner = Scope.free_in(nodes, { inside: value, top: look.top })
			var $parts = []
			var $lines = []
			var $blockers = []
			var $data = []
			var $decls = [decl]
			for inner_use in inner {
				capture = capture_of(look, inner_use)
				if capture.kind == Data {
					$parts = $parts.append(inner_use.name)
					$data = with_capture($data, capture)
				} else if capture.kind == Untyped {
					$parts = $parts.append("${inner_use.name} (no type)")
					$blockers = $blockers.append("`${inner_use.name}` (no type)")
				} else if seen.contains(inner_use.name) or inner_use.name == use.name {
					$parts = $parts.append("${inner_use.name} (${kind_word(capture.kind)})")
				} else {
					$parts = $parts.append("${inner_use.name} (${kind_word(capture.kind)})")
					deeper = moved_of(look, inner_use, seen.append(use.name))
					if deeper.movable {
						$lines = $lines.concat(deeper.lines)
						$blockers = $blockers.concat(deeper.blockers)
						$data = deeper.data.fold($data, with_capture)
						$decls = $decls.concat(deeper.decls)
					} else {
						$blockers = $blockers.append("`${inner_use.name}` (${kind_word(capture.kind)} parameter)")
					}
				}
			}
			line = "${use.name} = {${Str.join_with($parts, ", ")}}"
			{ lines: [line].concat($lines), blockers: $blockers, movable: Bool.True, data: $data, decls: $decls }
		}
		_ => { lines: [], blockers: [], movable: Bool.False, data: [], decls: [] }
	}

## The captures with one more, unless one of its name is there.
with_capture : List(Inventory.Capture), Inventory.Capture -> List(Inventory.Capture)
with_capture = |captures, capture|
	if captures.any(|kept| kept.name == capture.name) {
		captures
	} else {
		captures.append(capture)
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
