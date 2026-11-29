# Quiet for boundaries' `dead`, read with quiet_dead_reached.roc, which reaches
# this member through an import's alias.
QuietAliasTarget := [].{
	## Its one caller is a plant.
	through_alias = |x| x
}

## An expect keeps its one-line member from `single`.
expect QuietAliasTarget.through_alias(1) == 1
