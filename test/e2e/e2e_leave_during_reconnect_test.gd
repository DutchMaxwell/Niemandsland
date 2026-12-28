extends GdUnitTestSuite
## Leaving a room during recovery returns the table to local play, even if the old relay speaks again.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Session := preload("res://test/support/leave_session_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const SIDE := {
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"models": 1,
	"z_step_in": 1.2,
	"game_system": "gff",
	"faction_folder": "dwarf_guilds",
	"rules": []
}

var _root_before: Array
var _peer_before: MultiplayerPeer
var _epoch_before: int
var _runner: GdUnitSceneRunner
var _main: Node


## An actual WebSocket server on loopback accepts the old host back if it asks.
class Relay:
	extends Node
	var server := TCPServer.new()
	var port := 0
	var socks: Array[WebSocketPeer] = []
	var asked: Array[String] = []

	func open(on_port := 0) -> void:
		server.listen(on_port, "127.0.0.1")
		port = server.get_local_port()

	func cut() -> void:
		server.stop()
		for s: WebSocketPeer in socks:
			s.close(-1)
		socks.clear()

	func open_links() -> int:
		var count := 0
		for socket: WebSocketPeer in socks:
			if socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
				count += 1
		return count

	func _process(_d: float) -> void:
		while server.is_listening() and server.is_connection_available():
			var s := WebSocketPeer.new()
			s.accept_stream(server.take_connection())
			socks.append(s)
		for s: WebSocketPeer in socks:
			s.poll()
			while (
				s.get_ready_state() == WebSocketPeer.STATE_OPEN
				and s.get_available_packet_count() > 0
			):
				var bytes := s.get_packet()
				if not s.was_string_packet():
					continue
				var m: Variant = JSON.parse_string(bytes.get_string_from_utf8())
				if not m is Dictionary:
					continue
				asked.append(m.get("type"))
				if m.get("type") == "create_room":
					s.send_text(
						JSON.stringify(
							{
								"type": "room_created",
								"code": "ABCDEF",
								"peer_id": 1,
								"takeover": true
							}
						)
					)
				elif m.get("type") == "join_room":
					s.send_text(
						JSON.stringify(
							{
								"type": "room_rejoined_host",
								"code": "ABCDEF",
								"peer_id": 1,
								"takeover": true
							}
						)
					)
				elif m.get("type") == "heartbeat":
					s.send_text(JSON.stringify({"type": "heartbeat_ack"}))


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_peer_before = get_tree().get_multiplayer().multiplayer_peer
	_epoch_before = AiActRecorder.rules_epoch
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	_main.internet_lobby.disconnect_internet_game()
	CoreActivation.reset_all(_main)
	get_tree().get_multiplayer().multiplayer_peer = _peer_before
	AiActRecorder.rules_epoch = _epoch_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


## Use the real lobby and network manager. The socket is down so no live transport is needed.
func _reconnecting(host: bool) -> RelayMultiplayerPeer:
	var lobby: InternetLobby = _main.internet_lobby
	var peer := RelayMultiplayerPeer.new()
	lobby.relay_peer = peer
	lobby.is_host = host
	_main.network_manager.is_host = host
	lobby._connect_recovery_signals()
	peer.relay_reconnecting.emit()
	assert_int(_main.connection_state()).is_equal(2)
	return peer


func test_leaving_during_recovery_ends_the_attempt(
	host: bool,
	door: String,
	test_parameters := [
		[true, "disconnect"],
		[false, "disconnect"],
		[true, "end"],
		[false, "stay"],
		[false, "failed"],
		[true, "failed"]
	]
) -> void:
	var old := _reconnecting(host)
	match door:
		"disconnect":
			_main.disconnect_button.pressed.emit()
		"end":
			Session.end_session(_main)
		"stay":
			_stay_after_host_left()
		"failed":
			old.relay_reconnect_failed.emit("room gone")
	assert_bool(Session.reconnecting(_main)).is_false()
	assert_bool(Session.runs_turns(_main)).is_true()
	assert_object(_main.internet_lobby.relay_peer).is_null()
	old.relay_reconnecting.emit()
	assert_int(_main.connection_state()).is_equal(3 if door == "failed" else 0)


func test_only_the_current_room_can_finish_recovery(
	host: bool, test_parameters := [[true], [false]]
) -> void:
	var old := _reconnecting(host)
	_main.disconnect_button.pressed.emit()
	var current := _reconnecting(host)
	old.relay_reconnected.emit()
	old.host_rejoined.emit()
	assert_int(_main.connection_state()).is_equal(2)
	old.relay_reconnect_failed.emit("old room gone")
	assert_object(_main.internet_lobby.relay_peer).is_same(current)
	assert_int(_main.connection_state()).is_equal(2)
	if host:
		current.host_rejoined.emit()
	else:
		current.relay_reconnected.emit()
	assert_bool(Session.reconnecting(_main)).is_false()
	assert_object(_main.internet_lobby.relay_peer).is_same(current)
	_main.disconnect_button.pressed.emit()


