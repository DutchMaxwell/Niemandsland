extends RefCounted
## The import dialog hands off here only after Replace. Keep never calls the handler.

static func accept(main: Node, army: OPRApiClient.OPRArmy) -> void:
	await main._on_opr_army_imported(army, army.player_id, false)


static func waiting(main: Node, slot: int) -> Array:
	return main._units_still_on_tray(slot)
