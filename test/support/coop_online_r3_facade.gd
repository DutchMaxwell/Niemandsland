extends RefCounted
## Test facade for online co-op R3a/R3b/R3c (deployment view, per-seat closing, and partner hand-off):
## wires two connected live tables and drives roll-off button, host guided deployment setup,
## per-seat closing, and log/toast/stage verification without exposing private main internals.


static func wire_net_signals(main: Node, net: Node) -> void:
	net.remote_activation_updated.connect(main._on_remote_activation_updated)
	net.turn_state_received.connect(main._on_turn_state_received)
	net.remote_round_advanced.connect(main._on_remote_round_advanced)
	net.remote_wounds_updated.connect(main._on_remote_wounds_updated)
	net.remote_unit_marker_updated.connect(main._on_remote_unit_marker_updated)
	net.remote_casts_updated.connect(main._on_remote_casts_updated)
	net.remote_spell_mods_updated.connect(main._on_remote_spell_mods_updated)
	net.remote_unit_visibility_updated.connect(main._on_remote_unit_visibility_updated)
	net.remote_objective_owner_updated.connect(main._on_remote_objective_owner_updated)
	net.remote_game_phase_changed.connect(main._on_remote_game_phase_changed)
	net.remote_log_event_received.connect(main._on_remote_log_event)
	net.ready_state_changed.connect(main._on_ready_state_changed)
	if net.has_signal("ready_taken_back"):
		net.ready_taken_back.connect(main._on_ready_taken_back)
	if main.network_manager != null:
		net.undeployed_seats = main.network_manager.undeployed_seats
		net.seat_is_watcher = main.network_manager.seat_is_watcher
	if main.has_method("_coop_guided_running") and "guided_running" in net:
		net.set("guided_running", Callable(main, "_coop_guided_running"))
	if net.has_signal("seat_settled") and main.has_method("_on_room_seat_settled"):
		net.seat_settled.connect(main._on_room_seat_settled)
	if net.has_signal("seat_settled") and main.has_method("_coop_try_close_stage"):
		net.seat_settled.connect(func(_slot: int) -> void: main.call("_coop_try_close_stage"))
	if net.has_signal("peer_remapped") and main.has_method("_on_peer_remapped"):
		net.peer_remapped.connect(main._on_peer_remapped)
	if net.has_signal("slot_table_synced") and main.has_method("_on_slot_table_synced"):
		net.slot_table_synced.connect(main._on_slot_table_synced)
	if net.has_signal("peer_version_validated") and main.has_method("_on_peer_version_validated"):
		net.peer_version_validated.connect(main._on_peer_version_validated)
	net.player_disconnected.connect(main._on_player_left)
	net.command_received.connect(main._on_network_command)
	net.session_busy_changed.connect(main._on_session_busy_changed)
	net.remote_sort_table_received.connect(main._on_remote_sort_table)
	net.remote_army_header_received.connect(main._on_remote_army_header)
	net.remote_army_unit_received.connect(main._on_remote_army_unit)
	net.remote_army_complete_received.connect(main._on_remote_army_complete)
	for sig in [&"remote_table_clearing", &"remote_table_cleared", &"remote_table_settings_changed"]:
		for conn in main.network_manager.get_signal_connection_list(sig):
			if not net.is_connected(sig, conn.callable):
				net.connect(sig, conn.callable)


static func refresh_phase_ui(main: Node) -> void:
	main._update_game_phase_ui()


static func roll_off_button(main: Node) -> Button:
	return main._roll_off_button as Button


static func deploy_begin_side(main: Node, edge: String, flipped: bool) -> void:
	main._solo_batch = true
	main._solo_deploy_fsm["w"] = main.table.table_size.x * 0.3048
	main._solo_deploy_fsm["d"] = main.table.table_size.y * 0.3048
	main._solo_deploy_fsm["seed"] = 7
	main._solo_deploy_fsm["phase"] = "main"
	main._solo_deploy_fsm["human_turn"] = true
	main._solo_deploy_fsm["winner_is_ai"] = false
	main.terrain_overlay.set_deployment_axis(SoloController.edge_axis(edge))
	main.terrain_overlay.set_deployment_colors_flipped(flipped)
	await main._solo_deploy_begin_side(edge)


