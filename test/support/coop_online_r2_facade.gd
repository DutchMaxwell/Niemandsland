extends RefCounted
## Test facade for online co-op R2 ("one state of the room"): wires two connected live tables
## and exercises mission selection, deployment side/zone setup, marker changes, round end,
## join/rejoin state sync, and game-phase notices without accessing private main internals directly.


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
	net.command_received.connect(main._on_network_command)


static func mission_id(main: Node) -> String:
	return str(main._solo_mission_id)


static func select_mission_via_dropdown(main: Node, id: String) -> bool:
	main._refresh_solo_panel()
	var opt: OptionButton = main.solo_mission_option
	if opt == null:
		return false
	for i in range(opt.item_count):
		if str(opt.get_item_metadata(i)) == id:
			opt.select(i)
			opt.item_selected.emit(i)
			return true
	return false


static func mission_dropdown_disabled(main: Node) -> bool:
	main._refresh_solo_panel()
	return main.solo_mission_option != null and main.solo_mission_option.disabled


static func apply_mission(main: Node, seed_val: int = 7) -> void:
	main._solo_apply_mission_if_chosen(seed_val)


static func set_roles(main: Node, winner_slot: int, role: String) -> void:
	main._solo_roles_set(winner_slot, role)


static func deploy_begin_side(main: Node, edge: String, flipped: bool) -> void:
	main._solo_batch = true
	main._solo_deploy_fsm["w"] = main.table.table_size.x * 12.0
	main._solo_deploy_fsm["d"] = main.table.table_size.y * 12.0
	main._solo_deploy_fsm["seed"] = 7
	main._solo_deploy_fsm["phase"] = "main"
	main._solo_deploy_fsm["human_turn"] = true
	main._solo_deploy_fsm["winner_is_ai"] = false
	main.terrain_overlay.set_deployment_axis(SoloController.edge_axis(edge))
	main.terrain_overlay.set_deployment_colors_flipped(flipped)
	await main._solo_deploy_begin_side(edge)


static func deploy_fsm(main: Node) -> Dictionary:
	return (main._solo_deploy_fsm as Dictionary).duplicate(true)


static func end_round_on_host(main: Node) -> void:
	main._solo_batch = true
	await main._solo_end_round()


static func send_join_state(host: Node, peer_id: int) -> void:
	await host._send_join_state(peer_id)


static func set_redeploy_snapshot(main: Node, answers: Array) -> void:
	main._redeploy_setup.restore(answers)


static func redeploy_snapshot(main: Node) -> Array:
	return main._redeploy_setup.snapshot()


static func set_pending_replies(main: Node, count: int, ai_last: bool) -> void:
	main._solo_pending_replies = count
	main._solo_ai_took_last_activation = ai_last


static func pending_replies(main: Node) -> int:
	return int(main._solo_pending_replies)


static func ai_took_last(main: Node) -> bool:
	return bool(main._solo_ai_took_last_activation)


static func phase_status_text(main: Node) -> String:
	main._update_game_phase_ui()
	return str(main._game_phase_status_label.text) if main._game_phase_status_label != null else ""


static func remote_phase_changed(main: Node, phase: int) -> void:
	main._on_remote_game_phase_changed(phase)


static func log_text(main: Node) -> String:
	return main.battle_log.export_as_text() if main.battle_log != null else ""


static func clear_log(main: Node) -> void:
	if main.battle_log != null:
		main.battle_log.clear()


static func set_fast_batch(main: Node) -> void:
	main._solo_fast = true
	main._solo_batch = true
	main._solo_auto_saves = true


static func build_coop_room_state(main: Node) -> Dictionary:
	return main._build_coop_room_state()


static func apply_coop_room_state(main: Node, state: Dictionary) -> void:
	main._apply_coop_room_state(state)


static func broadcast_coop_room_state(main: Node, target_peer: int = 0) -> void:
	main._broadcast_coop_room_state(target_peer)


static func sync_unit_property(main: Node, gu: GameUnit, key: String, val: Variant) -> void:
	main._sync_unit_property(gu, key, val)


static func set_unit_visible(main: Node, gu: GameUnit, vis: bool) -> void:
	main._solo_set_unit_visible(gu, vis)


static func clear_solo_controller(main: Node) -> void:
	if main.solo_controller != null:
		main.solo_controller.free()
		main.solo_controller = null


static func set_redeploy_done(main: Node, done: bool) -> void:
	if main.solo_controller != null:
		main.solo_controller._redeploy_done = done


static func redeploy_done(main: Node) -> bool:
	return main.solo_controller != null and bool(main.solo_controller._redeploy_done)


static func clear_mission_id(main: Node) -> void:
	main._solo_mission_id = ""


static func ensure_solo_controller(main: Node) -> void:
	main._ensure_solo_controller()
