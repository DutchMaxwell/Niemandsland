extends RefCounted
## Test facade for Piece 2a (guided co-op deployment, online Ready handoff, stale Ready reset, away-partner tray probe).


static func begin_deploy_side(main: Node, ai_edge: Variant = "neg_z") -> void:
	main._solo_deploy_fsm = {
		"phase": "main",
		"winner_is_ai": false,
		"human_out": false,
		"human_scouts": PackedStringArray(),
		"w": 72.0,
		"d": 48.0,
		"seed": 7,
	}
	await main._solo_deploy_begin_side(ai_edge)


static func deploy_fsm(main: Node) -> Dictionary:
	return main._solo_deploy_fsm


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


static func press_ready(main: Node) -> void:
	main._on_start_game_pressed()


static func start_deploy_pressed(main: Node) -> void:
	main._on_solo_deploy_pressed()


static func wire_command_received(main: Node, net: Node) -> void:
	if not net.command_received.is_connected(main._on_network_command):
		net.command_received.connect(main._on_network_command)


static func toggle_ai_seat(main: Node, pressed: bool, seat: int) -> void:
	main._on_solo_ai_toggled(pressed, seat)


static func deliver_command(main: Node, cmd_type: String, payload: Variant, from_peer: int = 1) -> void:
	await main._on_network_command(cmd_type, payload, from_peer)


static func deploy_done_tail(main: Node) -> void:
	main._solo_deploy_done_tail()


static func pending_replies(main: Node) -> int:
	return int(main._solo_pending_replies)


static func engine_enemy(main: Node, attacker: GameUnit, target: GameUnit) -> bool:
	return main._engine_enemy(attacker, target)


static func press_f11(main: Node) -> void:
	await main._run_solo_ai_turn()


static func last_toast(main: Node) -> String:
	var lbl: Variant = main._solo_toast
	if lbl == null or not is_instance_valid(lbl):
		return ""
	return (lbl as Label).text


static func wire_ready_taken_back(main: Node, net: Node) -> void:
	if not net.ready_taken_back.is_connected(main._on_ready_taken_back):
		net.ready_taken_back.connect(main._on_ready_taken_back)


static func ready_asked_again(main: Node) -> String:
	return str(main._ready_asked_again)


## The guide as a save carries it and a load puts it back (file types: the entry goes through JSON).
static func resume_guide_as_after_a_load(main: Node) -> void:
	var entry: Dictionary = JSON.parse_string(JSON.stringify(main._checkpoint.capture(main)))
	main._solo_deploy_fsm = {}
	main._checkpoint.restore(main, entry)


## The host records `seat` as done with its deployment step.
static func close_seat(main: Node, seat: int) -> void:
	main._coop_close_seat(seat)
