extends RefCounted
## Public test facade for online co-op Coordinate hand-off load and rejoin tests.


static func wire_net(main: Node, net: Node) -> void:
	net.army_manager = main.opr_army_manager
	main.network_manager = net
	main.radial_menu_controller.network_manager = net
	main.object_manager._network_manager = net
	if main.solo_controller != null:
		main.solo_controller.network_manager = net
	for pair in [
		["command_received", "_on_network_command"],
		["remote_activation_updated", "_on_remote_activation_updated"],
		["remote_round_advanced", "_on_remote_round_advanced"],
		["turn_state_received", "_on_turn_state_received"],
		["remote_game_phase_changed", "_on_remote_game_phase_changed"],
	]:
		if net.has_signal(pair[0]) and main.has_method(pair[1]):
			var cb := Callable(main, pair[1])
			if not net.is_connected(pair[0], cb):
				net.connect(pair[0], cb)


static func restore_net(main: Node, real_net: Node) -> void:
	if not is_instance_valid(main):
		return
	main.network_manager = real_net
	main.radial_menu_controller.network_manager = real_net
	main.object_manager._network_manager = real_net
	if main.solo_controller != null:
		main.solo_controller.network_manager = real_net


static func pending_replies(main: Node) -> int:
	return int(main._solo_pending_replies)


static func ai_busy(main: Node) -> bool:
	return bool(main._solo_ai_busy)


static func coordinate_hold_id(main: Node) -> int:
	return int(main._solo_coordinate_hold_id)


static func coordinate_bearer_id(main: Node) -> int:
	return int(main._table_coordinate_bearer_id)


static func coordinate_hold_active(main: Node) -> bool:
	return bool(main._solo_coordinate_hold_active())


static func coordinate_blocks(main: Node, gu: GameUnit) -> bool:
	return bool(main._coordinate_blocks(gu))


static func coordinate_pick(main: Node, bearer: GameUnit, receiver: GameUnit) -> void:
	await main._solo_coordinate_pick(bearer, receiver)


static func receive_coordinate(main: Node, payload: Dictionary, peer: int) -> void:
	await main._receive_coordinate(payload, peer)


static func sync_state_to_peer(main: Node, peer: int) -> void:
	await main._sync_state_to_peer(peer)


static func receive_game_state(main: Node, state: Dictionary) -> void:
	await main._rpc_sync_game_state(state)


static func finish_human_activation(main: Node, gu: GameUnit) -> void:
	await main._solo_finish_human_activation(gu)


static func set_pending_replies(main: Node, count: int) -> void:
	main._solo_pending_replies = count


static func set_interactive(main: Node) -> void:
	main._solo_batch = false


static func click_coordinate_receiver(main: Node, receiver: GameUnit) -> void:
	await main._solo_coordinate_click(receiver)


static func set_turn_token(main: Node, slot: int) -> void:
	main.call("_apply_turn_token", slot)


static func log_text(main: Node) -> String:
	return main.battle_log.export_as_text() if main.battle_log != null else ""


static func clear_log(main: Node) -> void:
	if main.battle_log != null:
		main.battle_log.clear()


static func has_told_start(seat: int, unit_id: String) -> bool:
	return str(CoreActivation.told_start(seat).get("unit", "")) == unit_id


static func start_activation_via_radial(acting: Node, other: Node, unit: GameUnit) -> void:
	var a_name := acting.name
	var o_name := other.name
	other.name = "_OtherTable"
	acting.name = "Main"
	if not CoreActivation.session_open(unit.unit_id):
		await acting.radial_menu_controller.card_start_activation(unit)
	acting.name = a_name
	other.name = o_name


static func toggle_activation_via_radial(acting: Node, other: Node, unit: GameUnit) -> void:
	var a_name := acting.name
	var o_name := other.name
	other.name = "_OtherTable"
	acting.name = "Main"
	await acting.radial_menu_controller.card_toggle_activation(unit)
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