static func deploy_fsm(main: Node) -> Dictionary:
	return (main._solo_deploy_fsm as Dictionary).duplicate(true)


static func deploy_panel_visible(main: Node) -> bool:
	return main._solo_deploy_ui != null and is_instance_valid(main._solo_deploy_ui) and main._solo_deploy_ui.visible


static func deploy_panel_text(main: Node) -> String:
	if main._solo_deploy_ui_label == null:
		return ""
	for ch in main._solo_deploy_ui_label.get_parent().get_children():
		if ch is Label and ch.visible and not str((ch as Label).text).begins_with("•"):
			return str((ch as Label).text)
	return str(main._solo_deploy_ui_label.text)


static func deploy_panel_btn1(main: Node) -> Button:
	return main._solo_deploy_ui_btn1 as Button


static func deploy_panel_btn2(main: Node) -> Button:
	return main._solo_deploy_ui_btn2 as Button


static func toast_text(main: Node) -> String:
	return str(main._solo_toast.text) if is_instance_valid(main._solo_toast) else ""


static func toast_shown(main: Node) -> bool:
	return is_instance_valid(main._solo_toast) and main._solo_toast.visible


static func clear_toast(main: Node) -> void:
	if is_instance_valid(main._solo_toast):
		main._solo_toast.text = ""


static func log_text(main: Node) -> String:
	return main.battle_log.export_as_text() if main.battle_log != null else ""


static func clear_log(main: Node) -> void:
	if main.battle_log != null:
		main.battle_log.clear()


static func set_fast_batch(main: Node) -> void:
	main._solo_fast = true
	main._solo_batch = true
	main._solo_auto_saves = true


static func set_human_deploy(main: Node) -> void:
	main._solo_batch = false


static func all_seats(main: Node) -> int:
	return int(main.get("DEPLOY_ALL_SEATS")) if "DEPLOY_ALL_SEATS" in main else -1


static func local_press_seat(main: Node) -> int:
	return int(main.call("_deploy_local_press_seat")) if main.has_method("_deploy_local_press_seat") else -1


static func human_out(main: Node, seat: int) -> String:
	for m in main.get_method_list():
		if str(m["name"]) == "_solo_deploy_human_out":
			if (m["args"] as Array).is_empty():
				main.call("_solo_deploy_human_out")
				return ""
			return str(main.call("_solo_deploy_human_out", seat))
	return ""


static func close_seat(main: Node, seat: int) -> String:
	return str(main.call("_coop_close_seat", seat)) if main.has_method("_coop_close_seat") else human_out(main, seat)


static func finish_online_ai_start(main: Node) -> void:
	main._solo_finish_online_ai_start()


static func reset_deploy_fsm(main: Node) -> void:
	main._solo_deploy_fsm = {}


static func show_other_strip(main: Node, text: String, b1: String) -> void:
	main._solo_deploy_ui_show(text, b1, Callable())


static func army_replace_locked(main: Node, slot: int) -> bool:
	return main._army_replace_locked(slot)


static func deploy_done_one(main: Node) -> void:
	deploy_done_one_seat(main, all_seats(main))


static func deploy_done_one_seat(main: Node, seat: int) -> void:
	main._solo_deploy_human_done_one(seat, main._solo_deploy_presence(seat)["placed"])


static func newly_placed_all(main: Node) -> Array:
	var all := all_seats(main)
	return main._solo_deploy_newly_placed_human(main._solo_deploy_presence(all)["placed"])


static func start_mission_deploy(main: Node, mission_id: String, roles: Dictionary, edge: String) -> void:
	main._solo_batch = true
	main._solo_mission_id = mission_id
	SoloController.mission_roles = roles.duplicate()
	main._solo_deploy_fsm = {
		"phase": "side", "winner_is_ai": true, "human_turn": false, "human_out": false,
		"objectives": [], "blocked_normal": Callable(), "blocked_flying": Callable(), "seed": 7,
		"w": main.table.table_size.x * 0.3048, "d": main.table.table_size.y * 0.3048,
		"human_placed": {}, "outcome": [],
	}
	main.terrain_overlay.set_deployment_axis(SoloController.edge_axis(edge))
	main.terrain_overlay.set_deployment_colors_flipped(false)
	main._solo_vip_setup()
	await main._solo_deploy_begin_side(edge)


