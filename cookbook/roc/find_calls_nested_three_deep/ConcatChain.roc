## The `concat_chain` check: a `concat` whose receiver or argument is itself
## a `concat` (`a.concat(b).concat(c)`, `List.concat(List.concat(a, b), c)`),
## which Rocco's AGENTS.md asks to build with one `List.join([a, b, c])`
## instead (text, with one interpolation or `Str.join_with`). A chain is one
## finding, at its outermost `concat`. It reads syntax alone, so a `.concat`
## of any type counts.
import lib.Tree

ConcatChain := [].{

	## Where each chain's outermost `concat` starts, in the tree's order.
	chains_in : List(Tree.Node) -> List({ line : U64, column : U64 })
	chains_in = |nodes| {
		var $found = []
		for node in nodes {
			if is_concat(nodes, node) and operands(nodes, node).any(|operand| is_concat(nodes, operand)) and !(is_operand_of_concat(nodes, node)) {
				$found = $found.append({ line: node.line, column: node.column })
			}
		}
		$found
	}
}

## Whether a node is a call of `concat`: a method call, or a module's
## function (`List.concat(...)`, `Str.concat(...)`).
is_concat : List(Tree.Node), Tree.Node -> Bool
is_concat = |nodes, node|
	if node.kind == "e-method-call" {
		Tree.attribute(node, "method") == ".concat"
	} else if node.kind == "e-apply" and !(node.kids.is_empty()) {
		called = Tree.node_at(nodes, Tree.first_kid(node))
		called.kind == "e-ident" and Tree.attribute(called, "raw").ends_with(".concat")
	} else {
		Bool.False
	}

## A `concat` call's operands: a method call's receiver and arguments, a
## module function's arguments.
operands : List(Tree.Node), Tree.Node -> List(Tree.Node)
operands = |nodes, node| {
	var $found = []
	if node.kind == "e-method-call" {
		for wrapper in node.kids {
			for kid in Tree.node_at(nodes, wrapper).kids {
				$found = $found.append(Tree.node_at(nodes, kid))
			}
		}
	} else {
		for kid in node.kids.drop_first(1) {
			$found = $found.append(Tree.node_at(nodes, kid))
		}
	}
	$found
}

## Whether a node is an operand of a `concat` around it, so its chain is
## found there.
is_operand_of_concat : List(Tree.Node), Tree.Node -> Bool
is_operand_of_concat = |nodes, node|
	if node.parent == 0 {
		Bool.False
	} else {
		parent = Tree.node_at(nodes, node.parent)
		if parent.kind == "receiver" or parent.kind == "args" {
			parent.parent != 0 and is_concat(nodes, Tree.node_at(nodes, parent.parent))
		} else {
			parent.kind == "e-apply" and is_concat(nodes, parent)
		}
	}
