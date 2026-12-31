extends GdUnitTestSuite
## Record a confirmed Clear Table with the busy banner up. Play it into the other
## seat mid-import, then deliver the return traffic to the seat that cleared.

signal departure_processed

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const PresenceFrames := preload("res://test/support/presence_frames.gd")
const STOPPED := "The table was cleared. Import the army again."
const SAVE := "user://a_save_by_hand_during_a_build.nml"
const LOADING := "Wait for the table to finish loading."

var _runner: GdUnitSceneRunner
var _main: Node
var _before: Array
var _original: Node
var _returned := false


## Keep the real paced army sender, command checks and held-command queue.
class Seat:
	extends "res://scripts/network_manager.gd"
	var wire := []
	var guest_peer := 2

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return 1 if is_host else 2

	func get_my_peer_id() -> int:
		return 1 if is_host else guest_peer

	func _is_session_host() -> bool:
		return is_host

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func send_command(type: String, payload: Variant = {}, target: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "target": target, "n": number_for(type, payload)})
		return true

	func deliver(other: Node, frame: Dictionary) -> void:
		other._on_raw_command(
			get_my_peer_id(), MPCommand.encode(frame.t, 1, frame.p, frame.get("n", []))
		)

	func disconnect_guest(peer: int) -> void:
		_on_peer_disconnected(peer)


class PendingModels:
	extends ModelLibrary
	signal downloaded
	var waiting := false

	func ensure_models(_unit_specs: Array) -> void:
		waiting = true
		await downloaded


class LocalLists:
	extends OPRApiClient
	var army: OPRArmy

	func import_from_share_link(_link: String) -> OPRArmy:
		return army


func before_test() -> void:
	Boot.arm_harness_mode()
	_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)
	_original = _main.network_manager
	_returned = false


func after_test() -> void:
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	_seat(_original)
	Boot.free_stray_root_nodes(get_tree(), _before)
	_main = null
	_runner = null


func _seat(net: Node) -> void:
	_main.network_manager = net
	_main.object_manager._network_manager = net


func _accept(army: OPRApiClient.OPRArmy) -> void:
	await Import.accept(_main, army)
	_returned = true


func _wait_for_return() -> void:
	for i in 40:
		await get_tree().process_frame
		if _returned:
			break
	assert_bool(_returned).is_true()
	assert_bool(_main.save_manager.is_restore_in_flight()).is_false()


func _net(host: bool, table: Node = _main) -> Seat:
	var net := Seat.new()
	table.add_child(net)
	net.is_host = host
	net.table_number.take_over(["column", 1])
	net.peer_to_slot[1] = 1
	net.peer_to_slot[2] = 2
	net.slot_to_peer[1] = 1
	net.slot_to_peer[2] = 2
	net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	if host:
		net.connected_peers.append(2)
	net.army_manager = table.opr_army_manager
	var original: Node = table.network_manager
	net.table_rebuilding = original.table_rebuilding
	for event in [
		&"session_busy_changed",
		&"remote_table_clearing",
		&"remote_table_cleared",
		&"army_cut",
		&"army_clear_queued",
		&"command_received",
		&"player_disconnected",
		&"peer_version_validated",
	]:
		for connection in original.get_signal_connection_list(event):
			net.connect(event, connection.callable)
	Import.wire_army_receivers(table, net)
	return net


func _record_clear(loader: Seat, other: Seat) -> Dictionary:
	_seat(other)
	loader.broadcast_peer_busy(true)
	loader.deliver(other, loader.wire.pop_back())
	assert_bool(other.is_any_remote_peer_busy()).is_true()
	assert_object(_main.find_child("PeerBusyBanner", true, false)).is_not_null()
	assert_bool(_main.clear_all_btn.disabled).is_false()
	_main.clear_all_btn.pressed.emit()
	for child in _main.get_children():
		if child is PromptCard:
			child.ok_button.pressed.emit()
	for i in 30:
		await get_tree().process_frame
		for frame in other.wire:
			if frame.p.get("m") == "clear_objects_networked":
				return frame
	return {}


func _column() -> OPRApiClient.OPRArmy:
	var units := []
	for i in 12:
		units.append(
			{"id": "patrol%d" % i, "selectionId": "s%d" % i, "name": "Patrol%d" % i, "size": 1}
		)
	var manager: OPRArmyManager = _main.opr_army_manager
	var army := manager.api_client.build_army_offline(
		{"gameSystem": "gf", "name": "Column", "units": units}
	)
	army.player_id = 1
	return army


## `what` stands half built, or its models are still on their way. Returns what ends the build and
## how many units and figures stand then.
func _half_built(what: String) -> Array:
	if what == "an army that arrives":
		await _in_progress()
		return [_wait_for_return, 12, 12]
	if what == "an own list":
		_accept(_column())
		for i in 40:
			if _main.opr_army_manager.model_to_unit.size() > 0:
				break
			await get_tree().process_frame
		assert_int(_main.opr_army_manager.model_to_unit.size()).is_between(1, 11)
		return [_wait_for_return, 12, 12]
	var models := PendingModels.new()
	_main.add_child(models)
	_main.opr_army_manager.model_library = models
	var props := {"player_id": 2, "name": "Late", "game_system": "gf", "faction_folder": "patrol"}
	var figure := {"properties": {"player_id": 2}}
	var unit := {"unit_id": "late", "unit_properties": props, "models": [figure, figure, figure]}
	var band := 2 * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + 900
	var objects := range(3).map(
		func(i: int) -> Dictionary: return {
			"type": "opr_unit", "game_unit_id": "late", "network_id": band + i, "model_index": i
		}
	)
	var net: Node = _main.network_manager
	net.sync_unit_created({"v": net.UNIT_CREATED_WIRE_VERSION, "unit": unit, "objects": objects})
	await Boot.settle(get_tree(), 3)
	assert_bool(models.waiting).override_failure_message("fixture: the unit waits for no model").is_true()
	var lands := func() -> void:
		models.downloaded.emit()
		await _main.save_manager.restore_settled()
	return [lands, 1, 3]


