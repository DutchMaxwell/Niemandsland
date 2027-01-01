extends GdUnitTestSuite
## E2E — two co-op partners (seats 1 and 2) with a computer seat (3) play an actual AoF: Regiments
## (aofr) game on two connected tables: host and guest move blocks, target the computer, answer an
## owner choice and cancel a move. Objective owners are stored by side (1 = people, 2 = computer).
## Two planted faults are caught by the sides audit before the verdict: swapped owners of the two
## human blocks, and a seat-3 unit (side 3) injected into a two-side field.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const RulesFacade := preload("res://test/support/coop_rules_facade.gd")
const SoloHarness := preload("res://test/support/solo_harness.gd")
const CoopRegimentsFacade := preload("res://test/support/coop_regiments_facade.gd")
const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254


class WiredNet extends "res://scripts/network_manager.gd":
	var my_peer := 1
	var my_slot := 1
	var peers_by_id: Dictionary = {}
	var sent: Array = []
	var connected := true
	var owner_main: Node = null

	func is_multiplayer_active() -> bool:
		return connected

	func _is_session_host() -> bool:
		return is_host and connected

	func _validate_rpc_ready(_operation_name: String = "") -> bool:
		return connected

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func is_peer_validated(peer_id: int) -> bool:
		return validated_peers.get(peer_id, false)

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		if not connected:
			return false
		sent.append({"t": type, "p": payload, "to": target_peer})
		_command_seq += 1
		var frame: PackedByteArray = MPCommand.encode(type, _command_seq, payload, number_for(type, payload))
		for pid in peers_by_id:
			if pid == my_peer or (target_peer != 0 and pid != target_peer):
				continue
			var other: Variant = peers_by_id[pid]
			if is_instance_valid(other):
				(other as WiredNet).call_deferred("_on_raw_command", my_peer, frame)
		return true

	func move_objects_batch_networked(batch: Array, _preview := false) -> void:
		if owner_main == null or owner_main.object_manager == null:
			return
		var id_to_node: Dictionary = owner_main.object_manager.pieces_by_number()
		var i := 0
		while i + 3 < batch.size():
			var node: Node3D = id_to_node.get(int(batch[i]))
			if node != null:
				node.global_position = Vector3(float(batch[i + 1]), float(batch[i + 2]), float(batch[i + 3]))
			i += 4

	func send_game_meta(_system: String, _factions: Array) -> void:
		pass

	func rotate_objects_batch_networked(_batch: Array, _preview := false) -> void:
		pass

	func push_roster_to_peer(_peer_id: int) -> void:
		pass

	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass

	func sync_rulers_to_peer(_peer_id: int) -> void:
		pass


var _tables: Array = []
var _root_before: Array
var _epoch_before: int
var _enforced: bool
var _expected_owner := {}


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	_enforced = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	ActionReservation.reset()
	SoloController.mission_reset("end", {})
	_tables.clear()
	_expected_owner = {}


func after_test() -> void:
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			t["main"].network_manager = t["real_net"]
			t["main"].opr_army_manager.network_manager = t["real_net"]
			t["main"].radial_menu_controller.network_manager = t["real_net"]
			t["main"].object_manager._network_manager = t["real_net"]
			if t["main"].solo_controller != null:
				t["main"].solo_controller.network_manager = t["real_net"]
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].active = false
			t["net"].peers_by_id.clear()
			t["net"].free()
	_tables.clear()
	ActionReservation.reset()
	AiActRecorder.rules_epoch = _epoch_before
	GraphicsSettings.enforce_movement_limit = _enforced
	SoloController.mission_reset("end", {})
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _unit_rows(path: String, names: Array) -> Array:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_object(data).override_failure_message("fixture missing: %s" % path).is_not_null()
	var wanted := {}
	for n in names:
		wanted[str(n)] = true
	var out: Array = []
	for u in (data as Dictionary).get("units", []):
		if wanted.has(str((u as Dictionary).get("name", ""))):
			out.append((u as Dictionary).duplicate(true))
	return out


