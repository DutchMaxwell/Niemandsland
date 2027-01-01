extends RefCounted
## Test facade for the dice tray hints: the two persistent tray controls, the real receive
## paths that change the resolved table system, and Clear Table. The private-access gate counts
## every `main._x` a test writes; keep those accesses here so an extraction out of main.gd moves
## this one file, not the suite.


var _main: Node


func _init(main: Node) -> void:
	_main = main


func tray_hints() -> Array[String]:
	return [
		(_main._reroll_buttons[DiceRules.RerollMode.SIXES] as Button).tooltip_text,
		(_main._modifier_value_label as Label).tooltip_text,
	]


## How many dice of the throw on the tray are thrown again.
static func thrown_again(main: Node) -> int:
	return main._throw.get("count", 0)


func import_list(army: OPRApiClient.OPRArmy, slot: int, quiet: bool) -> void:
	await _main._on_opr_army_imported(army, slot, quiet)


func remote_table_settings(settings: Dictionary) -> void:
	_main._on_remote_table_settings_changed(settings)


func sync_game_state(state: Dictionary) -> void:
	await _main._rpc_sync_game_state(state)


func receive_army_header(player_id: int, army_name: String, unit_count: int) -> void:
	_main._on_remote_army_header(player_id, army_name, unit_count)


func receive_army_unit(unit_data: Dictionary, objects_data: Array, player_id: int) -> void:
	_main._on_remote_army_unit(unit_data, objects_data, player_id)


func complete_remote_army(player_id: int) -> void:
	await _main._on_remote_army_complete(player_id, {})


func clear_all() -> void:
	await _main._do_clear_all()
