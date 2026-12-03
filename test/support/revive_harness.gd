class_name ReviveHarness
## Test facade for the table's Reanimation path on a loaded main.tscn. Suites call the revive steps
## through here instead of main.gd's privates, so moving that code out of main.gd touches one file.


## Resolve one Reanimation roll for `unit` (dice, target, successes as `_solo_resolve_reanimation` takes them).
static func resolve(main: Node, unit: GameUnit, dice: int, target: int, successes: int) -> void:
	await main._solo_resolve_reanimation(unit, dice, target, successes)


## Run the activation-start Reanimation check for `unit`.
static func try_at_activation(main: Node, unit: GameUnit) -> void:
	await main._solo_try_reanimation(unit)


## The base radius (metres) the table uses to place a restored model.
static func base_radius(main: Node, model: ModelInstance) -> float:
	return main._solo_base_radius(model)
