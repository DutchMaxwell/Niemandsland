extends GdUnitTestSuite
## Deployment scout lists identify units by unit_id (not display name), and the relay peer
## reports when its post-rejoin peer roster has settled.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/deploy_scout_relay_facade.gd")
const NetworkManager := preload("res://scripts/network_manager.gd")

var _table: SkirmishTable


func after_test() -> void:
	if _table != null:
		_table.teardown()
		_table = null


func test_human_scouts_stores_unit_ids_across_armies_and_keeps_names_in_log() -> void:
	_table = await SkirmishTable.boot(self, "S")
	var main: Node = _table.main
	main.solo_coop_table = true
	SoloHarness.start(main, [3], 1)
	SoloHarness.instant(main)
	SoloHarness.fast(main)
	var p1_scout := _table.unit("gf", 1, "Rangers", 1, 1, 70.0, 0.0, {}, ["Scout"])
	var p2_reg := _table.unit("gf", 2, "Rangers", 1, 1, 70.0, 4.0)
	var _ai := _table.unit("gf", 3, "AI Line", 1, 1, 70.0, 8.0)

	await Facade.begin_deploy_side(main, "neg_z")
	var fsm := Facade.deploy_fsm(main)
	var scout_ids := Array(fsm.get("human_scout_ids", []))
	var scout_names := Array(fsm.get("human_scouts", []))
	assert_bool(scout_ids.has(p1_scout.unit_id)).override_failure_message(
		"human_scout_ids must include P1 Scout's unit_id").is_true()
	assert_bool(scout_ids.has(p2_reg.unit_id)).override_failure_message(
		"human_scout_ids must not include P2 non-Scout namesake").is_false()
	assert_bool(scout_ids.has("Rangers")).override_failure_message(
		"human_scout_ids must store unit_id rather than display name").is_false()
	assert_bool(scout_names.has("Rangers")).override_failure_message(
		"human_scouts must keep display names for compatibility and logs").is_true()
	assert_bool(_table.lines.any(func(l: String) -> bool: return l.contains("keep Rangers on the tray"))).override_failure_message(
		"battle log must still display the unit's readable name").is_true()

	# During Scout stage, placement check admits P1's Scout and skips P2's non-Scout namesake.
	fsm["phase"] = "scout"
	(p1_scout.models[0] as ModelInstance).node.global_position = Vector3(-0.3, 0.0, 0.3)
	(p2_reg.models[0] as ModelInstance).node.global_position = Vector3(0.3, 0.0, 0.3)
	var placed: Array = Facade.deploy_presence(main)["placed"] as Array
	assert_bool(placed.has(p1_scout)).is_true()
	assert_bool(placed.has(p2_reg)).is_false()


func _spawn_unit(main: Node, pid: int, uid: String, title: String, pos: Vector3, extra_rules: Array = []) -> GameUnit:
	var gu := E2EBoot.make_unit(main, pid, uid, [pos])
	main.opr_army_manager.game_units.erase(gu.unit_id)
	gu.unit_id = uid
	gu.unit_properties["unit_id"] = uid
	gu.unit_properties["name"] = title
	gu.unit_properties["unit_name"] = title
	gu.unit_properties["network_id"] = uid
	gu.unit_properties["special_rules"] = extra_rules.duplicate()
	gu.unit_properties["game_system"] = "gf"
	gu.unit_properties["faction_folder"] = "battle_brothers"
	main.opr_army_manager.game_units[uid] = gu
	return gu