func _toast() -> String:
	var label := _main.get_node_or_null("UI/SoloActionToast") as Label
	return label.text if label != null and label.visible else ""


func _forget_toast() -> void:
	var label := _main.get_node_or_null("UI/SoloActionToast") as Label
	if label != null:
		label.text = ""


## A file written meanwhile would hold half of it. Save Game opens no window, and a name that was typed before the
## build began is not written either: the older file of that name stays as it was. Once all stands, the save is whole.
func test_a_save_by_hand_waits_until_the_build_is_done(what: String, test_parameters := [
		["an own list"], ["an army that arrives"], ["one unit from another table"]]) -> void:
	var older := FileAccess.open(SAVE, FileAccess.WRITE)
	older.store_string("older")
	older.close()
	var dialog: SaveGameDialog = _main.save_game_dialog
	var build: Array = await _half_built(what)
	assert_bool(_main.save_manager.is_restore_in_flight()).is_true()

	_main.save_game_btn.pressed.emit()
	assert_array([dialog.visible, _toast()]).is_equal([false, LOADING])
	_forget_toast()
	dialog.file_selected.emit(SAVE)
	assert_str(FileAccess.get_file_as_string(SAVE).left(40)).is_equal("older")
	assert_str(_toast()).is_equal(LOADING)

	await (build[0] as Callable).call()
	_main.save_game_btn.pressed.emit()
	assert_bool(dialog.visible).override_failure_message("no save after the build").is_true()
	dialog.hide()
	dialog.file_selected.emit(SAVE)
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
	var held: Dictionary = saved if saved is Dictionary else {}
	var figures := (held.get("objects", []) as Array).filter(
		func(o: Dictionary) -> bool: return o.get("type") == "opr_unit"
	)
	assert_array([held.get("game_units", []).size(), figures.size()]).is_equal([build[1], build[2]])


func test_host_clear_stops_the_guest_import() -> void:
	await _clear_from_other_seat()


func test_a_guests_clear_does_not_stop_the_host_import() -> void:
	var loader := _net(true)
	var other := _net(false)
	_seat(other)
	loader.broadcast_peer_busy(true)
	other.deliver(loader, loader.wire.pop_back())
	other.wire.clear()
	_main.clear_all_btn.pressed.emit()
	await Boot.settle(get_tree())
	for child in _main.get_children():
		assert_bool(child is PromptCard and not child.is_queued_for_deletion()).override_failure_message("the guest was asked to confirm").is_false()
	var stray: Array = PresenceFrames.without_presence(other.wire)
	assert_array(stray).override_failure_message("the guest's Clear Table sent something other than presence: %s" % str(stray)).is_empty()
	var toast := _main.get_node_or_null("UI/SoloActionToast") as Label
	assert_str(toast.text if toast != null and toast.visible else "").override_failure_message("nobody told the player").is_equal("Only the host clears the table.")
	_seat(loader)
	var manager: OPRArmyManager = _main.opr_army_manager
	var army := _column()
	army.player_id = loader.get_my_player_slot()
	_accept(army)
	await _wait_for_return()
	assert_bool(manager.armies.is_empty()).override_failure_message("the host's import stopped").is_false()
	assert_bool(manager.game_units.is_empty()).override_failure_message("the host's army did not land").is_false()


func _clear_from_other_seat() -> void:
	var loader := _net(false)
	var other := _net(true)
	var clear := await _record_clear(loader, other)
	assert_bool(clear.is_empty()).is_false()
	if clear.is_empty():
		return
	_seat(loader)
	var manager: OPRArmyManager = _main.opr_army_manager
	var army := _column()
	army.player_id = loader.get_my_player_slot()
	var progress := []
	var published := []
	manager.army_spawned.connect(func(_army, _models): published.append(true))
	manager.spawn_progress.connect(
		func(i, n):
			progress.append(i)
			if i == 5:
				assert_int(n).is_equal(12)
				assert_bool(_main.save_manager.is_restore_in_flight()).is_true()
				other.deliver(loader, clear)
	)
	_accept(army)
	await _wait_for_return()
	for i in 60:
		await get_tree().create_timer(0.1).timeout
		if not Import.army_syncing(_main):
			break
	assert_bool(Import.army_syncing(_main)).is_false()
	assert_array(progress).is_equal([1, 2, 3, 4, 5])
	assert_array(published).is_empty()
	_empty_table()
	assert_str(Import.toast(_main)).is_equal(STOPPED)
	# Switch this scene back to the clearing seat and deliver the response in wire order.
	_seat(other)
	var busy := []
	var army_frames := []
	for frame in loader.wire:
		var method: String = frame.p.get("m", "")
		if method == "sync_peer_busy":
			busy.append(frame.p.a[0])
		elif method == "clear_objects_networked":
			assert_bool(loader.is_host).is_true()
		elif method.begins_with("sync_army_"):
			army_frames.append(method)
		else:
			continue
		loader.deliver(other, frame)
	await Boot.settle(get_tree(), 35)
	assert_array(loader.table_number.wire()).is_equal(["column", 2])
	assert_array(other.table_number.wire()).is_equal(["column", 2])
	assert_array(busy).is_equal([true, false])
	assert_array(army_frames).is_empty()
	assert_bool(other.is_any_remote_peer_busy()).is_false()
	assert_bool(loader.is_any_remote_peer_busy()).is_false()
	assert_object(_main.find_child("PeerBusyBanner", true, false)).is_null()
	_empty_table()