func _import(main: Node, id: String, title: String, rows: Array, slot: int) -> OPRApiClient.OPRArmy:
	var army: OPRApiClient.OPRArmy = main.opr_army_manager.api_client.build_army_offline({
		"id": id, "name": title, "gameSystem": "aofr", "units": rows,
	})
	assert_object(army).override_failure_message("import produced no army for %s" % title).is_not_null()
	army.player_id = slot
	await Import.accept(main, army)
	return army


func _wait_regiments(main: Node, count: int) -> bool:
	var until := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < until:
		if main.opr_army_manager.settle_regiment_drops():
			main.opr_army_manager.settle_spawn_drop()
			if main.opr_army_manager.regiments.size() >= count:
				return true
		await get_tree().process_frame
	return false


func _unit_for(main: Node, slot: int) -> GameUnit:
	for gu in main.opr_army_manager.get_game_units_for_player(slot):
		var g := gu as GameUnit
		if g != null and not g.is_attached():
			return g
	return null


func _tray(main: Node, slot: int) -> RegimentTray:
	var gu := _unit_for(main, slot)
	return _tray_of(main, gu)


func _tray_of(main: Node, gu: GameUnit) -> RegimentTray:
	if gu == null:
		return null
	var reg: Variant = main.opr_army_manager.regiments.get(gu.unit_id)
	if reg is Regiment:
		return (reg as Regiment).tray
	return null


func _unit_named(main: Node, slot: int, needle: String) -> GameUnit:
	for gu in main.opr_army_manager.get_game_units_for_player(slot):
		var g := gu as GameUnit
		if g != null and not g.is_attached() and g.get_name().contains(needle):
			return g
	return null


func _place(tray: RegimentTray, pos: Vector3, yaw: float) -> void:
	tray.global_position = pos
	tray.rotation.y = yaw
	tray.reset_physics_interpolation()


func _attach_net(m: Node, n: WiredNet) -> Node:
	var real_net: Node = m.network_manager
	m.add_child(n)
	n.owner_main = m
	n.table_rebuilding = func() -> bool: return m.save_manager != null and m.save_manager.is_restore_in_flight()
	n.seat_held_by_ai = func(s: int) -> bool: return s == 3 and m.is_coop_table() and m.solo_ai_slots.has(3)
	n.seat_is_watcher = func(s: int) -> bool: return m.is_coop_table() and s > 3
	Facade.wire_net_signals(m, n)
	m.network_manager = n
	m.opr_army_manager.network_manager = n
	m.radial_menu_controller.network_manager = n
	m.object_manager._network_manager = n
	if m.solo_controller != null:
		m.solo_controller.network_manager = n
	return real_net