func test_human_scouts_distinguishes_same_name_units_within_one_army_and_revived_scout() -> void:
	_table = await SkirmishTable.boot(self, "S")
	var main: Node = _table.main
	SoloHarness.start(main, [2], 1)
	SoloHarness.instant(main)
	SoloHarness.fast(main)
	var tray := Vector3(5.0, 0.0, 0.0)
	var sc_live := _spawn_unit(main, 1, "u_sc_live", "Rangers", tray, ["Scout"])
	var reg_same := _spawn_unit(main, 1, "u_reg_same", "Rangers", tray + Vector3(0.0, 0.0, 0.1))
	var sc_dead := _spawn_unit(main, 1, "u_sc_dead", "LateScouts", tray + Vector3(0.0, 0.0, 0.2), ["Scout"])
	var _ai := _spawn_unit(main, 2, "u_ai_line", "AI Line", tray + Vector3(0.0, 0.0, 0.3))
	(sc_dead.models[0] as ModelInstance).is_alive = false

	await Facade.begin_deploy_side(main, "neg_z")
	var fsm := Facade.deploy_fsm(main)
	var scout_ids := Array(fsm.get("human_scout_ids", []))
	assert_int(scout_ids.size()).is_equal(1)
	assert_bool(scout_ids.has(sc_live.unit_id)).is_true()
	assert_bool(scout_ids.has(reg_same.unit_id)).is_false()
	assert_bool(scout_ids.has(sc_dead.unit_id)).is_false()
	assert_bool(scout_ids.has("Rangers")).is_false()

	# Reviving a Scout that was dead when stages were dealt must NOT enter Scout-stage presence.
	(sc_dead.models[0] as ModelInstance).is_alive = true
	fsm["phase"] = "scout"
	(sc_live.models[0] as ModelInstance).node.global_position = Vector3(-0.3, 0.0, 0.3)
	(reg_same.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.3)
	(sc_dead.models[0] as ModelInstance).node.global_position = Vector3(0.3, 0.0, 0.3)
	var placed: Array = Facade.deploy_presence(main)["placed"] as Array
	assert_bool(placed.has(sc_live)).is_true()
	assert_bool(placed.has(reg_same)).is_false()
	assert_bool(placed.has(sc_dead)).override_failure_message(
		"Scout not in fixed human_scouts must not count as a Scout-stage placement").is_false()


func test_relay_has_unnamed_peers_and_emits_room_roster_settled_after_heartbeat() -> void:
	var lobby := InternetLobby.new()
	add_child(lobby)
	assert_bool(lobby.has_method("has_unnamed_peers")).override_failure_message(
		"InternetLobby must expose has_unnamed_peers()").is_true()
	assert_bool(lobby.has_signal("room_roster_settled")).override_failure_message(
		"InternetLobby must expose room_roster_settled").is_true()
	if not lobby.has_method("has_unnamed_peers") or not lobby.has_signal("room_roster_settled"):
		remove_child(lobby)
		lobby.free()
		return

	var relay := Facade.attach_relay(lobby, {42: true})
	var events: Array[String] = []
	relay.peer_disconnected.connect(func(pid: int) -> void: events.append("left:%d" % pid))
	lobby.room_roster_settled.connect(func() -> void: events.append("settled"))

	assert_bool(bool(relay.call("has_unnamed_peers"))).is_false()
	assert_bool(bool(lobby.call("has_unnamed_peers"))).is_false()

	# Host rejoins expecting peer 42; peer 42 does not return before heartbeat_ack.
	Facade.relay_control(relay, {"type": "room_rejoined_host", "peer_id": 1})
	assert_bool(bool(relay.call("has_unnamed_peers"))).is_true()
	assert_bool(bool(lobby.call("has_unnamed_peers"))).is_true()

	Facade.relay_control(relay, {"type": "heartbeat_ack"})
	assert_bool(bool(relay.call("has_unnamed_peers"))).is_false()
	assert_bool(bool(lobby.call("has_unnamed_peers"))).is_false()
	assert_array(events).override_failure_message(
		"missing peer must disconnect before room_roster_settled fires").is_equal(["left:42", "settled"])

	# Re-join with peer 42 returning BEFORE heartbeat_ack: stays pending until heartbeat settles.
	events.clear()
	var relay2 := Facade.attach_relay(lobby, {42: true})
	lobby.room_roster_settled.connect(func() -> void: events.append("settled2"))
	Facade.relay_control(relay2, {"type": "room_rejoined_host", "peer_id": 1})
	Facade.relay_control(relay2, {"type": "peer_connected", "peer_id": 42})
	assert_bool(bool(relay2.call("has_unnamed_peers"))).override_failure_message(
		"rejoin roster stays pending until heartbeat returns even after expected peers join").is_true()
	Facade.relay_control(relay2, {"type": "heartbeat_ack"})
	assert_bool(bool(relay2.call("has_unnamed_peers"))).is_false()
	assert_bool(events.has("settled2")).is_true()

	# Two guests gone: during the first peer_disconnected callback, has_unnamed_peers() must still be true.
	var relay3 := Facade.attach_relay(lobby, {42: true, 43: true})
	var pending_on_leave: Array[bool] = []
	var settled_after_two := [false]
	relay3.peer_disconnected.connect(func(_pid: int) -> void:
		pending_on_leave.append(bool(relay3.call("has_unnamed_peers"))))
	lobby.room_roster_settled.connect(func() -> void:
		settled_after_two[0] = not bool(relay3.call("has_unnamed_peers")))
	Facade.relay_control(relay3, {"type": "room_rejoined_host", "peer_id": 1})
	Facade.relay_control(relay3, {"type": "heartbeat_ack"})
	assert_array(pending_on_leave).override_failure_message(
		"has_unnamed_peers() must remain true while peer_disconnected callbacks are still firing").is_equal([true, true])
	assert_bool(settled_after_two[0]).override_failure_message(
		"has_unnamed_peers() must be false when room_roster_settled fires after all departures").is_true()

	# Closing the relay clears pending roster state cleanly.
	Facade.relay_control(relay2, {"type": "room_rejoined_host", "peer_id": 1})
	assert_bool(bool(relay2.call("has_unnamed_peers"))).is_true()
	Facade.relay_close(relay2)
	assert_bool(bool(relay2.call("has_unnamed_peers"))).is_false()
	lobby.relay_peer = null
	remove_child(lobby)
	lobby.free()