func _empty_table() -> void:
	assert_bool(_main.opr_army_manager.game_units.is_empty()).is_true()
	assert_bool(_main.opr_army_manager.armies.is_empty()).is_true()
	assert_bool(_main.opr_army_manager.army_trays.is_empty()).is_true()
	assert_bool(_main.save_manager.is_restore_in_flight()).is_false()
	assert_bool(Import.loading(_main)).is_false()


func _stream() -> void:
	await Import.army_complete(_main, 2)
	_returned = true


func _incoming(first: int, detailed := false, slot := 2) -> void:
	Import.army_header(_main, slot, "Guest", 12)
	for i in 12:
		var id := "unit%d" % (first + i)
		var data := {
			"unit_id": id,
			"unit_properties": {"player_id": slot, "name": id, "game_system": "gf"},
			"models": [{"properties": {"player_id": slot}}]
		}
		if detailed:
			data.unit_properties.game_system = "aofr"
			if i == 0:
				data.unit_properties.attached_heroes = ["unit%d" % (first + 1)]
				data.unit_properties.regiment_mode = true
				data.regiment = {"frontage": 1, "network_id": 7000}
				data.is_shaken = true
			elif i == 1:
				data.unit_properties.attached_to = "unit%d" % first
		var objects := [
			{"type": "opr_unit", "game_unit_id": id, "network_id": first + i, "model_index": 0}
		]
		_main.network_manager.remote_army_unit_received.emit(data, objects, slot)


func _in_progress(detailed := false) -> void:
	_incoming(2000, detailed)
	_stream()
	for i in 40:
		if _main.object_manager.find_by_network_id(2004) != null:
			break
		await get_tree().process_frame
	assert_object(_main.object_manager.find_by_network_id(2004)).is_not_null()
	await get_tree().process_frame
	assert_bool(_main.save_manager.is_restore_in_flight()).is_true()


func test_local_clear_stops_a_guest_army_between_models() -> void:
	_main.network_manager.is_host = true
	await _in_progress()
	_main.object_manager.clear_all_objects()
	await _wait_for_return()
	assert_bool(Import.army_syncing(_main)).is_false()
	for i in 12:
		assert_object(_main.object_manager.find_by_network_id(2000 + i)).is_null()


func test_clear_before_the_first_model_cancels_the_waiting_import() -> void:
	var manager: OPRArmyManager = _main.opr_army_manager
	var published := []
	manager.army_spawned.connect(func(_army, _models): published.append(true))
	_accept(_column())
	await get_tree().process_frame
	_main.object_manager.clear_all_objects()
	await _wait_for_return()
	assert_array(published).is_empty()
	assert_bool(manager.game_units.is_empty()).is_true()
	assert_str(Import.toast(_main)).not_contains("table was cleared")


func test_clear_between_the_header_and_completion_explains_the_missing_army() -> void:
	var host := _net(true)
	_seat(host)
	_incoming(2000)
	await ReplacedTable.clear_table(_main)
	await Import.army_complete(_main, 2)
	_empty_table()
	assert_str(Import.toast(_main)).is_equal(STOPPED)


func _last_busy(net: Seat) -> bool:
	for i in range(net.wire.size() - 1, -1, -1):
		var data: Dictionary = net.wire[i].p
		if data.get("m") == "sync_peer_busy":
			return data.a[0]
	fail("No busy announcement")
	return false


func _check_busy_until_done(net: Seat) -> void:
	assert_bool(_main.save_manager.is_restore_in_flight()).is_true()
	assert_bool(Import.loading(_main)).is_true()
	assert_bool(_last_busy(net)).is_true()
	await Boot.settle(get_tree(), 35)
	assert_bool(_main.save_manager.is_restore_in_flight()).is_false()
	assert_bool(Import.loading(_main)).is_false()
	assert_bool(Import.army_syncing(_main)).is_false()
	assert_bool(_last_busy(net)).is_false()


func test_next_stream_for_the_same_seat_owns_its_panel_and_busy_banner() -> void:
	var host := _net(true)
	_seat(host)
	host.army_numbers[2] = 1001
	await _in_progress()
	await ReplacedTable.clear_table(_main)
	assert_str(Import.toast(_main)).is_equal(STOPPED)
	host.army_numbers[2] = 1002
	host.armies_on_their_way[2] = 2
	_incoming(3000)
	Import.army_complete(_main, 2)
	for i in 10:
		await get_tree().process_frame
		if _returned:
			break
	assert_bool(_returned).is_true()
	assert_bool(Import.army_syncing(_main)).is_true()
	assert_bool(host.armies_on_their_way.has(2)).is_true()
	await _check_busy_until_done(host)
	assert_bool(host.armies_on_their_way.has(2)).is_false()
	assert_int(host.armies_here.get(2, 0)).is_equal(1002)
	for i in 12:
		assert_object(_main.object_manager.find_by_network_id(2000 + i)).is_null()
		assert_object(_main.object_manager.find_by_network_id(3000 + i)).is_not_null()


func test_a_local_import_cannot_clear_the_rejoin_banner() -> void:
	var guest := _net(false)
	_seat(guest)
	var army := _column()
	army.player_id = 2
	var state := _join_state(guest)
	_main.opr_army_manager.spawn_progress.connect(
		func(i, n):
			if i == 5 and n == 12:
				Import.link_lost(_main)
				Import.join(_main, state)
	)
	_accept(army)
	for i in 30:
		await get_tree().process_frame
		if _returned:
			break
	assert_bool(_returned).is_true()
	await _check_busy_until_done(guest)
	assert_object(_main.object_manager.find_by_network_id(5011)).is_not_null()
	assert_str(Import.toast(_main)).not_contains("table was cleared")


