extends RefCounted
## Test facade for online co-op R1 ("who drives"): wires a pair of live main.tscn tables and
## exposes the real UI / radial entry points without touching main private internals from the suite.


static func wire_net_signals(main: Node, net: Node) -> void:
	net.remote_activation_updated.connect(main._on_remote_activation_updated)
	net.turn_state_received.connect(main._on_turn_state_received)
	net.remote_round_advanced.connect(main._on_remote_round_advanced)
	net.remote_wounds_updated.connect(main._on_remote_wounds_updated)
	net.remote_unit_marker_updated.connect(main._on_remote_unit_marker_updated)
	net.remote_casts_updated.connect(main._on_remote_casts_updated)
	net.remote_spell_mods_updated.connect(main._on_remote_spell_mods_updated)
	net.remote_unit_visibility_updated.connect(main._on_remote_unit_visibility_updated)
	net.remote_log_event_received.connect(main._on_remote_log_event)
	net.command_received.connect(main._on_network_command)


static func start_activation_via_radial(acting: Node, other: Node, unit: GameUnit) -> void:
	var a_name := acting.name
	var o_name := other.name
	other.name = "_OtherTable"
	acting.name = "Main"
	if not CoreActivation.session_open(unit.unit_id):
		await acting.radial_menu_controller.card_start_activation(unit)
	acting.name = a_name
	other.name = o_name


static func end_activation_via_radial(acting: Node, other: Node, unit: GameUnit) -> void:
	var a_name := acting.name
	var o_name := other.name
	other.name = "_OtherTable"
	acting.name = "Main"
	if not CoreActivation.session_open(unit.unit_id):
		await acting.radial_menu_controller.card_start_activation(unit)
	await acting.radial_menu_controller.card_toggle_activation(unit)
	acting.name = a_name
	other.name = o_name


static func click_coordinate_receiver(main: Node, receiver: GameUnit) -> void:
	await main._solo_coordinate_click(receiver)


static func decline_coordinate(main: Node, bearer: GameUnit) -> void:
	main._solo_end_targeting()
	await main._solo_coordinate_decline(bearer)


static func set_ai_busy(main: Node, busy: bool) -> void:
	main._solo_ai_busy = busy


static func run_pump(main: Node) -> void:
	await main._solo_pump()


static func undo_activation_via_radial(acting: Node, other: Node, unit: GameUnit) -> void:
	var a_name := acting.name
	var o_name := other.name
	other.name = "_OtherTable"
	acting.name = "Main"
	await acting.radial_menu_controller.card_toggle_activation(unit)
	acting.name = a_name
	other.name = o_name


static func serialize_state(main: Node) -> Dictionary:
	return main.save_manager.serialize_game_state()


static func coordinate_target_open(main: Node) -> bool:
	return bool(main._solo_target_mode.get("coordinate", false))


static func coordinate_hold_id(main: Node) -> int:
	return int(main._solo_coordinate_hold_id)


static func ai_busy(main: Node) -> bool:
	return bool(main._solo_ai_busy)


static func pending_replies(main: Node) -> int:
	return int(main._solo_pending_replies)


static func ai_took_last_activation(main: Node) -> bool:
	return bool(main._solo_ai_took_last_activation)


static func set_fast_ai(main: Node, fast: bool) -> void:
	main._solo_fast = fast


static func set_batch(main: Node, batch: bool) -> void:
	main._solo_batch = batch


static func set_auto_saves(main: Node, auto_saves: bool) -> void:
	main._solo_auto_saves = auto_saves


static func ensure_solo(main: Node) -> void:
	main._ensure_solo_controller()


## The host presses Next Round and says yes to its question. False: the table refused the press.
static func press_next_round(main: Node) -> bool:
	main._on_next_round()
	var card: Variant = main._action_confirm_card
	if not is_instance_valid(card) or (card as Node).is_queued_for_deletion():
		return false
	(card as PromptCard).ok_button.pressed.emit()
	return true