## A returning guest knew host 1 and guest 3. The relay names the host, not 3: the lobby reports 3 gone and
## settles with nobody unnamed; when 3 is named later they are added like any new peer.
func test_returning_guest_lobby_drops_departed_peer_and_adds_them_when_named_later() -> void:
	var lobby := InternetLobby.new()
	add_child(lobby)
	var relay := Facade.attach_relay(lobby, {1: true, 3: true})
	relay._pending_code = "ABC123"
	var events: Array[String] = []
	relay.peer_disconnected.connect(func(pid: int) -> void: events.append("left:%d" % pid))
	relay.peer_connected.connect(func(pid: int) -> void: events.append("joined:%d" % pid))
	lobby.room_roster_settled.connect(func() -> void: events.append("settled"))

	Facade.relay_control(relay, {"type": "room_joined", "peer_id": 2})
	Facade.relay_control(relay, {"type": "peer_connected", "peer_id": 1})
	assert_bool(bool(lobby.call("has_unnamed_peers"))).is_true()
	Facade.relay_control(relay, {"type": "heartbeat_ack"})
	assert_array(events).override_failure_message(
		"departed guest 3 must leave before the roster settles").is_equal(["joined:1", "left:3", "settled"])
	assert_bool(bool(lobby.call("has_unnamed_peers"))).is_false()

	events.clear()
	Facade.relay_control(relay, {"type": "peer_connected", "peer_id": 3})
	assert_array(events).override_failure_message(
		"a guest named later must be added normally").is_equal(["joined:3"])
	assert_bool(bool(lobby.call("has_unnamed_peers"))).is_false()
	Facade.relay_close(relay)
	lobby.relay_peer = null
	remove_child(lobby)
	lobby.free()


func _roster_labels(main: Node) -> Array[String]:
	var out: Array[String] = []
	for row in main._roster_vbox.get_children():
		if row.is_queued_for_deletion():
			continue
		for label in row.find_children("*", "Label", true, false):
			out.append((label as Label).text)
	return out


