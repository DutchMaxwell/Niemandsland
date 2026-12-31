extends RefCounted
## Test facade for co-op defender marker prompts (Smash & Grab and hidden relic/trap)
## without accessing private main.gd internals directly from the suite.


static func set_mission(main: Node, mission_id: String, seed_val: int = 7) -> void:
	main._solo_mission_id = mission_id
	main._solo_deploy_fsm["seed"] = seed_val
	main._solo_secret_pick = {}
	main._solo_defender_markers_pick = {}


static func run_secret_markers_assign(main: Node, batch: bool) -> Dictionary:
	main._solo_batch = batch
	main._solo_both_ai = false
	main._solo_secret_markers_assign()
	return main._solo_secret_pick.duplicate(true)


static func run_defender_places_markers(main: Node, batch: bool) -> Dictionary:
	main._solo_batch = batch
	main._solo_both_ai = false
	main._solo_defender_places_markers()
	return main._solo_defender_markers_pick.duplicate(true)


static func close_map_editor(main: Node) -> void:
	if main.map_layout_editor != null and main.map_layout_editor.visible:
		main.map_layout_editor._on_close_pressed()
	main._solo_secret_pick = {}
	main._solo_defender_markers_pick = {}


static func log_text(main: Node) -> String:
	return main.battle_log.export_as_text() if main.battle_log != null else ""


static func clear_log(main: Node) -> void:
	if main.battle_log != null:
		main.battle_log.clear()