func _boot_pair() -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var gmain: Node = grun.scene()
	await Boot.settle(get_tree(), 4)
	for m in [hmain, gmain]:
		CoopRegimentsFacade.set_table_size(m, Vector2(6, 4))
		m.set_table_system("aofr", "co-op regiments")
		AiActRecorder.rules_epoch = 265
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		m.opr_army_manager.current_round = 1
		m.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		CoopRegimentsFacade.set_game_finished(m, false)
		m.solo_coop_table = true
		m.solo_ai_slots = {3: true}
	await Boot.settle(get_tree(), 2)
	var hnet: WiredNet = auto_free(WiredNet.new())
	var gnet: WiredNet = auto_free(WiredNet.new())
	hnet.is_host = true
	hnet.host_seat = 1
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.army_manager = hmain.opr_army_manager
	hnet.connected_peers = [42]
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hnet.table_number.open_room()
	hnet.table_number.raise()
	gnet.is_host = false
	gnet.host_seat = 1
	gnet.my_slot = 2
	gnet.my_peer = 42
	gnet.army_manager = gmain.opr_army_manager
	gnet.peer_to_slot = {1: 1, 42: 2}
	gnet.slot_to_peer = {1: 1, 2: 42}
	gnet.table_number.take_over(hnet.table_number.wire())
	hnet.peers_by_id = {1: hnet, 42: gnet}
	gnet.peers_by_id = {1: hnet, 42: gnet}
	var hreal := _attach_net(hmain, hnet)
	var greal := _attach_net(gmain, gnet)
	_tables.append({"main": hmain, "net": hnet, "real_net": hreal})
	_tables.append({"main": gmain, "net": gnet, "real_net": greal})
	for m in [hmain, gmain]:
		SoloHarness.start(m, [3], 1)
		Facade.set_fast_batch(m)
		SoloHarness.lesson_paused(m)
		CoopRegimentsFacade.clear_pending_replies(m)
	var lists := {
		1: ["regiments_p1", "Regiments P1", _unit_rows("res://test/fixtures/regiment_reavers.json", ["Reaver Cavalry"])],
		2: ["regiments_p2", "Regiments P2", _unit_rows("res://test/fixtures/regiment_geckos.json", ["Gecko Champion", "Geckos"]) + _unit_rows("res://test/fixtures/regiment_base_text.json", ["Saurian Veteran"])],
		3: ["regiments_p3", "Regiments P3", _unit_rows("res://test/fixtures/regiment_base_text.json", ["Mounted Peasants"])],
	}
	var armies := {hmain: {}, gmain: {}}
	var row1: Array = lists[1]
	armies[hmain][1] = await _import(hmain, str(row1[0]), str(row1[1]), row1[2], 1)
	var row3: Array = lists[3]
	armies[hmain][3] = await _import_ai(hmain, str(row3[0]), str(row3[1]), row3[2], 3)
	var row2: Array = lists[2]
	armies[gmain][2] = await _import(gmain, str(row2[0]), str(row2[1]), row2[2], 2)
	# The streams cross: wait until both tables hold all three blocks.
	var until := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < until:
		for m in [hmain, gmain]:
			m.opr_army_manager.settle_regiment_drops()
			m.opr_army_manager.settle_spawn_drop()
		if hmain.opr_army_manager.regiments.size() >= 3 and gmain.opr_army_manager.regiments.size() >= 3:
			break
		await get_tree().process_frame
	for m in [hmain, gmain]:
		assert_int(m.opr_army_manager.regiments.size()).override_failure_message("regiments did not settle on a table").is_equal(4)
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	hnet.table_number.leave_room()
	gnet.table_number.leave_room()
	var host_ids := {}
	for gu in hmain.opr_army_manager.game_units.values():
		host_ids[(gu as GameUnit).unit_id] = true
	for gu in gmain.opr_army_manager.game_units.values():
		_expected_owner[(gu as GameUnit).unit_id] = int((gu as GameUnit).unit_properties.get("player_id", 0))
		assert_bool(host_ids.has((gu as GameUnit).unit_id)).override_failure_message("unit ids differ between tables").is_true()
	# Host block faces the computer from the left, guest block from the right; the computer sits between.
	var poses := {
		1: [Vector3(-0.38, 0.0, 0.06), PI * 0.5],
		2: [Vector3(0.38, 0.0, 0.06), -PI * 0.5],
		3: [Vector3(0.0, 0.0, 0.0), 0.0],
	}
	for m in [hmain, gmain]:
		for slot in [1, 2, 3]:
			var index := 0
			for gu in m.opr_army_manager.get_game_units_for_player(slot):
				var g := gu as GameUnit
				if g.is_attached():
					continue
				var reg: Variant = m.opr_army_manager.regiments.get(g.unit_id)
				if reg is Regiment:
					var at: Vector3 = poses[slot][0]
					if index > 0:
						at += Vector3(0.0, 0.0, 0.14 * index)
					_place((reg as Regiment).tray, at, poses[slot][1])
					index += 1
	await Boot.settle(get_tree(), 4)
	return {"hrun": hrun, "hmain": hmain, "hnet": hnet, "grun": grun, "gmain": gmain, "gnet": gnet}