static func start_deploy_pressed(main: Node) -> void:
	main.call("_on_solo_deploy_pressed")


static func army_import_allowed(main: Node, slot: int) -> bool:
	return bool(main.call("_army_import_allowed", slot))


static func import_opr_army(main: Node) -> void:
	main.call("_on_import_opr_army")


static func import_army_handoff(main: Node, army: OPRApiClient.OPRArmy, slot: int, ai_controlled := false) -> bool:
	return bool(await main.call("_on_opr_army_imported", army, slot, ai_controlled))


static func abort_import_await(main: Node, slot: int) -> void:
	main.call("_abort_import_await", slot)


static func broadcast_room_state(main: Node) -> void:
	main.call("_broadcast_coop_room_state")


static func mark_human_placed(main: Node, uid: String) -> void:
	(main._solo_deploy_fsm.get_or_add("human_placed", {}) as Dictionary)[uid] = true


static func deployment_gate_refuses_start(main: Node) -> bool:
	return main._deployment_gate_refuses_start()


static func set_deploy_fsm(main: Node, fsm: Dictionary) -> void:
	main._solo_deploy_fsm = fsm.duplicate(true)


static func show_human_turn(main: Node) -> void:
	main.call("_solo_deploy_show_human_turn")


static func start_side_real_panel(main: Node, edge := "neg_z") -> void:
	main._solo_batch = false
	main._solo_deploy_fsm = {
		"phase": "side", "winner_is_ai": false, "human_turn": false, "human_out": false,
		"objectives": [], "seed": 7,
		"w": main.table.table_size.x * 0.3048, "d": main.table.table_size.y * 0.3048,
		"human_placed": {}, "outcome": [],
	}
	main.terrain_overlay.set_deployment_axis(SoloController.edge_axis(edge))
	main.terrain_overlay.set_deployment_colors_flipped(false)
	main._solo_deploy_begin_side(edge)


static func send_join_state(main: Node, peer_id: int) -> void:
	await main._send_join_state(peer_id)


static func toggle_ai_seat(main: Node, seat: int, enabled: bool) -> void:
	main.call("_on_solo_ai_toggled", enabled, seat)


static func set_normal_pace(main: Node) -> void:
	main.set("_solo_batch", false)
	main.set("_solo_fast", false)


static func set_roll_off_seed(main: Node, seed_val: int) -> void:
	(main._solo_deploy_fsm as Dictionary)["seed"] = seed_val


static func start_game_pressed(main: Node) -> void:
	main.call("_on_start_game_pressed")


static func ready_asked_again(main: Node) -> String:
	return str(main.get("_ready_asked_again"))


static func start_game_button_text(main: Node) -> String:
	return str(main._start_game_button.text) if main._start_game_button != null else ""


static func game_phase_status_text(main: Node) -> String:
	if main._game_phase_status_label == null or not main._game_phase_status_label.visible:
		return ""
	return str(main._game_phase_status_label.text)


static func open_invite_card(main: Node) -> InviteCard:
	var card := InviteCard.new()
	main.add_child(card)
	card.setup(main)
	card.open("ABC123")
	return card


static func invite_card_ready_button(card: InviteCard) -> Button:
	return card.get("_ready") as Button


static func refresh_invite_card(card: InviteCard) -> void:
	card._refresh()


static func invite_card_player_tag(card: InviteCard, peer_id: int) -> String:
	var row: Node = card._players.get_node_or_null("Player%d" % peer_id)
	if row == null:
		return ""
	var labels: Array = row.find_children("*", "Label", true, false)
	return str((labels[-1] as Label).text) if not labels.is_empty() else ""


static func seat_has_close(main: Node, seat: int) -> bool:
	if main.has_method("_coop_seat_has_close"):
		return bool(main.call("_coop_seat_has_close", seat))
	return (main._solo_deploy_fsm.get("out_seats", []) as Array).has(seat)