func test_the_stopped_player_sees_why_the_list_is_missing() -> void:
	_accept(_column())
	_main.clear_all_btn.pressed.emit()
	for child in _main.get_children():
		if child is PromptCard:
			child.ok_button.pressed.emit()
	await _wait_for_return()
	_empty_table()
	assert_str(Import.toast(_main)).is_equal(STOPPED)


func _join_state(guest: Seat) -> Dictionary:
	var objects := []
	for i in 12:
		objects.append(
			{
				"type": "miniature",
				"position": [0.03 * i, 0, 0],
				"rotation": [0, 0, 0],
				"network_id": 5000 + i
			}
		)
	return {
		"_host_version": guest.get_game_version(),
		"table_number": guest.table_number.wire(),
		"attempt": 1,
		"objects": objects,
		"game_units": [],
		"table": {},
		"object_counter": 12,
		"game_state": {}
	}


func test_a_host_clear_during_join_runs_after_the_join_without_an_import_warning() -> void:
	var guest := _net(false)
	_seat(guest)
	Import.join(_main, _join_state(guest))
	for i in 40:
		if _main.object_manager.find_by_network_id(5004) != null:
			break
		await get_tree().process_frame
	assert_bool(_main.save_manager.is_restore_in_flight()).is_true()
	var at_clear := []
	guest.remote_table_clearing.connect(
		func(): at_clear.append(_main.object_manager.find_by_network_id(5011) != null)
	)
	_queue_clear(guest)
	assert_array(at_clear).is_empty()
	await _check_busy_until_done(guest)
	assert_array(at_clear).is_equal([true])
	assert_object(_main.object_manager.find_by_network_id(5011)).is_null()
	assert_str(Import.toast(_main)).not_contains("table was cleared")


func _queue_clear(guest: Seat, count := 2) -> void:
	var clear := {"m": "clear_objects_networked", "a": [["column", count], true]}
	guest._on_raw_command(1, MPCommand.encode("rpc", 1, clear))


func test_an_old_clear_cannot_interrupt_a_new_import() -> void:
	var guest := _net(false)
	_seat(guest)
	var army := _column()
	army.player_id = 2
	_main.opr_army_manager.spawn_progress.connect(
		func(_i, _n): _queue_clear(guest, 0), CONNECT_ONE_SHOT
	)
	await Import.accept(_main, army)
	assert_int(_main.opr_army_manager.game_units.size()).is_equal(12)
	assert_str(Import.toast(_main)).not_contains("Clear Table")
	assert_array(guest.table_number.wire()).is_equal(["column", 1])
	for i in 60:
		if not Import.army_syncing(_main):
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(Import.army_syncing(_main)).is_false()
	assert_str(Import.toast(_main)).not_contains("table was cleared")


## Let the paced sender finish before checking for a leaked army on the other table.
func _deliver_guest_army(guest: Seat, host: Node) -> Array:
	for i in 60:
		if not Import.army_syncing(_main):
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(Import.army_syncing(_main)).is_false()
	var frames := []
	for frame in guest.wire:
		if str(frame.p.get("m", "")).begins_with("sync_army_"):
			frames.append(frame)
			guest.deliver(host.network_manager, frame)
	guest.wire.clear()
	return frames


func _replay_guest_army(guest: Seat, host: Node) -> int:
	var frames := await _deliver_guest_army(guest, host)
	await Boot.settle(get_tree(), 35)
	assert_bool(host.save_manager.is_restore_in_flight()).is_false()
	return frames.size()


func _host_table() -> Node:
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.size = Vector2i(get_viewport().get_visible_rect().size)
	_main.add_child(viewport)
	var host := (load(Boot.MAIN_SCENE) as PackedScene).instantiate()
	viewport.add_child(host)
	await Boot.settle(get_tree(), 6)
	return host


func test_guest_can_retry_only_after_the_held_clear_runs() -> void:
	# An independent host has already cleared its table. Deliver only the guest's army frames.
	var host := await _host_table()
	host.network_manager.is_host = true
	host.network_manager.table_number.take_over(["column", 2])
	host.network_manager.peer_to_slot[2] = 2
	var guest := _net(false)
	_seat(guest)
	var first := _column()
	first.player_id = 2
	var retry := _column()
	retry.name = "Retry"
	retry.player_id = 2
	var published := []
	_main.opr_army_manager.army_spawned.connect(func(army, _models): published.append(army.name))
	# A is fetching models. B has time to reach the restore lock while Clear still waits.
	var models := PendingModels.new()
	_main.add_child(models)
	var original: ModelLibrary = _main.opr_army_manager.model_library
	_main.opr_army_manager.model_library = models
	first.faction_folder = "patrol"
	_accept(first)
	await Boot.settle(get_tree(), 5)
	assert_bool(models.waiting).is_true()
	assert_bool(_main.save_manager.is_restore_in_flight()).is_true()
	_main.opr_army_manager.model_library = original
	_queue_clear(guest)
	assert_str(Import.toast(_main)).not_contains("again")
	Import.accept(_main, retry)
	assert_str(Import.toast(_main)).contains("Clear Table")
	await Boot.settle(get_tree(), 5)
	models.downloaded.emit()
	await _wait_for_return()
	await Boot.settle(get_tree(), 30)
	assert_array(published).is_empty()
	assert_int(await _replay_guest_army(guest, host)).is_zero()
	assert_bool(host.opr_army_manager.game_units.is_empty()).is_true()
	_empty_table()
	assert_str(Import.toast(_main)).is_equal(STOPPED)
	await Import.accept(_main, retry)
	assert_array(published).is_equal(["Retry"])
	assert_int(_main.opr_army_manager.game_units.size()).is_equal(12)
	assert_int(await _replay_guest_army(guest, host)).is_equal(14)
	assert_int(host.opr_army_manager.game_units.size()).is_equal(12)