func _import_ai(main: Node, id: String, title: String, rows: Array, slot: int) -> OPRApiClient.OPRArmy:
	var army: OPRApiClient.OPRArmy = main.opr_army_manager.api_client.build_army_offline({
		"id": id, "name": title, "gameSystem": "aofr", "units": rows,
	})
	assert_object(army).override_failure_message("import produced no army for %s" % title).is_not_null()
	army.player_id = slot
	await Import.accept_ai(main, army, slot)
	return army


func _unit(main: Node, army: OPRApiClient.OPRArmy) -> GameUnit:
	for gu in main.opr_army_manager.get_game_units_for_player(army.player_id):
		var g := gu as GameUnit
		if g != null and not g.is_attached():
			return g
	return null


func _plain(main: Node) -> Dictionary:
	var st := BattleSim.capture(main.opr_army_manager,
		func() -> Array: return main.terrain_overlay.get_objectives(),
		func(i: int) -> int: return main.terrain_overlay.get_objective_owner(i),
		main.opr_army_manager.current_round, CoopRegimentsFacade.total_rounds(main), Callable(), Callable(), Callable(), 0, null,
		main.is_coop_table(), main.solo_ai_slots.keys())
	return BattleSim.state_to_plain(st)


func _audit(main: Node, plain: Dictionary, expected: Dictionary, allowed: Array = [1, 2]) -> Array:
	var errors: Array = []
	var units: Dictionary = plain.get("units", {})
	for u in main.opr_army_manager.game_units.values():
		var gu := u as GameUnit
		if gu == null or gu.is_attached():
			continue
		var seat := int(gu.unit_properties.get("player_id", 0))
		var want_seat := int(expected.get(gu.unit_id, seat))
		var side := int(main.side_for_slot(seat))
		if seat != want_seat:
			errors.append("table: %s seat %d, expected %d" % [gu.get_name(), seat, want_seat])
		if not allowed.has(side):
			errors.append("table: %s seat %d is side %d outside %s" % [gu.get_name(), seat, side, str(allowed)])
		var row: Dictionary = units.get(gu.unit_id, {})
		if row.is_empty():
			errors.append("core: %s has no row" % gu.get_name())
			continue
		var row_side := int(row.get("player", -1))
		var row_owner := int(row.get("owner", row_side))
		if not allowed.has(row_side):
			errors.append("core: %s side %d outside %s" % [gu.get_name(), row_side, str(allowed)])
		if row_side != int(main.side_for_slot(want_seat)):
			errors.append("core: %s side %d != expected side %d" % [gu.get_name(), row_side, int(main.side_for_slot(want_seat))])
		if row_owner != want_seat:
			errors.append("core: %s owner %d, expected seat %d" % [gu.get_name(), row_owner, want_seat])
	var human_sides: Array = RulesFacade.human_sides(main)
	for s in human_sides:
		if not allowed.has(int(s)) or int(s) == 2:
			errors.append("human side %d outside the people side" % int(s))
	var owners: Array = main.terrain_overlay.get_objective_owners()
	for i in owners.size():
		var o := int(owners[i])
		if o != 0 and not allowed.has(o):
			errors.append("objective %d owner %d outside %s" % [i, o, str(allowed)])
	return errors


func _enter(main: Node, other: Node) -> Array:
	var names := [main.name, other.name]
	other.name = "_OtherTable"
	main.name = "Main"
	return names


func _leave(main: Node, other: Node, names: Array) -> void:
	main.name = names[0]
	other.name = names[1]


func _press(main: Node, other: Node, unit: GameUnit, label: String) -> void:
	var names := _enter(main, other)
	match label:
		"Activate":
			await main.radial_menu_controller.card_start_activation(unit)
		"Cancel":
			main.radial_menu_controller.card_cancel_activation(unit)
		"End activation":
			await main.radial_menu_controller.card_end_activation(unit)
		_:
			assert_bool(false).override_failure_message("unknown card action %s" % label).is_true()
	_leave(main, other, names)
	await Boot.settle(get_tree(), 4)