static func peer_disconnected(net: Node, peer_id: int) -> void:
	net.call("_on_peer_disconnected", peer_id)


static func set_remote_peer_busy(net: Node, peer_id: int, busy: bool) -> void:
	net.call("_set_remote_peer_busy", peer_id, busy)


static func start_game_networked(net: Node, from_guide := false) -> bool:
	for m in net.get_method_list():
		if str(m["name"]) == "start_game_networked":
			if (m["args"] as Array).is_empty():
				net.call("start_game_networked")
				return false
			return bool(net.call("start_game_networked", from_guide))
	return false


static func set_reconnecting(main: Node, flag: bool) -> void:
	main.set("_is_reconnecting", flag)


static func try_close_stage(main: Node) -> void:
	if main.has_method("_coop_try_close_stage"):
		main.call("_coop_try_close_stage")


static func close_all_seats(main: Node) -> String:
	return str(main.call("_coop_close_all_seats")) if main.has_method("_coop_close_all_seats") else ""


static func attach_relay_peer(main: Node, net: Node, known_peers: Dictionary) -> RelayMultiplayerPeer:
	var relay := RelayMultiplayerPeer.new()
	relay._known_peers = known_peers.duplicate()
	main.internet_lobby.relay_peer = relay
	main.internet_lobby._connect_recovery_signals()
	relay.peer_disconnected.connect(func(pid: int) -> void: net.call("_on_peer_disconnected", pid))
	return relay


static func detach_relay_peer(main: Node) -> void:
	if main.internet_lobby != null:
		main.internet_lobby.relay_peer = null


static func relay_control(relay: RelayMultiplayerPeer, msg: Dictionary) -> void:
	relay._process_control_message(JSON.stringify(msg))


static func note_remote_preview(main: Node, nid: int, node: Node3D, owner_peer: int, preview_pos: Vector3) -> void:
	main.object_manager.note_move_preview(nid, node, owner_peer)
	node.global_position = preview_pos


static func begin_local_drag(main: Node, node: Node3D, hover_pos: Vector3) -> void:
	main.object_manager._is_dragging = true
	main.object_manager._drag_start_positions = {node: node.global_position}
	node.global_position = hover_pos


static func cancel_local_drag(main: Node) -> void:
	for obj in main.object_manager._drag_start_positions:
		if is_instance_valid(obj):
			(obj as Node3D).global_position = main.object_manager._drag_start_positions[obj]
	main.object_manager._reset_drag_state()


static func deploy_done_tail(main: Node) -> void:
	main.call("_solo_deploy_done_tail")


static func press_deploy(main: Node) -> void:
	main.call("_on_solo_deploy_pressed")


static func start_roll_off(main: Node) -> void:
	main.call("_solo_deploy_roll_off")


static func set_paced_fast(main: Node) -> void:
	main.set("_solo_batch", false)
	main.set("_solo_fast", true)


static func delete_unit(main: Node, gu: GameUnit) -> void:
	for m in gu.models:
		(m as ModelInstance).is_alive = false
	main.call("_on_unit_deleted", gu)


static func set_pending_advance(main: Node, kind: String) -> void:
	main._solo_deploy_fsm["pending_advance"] = kind


static func set_host_seat_away(net: Node, seat: int) -> void:
	net.seats_away[seat] = Time.get_ticks_msec()


static func restore_remote_previews(main: Node, owner_peer: int = -1) -> void:
	main.object_manager.restore_remote_previews(owner_peer)


static func apply_room_state(main: Node, state: Dictionary) -> void:
	main.call("_apply_coop_room_state", state)


static func build_room_state(main: Node) -> Dictionary:
	return main.call("_build_coop_room_state")


static func disembark_unit(main: Node, gu: GameUnit) -> void:
	main.radial_menu_controller.call("_disembark_unit", gu)


static func swap_net(main: Node, net: Node) -> void:
	net.army_manager = main.opr_army_manager
	wire_net_signals(main, net)
	main.network_manager = net
	main.radial_menu_controller.network_manager = net
	main.object_manager._network_manager = net


