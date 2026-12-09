## The type aliases a file can see, for writing a payload's field type as
## the file can write it and for looking through an alias to what it holds.
## The checker writes a type in its own spelling: an alias of a module the
## file does not import (`IntegerSlots.TypeRange`), or an alias written out
## (`LoweringBasics.Trap` as its record). Every type declared in the folders
## of the files read is known by `Module.Name`, and a file's scope is its own
## module and its imports.
import lib.Text
import lib.Tree

Aliases := [].{

	## A declared type: as its definition writes it, whether it is nominal
	## (`:=`, `::`), which no other spelling of it matches, and whether it is
	## private: declared outside its module's block, so only that module
	## can write it.
	Alias : { text : Str, nominal : Bool, private : Bool }

	## The aliases known, by `Module.Name`, and the file's own module (its
	## home) and the modules it imports, by the name it writes them by.
	Table : { defs : Dict(Str, Aliases.Alias), home : Str, imported : List(Str) }

	## The aliases declared in a file's tree, by `Module.Name`; its text
	## says which are nominal, and in a module with a block, one outside the
	## block is private.
	declared_in : { path : Str, text : Str, nodes : List(Tree.Node) } -> List((Str, Aliases.Alias))
	declared_in = |file| {
		home = Tree.module_name(file.path)
		source = Text.lines(file.text)
		nodes = file.nodes
		places = nodes.map_with_index(|_, index| index + 1)
		is_block = |place| {
			node = Tree.node_at(nodes, place)
			node.kind == "s-type-decl" and node.kids.any(|kid| Tree.node_at(nodes, kid).kind == "associated") and Tree.attribute(Tree.node_at(nodes, Tree.first_kid(node)), "name") == home
		}
		block = places.find_first(is_block) ?? 0
		places
			.keep_if(|place| !(is_block(place)))
			.keep_if(|place| Tree.node_at(nodes, place).kind == "s-type-decl" and Tree.node_at(nodes, place).kids.len() >= 2)
			.keep_if(|place| Tree.kid_kind(nodes, Tree.node_at(nodes, place), 2) != "associated")
			.map(
				|place| {
					node = Tree.node_at(nodes, place)
					name_node = Tree.node_at(nodes, Tree.first_kid(node))
					name = Tree.attribute(name_node, "name")
					line = Text.line_at(source, name_node.end_line)
					after = Text.bytes_of(line, { start: name_node.end_column - 1, count: 4 })
					private = block != 0 and !(is_below(nodes, place, block))
					("${home}.${name}", { text: Tree.written_type(nodes, Tree.kid_at(node, 2)), nominal: after.contains(":=") or after.contains("::"), private })
				},
			)
			.keep_if(|(key, _)| !(key.ends_with(".")))
	}

	## The modules a file imports, by the name it writes them by
	## (`import js.Ast` gives `Ast`).
	imports_of : Str -> List(Str)
	imports_of = |text|
		Text.lines(text)
			.keep_if(|line| line.starts_with("import "))
			.map(|line| Text.after_last(Text.trim(Text.before_first(line.drop_prefix("import "), " as ")), "."))

	## The type with every alias written out (a few levels down, a nominal
	## one too when `through_nominal`), each name cut to its last part and
	## a record's fields and a union's tags sorted, so two spellings of one
	## type read alike.
	spelled : Aliases.Table, Str, Bool -> Str
	spelled = |table, type, through_nominal| spelled_down(table, type, { through_nominal, depth: 6, opening: Bool.True, keep: [] })

	## The type spelled as `spelled` spells it, every alias opened, nominal
	## ones too, but the types `kept` (by their last parts) left named: the
	## code type, which the holds-code test looks for by its name
	## (`LoweringBasics.Lowered` holds `List(Assembly.Statement)`).
	spelled_keeping : Aliases.Table, Str, List(Str) -> Str
	spelled_keeping = |table, type, kept| spelled_down(table, type, { through_nominal: Bool.True, depth: 6, opening: Bool.True, keep: kept.map(Tree.last_part) })

	## How the file can write `type`, the checker's spelling of a capture's
	## type: by the alias in scope that spells it alike, when it is a record
	## or a union written out, or names a type out of scope; else as it is,
	## when every module it names is in scope; else with each alias out of
	## scope written out, when that leaves none; else not at all.
	written : Aliases.Table, Str -> Try(Str, [OutOfScope])
	written = |table, type| {
		trimmed = qualified(table, Text.trim(type))
		structural = trimmed.starts_with("{") or trimmed.starts_with("[")
		in_scope = is_in_scope(table, trimmed)
		if structural or !(in_scope) {
			match alias_spelling(table, trimmed) {
				Ok(name) => {
					return Ok(name)
				}
				Err(_) => {}
			}
		}
		if in_scope {
			Ok(trimmed)
		} else {
			opened = opened_out(table, trimmed, 6)
			if is_in_scope(table, opened) {
				Ok(opened)
			} else {
				Err(OutOfScope)
			}
		}
	}
}