## The last army frame is in. Reclaim the same human seat while the host places its models.
func _rejoin(host: Seat, guest: Seat) -> void:
	if not host.connected_peers.has(2):
		host.connected_peers.append(2)
	host.validated_peers[2] = true
	host.slot_to_peer[2] = 2
	host.disconnect_guest(2)
	_announce_return(host, guest)


func _announce_return(host: Seat, guest: Seat) -> void:
	guest.guest_peer = 3
	host.connected_peers.append(3)
	host.wire.clear()
	guest.deliver(
		host,
		{"t": "rpc", "p": {"m": "_rpc_announce_rules_version", "a": [guest.get_rules_version()]}}
	)
	guest.deliver(
		host,
		{
			"t": "rpc",
			"p": {"m": "_rpc_announce_version", "a": [guest.get_game_version(), "tok-2"]}
		}
	)
	assert_bool(host.is_peer_validated(3)).is_true()
	assert_bool(host.is_rejoin(3)).is_true()
	assert_int(host.slot_for_peer(3)).is_equal(2)


## Ignore the slot handshake and the host's own busy broadcast when it finishes building.
func _handover(host: Seat) -> Array:
	var messages := []
	for frame in host.wire:
		var name: String = frame.p.get("m", frame.t)
		if name in ["_rpc_remap_peer", "sync_slot_table", "_rpc_assign_slot"]:
			continue
		if frame.target == 3 or name == "sync_table_settings":
			messages.append(name)
	return messages


## The host's room is Automatic with both seats in its yes.
func _agree(table_node: Node) -> void:
	table_node._rules_room.yes.clear()
	table_node._rules_room.yes["tok-1"] = true
	table_node._rules_room.yes["tok-2"] = true
	table_node._room_wants = [1, 2]
	table_node.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC


func _rule_states(host: Seat) -> Array:
	return host.wire.filter(func(f: Dictionary) -> bool: return f.t == "rules_state")


## A guest who came into a room without the host announces its version again when the host returns and can load the table.
func test_a_guest_who_comes_in_without_the_host_announces_again_and_gets_the_table() -> void:
	var before: MultiplayerPeer = get_tree().get_multiplayer().multiplayer_peer
	var client := ENetMultiplayerPeer.new()
	assert_int(client.create_client("127.0.0.1", 47997)).is_equal(OK)
	get_tree().get_multiplayer().multiplayer_peer = client
	var guest := _net(false)
	_seat(guest)
	guest.wire.clear()
	_main.internet_lobby.host_rejoined.emit()
	await Boot.settle(get_tree(), 3)
	var announced: Array = []
	for frame in guest.wire:
		if frame.t == "rpc" and frame.target == 1:
			announced.append(frame.p.get("m", ""))
	assert_array(announced).contains(["_rpc_announce_rules_version", "_rpc_announce_version"])
	await Import.join(_main, _join_state(guest))
	await Boot.settle(get_tree(), 10)
	assert_object(_main.object_manager.find_by_network_id(5011)).is_not_null()
	client.close()
	get_tree().get_multiplayer().multiplayer_peer = before

func test_rejoin_during_guest_army_build_sends_the_agreement_after_the_snapshot() -> void:
	var table := await _host_table()
	var host := _net(true, table)
	table.network_manager = host
	table.object_manager._network_manager = host
	var guest := _net(false)
	_seat(guest)
	_agree(table)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var army := _column()
	army.player_id = 2
	await Import.accept(_main, army)
	var frames := await _deliver_guest_army(guest, table)
	assert_int(frames.size()).is_equal(14)
	if frames.size() != 14:
		return
	var fifth: int = frames[5].p.a[1][0].network_id
	var last: int = frames[12].p.a[1][0].network_id
	for i in 40:
		if table.object_manager.find_by_network_id(fifth) != null:
			break
		await get_tree().process_frame
	assert_object(table.object_manager.find_by_network_id(fifth)).is_not_null()
	assert_object(table.object_manager.find_by_network_id(last)).is_null()
	assert_bool(table.save_manager.is_restore_in_flight()).is_true()
	_rejoin(host, guest)
	assert_array(_handover(host)).is_empty()
	await Boot.settle(get_tree(), 35)
	var messages := _handover(host)
	assert_int(messages.count("sync_game_state")).is_equal(1)
	assert_int(messages.find("sync_game_state")).is_zero()
	assert_int(messages.find("sync_player_roster")).is_greater(0)
	assert_int(messages.find("sync_table_settings")).is_greater(0)
	var states := _rule_states(host)
	assert_int(states.size()).is_greater(0)
	assert_int(states.back().target).is_zero()
	var names: Array = host.wire.map(func(f: Dictionary) -> String: return str(f.p.get("m", f.t)))
	assert_int(names.rfind("rules_state")).is_greater(names.rfind("sync_table_settings"))
	for frame in host.wire:
		if frame.t in ["sync_game_state", "rules_state"]:
			host.deliver(guest, frame)
	await Boot.settle(get_tree(), 40)
	for side in [table, _main]:
		assert_bool(side.save_manager.is_restore_in_flight()).is_false()
		assert_int(side.opr_army_manager.game_units.size()).is_equal(12)
		assert_object(side.object_manager.find_by_network_id(last)).is_not_null()
		assert_int(side.opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.AUTOMATIC)