## After a relay restart guest 2 is back before guest 3: 3 leaves the returning guest's roster, and is added
## normally under a new number when the relay names the returning guest later; 3's seat and army are neither
## doubled nor lost (nor guest 2's own).
func test_returning_guest_table_drops_departed_peer_and_restores_guest_when_named_later() -> void:
	_table = await SkirmishTable.boot(self, "O")
	var main: Node = _table.main
	var net: SkirmishTable.WireNet = _table.net
	net.is_host = false
	net.host_seat = 1
	net.my_peer = 2
	net.my_slot = 2
	net.connected_peers.assign([1, 3])
	net.validated_peers = {1: true, 3: true}
	net.peer_remapped.connect(main._on_peer_remapped)
	net.slot_table_synced.connect(main._on_slot_table_synced)
	net.remote_player_name_updated.connect(main._on_remote_player_name_updated)
	net.sync_slot_table({1: 1, 2: 2, 3: 3})
	net.sync_player_roster({1: "Host 1", 3: "Guest 3"})
	assert_bool(net.slot_to_peer.is_empty()).override_failure_message("a first-join guest has no reverse slot map").is_true()

	var own_army := OPRApiClient.OPRArmy.new()
	own_army.name = "Own 2"
	main.opr_army_manager.armies[2] = own_army
	var guest_army := OPRApiClient.OPRArmy.new()
	guest_army.name = "Guest 3"
	main.opr_army_manager.armies[3] = guest_army
	var own_unit := _spawn_unit(main, 2, "u_own2", "Own Squad", Vector3(-0.3, 0.0, 0.3))
	var guest_unit := _spawn_unit(main, 3, "u_guest3", "Guest Squad", Vector3(0.3, 0.0, 0.3))
	main._rebuild_roster()
	await _table.runner.simulate_frames(1)
	var before := _roster_labels(main)
	assert_bool(before.has("Host 1 (host)")).is_true()
	assert_bool(before.has("Guest 3")).override_failure_message("guest 3 must be in the roster before the rejoin").is_true()

	var relay := Facade.attach_relay(main.internet_lobby, {1: true, 3: true})
	relay._pending_code = "ABC123"
	var heard: Array[String] = []
	relay.peer_disconnected.connect(func(pid: int) -> void:
		heard.append("left:%d" % pid)
		net._on_peer_disconnected(pid)
		if pid != 1:
			net.sync_slot_table({1: 1, 2: 2}))
	relay.peer_connected.connect(func(pid: int) -> void:
		heard.append("joined:%d" % pid)
		if pid == 4:
			if not net.connected_peers.has(pid):
				net.connected_peers.append(pid)
			main._on_player_joined(pid))
	main.internet_lobby.room_roster_settled.connect(func() -> void: heard.append("settled"))

	Facade.relay_control(relay, {"type": "room_joined", "peer_id": 2})
	Facade.relay_control(relay, {"type": "peer_connected", "peer_id": 1})
	Facade.relay_control(relay, {"type": "heartbeat_ack"})
	await _table.runner.simulate_frames(2)
	assert_array(heard).override_failure_message("missing guest 3 must leave before the roster settles").is_equal(["joined:1", "left:3", "settled"])
	assert_bool(net.connected_peers.has(3)).is_false()
	assert_bool(net.slot_to_peer.is_empty()).is_true()
	assert_bool(net.peer_to_slot.has(3)).override_failure_message("the host's next slot table drops guest 3").is_false()
	assert_bool(net.player_names.has(3)).override_failure_message("the departed peer's name must leave with its number").is_false()
	assert_bool(_roster_labels(main).has("Guest 3")).override_failure_message("guest 3 must leave the roster").is_false()
	assert_int(main.opr_army_manager.game_units.values().filter(func(u: GameUnit) -> bool: return int(u.unit_properties.get("player_id", 0)) == 3).size()).is_equal(1)
	assert_object(main.opr_army_manager.armies[3]).is_same(guest_army)

	# The relay names the returning guest under a new number: added normally, one seat, same army.
	net.validated_peers[4] = true
	Facade.relay_control(relay, {"type": "peer_connected", "peer_id": 4})
	net._rpc_remap_peer(NetworkManager.SLOT_RESERVED_PEER, 4, 3)
	net.sync_slot_table({1: 1, 2: 2, 4: 3})
	net.sync_player_roster({1: "Host 1", 4: "Guest 3"})
	main._rebuild_roster()
	await _table.runner.simulate_frames(2)
	assert_bool(heard.has("joined:4")).override_failure_message("the returning guest named later must be added").is_true()
	assert_bool(net.connected_peers.has(4)).is_true()
	assert_int(net.connected_peers.count(4)).is_equal(1)
	assert_int(net.peer_to_slot.get(4, 0)).is_equal(3)
	assert_int(net.peer_to_slot.values().count(3)).is_equal(1)
	assert_int(net.get_my_player_slot()).is_equal(2)
	assert_int(net.peer_to_slot.get(2, 0)).is_equal(2)
	assert_bool(_roster_labels(main).has("Guest 3")).override_failure_message("the returning guest must be back in the roster once").is_true()
	assert_int(_roster_labels(main).count("Guest 3")).is_equal(1)
	assert_bool(net.player_names.has(3)).is_false()
	assert_int(main.opr_army_manager.game_units.values().filter(func(u: GameUnit) -> bool: return int(u.unit_properties.get("player_id", 0)) == 3).size()).is_equal(1)
	assert_object(main.opr_army_manager.armies[3]).is_same(guest_army)
	assert_bool(main.opr_army_manager.game_units.has(own_unit.unit_id)).is_true()
	assert_bool(main.opr_army_manager.game_units.has(guest_unit.unit_id)).is_true()
	assert_object(main.opr_army_manager.armies[2]).is_same(own_army)