func _attack(main: Node, other: Node, attacker: GameUnit, target: GameUnit) -> void:
	var names := _enter(main, other)
	await CoopRegimentsFacade.run_human_attack(main, attacker, target)
	_leave(main, other, names)


func _ask_choice(main: Node, other: Node, unit: GameUnit) -> String:
	var names := _enter(main, other)
	var answer: String = await CoopRegimentsFacade.owner_choice(main, unit, "post_melee:%s" % unit.unit_id, ["3", "consolidate", "block"], "choice", 0, {})
	_leave(main, other, names)
	return answer


func _round_end(main: Node, other: Node) -> int:
	var names := _enter(main, other)
	var h: int = CoopRegimentsFacade.core_round_end(main)
	_leave(main, other, names)
	return h


func _show_summary(main: Node, other: Node) -> void:
	var names := _enter(main, other)
	CoopRegimentsFacade.show_game_summary(main)
	_leave(main, other, names)


func _drag_tray(main: Node, other: Node, unit: GameUnit, tray: RegimentTray, delta: Vector3) -> void:
	var names := _enter(main, other)
	var camera := Camera3D.new()
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.85
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	camera.rotation.x = -PI / 2
	camera.make_current()
	await Boot.settle(get_tree(), 2)
	var manager: ObjectManager = main.object_manager
	manager._deselect_all()
	manager._add_to_selection(tray)
	var at := tray.global_position * Vector3(1.0, 0.0, 1.0)
	var from := camera.unproject_position(at)
	var to := camera.unproject_position(at + delta)
	manager._start_dragging(from)
	assert_bool(manager._is_dragging).override_failure_message("drag did not lift the block").is_true()
	for i in 4:
		manager._update_drag(from.lerp(to, float(i + 1) / 4.0))
		await get_tree().process_frame
	manager._stop_dragging()
	camera.queue_free()
	await get_tree().create_timer(0.3).timeout
	_leave(main, other, names)
	await Boot.settle(get_tree(), 2)


func _summary_text(main: Node) -> String:
	for c in main.get_children():
		if c is CanvasLayer and c.name == "GameOverLayer" and not c.is_queued_for_deletion():
			var label := c.find_child("Summary", true, false) as Label
			if label != null:
				return label.text
	return ""