func test_guest_who_left_again_during_the_build_gets_no_handover() -> void:
	var host := _net(true)
	var guest := _net(false)
	_seat(host)
	_agree(_main)
	await _in_progress()
	_rejoin(host, guest)
	host.disconnect_guest(3)
	await _wait_for_return()
	await Boot.settle(get_tree(), 2)
	assert_array(_handover(host)).is_empty()


func test_manual_during_the_build_is_not_overwritten_by_the_rejoin() -> void:
	var host := _net(true)
	var guest := _net(false)
	_seat(host)
	_agree(_main)
	await _in_progress()
	_rejoin(host, guest)
	host.command_received.emit("rules_wish", {"on": false}, 3)
	await _wait_for_return()
	await Boot.settle(get_tree(), 2)
	var messages := _handover(host)
	assert_int(messages.count("sync_game_state")).is_equal(1)
	assert_int(messages.count("restore_rules_automation")).is_zero()
	assert_int(_main.opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_int(_rule_states(host).back().p.level).is_equal(RulesAutomation.Level.MANUAL)


func test_complete_guest_army_survives_a_host_disconnect_between_models() -> void:
	var host := _net(true)
	_seat(host)
	await _in_progress(true)
	Import.link_lost(_main)
	# A fast reconnect must receive the whole block, including its parented models.
	host.validated_peers[2] = true
	if not host.connected_peers.has(2):
		host.connected_peers.append(2)
	host.peer_version_validated.emit(2)
	assert_bool(_main.save_manager.is_restore_in_flight()).is_true()
	await _wait_for_return()
	await Boot.settle(get_tree(), 2)
	var states := host.wire.filter(func(f): return f.t == "sync_game_state")
	assert_int(states.size()).is_equal(1)
	if states.size() == 1:
		var ids := []
		for obj in states[0].p.state.objects:
			if obj.get("type") == "opr_unit":
				ids.append(obj.network_id)
		ids.sort()
		assert_array(ids).is_equal(range(2000, 2012))
	var manager: OPRArmyManager = _main.opr_army_manager
	assert_int(manager.game_units.size()).is_equal(12)
	var block := manager.get_game_unit_by_id("unit2000")
	var hero := manager.get_game_unit_by_id("unit2001")
	assert_object(block).is_not_null()
	assert_object(hero).is_not_null()
	if hero != null:
		assert_that(hero.get_attached_to()).is_equal(block)
	assert_bool(manager.regiments.has("unit2000")).is_true()
	assert_object(_main.find_child("ShakenMarker", true, false)).is_not_null()
	assert_bool(Import.loading(_main)).is_false()


func test_reset_discards_a_guest_army_waiting_for_the_restore_lock() -> void:
	_seat(_net(true))
	var owner: int = await _main.save_manager.begin_restore()
	_incoming(3000)
	_stream()
	assert_bool(_returned).is_false()
	Import.link_lost(_main)
	assert_bool(_main.save_manager.restore_superseded(owner)).is_true()
	await _wait_for_return()
	_empty_table()
	assert_object(_main.object_manager.find_by_network_id(3000)).is_null()
	assert_bool(Import.army_syncing(_main)).is_false()


func test_cancelled_import_does_not_enter_recents_or_announce_success() -> void:
	const PATH := "user://recent_cancelled_army_test.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	var guest := _net(false)
	_seat(guest)
	var dialog: OPRImportDialog = _main.opr_import_dialog
	dialog.recent_path = PATH
	var lists := LocalLists.new()
	lists.army = _column()
	dialog.api_client = lists
	dialog.add_child(lists)
	dialog.set_player(2)
	var imported := []
	dialog.army_imported.connect(func(army, _slot, _ai): imported.append(army.name))
	dialog.share_link_input.text = "Column"
	await dialog._on_fetch_from_link()
	var progress := []
	_main.opr_army_manager.spawn_progress.connect(
		func(i, _n):
			progress.append(i)
			_queue_clear(guest),
		CONNECT_ONE_SHOT
	)
	dialog.import_btn.pressed.emit()
	await Boot.settle(get_tree(), 30)
	assert_array(progress).is_equal([1])
	_empty_table()
	assert_array(imported).is_empty()
	assert_array(RecentArmyLists.load_all(PATH)).is_empty()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))


func test_rejoin_after_the_fifth_local_unit_gets_the_whole_column() -> void:
	var host := _net(true)
	var guest := _net(false)
	_seat(host)
	_main.opr_army_manager.spawn_progress.connect(
		func(i, _n):
			if i == 5:
				Import.link_lost(_main)
				_rejoin(host, guest)
				assert_bool(_main.save_manager.is_restore_in_flight()).is_true()
				assert_array(_handover(host)).is_empty()
	)
	_accept(_column())
	await _wait_for_return()
	await Boot.settle(get_tree(), 3)
	var states := host.wire.filter(func(f): return f.t == "sync_game_state")
	assert_int(states.size()).is_equal(1)
	if states.size() == 1:
		var state: Dictionary = states[0].p.state
		var units: Array = state.objects.filter(func(o): return o.get("type") == "opr_unit")
		assert_int(units.size()).is_equal(12)
		assert_int(state.game_units.size()).is_equal(12)
	assert_int(_main.opr_army_manager.game_units.size()).is_equal(12)
	assert_bool(Import.loading(_main)).is_false()