## A guest who never announced a name reuses the departed number 3: the row says "Player 3", never
## the old guest's name, even though the name roster only merges entries.
func test_guest_roster_shows_fallback_when_a_departed_peer_number_is_reused_unnamed() -> void:
	_table = await SkirmishTable.boot(self, "O")
	var main: Node = _table.main
	var net: SkirmishTable.WireNet = _table.net
	net.is_host = false
	net.host_seat = 1
	net.my_peer = 2
	net.my_slot = 2
	net.connected_peers.assign([1, 3])
	net.validated_peers = {1: true, 3: true}
	net.sync_slot_table({1: 1, 2: 2, 3: 3})
	net.sync_player_roster({1: "Host 1", 3: "Guest 3"})
	main._rebuild_roster()
	await _table.runner.simulate_frames(1)
	assert_bool(_roster_labels(main).has("Guest 3")).override_failure_message("the named guest must be shown before leaving").is_true()

	net._on_peer_disconnected(3)
	net.sync_slot_table({1: 1, 2: 2})
	main._rebuild_roster()
	await _table.runner.simulate_frames(1)
	assert_bool(net.player_names.has(3)).override_failure_message("the departed peer's name must leave with its number").is_false()
	assert_bool(_roster_labels(main).has("Guest 3")).is_false()

	net.connected_peers.append(3)
	net.validated_peers[3] = true
	main._on_player_joined(3)
	net.sync_slot_table({1: 1, 2: 2, 3: 3})
	net.sync_player_roster({1: "Host 1"})
	main._rebuild_roster()
	await _table.runner.simulate_frames(1)
	var labels := _roster_labels(main)
	assert_bool(labels.has("Player 3")).override_failure_message("an unnamed reused peer number must show Player 3").is_true()
	assert_bool(labels.has("Guest 3")).override_failure_message("the old name must never appear on the new person").is_false()