func test_guest_can_finish_a_turn_with_a_computer_reply_after_disconnect() -> void:
	SoloHarness.start(_main, [3])
	AiActRecorder.rules_epoch = 197
	var army: Node = _main.opr_army_manager
	army.rules_automation = RulesAutomation.Level.MANUAL
	var units: Array[GameUnit] = []
	for row in [["Foe", 1, 4.0], ["Raider", 2, 8.0], ["Drone", 3, 32.0], ["Brute", 3, 36.0]]:
		var unit := ParityTable._make_unit(
			_main, SIDE.merged({"name": row[0], "player": row[1], "x_in": row[2]}), RIFLE
		)
		unit.unit_properties["cost"] = 50
		units.append(unit)
	army.game_phase = OPRArmyManager.GamePhase.PLAYING
	army.current_round = 1
	SoloHarness.instant(_main)
	_reconnecting(false)
	_main.disconnect_button.pressed.emit()
	assert_bool(Session.reconnecting(_main)).is_false()
	assert_bool(Session.runs_turns(_main)).is_true()
	units[1].is_activated = true
	await Session.finish_activation(_main, units[1])
	await E2EBoot.settle(get_tree())
	assert_int(int(units[2].is_activated) + int(units[3].is_activated)).is_equal(1)


func _stay_after_host_left() -> void:
	Session.host_left(_main)
	var cards := _main.get_children().filter(func(child: Node) -> bool: return child is PromptCard)
	assert_int(cards.size()).is_equal(1)
	cards.front().resolve(false)


func test_a_queued_clear_expires_with_its_room(
	door: String, test_parameters := [["stay"], ["version"]]
) -> void:
	var net: Node = _main.network_manager
	net.table_number.take_over(["room", 1])
	net.table_rebuilding = func() -> bool: return true
	var clear := {"t": "rpc", "p": {"m": "clear_objects_networked", "a": [["room", 2], true]}}
	var seen: Array = []
	net.remote_table_cleared.connect(func() -> void: seen.append(true))
	assert_bool(net._hold(1, "clear_objects_networked", clear)).is_true()
	assert_int(net._held_frames.size()).is_equal(1)
	if door == "stay":
		_stay_after_host_left()
	else:
		_reconnecting(false)
		net.version_rejected.emit("later", "earlier")
	assert_bool(Session.reconnecting(_main)).is_false()
	assert_object(_main.internet_lobby.relay_peer).is_null()
	net.table_rebuilding = Callable()
	net._process(0.0)
	assert_array(seen).is_empty()
	assert_array(net.table_number.wire()).is_empty()
	assert_array(net._held_frames).is_empty()


func _open_room() -> Relay:
	var relay := Relay.new()
	add_child(relay)
	relay.open()
	assert_int(_main.internet_lobby.host_internet_game("ws://127.0.0.1:%d" % relay.port)).is_equal(
		OK
	)
	await _until(func() -> bool: return _main.network_manager.is_multiplayer_active(), 10.0)
	assert_bool(_main.network_manager.is_multiplayer_active()).is_true()
	return relay


func _until(met: Callable, seconds: float) -> void:
	var end := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not met.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame


func test_disconnect_closes_the_link(timeout := 30000) -> void:
	var relay := await _open_room()
	assert_bool(_main.disconnect_button.visible).is_true()
	assert_int(relay.open_links()).is_equal(1)
	_main.disconnect_button.pressed.emit()
	await _until(func() -> bool: return relay.open_links() == 0, 4.0)
	(
		assert_int(relay.open_links())
		. override_failure_message("The relay still has the player who left")
		. is_equal(0)
	)
	relay.cut()
	relay.queue_free()


func test_a_departed_host_does_not_reclaim_the_room(timeout := 45000) -> void:
	var relay := await _open_room()
	var port := relay.port
	relay.cut()
	await _until(func() -> bool: return Session.reconnecting(_main), 10.0)
	assert_bool(Session.reconnecting(_main)).is_true()
	_main.disconnect_button.pressed.emit()
	assert_bool(Session.reconnecting(_main)).is_false()
	relay.asked.clear()
	relay.open(port)
	assert_int(relay.port).is_equal(port)
	await _until(func() -> bool: return relay.asked.has("join_room"), 12.0)
	assert_array(relay.asked).not_contains(["join_room"])
	assert_bool(_main.network_manager.is_multiplayer_active()).is_false()
	assert_int(_main.connection_state()).is_equal(0)
	relay.cut()
	relay.queue_free()
