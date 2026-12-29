extends RefCounted
## Test facade for co-op marker-owner readers (end-of-game summary, nearest uncontrolled objective,
## round plan, and mobile VIP marker). Uses `has_method` / `call` for new helpers so the suite loads
## cleanly on main and fails by its assertion results instead of a parse error.


static func show_game_summary(main: Node) -> String:
	main._solo_show_game_summary()
	return str(main._match_words)


static func close_result_panel(main: Node) -> void:
	if is_instance_valid(main._result_panel):
		main._result_panel.free()
	main._result_panel = null


static func nearest_uncontrolled_objective(sc: SoloController, from: Vector3, unit: GameUnit) -> Vector3:
	return sc._nearest_uncontrolled_objective(from, unit)


static func plan_for_round(sc: SoloController) -> Dictionary:
	sc._round_plans.clear()
	return sc._plan_for_round()


static func plan_markers(sc: SoloController) -> Array:
	if sc.has_method("_plan_markers"):
		return sc.call("_plan_markers")
	return []


static func mobile_marker_round_start(main: Node, batch: bool) -> Dictionary:
	var prev_batch: bool = main._solo_batch
	main._solo_batch = batch
	main._solo_relic_drop_queue.clear()
	main._solo_relic_drop_active.clear()
	main._solo_mobile_marker_round_start()
	var active: Dictionary = main._solo_relic_drop_active.duplicate(true)
	if not main._solo_relic_drop_active.is_empty():
		main._solo_relic_drop_active.clear()
		if main.map_layout_editor != null:
			main.map_layout_editor.hide()
	main._solo_relic_drop_queue.clear()
	main._solo_batch = prev_batch
	return active


static func vip_apply(main: Node, start: Dictionary) -> void:
	main._solo_vip_apply(start)


static func vip_setup(main: Node, batch: bool) -> Dictionary:
	var prev_batch: bool = main._solo_batch
	main._solo_batch = batch
	main._solo_vip_pick = {}
	main._solo_vip_setup()
	var pick: Dictionary = main._solo_vip_pick.duplicate(true)
	if not pick.is_empty() and main.map_layout_editor != null:
		main.map_layout_editor.hide()
	main._solo_batch = prev_batch
	return pick


static func vip_pick_finished(main: Node) -> void:
	main._solo_vip_pick_finished()


static func deploy_begin_side(main: Node, edge: String) -> void:
	main._solo_deploy_fsm = {"w": 1.8288, "d": 1.2192, "objectives": [], "seed": 1, "human_placed": {}, "phase": "side"}
	await main._solo_deploy_begin_side(edge)


static func set_mission_id(main: Node, mission_id: String) -> void:
	main._solo_mission_id = mission_id