## The leave notice reads the leaver's name when session_ended arrives. A disconnect in the same frame
## erases that name before the deferred notice runs; the battle log must still carry it, at guest and host.
func test_leave_message_and_disconnect_in_one_frame_keep_the_leavers_name(is_host: bool, test_parameters := [[false], [true]]) -> void:
	_table = await SkirmishTable.boot(self, "O")
	var main: Node = _table.main
	var net: SkirmishTable.WireNet = _table.net
	net.is_host = is_host
	net.host_seat = 1
	net.my_peer = 1 if is_host else 2
	net.my_slot = 1 if is_host else 2
	net.connected_peers.assign([2, 3] if is_host else [1, 3])
	net.validated_peers = {1: true, 2: true, 3: true}
	net.sync_slot_table({1: 1, 2: 2, 3: 3})
	if is_host:
		net.slot_to_peer = {1: 1, 2: 2, 3: 3}
	net.sync_player_roster({1: "Host 1", 2: "Guest 2", 3: "Guest 3"})

	net.command_received.emit("session_ended", {}, 3)
	net._on_peer_disconnected(3)
	assert_bool(net.player_names.has(3)).override_failure_message("the disconnect must erase the leaver's name").is_false()
	await _table.runner.simulate_frames(2)
	assert_bool(_table.lines.has("Guest 3 left the table")).override_failure_message(
		"the leave notice at %s lost the leaver's name" % ("host" if is_host else "guest")).is_true()


## The host's roster can still carry a departed number's old name. A number that connects anew is
## erased on the way in, so the unnamed new person shows "Player N" at guest 2 and at the host.
func test_a_peer_number_that_connects_anew_starts_without_the_old_name(is_host: bool, test_parameters := [[false], [true]]) -> void:
	_table = await SkirmishTable.boot(self, "O")
	var main: Node = _table.main
	var net: SkirmishTable.WireNet = _table.net
	add_child(net)
	net.is_host = is_host
	net.host_seat = 1
	net.my_peer = 1 if is_host else 2
	net.my_slot = 1 if is_host else 2
	net.remote_player_name_updated.connect(main._on_remote_player_name_updated)
	net.connected_peers.assign([2] if is_host else [1, 3])
	net.validated_peers = {1: true, 2: true, 3: true}
	net.sync_slot_table({1: 1, 2: 2})
	if is_host:
		net.slot_to_peer = {1: 1, 2: 2}
	net.sync_player_roster({1: "Host 1", 2: "Guest 2", 3: "Guest 3"})
	if not is_host:
		# Guest 2 has dropped 3 at the relay miss, then the host's whole roster arrives with 3's name.
		net._on_peer_disconnected(3)
		net.sync_slot_table({1: 1, 2: 2})
		assert_bool(net.player_names.has(3)).is_false()
		net.sync_player_roster({1: "Host 1", 2: "Guest 2", 3: "Guest 3"})
		assert_bool(net.player_names.has(3)).is_true()
	# The wait ends with a slot table without 3; an unnamed guest connects as 3.
	net.sync_slot_table({1: 1, 2: 2})
	net._on_peer_connected(3)
	net.sync_slot_table({1: 1, 2: 2, 3: 3})
	main._rebuild_roster()
	await _table.runner.simulate_frames(1)
	var labels := _roster_labels(main)
	assert_bool(labels.has("Player 3")).override_failure_message(
		"the unnamed reused number at %s must show Player 3" % ("host" if is_host else "guest 2")).is_true()
	assert_bool(labels.has("Guest 3")).override_failure_message(
		"the old name must not return at %s" % ("host" if is_host else "guest 2")).is_false()
	assert_bool(labels.has("Host 1 (you)" if is_host else "Host 1 (host)")).override_failure_message(
		"the host's own name must stay in the roster").is_true()

	# Guard: a named newcomer still shows the name told after connecting.
	net._on_peer_connected(4)
	net.sync_slot_table({1: 1, 2: 2, 3: 3, 4: 4})
	net.sync_player_roster({1: "Host 1", 2: "Guest 2", 4: "New Guest"})
	main._rebuild_roster()
	await _table.runner.simulate_frames(1)
	assert_bool(_roster_labels(main).has("New Guest")).override_failure_message(
		"a named newcomer must show its name").is_true()


