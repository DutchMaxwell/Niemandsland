class_name DangerousHarness
## Test facade for Dangerous Terrain, Wound Morale, and Hero Morale choice E2E suites, keeping
## direct accesses to main.gd private members inside test/support/.


const CA: Script = preload("res://scripts/solo/core_activation.gd")


static func has_core_method(method_name: String) -> bool:
	for m in CA.get_script_method_list():
		if str((m as Dictionary).get("name", "")) == method_name:
			return true
	return false


static func core_counter(prop_name: String) -> int:
	if prop_name == "dangerous_core_runs":
		return CoreActivation.dangerous_core_runs
	if prop_name == "wound_morale_core_runs":
		return CoreActivation.wound_morale_core_runs
	return 0


static func pay_dangerous(main: Node, unit: GameUnit, dice: int) -> void:
	await main._solo_pay_dangerous(unit, {"core_dangerous": dice})


static func transport_spill(main: Node, transport: GameUnit, spilled: Array) -> void:
	await main._on_transport_spill_dangerous(transport, spilled)


static func shooting_morale(
	main: Node,
	unit: GameUnit,
	alive_before: int,
	wounds_before: int,
	cause := "Dangerous terrain"
) -> void:
	if has_core_method("run_wound_morale"):
		await CA.call(
			"run_wound_morale", main, unit, alive_before, wounds_before, {"cause": cause}
		)
	else:
		await main._solo_shooting_morale(
			unit, alive_before, main._roller_label(unit), wounds_before, cause
		)


static func run_dangerous(main: Node, unit: GameUnit, dice: int, opts := {}) -> Dictionary:
	if has_core_method("run_dangerous"):
		return await CA.call("run_dangerous", main, unit, dice, opts)
	await main._run_ai_dangerous(unit, dice)
	return {"core": false}


static func set_unstable_cause(main: Node, unit: GameUnit) -> void:
	if main.solo_controller != null:
		main.solo_controller.last_dangerous_unstable_unit = unit


static func unit_wounds_now(main: Node, unit: GameUnit) -> int:
	return int(main._solo_unit_wounds_now(unit))


static func release_owner_waiters(main: Node, peer: int) -> void:
	main._solo_release_owner_waiters(peer)


static func set_owner_timeout(main: Node, seconds: float) -> void:
	main._owner_roll_timeout_s = seconds


static func model_pick_empty(main: Node) -> bool:
	return (main._solo_model_pick as Dictionary).is_empty()


static func set_batch(main: Node, on: bool) -> void:
	main._solo_batch = on


static func core_node(main: Node) -> Object:
	if main.solo_controller == null:
		return null
	return main.solo_controller._core_node_ready()


static func core_live_handles(main: Node) -> int:
	var core := core_node(main)
	return int(core.live_handles()) if core != null else -1


static func core_capture(main: Node, unit: GameUnit) -> Dictionary:
	return main._solo_capture_for_morale(unit)


static func paint_dangerous_cells(main: Node, positions: Array) -> Dictionary:
	var overlay: Node3D = main.terrain_overlay
	var saved := {}
	for p in positions:
		var cell: Vector2i = overlay.world_to_cell(p as Vector3)
		for dx in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				var c := cell + Vector2i(dx, dz)
				if not saved.has(c):
					saved[c] = overlay.grid_cells.get(c, null)
				overlay.grid_cells[c] = overlay.TerrainType.DANGEROUS
	return saved


static func unpaint_cells(main: Node, saved: Dictionary) -> void:
	var overlay: Node3D = main.terrain_overlay
	for c in saved:
		if saved[c] == null:
			overlay.grid_cells.erase(c)
		else:
			overlay.grid_cells[c] = saved[c]


static func clear_units(main: Node) -> void:
	for u in main.opr_army_manager.game_units.values():
		MoraleHarness.clear_spell_mods(main, u as GameUnit)
		for m in (u as GameUnit).models:
			var node: Node3D = (m as ModelInstance).node
			if node != null and is_instance_valid(node):
				node.queue_free()
	main.opr_army_manager.game_units.clear()
	if main.solo_controller != null:
		main.solo_controller._peeked_unit = null
		main.solo_controller.last_dangerous_unstable_unit = null
