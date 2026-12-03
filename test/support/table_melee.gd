extends RefCounted
## Test door into the table's melee: a human charge through the main scene's own attack path (snap, pile-in, the table's
## melee dice code). Suites call this instead of reaching into the main scene's private method.

static func human_charge(main: Node, charger: GameUnit, target: GameUnit) -> void:
	await main._run_human_attack(charger, target, true, true)


## One melee strike phase of `striker` at `defender` (all weapons, not a charge) through the table's own strike path.
static func strike(main: Node, striker: GameUnit, defender: GameUnit) -> void:
	await main._solo_melee_strike_phase(striker, defender, false, 0)   # 0 = SoloStrike.ALL
