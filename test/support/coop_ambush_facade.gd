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


## How much of the guest's waiting time the host has counted on the open question.
static func ambush_waited(main: Node) -> float:
	return main._ambush_turn_waited_s


static func cancel_ambush(main: Node) -> void:
	main._cancel_ambush()


static func log_text(main: Node) -> String:
	return main.battle_log.export_as_text() if main.battle_log != null else ""


## A player's real grab of `node`, carried to `to` and not let go. The object manager asks /root/Main about its table,
## and two tables stand side by side here: `main` carries that name while its player grabs.
static func hold_drag(main: Node, node: Node3D, to: Vector3) -> void:
	var first: Node = main.get_tree().root.get_node("Main")
	var own := main.name
	first.name = "MainAside"
	main.name = "Main"
	var om: Node3D = main.object_manager
	om._deselect_all()
	om._add_to_selection(node)
	var cam: Camera3D = main.get_viewport().get_camera_3d()
	om._start_dragging(cam.unproject_position(node.global_position))
	om._update_drag(cam.unproject_position(to))
	main.name = own
	first.name = "Main"


static func is_dragging(main: Node) -> bool:
	return main.object_manager._is_dragging


static func release_drag(main: Node) -> void:
	main.object_manager._stop_dragging()