## The builtin types, which every file writes bare.
builtins : List(Str)
builtins = ["Str", "Bool", "U8", "U16", "U32", "U64", "U128", "I8", "I16", "I32", "I64", "I128", "F32", "F64", "Dec", "List", "Dict", "Set", "Try", "Box"]

## The alias in scope (the file's module's, or an import's, not nominal)
## that spells `type` alike, written as the file writes it.
alias_spelling : Aliases.Table, Str -> Try(Str, [NoAlias])
alias_spelling = |table, type| {
	wanted = Aliases.spelled(table, type, Bool.False)
	found = table.defs
		.to_list()
		.keep_if(|(key, alias)| !(alias.nominal) and name_in_scope(table, key))
		.keep_if(|(key, alias)| key != type and Aliases.spelled(table, alias.text, Bool.False) == wanted)
		.map(|(key, _)| key)
	match Text.sort_bytewise(found).first() {
		Ok(key) => Ok(as_written(table, key))
		Err(_) => Err(NoAlias)
	}
}

## Whether every qualified name in `type` is in scope (name_in_scope).
is_in_scope : Aliases.Table, Str -> Bool
is_in_scope = |table, type| names_in(type).all(|name| name_in_scope(table, name))

## Whether the file can write a name: a bare one, or one of the file's
## module or an import, and not another module's private alias.
name_in_scope : Aliases.Table, Str -> Bool
name_in_scope = |table, name| {
	owner = Text.before_first(name, ".")
	private = match table.defs.get(name) {
		Ok(alias) => alias.private and owner != table.home
		Err(_) => Bool.False
	}
	!(name.contains(".")) or ([table.home].concat(table.imported).contains(owner) and !(private))
}

## How the file writes an alias's key: the home module's private one (out
## of its block) bare, since `Home.Name` names only the block's; any other
## as it is.
as_written : Aliases.Table, Str -> Str
as_written = |table, key|
	match table.defs.get(key) {
		Ok(alias) if alias.private and Text.before_first(key, ".") == table.home => Tree.last_part(key)
		_ => key
	}

## Whether `place` is in the subtree at `root`, by its parents.
is_below : List(Tree.Node), U64, U64 -> Bool
is_below = |nodes, place, root| {
	var $at = place
	while $at != 0 {
		if $at == root {
			return Bool.True
		}
		$at = Tree.node_at(nodes, $at).parent
	}
	Bool.False
}

## The names in a type's text: each run of name bytes and dots.
names_in : Str -> List(Str)
names_in = |type| {
	var $names = []
	var $current = []
	for byte in type.to_utf8().append(' ') {
		if Text.is_capital(byte) or Text.is_small_letter(byte) or Text.is_digit(byte) or byte == '_' or byte == '.' {
			$current = $current.append(byte)
		} else {
			if !($current.is_empty()) {
				$names = $names.append(Str.from_utf8_lossy($current))
			}
			$current = []
		}
	}
	$names
}

## `type` with each alias out of scope written out, `depth` levels down.
opened_out : Aliases.Table, Str, U64 -> Str
opened_out = |table, type, depth|
	if depth == 0 or is_in_scope(table, type) {
		type
	} else {
		out = names_in(type).keep_if(|name| !(name_in_scope(table, name)))
		replaced = out.fold(
			type,
			|text, name|
				match table.defs.get(name) {
					Ok(alias) if !(alias.nominal) => text.replace_each(name, alias.text)
					_ => text
				},
		)
		if replaced == type {
			type
		} else {
			opened_out(table, replaced, depth - 1)
		}
	}

## The pieces of `text` between top-level `separator` bytes, trimmed, the
## brackets' insides kept whole.
split_top : Str, U8 -> List(Str)
split_top = |text, separator| {
	var $parts = []
	var $current = []
	$depth : U64
	var $depth = 0
	for byte in text.to_utf8() {
		if byte == '(' or byte == '{' or byte == '[' {
			$depth = $depth + 1
			$current = $current.append(byte)
		} else if (byte == ')' or byte == '}' or byte == ']') and $depth > 0 {
			$depth = $depth - 1
			$current = $current.append(byte)
		} else if byte == separator and $depth == 0 {
			$parts = $parts.append(Str.from_utf8_lossy($current))
			$current = []
		} else {
			$current = $current.append(byte)
		}
	}
	$parts.append(Str.from_utf8_lossy($current)).map(Text.trim).keep_if(|part| part != "")
}

