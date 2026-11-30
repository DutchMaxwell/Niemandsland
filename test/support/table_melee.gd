extends RefCounted
## Test door into the table's melee: a human charge through the main scene's own attack path (snap, pile-in, the table's
## melee dice code). Suites call this instead of reaching into the main scene's private method.

static func human_charge(main: Node, charger: GameUnit, target: GameUnit) -> void:
	await main._run_human_attack(charger, target, true, true)