func test_coop_regiments_moves_shots_choice_cancel_and_audit_before_verdict(timeout := 120000) -> void:
	var pair := await _boot_pair()
	var agreed_before := CoreActivation.checks_ok
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hrun: GdUnitSceneRunner = pair["hrun"]
	var grun: GdUnitSceneRunner = pair["grun"]
	var host_unit := _unit_for(hmain, 1)
	var guest_unit := _unit_for(hmain, 2)
	var ai_unit := _unit_for(hmain, 3)
	var g_guest := _unit_for(gmain, 2)
	var g_ai := _unit_for(gmain, 3)
	var host_tray := _tray(hmain, 1)
	var guest_tray := _tray(gmain, 2)
	# The same dice on every run: free ones destroy the computer's whole block now and then, and nobody holds its marker.
	hmain.seed_tray_rng(7)
	gmain.seed_tray_rng(8)

	# Sides audit is clean on the real game before any action.
	assert_array(_audit(hmain, _plain(hmain), _expected_owner)).override_failure_message("host audit red on real game").is_empty()
	assert_array(_audit(gmain, _plain(gmain), _expected_owner)).override_failure_message("guest audit red on real game").is_empty()

	# Host moves its block two inches and cancels: the pose comes back and no mark stays.
	var host_start := host_tray.global_transform
	await _press(hmain, gmain, host_unit, "Activate")
	assert_bool(CoreActivation.session_open(host_unit.unit_id)).is_true()
	hmain.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	await _drag_tray(hmain, gmain, host_unit, host_tray, host_start.basis.z * (2.0 * INCH))
	assert_float(host_tray.global_position.distance_to(host_start.origin)).is_greater(0.02)
	await _press(hmain, gmain, host_unit, "Cancel")
	assert_bool(CoreActivation.session_open(host_unit.unit_id)).is_false()
	assert_float(host_tray.global_position.distance_to(host_start.origin)).override_failure_message("host cancel did not restore the block").is_less(0.002)
	await Boot.settle(get_tree(), 4)

	# Host starts a fresh activation and targets the computer block through the human attack door.
	await _press(hmain, gmain, host_unit, "Activate")
	assert_bool(CoreActivation.session_open(host_unit.unit_id)).is_true()
	hmain.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	await _attack(hmain, gmain, host_unit, ai_unit)
	await Boot.settle(get_tree(), 4)
	var host_log := ""
	for e in hmain.battle_log.entries():
		host_log += str((e as Dictionary)["text"]) + "\n"
	assert_str(host_log).override_failure_message("host attack produced no combat line").contains(ai_unit.get_name())

	# Guest starts an activation and targets the computer block through the human attack door.
	await _press(gmain, hmain, g_guest, "Activate")
	assert_bool(CoreActivation.session_open(g_guest.unit_id)).is_true()
	gmain.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	await _attack(gmain, hmain, g_guest, g_ai)
	await Boot.settle(get_tree(), 4)
	var guest_log := ""
	for e in gmain.battle_log.entries():
		guest_log += str((e as Dictionary)["text"]) + "\n"
	assert_str(guest_log).override_failure_message("guest attack produced no combat line").contains(g_ai.get_name())

	# Guest moves a second block two inches and ends: the move lands and the host table sees the same pose.
	var g_vet := _unit_named(gmain, 2, "Saurian Veteran")
	assert_object(g_vet).override_failure_message("guest has no second block").is_not_null()
	var guest_tray2 := _tray_of(gmain, g_vet)
	var guest_start := guest_tray2.global_transform
	await _press(gmain, hmain, g_vet, "Activate")
	assert_bool(CoreActivation.session_open(g_vet.unit_id)).is_true()
	gmain.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	await _drag_tray(gmain, hmain, g_vet, guest_tray2, guest_start.basis.z * (2.0 * INCH))
	assert_float(guest_tray2.global_position.distance_to(guest_start.origin)).is_greater(0.02)
	await _press(gmain, hmain, g_vet, "End activation")
	await Boot.settle(get_tree(), 6)
	var host_guest_tray := _tray_of(hmain, _unit_named(hmain, 2, "Saurian Veteran"))
	assert_object(host_guest_tray).override_failure_message("host has no guest block").is_not_null()
	assert_float(host_guest_tray.global_position.distance_to(guest_tray2.global_position)).override_failure_message("guest move did not reach the host table").is_less(0.02)

	# A choice on the guest block is asked of its owner: the host table asks the guest peer.
	SoloHarness.set_owner_timeout(hmain, 5.0)
	SoloHarness.set_owner_timeout(gmain, 5.0)
	var choice: String = await _ask_choice(hmain, gmain, guest_unit)
	assert_bool(CoopRegimentsFacade.owner_answers(gmain) > 0 or choice == "auto").override_failure_message("guest owner was not asked for the choice").is_true()

	assert_int(ai_unit.get_alive_count()).override_failure_message("fixture: the shots destroyed the computer's block").is_greater(0)
	# Objective score: two markers held by the people side (host and guest), one by the computer.
	SoloController.mission_reset("end", {})
	hmain.terrain_overlay.update_objectives([Vector3(-0.38, 0.0, 0.06), Vector3(0.38, 0.0, 0.06), Vector3(0.0, 0.0, 0.0)], [0, 0, 0])
	await Boot.settle(get_tree(), 2)
	var h: int = _round_end(hmain, gmain)
	assert_int(h).override_failure_message("round end refused").is_greater(0)
	await Boot.settle(get_tree(), 4)
	var owners: Array = hmain.terrain_overlay.get_objective_owners()
	assert_array(_audit(hmain, _plain(hmain), _expected_owner)).override_failure_message("host audit red after round end").is_empty()
	assert_array(_audit(gmain, _plain(gmain), _expected_owner)).override_failure_message("guest audit red after round end").is_empty()
	assert_array(owners).override_failure_message("objective owners not by side: %s" % str(owners)).is_equal([1, 1, 2])
	# Every activation was compared between the tables and found equal, the losses and places of the blocks with it.
	assert_int(CoreActivation.checks_ok - agreed_before).override_failure_message("the tables compared nothing").is_greater_equal(3)
	for m in [hmain, gmain]:
		var apart: Array = m.battle_log.entries().filter(
			func(e: Dictionary) -> bool: return str(e["text"]).contains("the tables disagreed") or str(e["text"]).contains("the tables still disagree"))
		assert_array(apart).override_failure_message("the tables disagreed: %s" % str(apart)).is_empty()

	# Planted fault 1: swap the owners of the two human blocks in the snapshot and on the table.
	var swapped := _plain(hmain).duplicate(true)
	var host_row: Dictionary = swapped["units"][host_unit.unit_id]
	var guest_row: Dictionary = swapped["units"][guest_unit.unit_id]
	host_row["owner"] = 2
	guest_row["owner"] = 1
	assert_int(_audit(hmain, swapped, _expected_owner).size()).override_failure_message("swapped snapshot owners were not caught").is_greater(0)
	var old_host_seat := int(host_unit.unit_properties.get("player_id", 0))
	var old_guest_seat := int(guest_unit.unit_properties.get("player_id", 0))
	host_unit.unit_properties["player_id"] = old_guest_seat
	guest_unit.unit_properties["player_id"] = old_host_seat
	assert_int(_audit(hmain, _plain(hmain), _expected_owner).size()).override_failure_message("swapped table owners were not caught").is_greater(0)
	host_unit.unit_properties["player_id"] = old_host_seat
	guest_unit.unit_properties["player_id"] = old_guest_seat
	assert_array(_audit(hmain, _plain(hmain), _expected_owner)).override_failure_message("restored owners stayed red").is_empty()

	# Planted fault 2: a seat-3 unit lands in a two-side field (co-op mode off -> side 3).
	hmain.solo_coop_table = false
	var two_side := _plain(hmain)
	assert_int(_audit(hmain, two_side, _expected_owner).size()).override_failure_message("seat 3 in a two-side field was not caught").is_greater(0)
	hmain.terrain_overlay.set_objective_owner(2, 3)
	assert_int(_audit(hmain, _plain(hmain), _expected_owner).size()).override_failure_message("objective owner 3 in a two-side field was not caught").is_greater(0)
	hmain.terrain_overlay.set_objective_owner(2, int(owners[2]))
	hmain.solo_coop_table = true
	assert_array(_audit(hmain, _plain(hmain), _expected_owner)).override_failure_message("restored two-side field stayed red").is_empty()

	# Verdict only after the audit is clean: the summary counts sides, not seats.
	var human_held := owners.filter(func(o: Variant) -> bool: return int(o) == 1).size()
	var ai_held := owners.filter(func(o: Variant) -> bool: return int(o) == 2).size()
	_show_summary(hmain, gmain)
	await Boot.settle(get_tree(), 3)
	var words := _summary_text(hmain)
	assert_str(words).override_failure_message("summary does not count human side: %s" % words).contains("You: %d" % human_held)
	assert_str(words).override_failure_message("summary does not count computer side: %s" % words).contains("NACHTMAHR: %d" % ai_held)
	assert_str(words).override_failure_message("verdict disagrees with audited owners: %s" % words).contains("You win — NACHTMAHR yields.")


