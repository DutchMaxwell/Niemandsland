extends RefCounted
## Test facade for online co-op R3a/R3b (deployment view & partner hand-off): wires two connected
## live tables and drives roll-off button, host guided deployment setup, partner panel buttons,
## and log/toast/stage verification without exposing private main internals in the suites.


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
	return str(main._solo_deploy_ui_label.text) if main._solo_deploy_ui_label != null else ""


static func deploy_panel_btn1(main: Node) -> Button:
	return main._solo_deploy_ui_btn1 as Button


static func deploy_panel_btn2(main: Node) -> Button:
	return main._solo_deploy_ui_btn2 as Button


static func toast_text(main: Node) -> String:
	return str(main._solo_toast.text) if is_instance_valid(main._solo_toast) else ""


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
