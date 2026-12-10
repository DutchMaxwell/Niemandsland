extends RefCounted
## Test access to main.gd's Who Can Shoot door (`_solo_sighted_count`, the core's `NmlSight.sighted` over a position
## snapshot) and the blocker keys of a unit's chain, so suites do not reach main's privates themselves.


static func sighted_count(main: Node, shooter: GameUnit, target: GameUnit, range_in: int, ignore_los := false,
		pairs_out = null, first_hit := false, blockers = null, own_models_only := false) -> int:
	return main._solo_sighted_count(shooter, target, range_in, ignore_los, pairs_out, first_hit, blockers, own_models_only)


static func chain_ids(main: Node, unit: GameUnit) -> Array:
	return main._solo_los_chain_ids(unit)
