extends RefCounted
## The import dialog hands off here only after Replace. Keep never calls the handler.

static func accept(main: Node, army: OPRApiClient.OPRArmy) -> void:
	await main._on_opr_army_imported(army, army.player_id, false)


static func waiting(main: Node, slot: int) -> Array:
	return main._units_still_on_tray(slot)


## A full unit frame as accepted by the network manager. Wait for the receiver's async build.
static func receive(main: Node, title: String, net_id: int, expected := 1, missing_model := false) -> void:
	main.network_manager.remote_army_header_received.emit(2, title, expected)
	var data := {"unit_id": title, "unit_properties": {"player_id": 2, "name": title, "game_system": "gf"},
		"models": [{"properties": {"player_id": 2}}]}
	var objects := [{"type": "opr_unit", "game_unit_id": title, "network_id": net_id, "model_index": 0}]
	main.network_manager.remote_army_unit_received.emit(data, [] if missing_model else objects, 2)
	await main._on_remote_army_complete(2, {})