func test_a_table_waiting_behind_an_army_expires_with_its_link(
		ending: String,
		test_parameters := [["second loss"], ["refused"], ["disconnect"], ["host paused"]]
) -> void:
	var guest := _net(false)
	_seat(guest)
	var own := {"p1": 6, "p2": 1, "winner": 1, "ties": []}
	var other := {"p1": 1, "p2": 6, "winner": 2, "ties": []}
	guest.command_received.emit(DeploymentRollOff.CMD_RESULT, own, 1)
	await _in_progress()
	if ending != "host paused":
		Import.link_lost(_main)
	var table := _join_state(guest)
	table["turn_state"] = 2
	table["roll_off"] = other
	Import.join(_main, table)
	assert_bool(Import.loading(_main)).is_true()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(1)
	assert_dict(_main.roll_off_result()).is_equal(own)
	var before: MultiplayerPeer = _main.multiplayer.multiplayer_peer
	match ending:
		"second loss":
			Import.link_lost(_main)
		"refused":
			_main.internet_lobby.relay_reconnect_failed.emit("room gone")
		"disconnect":
			_main.disconnect_button.pressed.emit()
		"host paused":
			_main.internet_lobby.host_paused.emit()
			_main.internet_lobby.host_rejoined.emit()
	_main.multiplayer.multiplayer_peer = before
	guest.is_host = false
	await _wait_for_return()
	await Boot.settle(get_tree(), 30)
	assert_object(_main.object_manager.find_by_network_id(2011)).is_not_null()
	assert_object(_main.object_manager.find_by_network_id(5000)).is_null()
	assert_bool(_main.save_manager.is_restore_in_flight()).is_false()
	assert_bool(Import.loading(_main)).is_false()
	assert_array(guest.wire.filter(func(f): return f.t == "table_stands")).is_empty()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(1)
	assert_dict(_main.roll_off_result()).is_equal(own)
	# A fresh deployment on this same table must still hear a live roll.
	_main.opr_army_manager.game_phase_changed.emit(OPRArmyManager.GamePhase.DEPLOYMENT)
	guest.command_received.emit(DeploymentRollOff.CMD_RESULT, other, 1)
	assert_dict(_main.roll_off_result()).is_equal(other)


func test_a_live_roll_waits_for_the_table_that_does_arrive() -> void:
	var guest := _net(false)
	_seat(guest)
	await _in_progress()
	var table := _join_state(guest)
	table["turn_state"] = 1
	Import.join(_main, table)
	var roll := {"p1": 1, "p2": 6, "winner": 2, "ties": []}
	guest.command_received.emit(DeploymentRollOff.CMD_RESULT, roll, 1)
	assert_dict(_main.roll_off_result()).is_empty()
	for i in 100:
		if not Import.loading(_main):
			break
		await get_tree().process_frame
	assert_object(_main.object_manager.find_by_network_id(5011)).is_not_null()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(2)
	assert_dict(_main.roll_off_result()).is_equal(roll)


func test_two_rejoins_on_the_same_peer_during_the_build_get_one_handover() -> void:
	var host := _net(true)
	var guest := _net(false)
	_seat(host)
	_agree(_main)
	await _in_progress()
	_rejoin(host, guest)
	host.disconnect_guest(3)
	_announce_return(host, guest)
	await _wait_for_return()
	await Boot.settle(get_tree(), 2)
	var messages := _handover(host)
	assert_int(messages.count("sync_game_state")).is_equal(1)
	assert_int(messages.count("restore_rules_automation")).is_zero()
	assert_int(_rule_states(host).back().p.level).is_equal(RulesAutomation.Level.AUTOMATIC)


func test_recovery_and_rejoin_share_one_reply(
		first: String, test_parameters := [["recovery"], ["rejoin"], ["host leaves"]]) -> void:
	var host := _net(true)
	var guest := _net(false)
	_seat(host)
	_agree(_main)
	await _in_progress()
	if first == "recovery":
		host.validated_peers[3] = true
		host.command_received.emit("request_game_state", {}, 3)
	_rejoin(host, guest)
	if first != "recovery":
		host.command_received.emit("request_game_state", {}, 3)
	assert_array(_handover(host)).is_empty()
	if first == "host leaves":
		var before: MultiplayerPeer = _main.multiplayer.multiplayer_peer
		_main.disconnect_button.pressed.emit()
		_main.multiplayer.multiplayer_peer = before
	await _wait_for_return()
	await Boot.settle(get_tree(), 3)
	var messages := _handover(host)
	if first == "host leaves":
		assert_array(messages).is_empty()
		return
	assert_int(messages.count("sync_game_state")).is_equal(1)
	assert_int(messages.count("restore_rules_automation")).is_zero()
	assert_int(_rule_states(host).size()).is_greater(0)


func test_a_returning_player_is_busy_until_the_last_model_stands(
		host: bool, test_parameters := [[true], [false]]) -> void:
	var net := _net(host)
	_seat(net)
	await _in_progress()
	Import.link_lost(_main)
	assert_bool(Import.loading(_main)).is_true()
	net.wire.clear()
	if host:
		_main.internet_lobby.host_rejoined.emit()
	else:
		_main.internet_lobby.relay_reconnected.emit()
	assert_bool(Import.army_syncing(_main)).is_true()
	await _check_busy_until_done(net)
	assert_object(_main.object_manager.find_by_network_id(2011)).is_not_null()


func test_a_local_import_keeps_the_panel_and_announces_busy_again() -> void:
	var host := _net(true)
	_seat(host)
	_main.opr_army_manager.spawn_progress.connect(
		func(i, _n):
			if i == 5:
				Import.link_lost(_main)
				host.wire.clear()
				_main.internet_lobby.host_rejoined.emit()
				assert_bool(Import.loading(_main)).is_true()
				assert_bool(_last_busy(host)).is_true()
	)
	await Import.accept(_main, _column())
	assert_bool(Import.loading(_main)).is_false()
	assert_bool(_last_busy(host)).is_false()


func _first_army_received(slot: int, observations: Array) -> void:
	await Import.army_complete(_main, slot)
	observations.append([Import.loading(_main), Import.army_syncing(_main), _last_busy(_main.network_manager)])


