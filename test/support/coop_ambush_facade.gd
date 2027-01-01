extends RefCounted
## Test facade for Piece 2c (co-op Ambush arrivals for two human partners + NACHTMAHR on seat 3).


static func run_arrivals(main: Node, round_number: int, open: Dictionary = {}) -> void:
	await main._solo_alternate_ambush_arrivals(round_number, open)


static func take_open_arrivals(main: Node) -> Dictionary:
	return main._take_open_arrivals()


static func note_arrivals(main: Node, round_number: int, last: int, passed: Dictionary,
		opener: int = 1, last_human_placer: int = 0, human_passed: Dictionary = {}) -> void:
	if last_human_placer > 0 or not human_passed.is_empty():
		main._note_arrivals(round_number, last, passed, opener, last_human_placer, human_passed)
	else:
		main._note_arrivals(round_number, last, passed, opener)


static func deliver_command(main: Node, cmd_type: String, payload: Variant, from_peer: int = 1) -> void:
	await main._on_network_command(cmd_type, payload, from_peer)


static func deploy_panel_button(main: Node, label_contains: String) -> Button:
	var ui: Node = main._solo_deploy_ui
	if ui == null or not is_instance_valid(ui):
		return null
	for b in ui.find_children("*", "Button", true, false):
		var btn := b as Button
		if btn != null and btn.visible and btn.text.contains(label_contains):
			return btn
	return null


static func deploy_panel_visible(main: Node) -> bool:
	var ui: Node = main._solo_deploy_ui
	return ui != null and is_instance_valid(ui) and ui.visible


static func set_ai_took_last(main: Node, val: bool) -> void:
	main._solo_ai_took_last_activation = val


static func set_ambush_timeout(main: Node, seconds: float) -> void:
	main._ambush_turn_timeout_s = seconds


static func cancel_ambush(main: Node) -> void:
	main._cancel_ambush()


static func log_text(main: Node) -> String:
	return main.battle_log.export_as_text() if main.battle_log != null else ""
