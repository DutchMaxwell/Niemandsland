extends RefCounted
## The import dialog hands off here only after Replace. Keep never calls the handler.

static func accept(main: Node, army: OPRApiClient.OPRArmy) -> void:
	await main._on_opr_army_imported(army, army.player_id, false)


## The campaign list text through the same cache the import dialog uses.
static func list_text(main: Node, file: String) -> String:
	return await main._ai_lists.list_text(file)


## A list imported for a computer seat, as the campaign rows play it.
static func accept_ai(main: Node, army: OPRApiClient.OPRArmy, slot: int) -> void:
	await main._on_opr_army_imported(army, slot, true)


## The mission's round limit as the table computes it.
static func mission_rounds(main: Node, mission: String = "") -> int:
	return main._solo_mission_rounds(mission)


## Hide or show a unit on the table (campaign deployment reserves).
static func set_unit_visible(main: Node, unit: GameUnit, visible: bool) -> void:
	main._solo_set_unit_visible(unit, visible)


## Whether the table has marked the both-AI game finished.
static func game_finished(main: Node) -> bool:
	return main._solo_game_finished


## Send the imported models through the paced army transfer.
static func publish(main: Node, army: OPRApiClient.OPRArmy, models: Array[Node3D]) -> void:
	await main._broadcast_army_import(army, models)


static func start_tutorial(main: Node) -> TutorialDirector:
	await main._start_tutorial()
	return main._tutorial_director


## Whether the table still belongs to the lessons' own bundled board.
static func tutorial_table(main: Node) -> bool:
	return main._tutorial_table


static func waiting(main: Node, slot: int) -> Array:
	return main._units_still_on_tray(slot)


## A full unit frame as accepted by the network manager. Wait for the receiver's async build.
static func receive(main: Node, title: String, net_id: int, expected := 1, missing_model := false) -> void:
	main.network_manager.remote_army_header_received.emit(2, title, expected)
	var data := {"unit_id": title, "unit_properties": {"player_id": 2, "name": title, "game_system": "gf"},
		"models": [{"properties": {"player_id": 2}}]}
	var objects := [{"type": "opr_unit", "game_unit_id": title, "network_id": net_id, "model_index": 0}]
	main.network_manager.remote_army_unit_received.emit(data, [] if missing_model else objects, 2)
	await main._on_remote_army_complete(2, {})


## A recording net stands in for the table's own: its army frames reach the receivers main wires to the real one.
static func wire_army_receivers(main: Node, net: Node) -> void:
	net.remote_army_header_received.connect(main._on_remote_army_header)
	net.remote_army_unit_received.connect(main._on_remote_army_unit)
	net.remote_army_complete_received.connect(main._on_remote_army_complete)


## The roads that open and close the loading panel: the table's own handlers, under names a suite may use.
static func army_header(main: Node, slot: int, title: String, count: int, from_peer := 0) -> void:
	main.network_manager._command_sender = from_peer
	main._on_remote_army_header(slot, title, count)
	main.network_manager._command_sender = 0


static func army_complete(main: Node, slot: int) -> void:
	await main._on_remote_army_complete(slot, {})


static func wait_runs_out(main: Node, slot: int) -> void:
	main._abort_import_await(slot)


static func player_left(main: Node, peer: int) -> void:
	main._on_player_left(peer)


## The network manager's own handler: the connection to `peer` is gone.
static func peer_lost(net: Node, peer: int) -> void:
	net._on_peer_disconnected(peer)


static func link_lost(main: Node) -> void:
	main._on_relay_connection_lost()


## The button Disconnect.
static func leave_the_room(main: Node) -> void:
	main._on_disconnect_pressed()


## The host is back in its room; the relay has not named anybody yet.
static func link_is_back(main: Node) -> void:
	main._on_host_rejoined()


static func host_paused(main: Node) -> void:
	main._on_host_paused()


## True while the table holds back its own cursor and camera because an army is moving over the wire.
static func army_syncing(main: Node) -> bool:
	return main._is_army_syncing


static func join(main: Node, state: Dictionary) -> void:
	await main._rpc_sync_game_state(state)


## The host's side of a join: the full state goes to `peer` over the table's network manager.
static func send_state(main: Node, peer: int) -> void:
	main._sync_state_to_peer(peer)


## The host has loaded another game: every guest is sent its table.
static func send_loaded(main: Node) -> void:
	main._sync_loaded_state_to_clients()


## A guest's report at the host: the full table of `attempt` stands there.
static func table_stands(main: Node, peer: int, attempt: int) -> void:
	main._on_network_command("table_stands", {"attempt": attempt}, peer)


static func host_command(main: Node, type: String, payload: Variant, peer: int) -> void:
	main._on_network_command(type, payload, peer)


## A carried relic as a load leaves it: at its bearer and hidden.
static func show_carried(main: Node) -> void:
	main._solo_rebind_carried_after_load()


static func leave_table(main: Node) -> void:
	main._exit_tree()


static func load_save(main: Node, path: String) -> Error:
	return await main._load_player_save(path)


## The list of another player's army that was built here last.
static func remote_army_name(main: Node, slot: int) -> String:
	return main._remote_army_names.get(slot, "")


static func toast(main: Node) -> String:
	return main._plain_toast.text if is_instance_valid(main._plain_toast) else ""


## Use the same phase and Ready handlers as the table when a test records the command channel.
static func wire_ready(main: Node, net: Node) -> void:
	net.remote_game_phase_changed.connect(main._on_remote_game_phase_changed)
	net.ready_state_changed.connect(main._on_ready_state_changed)
	net.remote_table_clearing.connect(main._end_play_on_replaced_table)
	main._update_game_phase_ui()


## This table is replaced by another one (a load, or the host's table with a new number).
static func table_is_replaced(main: Node) -> void:
	main._end_play_on_replaced_table()


## Deliver only the Ready and phase messages. The army stream has its own receiver tests.
static func relay_ready(sender: Node, receiver: Node) -> void:
	var frames: Array = sender.wire.duplicate()
	sender.wire.clear()
	for frame in frames:
		if frame.t == "rpc" and frame.p.m in ["_rpc_report_ready", "_rpc_set_game_phase", "_rpc_ready_withdrawn"]:
			receiver._on_raw_command(sender.my_slot, MPCommand.encode(frame.t, 1, frame.p, frame.n))


## Deliver the paced army from this guest, including the header and completion.
static func relay_import(sender: Node, receiver: Node) -> int:
	var delivered := 0
	for frame in sender.wire:
		if frame.t == "rpc" and str(frame.p.m).begins_with("sync_army_"):
			receiver._on_raw_command(sender.my_slot, MPCommand.encode(frame.t, 1, frame.p, frame.n))
			delivered += 1
	sender.wire.clear()
	return delivered


## `seconds` of game time, ten times as fast. The slow frame of what was done before is over first: it would count tenfold.
static func time_passes(tree: SceneTree, seconds: float) -> void:
	for i in 2:
		await tree.process_frame
	Engine.time_scale = 10.0
	await tree.create_timer(seconds).timeout
	Engine.time_scale = 1.0


static func loading(main: Node) -> bool:
	return is_instance_valid(main._progress_overlay())
