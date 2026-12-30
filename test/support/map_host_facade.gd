extends RefCounted
## Test facade for the host-only map editor: drives main's role and join entry points without suites reaching
## into main's private members.


static func install(main: Node, net: Node) -> void:
	net.undeployed_seats = main.network_manager.undeployed_seats
	main.network_manager = net
	main.save_manager.network_manager = net
	if main.radial_menu_controller != null:
		main.radial_menu_controller.network_manager = net
	if not net.remote_table_settings_changed.is_connected(main._on_remote_table_settings_changed):
		net.remote_table_settings_changed.connect(main._on_remote_table_settings_changed)
	if not net.command_received.is_connected(main._on_network_command):
		net.command_received.connect(main._on_network_command)
	if net.has_signal("remote_objective_owner_updated") and not net.remote_objective_owner_updated.is_connected(main._on_remote_objective_owner_updated):
		net.remote_objective_owner_updated.connect(main._on_remote_objective_owner_updated)


static func joined_by_dialog(main: Node) -> void:
	main._on_network_connected()


static func joined_by_link(main: Node) -> void:
	main._on_internet_connected(2)


static func guest_reconnected(main: Node) -> void:
	main._on_guest_reconnected()


static func host_rejoined(main: Node) -> void:
	main._on_host_rejoined()


static func host_paused(main: Node) -> void:
	main._on_host_paused()


static func host_room_ready(main: Node, code := "ABC123") -> void:
	main._on_internet_room_ready(code)


static func disconnect_pressed(main: Node) -> void:
	main._on_disconnect_pressed()


static func reconnect_failed(main: Node, reason := "room gone") -> void:
	main._on_relay_reconnect_failed(reason)


static func internet_disconnected(main: Node) -> void:
	main._on_internet_disconnected()


static func clear_table(main: Node) -> void:
	await main._do_clear_all()


static func open_map(main: Node) -> void:
	main._on_map_layout_pressed()


static func close_editor(main: Node) -> void:
	main.map_layout_editor._on_close_pressed()


static func objectives_changed(main: Node, objectives: Array = []) -> void:
	main._on_objectives_changed(objectives)


static func remote_table_settings(main: Node, settings: Dictionary) -> void:
	main._on_remote_table_settings_changed(settings)


static func deliver_terrain(main: Node, from_peer: int, layout: Dictionary) -> void:
	var frame := MPCommand.encode("rpc", 1, {"m": "sync_table_settings", "a": [{"terrain_layout": layout}]})
	main.network_manager._on_raw_command(from_peer, frame)


static func deliver_objectives(main: Node, from_peer: int, objectives: Array) -> void:
	var frame := MPCommand.encode("rpc", 1, {"m": "sync_table_settings", "a": [{"objectives": objectives}]})
	main.network_manager._on_raw_command(from_peer, frame)


static func deliver_objective_edit(main: Node, from_peer: int, edit: Dictionary, number: Array = []) -> void:
	var frame := MPCommand.encode("objective_edit", 1, edit, number)
	main.network_manager._on_raw_command(from_peer, frame)


static func deliver_objective_owner(main: Node, from_peer: int, index: int, owner: int, number: Array = []) -> void:
	var frame := MPCommand.encode("rpc", 1, {"m": "sync_objective_owner", "a": [index, owner]}, number)
	main.network_manager._on_raw_command(from_peer, frame)


static func deliver_army_header(main: Node, from_peer: int, seat: int, number := 0) -> void:
	var frame := MPCommand.encode("rpc", 1, {"m": "sync_army_header", "a": [seat, "List", 1, number]})
	main.network_manager._on_raw_command(from_peer, frame)


static func army_stands(main: Node, seat: int) -> void:
	var net: Node = main.network_manager
	net.army_is_over(seat, true)
	net._hand_out_held()


static func run_ai_turn(main: Node) -> void:
	await main._run_solo_ai_turn()


static func start_game(main: Node) -> void:
	main._on_start_game_pressed()


static func toast(main: Node) -> String:
	var t: Label = main._solo_toast as Label
	return t.text if is_instance_valid(t) and t.visible else ""


static func set_pick(main: Node, kind: String) -> void:
	match kind:
		"vip":
			main._solo_vip_pick = {"spot": null}
			main._on_map_layout_pressed()
			main.map_layout_editor.begin_vip_pick()
		"relic":
			main._solo_relic_drop_active = {"index": 0, "centre": Vector3.ZERO, "radius": 0.02, "reach": 1.0, "placer": "P1",
				"name": "Courier", "reason": "Shaken"}   # a queued entry names what closing the prompt logs
			main._on_map_layout_pressed()
			main.map_layout_editor.begin_relic_drop(Vector3.ZERO, 0.02, 1.0)
		"secret":
			main._solo_secret_pick = {"relic": -1, "trap": -1}
			main._on_map_layout_pressed()
			main.map_layout_editor.begin_marker_pick()
		"defender":
			main._solo_defender_markers_pick = {"required": 3, "seed": 1, "defender": 1, "dropped": 0}
			main._on_map_layout_pressed()
			main.map_layout_editor.begin_marker_pick(3)


static func pick_open(main: Node) -> bool:
	return not (main._solo_vip_pick.is_empty() and main._solo_secret_pick.is_empty() \
		and main._solo_relic_drop_active.is_empty() and main._solo_defender_markers_pick.is_empty())


static func resize_table(main: Node, size_feet: Vector2) -> void:
	main._set_table_size(size_feet)


static func drop_open_choices(main: Node) -> void:
	main._solo_drop_open_choices()


static func clear_picks(main: Node) -> void:
	main._solo_vip_pick = {}
	main._solo_secret_pick = {}
	main._solo_relic_drop_active = {}
	main._solo_defender_markers_pick = {}
