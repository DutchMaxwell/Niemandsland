extends RefCounted
## Test door into the table's conditional-AP pass (main.gd `_solo_conditional_ap_parts`): the named AP parts one attack
## gets against `defender`. Suites call this instead of reaching into the main scene's private method.

static func parts(main: Node, profile: Dictionary, striker: GameUnit, defender: GameUnit, charging: bool,
		dist_in := -1.0, melee := false) -> Array:
	return main._solo_conditional_ap_parts(profile, striker, defender, charging, dist_in, melee)
