# Plants for `concat_chain`: a `concat` whose receiver or argument is a
# `concat`, one finding a chain, at its outermost call.
method_chain : List(U8), List(U8), List(U8) -> List(U8)
method_chain = |a, b, c| a.concat(b).concat(c) # concat_chain

argument_chain : List(U8), List(U8), List(U8) -> List(U8)
argument_chain = |a, b, c| a.concat(b.concat(c)) # concat_chain

module_chain : List(U8), List(U8), List(U8) -> List(U8)
module_chain = |a, b, c| List.concat(List.concat(a, b), c) # concat_chain

long_chain : List(U8), List(U8), List(U8), List(U8) -> List(U8)
long_chain = |a, b, c, d| a.concat(b).concat(c).concat(d) # concat_chain

one_concat : List(U8), List(U8) -> List(U8)
one_concat = |a, b| a.concat(b)

joined : List(U8), List(U8), List(U8) -> List(U8)
joined = |a, b, c| List.join([a, b, c])

two_apart : List(U8), List(U8), List(U8), List(U8) -> List(List(U8))
two_apart = |a, b, c, d| [a.concat(b), c.concat(d)]