func test_two_arrivals_share_the_banner_until_both_finish(
		first: int, test_parameters := [[2], [3]]) -> void:
	var net := _net(true)
	_seat(net)
	_incoming(2000, false, 2)
	_incoming(3000, false, 3)
	var observations := []
	_first_army_received(first, observations)
	await Import.army_complete(_main, 5 - first)
	assert_array(observations).is_equal([[true, true, true]])
	assert_object(_main.object_manager.find_by_network_id(2011)).is_not_null()
	assert_object(_main.object_manager.find_by_network_id(3011)).is_not_null()
	assert_bool(Import.loading(_main)).is_false()
	assert_bool(Import.army_syncing(_main)).is_false()
	assert_bool(_last_busy(net)).is_false()


func _first_army_sent(army: OPRApiClient.OPRArmy, models: Array[Node3D], observations: Array) -> void:
	await Import.publish(_main, army, models)
	observations.append(Import.army_syncing(_main))


func test_presence_waits_for_both_sends_even_when_one_is_replaced(
		replace: bool, test_parameters := [[false], [true]]) -> void:
	var net := _net(true)
	_seat(net)
	var manager: OPRArmyManager = _main.opr_army_manager
	var first := _column()
	first.units.resize(1)
	manager.armies[1] = first
	var models := await manager.spawn_army(first)
	var second := first
	var others := models
	if not replace:
		second = _column()
		second.player_id = 3
		second.units.pop_front()
		second.units.resize(2)
		manager.armies[3] = second
		others = await manager.spawn_army(second)
	var observations := []
	_first_army_sent(first, models, observations)
	await Import.publish(_main, second, others)
	assert_array(observations).is_equal([true])
	var calls := net.wire.map(func(f): return f.p.get("m"))
	assert_int(calls.count("sync_army_header")).is_equal(2)
	assert_int(calls.count("sync_army_complete")).is_equal(1 if replace else 2)
	assert_bool(Import.army_syncing(_main)).is_false()


func test_a_copy_for_a_seated_guest_keeps_the_agreement(
		newcomer: bool, test_parameters := [[false], [true]]) -> void:
	var table := await _host_table()
	var host := _net(true, table)
	table.network_manager = host
	table.object_manager._network_manager = host
	var guest := _net(false)
	_seat(guest)
	if not host.connected_peers.has(2):
		host.connected_peers.append(2)
	host.validated_peers[2] = true
	host.slot_to_peer[2] = 2
	assert_bool(host.is_rejoin(2)).is_false()
	for side in [table, _main]:
		side.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	if newcomer:
		table._rules_room.yes.clear()
		table._rules_room.yes["tok-1"] = true
		table._room_wants = [1]
		host.peer_version_validated.emit(2)
	else:
		_agree(table)
		guest.deliver(host, {"t": "request_game_state", "p": {}})
	await Boot.settle(get_tree(), 10)
	var reply := []
	for frame in host.wire:
		if frame.t in ["sync_game_state", "rules_state"]:
			reply.append(frame.t)
			host.deliver(guest, frame)
	assert_int(reply.count("sync_game_state")).is_equal(1)
	assert_int(reply.count("rules_state")).is_greater(0)
	assert_array(host.wire.filter(func(f: Dictionary) -> bool: return f.t == "restore_rules_automation")).is_empty()
	await Boot.settle(get_tree(), 10)
	for side in [table, _main]:
		assert_bool(side.save_manager.is_restore_in_flight()).is_false()
		assert_int(side.opr_army_manager.rules_automation).is_equal(
			RulesAutomation.Level.MANUAL if newcomer else RulesAutomation.Level.AUTOMATIC
		)


func test_the_next_room_hears_only_about_a_build_that_is_still_running(
		other_build: bool, test_parameters := [[false], [true]]) -> void:
	var net := _net(false)
	_seat(net)
	if other_build:
		await _in_progress()
	Import.join(_main, _join_state(net))
	if not other_build:
		for i in 40:
			if _main.object_manager.find_by_network_id(5004) != null:
				break
			await get_tree().process_frame
		assert_object(_main.object_manager.find_by_network_id(5004)).is_not_null()
		assert_object(_main.object_manager.find_by_network_id(5011)).is_null()
	assert_bool(_last_busy(net)).is_true()
	net.command_received.emit("session_ended", {}, 1)
	# Let the deferred disconnect finish before placement can resume on the next frame.
	call_deferred("emit_signal", &"departure_processed")
	await departure_processed
	var cards := func() -> Array: return _main.get_children().filter(
		func(c: Node) -> bool: return c is PromptCard and c.title == "Host left"
	)
	assert_array(cards.call()).override_failure_message("told before the table stands").is_empty()
	net.is_host = true
	net.seed_host_identity()
	net.wire.clear()
	net.push_busy_state_to_peer(3)
	assert_int(_handover(net).count("sync_peer_busy")).is_equal(1 if other_build else 0)
	if other_build:
		assert_bool(_last_busy(net)).is_true()
		await _wait_for_return()
		assert_object(_main.object_manager.find_by_network_id(2011)).is_not_null()
		assert_bool(_last_busy(net)).is_false()
	for i in 600:
		if not cards.call().is_empty():
			break
		await get_tree().process_frame
	assert_int(cards.call().size()).override_failure_message("told once, when the table stands").is_equal(1)
	if cards.call().size() == 1:
		cards.call().front().resolve(false)
	await Boot.settle(get_tree(), 35)
	assert_bool(Import.loading(_main)).is_false()
	assert_bool(_main.save_manager.is_restore_in_flight()).is_false()
	net.wire.clear()
	net.push_busy_state_to_peer(3)
	assert_array(_handover(net)).is_empty()
