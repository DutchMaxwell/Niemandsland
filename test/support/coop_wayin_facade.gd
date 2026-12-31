extends RefCounted
## Test facade for Piece 2 ("The way in": Import/Opponent seat 3, Start Deployment, Ready gate & Ambush reserves).


static func open_import(main: Node) -> void:
	await main._on_import_opr_army()


static func refresh_solo_panel(main: Node) -> void:
	main._refresh_solo_panel()


static func find_start_deployment_button(main: Node) -> Button:
	var box: Node = main.solo_panel_box
	if box == null:
		return null
	for child in box.get_children():
		if not child.is_queued_for_deletion() and child is Button and (child as Button).text == "Start Deployment":
			return child as Button
	return null


static func deploy_ask(main: Node, last: int, winner_is_ai: bool = true) -> Dictionary:
	main._solo_deploy_fsm = {
		"phase": "main",
		"winner_is_ai": winner_is_ai,
		"human_out": false,
		"human_scouts": PackedStringArray(),
	}
	return main._solo_deploy_ask(last)


static func press_ready(main: Node) -> void:
	main._on_start_game_pressed()


static func import_army(main: Node, army: OPRApiClient.OPRArmy, slot: int, ai_controlled: bool) -> void:
	await main._on_opr_army_imported(army, slot, ai_controlled)


static func load_ai_opponent(main: Node, file: String, slot: int, label: String) -> void:
	await main._load_ai_opponent_list(file, slot, label)


static func show_human_deploy_turn(main: Node, handoff: bool = true) -> void:
	main._solo_deploy_show_human_turn(handoff)


static func deploy_fsm(main: Node) -> Dictionary:
	return main._solo_deploy_fsm


static func set_deploy_queue(main: Node, units: Array) -> void:
	main.solo_controller._deploy_alt["queue"] = units


static func deploy_panel_text(main: Node) -> String:
	var panel: Variant = main._solo_deploy_ui_panel
	if panel == null or not is_instance_valid(panel):
		return ""
	var out: PackedStringArray = []
	for lbl in (panel as Node).find_children("*", "Label", true, false):
		out.append((lbl as Label).text)
	return "\n".join(out)


static func last_toast(main: Node) -> String:
	var lbl: Variant = main._solo_toast
	if lbl == null or not is_instance_valid(lbl):
		return ""
	return (lbl as Label).text


static func set_deploy_fsm(main: Node, fsm: Dictionary) -> void:
	main._solo_deploy_fsm = fsm


static func deploy_panel_button(main: Node, label_contains: String) -> Button:
	var ui: Node = main._solo_deploy_ui
	if ui == null or not is_instance_valid(ui):
		return null
	for b in ui.find_children("*", "Button", true, false):
		var btn := b as Button
		if btn != null and btn.visible and btn.text.contains(label_contains):
			return btn
	return null


static func resolve_token_slot(net: Node, token: String, peer: int) -> int:
	return net._resolve_slot_for_token(token, peer)


static func peer_version_validated(main: Node, peer: int) -> void:
	main._on_peer_version_validated(peer)


static func pin_coop_from_host_setup(main: Node) -> void:
	main._pin_coop_from_host_setup()


static func army_import_allowed(main: Node, slot: int) -> bool:
	return main._army_import_allowed(slot)


static func remote_army_header(main: Node, slot: int, name: String, count: int) -> void:
	main._on_remote_army_header(slot, name, count)


static func has_incoming_army(main: Node, slot: int) -> bool:
	return (main._incoming_armies as Dictionary).has(slot)


static func wire_army_and_command_signals(main: Node, net: Node) -> void:
	if not net.remote_army_header_received.is_connected(main._on_remote_army_header):
		net.remote_army_header_received.connect(main._on_remote_army_header)
	if not net.command_received.is_connected(main._on_network_command):
		net.command_received.connect(main._on_network_command)


static func deliver_raw_command(net: Node, from_peer: int, type: String, payload: Variant) -> void:
	net._on_raw_command(from_peer, MPCommand.encode(type, 1, payload))


static func close_seat(main: Node, seat: int) -> String:
	return str(main.call("_coop_close_seat", seat))


static func toggle_ai_seat(main: Node, pressed: bool, slot: int) -> void:
	main._on_solo_ai_toggled(pressed, slot)


static func find_ai_plays_checkbox(main: Node, slot: int) -> CheckButton:
	var box: Node = main.solo_panel_box
	if box == null:
		return null
	var prefix := "AI plays P%d" % slot
	for child in box.get_children():
		if not child.is_queued_for_deletion() and child is CheckButton and (child as CheckButton).text.begins_with(prefix):
			return child as CheckButton
	return null


static func host_record_ready(net: Node, slot: int, ready: bool) -> void:
	net._host_record_ready(slot, ready)


static func ready_for_slot(net: Node, slot: int) -> bool:
	return bool((net._ready_by_slot as Dictionary).get(slot, false))


static func army_syncing(main: Node) -> bool:
	return bool(main._is_army_syncing)