## Whether the brackets that open `text` close at its end.
is_wrapped : Str -> Bool
is_wrapped = |text| {
	bytes = text.to_utf8()
	var $depth = 0
	var $at = 0
	for byte in bytes {
		$at = $at + 1
		if byte == '(' or byte == '{' or byte == '[' {
			$depth = $depth + 1
		} else if byte == ')' or byte == '}' or byte == ']' {
			$depth = $depth - 1
			if $depth == 0 {
				return $at == bytes.len()
			}
		}
	}
	Bool.False
}

## The key in `defs` a type name in the file's text stands for: as it is,
## when qualified; a bare one (the checker writes some aliases of other
## modules bare) the home module's, an import's, or any module's that
## declares it, in that order; else the bare name (a builtin, a variable).
key_of : Aliases.Table, Str -> Str
key_of = |table, head|
	if head.contains(".") or builtins.contains(head) {
		head
	} else {
		owners = [table.home].concat(table.imported).concat(table.defs.keys().map(|key| Text.before_first(key, ".")))
		match owners.find_first(|owner| table.defs.contains("${owner}.${head}")) {
			Ok(owner) => "${owner}.${head}"
			Err(_) => head
		}
	}

## `type` with each bare name of a module's alias qualified (key_of), so
## its scope can be judged; nothing else changes.
qualified : Aliases.Table, Str -> Str
qualified = |table, type| spelled_down(table, type, { through_nominal: Bool.False, depth: 0, opening: Bool.False, keep: [] })

## The type spelled (Aliases.spelled), `depth` levels of aliases down; or,
## not `opening`, with its names qualified only (`qualified`).
spelled_down : Aliases.Table, Str, { through_nominal : Bool, depth : U64, opening : Bool, keep : List(Str) } -> Str
spelled_down = |table, type, how| {
	text = Text.trim(type.replace_each("->", "\u(1)").replace_each("=>", "\u(1)"))
	inner = |{}| Str.from_utf8_lossy(text.to_utf8().drop_first(1).drop_last(1))
	down = |piece| spelled_down(table, piece, how)
	sorted = |pieces|
		if how.opening {
			Text.sort_bytewise(pieces)
		} else {
			pieces
		}
	arrows = split_top(text, 1)
	if arrows.len() > 1 {
		Str.join_with(arrows.map(|side| Str.join_with(split_top(side, ',').map(down), ", ")), " -> ")
	} else if text.starts_with("{") and is_wrapped(text) {
		fields = split_top(inner({}), ',').map(
			|field| {
				parts = split_top(field, ':')
				name = parts.first() ?? ""
				rest = Str.join_with(parts.drop_first(1), ":")
				if rest == "" {
					name
				} else {
					"${name} : ${down(rest)}"
				}
			},
		)
		"{ ${Str.join_with(sorted(fields), ", ")} }"
	} else if text.starts_with("[") and is_wrapped(text) {
		# A union's members are tags, not type names: only their payloads go down.
		tags = split_top(inner({}), ',').map(
			|member| {
				tag = Text.trim(Text.before_first(member, "("))
				if member.contains("(") and member.ends_with(")") {
					payload = split_top(Str.from_utf8_lossy(member.to_utf8().drop_first(tag.to_utf8().len() + 1).drop_last(1)), ',')
					"${tag}(${Str.join_with(payload.map(down), ", ")})"
				} else {
					tag
				}
			},
		)
		"[${Str.join_with(sorted(tags), ", ")}]"
	} else if text.starts_with("(") and is_wrapped(text) {
		"(${Str.join_with(split_top(inner({}), ',').map(down), ", ")})"
	} else {
		head = Text.trim(Text.before_first(text, "("))
		arguments = if text.contains("(") and text.ends_with(")") {
			split_top(Str.from_utf8_lossy(text.to_utf8().drop_first(head.to_utf8().len() + 1).drop_last(1)), ',').map(down)
		} else {
			[]
		}
		key = key_of(table, head)
		opened = match table.defs.get(key) {
			Ok(alias) if how.opening and how.depth > 0 and (how.through_nominal or !(alias.nominal)) and !(how.keep.contains(Tree.last_part(head))) => Ok(alias.text)
			_ => Err(Closed)
		}
		match opened {
			Ok(definition) => spelled_down(table, definition, { ..how, depth: how.depth - 1 })
			Err(_) => {
				name = if how.opening {
					Tree.last_part(head)
				} else {
					as_written(table, key)
				}
				if arguments.is_empty() {
					name
				} else {
					"${name}(${Str.join_with(arguments, ", ")})"
				}
			}
		}
	}
}
