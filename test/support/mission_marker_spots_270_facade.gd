extends RefCounted
## Test facade for the epoch-270 mission marker spots suite: the private doors of main.gd and the
## statics a suite drives (mission, deployment fsm, markers, units, round end, cold load, room state).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _main: Node


func _init(main: Node) -> void:
	_main = main


static func reset_statics() -> void:
	SoloController.mission_reset("end", {})
	SoloController.mission_roles = {}
	SoloController.ai_deploy_edge = ""
	SoloController.deploy_sides = {}


func arm_mission(mission_id: String) -> void:
	_main._solo_mission_id = mission_id


func apply_mission(seed_val: int) -> void:
	_main._solo_apply_mission_if_chosen(seed_val)


func set_side_fsm(seed_val: int, winner_is_ai := false, dice: Array = [6, 2]) -> void:
	var w: float = _main.table.table_size.x * 0.3048
	var d: float = _main.table.table_size.y * 0.3048
	_main._solo_deploy_fsm = {"phase": "side", "human_turn": false, "human_out": false, "objectives": [],
		"seed": seed_val, "w": w, "d": d, "winner_is_ai": winner_is_ai, "dice": dice,
		"human_placed": {}, "outcome": []}


func pick_side(swap: bool) -> void:
	await _main._solo_deploy_pick_side(swap)


func pick_edge(edge: String) -> void:
	await _main._solo_deploy_pick_edge(edge)


func begin_side(edge: Variant) -> void:
	await _main._solo_deploy_begin_side(edge)


func choose_role(role: String, you_roll: int, ai_roll: int) -> void:
	await _main._solo_roles_chosen(role, you_roll, ai_roll)


func positions_in() -> Array:
	var out: Array = []
	for pos in _main.terrain_overlay.get_objectives():
		out.append(Vector2((pos as Vector3).x, (pos as Vector3).z) / SoloController.INCHES_TO_METERS)
	return out


func positions_world() -> Array:
	return _main.terrain_overlay.get_objectives()


func owned_by() -> Array:
	var out: Array = []
	for marker in SoloController.mission_markers:
		out.append(int((marker as Dictionary).get("owned_by", 0)))
	return out


func marker_rows() -> int:
	return SoloController.mission_markers.size()


func destroyed(i: int) -> bool:
	return bool((SoloController.mission_markers[i] as Dictionary).get("destroyed", false))


func log_text() -> String:
	var lines: PackedStringArray = []
	for entry in _main.battle_log.entries():
		lines.append(str((entry as Dictionary).get("text", "")))
	return "\n".join(lines)


func block_cells(cells: Array) -> void:
	for c in cells:
		_main.terrain_overlay.grid_cells[Vector2i(int(c[0]), int(c[1]))] = _main.terrain_overlay.TerrainType.CONTAINER


func clear_cells() -> void:
	_main.terrain_overlay.grid_cells.clear()


func clear_objectives() -> void:
	_main.terrain_overlay.update_objectives([])


func place_hand_marker(x_in: float, z_in: float) -> void:
	_main.terrain_overlay.update_objectives([Vector3(x_in * SoloController.INCHES_TO_METERS, 0.0,
		z_in * SoloController.INCHES_TO_METERS)])


func place_unit(pid: int, unit_name: String, world_positions: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, world_positions)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func clear_units() -> void:
	for u in _main.opr_army_manager.game_units.values():
		for m in (u as GameUnit).models:
			var node: Node = (m as ModelInstance).node
			if node != null and is_instance_valid(node):
				node.free()
	_main.opr_army_manager.game_units.clear()


func book_round_end(round_no: int = 1, rounds: int = 4) -> void:
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = round_no
	if _main.solo_controller != null:
		_main.solo_controller.game_rounds = rounds
	RoundHarness.reset_round_state(_main)
	RoundHarness.book_round_end(_main)


func save_game(path: String) -> int:
	return int(_main.save_manager.save_game(path))


static func cold_start_and_continue(tree: SceneTree, root_before: Array, path: String) -> Dictionary:
	E2EBoot.free_stray_root_nodes(tree, root_before)
	reset_statics()
	ProjectSettings.set_setting("niemandsland/pending_load_path", path)
	E2EBoot.arm_harness_mode()
	var main: Node = (load(E2EBoot.MAIN_SCENE) as PackedScene).instantiate()
	tree.root.add_child(main)
	var loads := [0]
	main.save_manager.load_completed.connect(func(_count: int) -> void: loads[0] += 1, CONNECT_ONE_SHOT)
	for i in 1200:
		if loads[0] > 0:
			break
		await tree.process_frame
	return {"main": main, "loaded": int(loads[0])}


static func apply_room_state(main: Node, state: Dictionary) -> void:
	main._apply_coop_room_state(state)


class WiredNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1
	var my_peer := 1
	var active := true
	var owner_main: Node = null
	var peers_by_id: Dictionary = {}
	var _sender_override := 0

	func is_multiplayer_active() -> bool:
		return active

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func _get_sender() -> int:
		return _sender_override if _sender_override > 0 else super._get_sender()

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		var copy: Variant = payload.duplicate(true) if payload is Dictionary or payload is Array else payload
		for pid in peers_by_id:
			if int(pid) == my_peer:
				continue
			if target_peer != 0 and int(pid) != target_peer:
				continue
			var other: WiredNet = peers_by_id[pid]
			other.call_deferred("_deliver_command", type, copy, my_peer)
		return true

	func _deliver_command(type: String, payload: Variant, from_peer: int) -> void:
		command_received.emit(type, payload, from_peer)

	func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
		var copy := args.duplicate(true)
		sent.append({"t": "rpc", "m": method, "a": copy, "to": target_peer})
		for pid in peers_by_id:
			if int(pid) == my_peer:
				continue
			if target_peer != 0 and int(pid) != target_peer:
				continue
			var other: WiredNet = peers_by_id[pid]
			if other.has_method(method):
				other.call_deferred("_deliver_rpc", method, copy, my_peer)

	func _deliver_rpc(method: String, args: Array, from_peer: int) -> void:
		_sender_override = from_peer
		callv(method, args)
		_sender_override = 0

	func push_roster_to_peer(_peer_id: int) -> void:
		pass

	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass

	func sync_rulers_to_peer(_peer_id: int) -> void:
		pass

	func send_game_meta(_system: String, _factions: Array) -> void:
		pass