static func restore_net(main: Node, real_net: Node) -> void:
	main.network_manager = real_net
	main.radial_menu_controller.network_manager = real_net
	main.object_manager._network_manager = real_net


static func start_drag_and_preview(main: Node, node: Node3D, lifted_pos: Vector3) -> void:
	var om: Node = main.object_manager
	om._selected_objects.assign([node])
	om._is_dragging = true
	om._drag_start_positions = {node: node.global_position}
	om._drag_start_rotations = {node: node.rotation.y}
	om._drag_anchor_object = node
	om._drag_anchor_position = node.global_position
	om._drag_was_networked = true
	node.global_position = lifted_pos
	main.network_manager.broadcast_move_preview_batch([int(node.get_meta("network_id")), lifted_pos.x, lifted_pos.y, lifted_pos.z])


static func end_drag(main: Node, cancel: bool, drop_pos := Vector3.ZERO) -> void:
	var om: Node = main.object_manager
	if cancel:
		om.call("_cancel_drag")
		return
	var node: Node3D = om._drag_anchor_object
	node.global_position = drop_pos
	om.call("_stop_dragging")


static func activation_owner_refused(main: Node, obj: Object) -> bool:
	return bool(main.object_manager.call("_activation_owner_refused", obj))


static func is_dragging(main: Node) -> bool:
	return bool(main.object_manager.is_dragging())


static func remote_preview_peers(main: Node) -> Array:
	return main.object_manager.remote_preview_peers()


static func aim_camera_over(main: Node, focus_world: Vector3) -> Camera3D:
	var cam: Camera3D = main.get_node_or_null("CameraPivot/Camera3D") as Camera3D
	if cam == null:
		cam = main.get_viewport().get_camera_3d()
	if cam != null:
		cam.make_current()
		cam.global_position = Vector3(focus_world.x, 1.8, focus_world.z + 0.01)
		cam.look_at(Vector3(focus_world.x, 0.0, focus_world.z), Vector3.FORWARD)
	return cam


static func focus_table_for_input(acting: Node, all_mains: Array, focus_world: Vector3) -> Camera3D:
	for m in all_mains:
		if not is_instance_valid(m):
			continue
		var active: bool = (m == acting)
		m.object_manager.set_process_input(active)
		m.object_manager.set_process_unhandled_input(active)
		for ch in m.object_manager.get_children():
			if ch is CollisionObject3D:
				(ch as CollisionObject3D).collision_layer = 1 if active else 0
	return aim_camera_over(acting, focus_world)


static func aim_headless_pointer_at(main: Node, aim_world: Vector3) -> void:
	var cam := main.get_viewport().get_camera_3d()
	if cam == null:
		return
	var pointer: Vector3 = main.object_manager.get_cursor_table_position()
	cam.global_position += Vector3(aim_world.x - pointer.x, 0.0, aim_world.z - pointer.z)


static func turn_is_held(main: Node) -> bool:
	return bool(main.object_manager.turn_is_held())


static func disconnect_with_short_grace(net: Node, peer_id: int, seat: int, grace_s: float) -> void:
	net.seats_away[seat] = Time.get_ticks_msec() - int(maxf(0.0, CoreActivation.CUT_WAIT_S - grace_s) * 1000.0)
	net.call("_on_peer_disconnected", peer_id)


static func token_rejoin(host_net: Node, new_peer: int, token: String) -> void:
	host_net.connected_peers.append(new_peer)
	host_net.call("_let_in", new_peer, token)


static func open_push_pick(target: GameUnit) -> void:
	CoreActivation.push_pick = {"target": target, "whole": true}


static func clear_push_pick() -> void:
	CoreActivation.push_pick = {}


static func set_human_placed(main: Node, unit_id: String) -> void:
	(main._solo_deploy_fsm.get_or_add("human_placed", {}) as Dictionary)[unit_id] = true


static func open_ambush_arrival(main: Node, slot: int, round_number: int, pool: Array) -> void:
	main._place_ambush_for(slot, round_number, pool)


static func sort_table(main: Node) -> void:
	main._do_sort_table()
