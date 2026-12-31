extends GdUnitTestSuite
## Deployment scout lists identify units by unit_id (not display name), and the relay peer
## reports when its post-rejoin peer roster has settled.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/deploy_scout_relay_facade.gd")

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
