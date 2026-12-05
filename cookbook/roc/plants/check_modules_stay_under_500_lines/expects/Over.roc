## One line over the self-test's limit of 20 without its expects: the
## definition right after an expect counts.
Over :: [].{}

one : U64
one = 1

expect one == 1
two : U64
two = 2

expect {
	sum = one + two

	sum == 3
}
## Its expect ends at the closing brace, so this doc comment counts.
three : U64
three = 3

expect
	three == 3

four : U64
four = 4

# A comment counts as code.
## The sum of one and four.
five : U64
five = one + four