## A repeated peer_connected notice for a peer that never left keeps the name already known.
func test_a_repeated_connected_notice_keeps_the_peer_name() -> void:
	_table = await SkirmishTable.boot(self, "O")
	var main: Node = _table.main
	var net: SkirmishTable.WireNet = _table.net
	add_child(net)
	net.is_host = true
	net.host_seat = 1
	net.my_peer = 1
	net.my_slot = 1
	net.connected_peers.assign([2])
	net.validated_peers = {2: true}
	net.sync_slot_table({1: 1, 2: 2})
	net.slot_to_peer = {1: 1, 2: 2}
	net.sync_player_roster({1: "Host 1", 2: "Guest 2"})
	net._on_peer_connected(2)
	assert_bool(net.player_names.has(2)).override_failure_message(
		"a repeated notice for guest 2 must keep the name").is_true()
	main._rebuild_roster()
	await _table.runner.simulate_frames(1)
	assert_bool(_roster_labels(main).has("Guest 2")).override_failure_message(
		"guest 2 must still show the name").is_true()


## The re-created host's own name is erased when host 1 connects anew, then returns with the
## host roster: sync_player_roster, sent to a validated peer by push_roster_to_peer.
func test_the_recreated_host_name_returns_with_the_roster() -> void:
	_table = await SkirmishTable.boot(self, "O")
	var main: Node = _table.main
	var net: SkirmishTable.WireNet = _table.net
	add_child(net)
	net.is_host = false
	net.host_seat = 1
	net.my_peer = 2
	net.my_slot = 2
	net.connected_peers.assign([3])
	net.validated_peers = {1: true, 2: true, 3: true}
	net.sync_slot_table({1: 1, 2: 2, 3: 3})
	net.remote_player_name_updated.connect(main._on_remote_player_name_updated)
	net.sync_player_roster({1: "Host 1", 2: "Guest 2", 3: "Guest 3"})
	net._on_peer_connected(1)
	assert_bool(net.player_names.has(1)).override_failure_message(
		"a host connecting anew drops the old host name").is_false()
	main._rebuild_roster()
	await _table.runner.simulate_frames(1)
	assert_bool(_roster_labels(main).has("Player 1 (host)")).override_failure_message(
		"until the host roster comes, host 1 shows the seat fallback").is_true()
	net.sync_slot_table({1: 1, 2: 2, 3: 3})
	net.sync_player_roster({1: "Host 1", 2: "Guest 2", 3: "Guest 3"})
	main._rebuild_roster()
	await _table.runner.simulate_frames(1)
	assert_str(str(net.player_names.get(1, ""))).is_equal("Host 1")
	assert_bool(_roster_labels(main).has("Host 1 (host)")).override_failure_message(
		"the host roster must restore the host's own name").is_true()


func test_legacy_save_with_names_only_still_sees_placed_scout_in_scout_stage() -> void:
	_table = await SkirmishTable.boot(self, "S")
	var main: Node = _table.main
	SoloHarness.start(main, [2], 1)
	SoloHarness.instant(main)
	SoloHarness.fast(main)
	var scout := _spawn_unit(main, 1, "u_legacy_sc", "Rangers", Vector3(-0.3, 0.0, 0.3), ["Scout"])
	var _ai := _spawn_unit(main, 2, "u_legacy_ai", "AI Line", Vector3(0.3, 0.0, -0.3))
	# Simulate an older save loaded mid-deployment: human_scouts holds display names, no human_scout_ids key.
	Facade.deploy_fsm(main).clear()
	Facade.deploy_fsm(main).merge({
		"phase": "scout",
		"human_turn": true,
		"human_out": false,
		"human_placed": {},
		"human_scouts": PackedStringArray(["Rangers"]),
	}, true)
	var placed: Array = Facade.deploy_presence(main)["placed"] as Array
	assert_bool(placed.has(scout)).override_failure_message(
		"Legacy save holding names in human_scouts without human_scout_ids must still see a placed Scout").is_true()