## The comparisons a table sent since `from`, as [the round, how many of the units named in it are Fatigued].
func _compared(net: WiredNet, from: int) -> Array:
	return net.sent.slice(from).filter(func(f: Dictionary) -> bool: return f["t"] == "activation_check").map(func(f: Dictionary) -> Array:
		return [int(f["p"]["round"]), f["p"]["rows"].filter(func(r: Array) -> bool: return r[2] is Array and r[2][1]).size()])


func _charge(main: Node, other: Node, attacker: GameUnit, target: GameUnit) -> void:
	await _press(main, other, attacker, "Activate")
	main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	var names := _enter(main, other)
	await CoopRegimentsFacade.run_human_attack(main, attacker, target, true)
	_leave(main, other, names)
	await Boot.settle(get_tree(), 8)


## Fatigued stands in the comparison of every activation, and a played melee never makes the tables differ: a charge with the blow
## back, a charge whose comparison comes when the host has ended the round and cleared the markers, and an activation of the next round.
func test_a_melee_leaves_both_tables_agreeing_about_fatigued(timeout := 120000) -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	hmain.seed_tray_rng(1)   # the same dice on every run, and some that leave the guest's fighter and its target alive
	gmain.seed_tray_rng(2)
	for m: Node in [hmain, gmain]:
		_place(_tray(m, 1), Vector3(0.0, 0.0, 0.26), PI)   # before the front of the computer's block, which may strike back
		_place(_tray_of(m, _unit_named(m, 2, "Saurian Veteran")), Vector3(0.28, 0.0, 0.0), -PI * 0.5)
		_place(_tray_of(m, _unit_named(m, 2, "Geckos")), Vector3(0.6, 0.0, -0.45), 0.0)
	await Boot.settle(get_tree(), 4)
	var agreed := CoreActivation.checks_ok
	var dropped := CoreActivation.checks_dropped
	var h_from := hnet.sent.size()
	var g_from := gnet.sent.size()
	await _charge(hmain, gmain, _unit_for(hmain, 1), _unit_for(hmain, 3))
	for m: Node in [hmain, gmain]:
		for slot: int in [1, 3]:
			assert_bool(_unit_for(m, slot).is_fatigued).override_failure_message("seat %d did not fight at %s" % [slot, m.name]).is_true()
	# The guest's activation is the last of the round: the host ends it at the news, before the comparison comes.
	hnet.remote_activation_updated.connect(func(_unit: GameUnit) -> void:
		var names := _enter(hmain, gmain)
		hmain.opr_army_manager.advance_round()
		hnet.broadcast_round_advance()
		_leave(hmain, gmain, names), CONNECT_ONE_SHOT)
	for fighter: GameUnit in [_unit_named(gmain, 2, "Saurian Veteran"), _unit_for(gmain, 3)]:
		assert_int(fighter.get_alive_count()).override_failure_message("fixture: the dice left no %s" % fighter.get_name()).is_greater(0)
	await _charge(gmain, hmain, _unit_named(gmain, 2, "Saurian Veteran"), _unit_for(gmain, 3))
	for m: Node in [hmain, gmain]:
		assert_int(m.opr_army_manager.current_round).is_equal(2)
		for u: GameUnit in m.opr_army_manager.get_all_game_units():
			assert_bool(u.is_fatigued).override_failure_message("%s is still Fatigued" % u.get_name()).is_false()
	await _press(hmain, gmain, _unit_for(hmain, 1), "Activate")
	await _press(hmain, gmain, _unit_for(hmain, 1), "End activation")
	await Boot.settle(get_tree(), 8)
	var by_host := _compared(hnet, h_from)
	var by_guest := _compared(gnet, g_from)
	assert_bool(by_host.has([1, 2])).override_failure_message("no comparison with both fighters: %s" % [by_host]).is_true()
	assert_bool(by_guest.has([1, 2])).override_failure_message("no late comparison: %s" % [by_guest]).is_true()
	assert_bool(by_host.has([2, 0])).override_failure_message("no comparison in round 2: %s" % [by_host]).is_true()
	assert_int(CoreActivation.checks_ok - agreed).is_equal(by_host.size() + by_guest.size())
	assert_int(CoreActivation.checks_dropped).is_equal(dropped)
	for m: Node in [hmain, gmain]:
		for e: Dictionary in m.battle_log.entries():
			assert_str(str(e["text"])).not_contains("disagree")
