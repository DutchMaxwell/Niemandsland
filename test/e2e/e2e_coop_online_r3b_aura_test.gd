extends GdUnitTestSuite
## Online co-op skirmish aura picks belong to one table, one pair of rosters, and seats 1 and 2:
## 1. Pre-guide Ready and skirmish drag are refused without opening AuraPickPanel; once the host
##    replaces its list with a pickless list and starts the guide, the partner confirms on the real
##    panel, both tables reveal, and the guide advances into main.
## 2. Host confirms while an open host army stream on partner holds coop_room_state and aura_ready;
##    a crossing partner import triggers a locked correction closing the open stream, table_stands
##    repeats aura_ready, partner confirms, both reveal, and the guide advances into main.
## 3. Stale attempt drop: host confirms, partner hears it and confirms, both old aura_ready and
##    aura_picks stay in flight while host pushes a same-table correction and reach host before
##    table_stands -> host drops both old messages, stays unrevealed, and both finish on the new table.
## 4. Army lists stay fixed after the guide finishes (phase == "done"): host import, partner import,
##    and an in-flight partner army stream are refused and resynced back to host truth.
## 5. Loaded mid-deployment .nml save (empty guide, deploy_sides set): lists stay locked for host,
##    partner, and in-flight streams while partner Ready is still admitted.
## 6. Solo against the computer on one computer without a network: an import arriving while the
##    guide waits on AuraPickPanel behaves as before and does not stall deploy_begin.
## 7. Watcher (seat 4) never opens AuraPickPanel, receives the host's confirmed picks (including a
##    deliberate empty Skip picks list) via room state with no spurious battle-start grant or own
##    log line, and a late-joining watcher gets the stored picks with the table.
## 8. Confirming Clear Table during either pause of a deployment roll-off stops the stale roll so it
##    neither writes phase "side" nor locks imports on the cleared table at host or guest.
## 9. Computer seats stay locked (both off and on, at host and guest) once deployment starts, while
##    two humans online without Deploy and an offline table after leaving a room stay unlocked.
## 10. Rejoining before side choice keeps the guest's lock (refusing local import at once) because
##     unticking the last computer seat is refused during deployment.
## 11. Manual Duel: Start Deployment, untick P3, both Ready, Roll off in round one cannot enter
##     battle or offer deployment zones during battle.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const NetworkManager := preload("res://scripts/network_manager.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")

const RULE := "Infiltrate Aura"
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gff",
	"faction_folder": "dwarf_guilds", "rules": []}


class WiredNet extends NetworkManager:
	var my_peer := 1
	var my_slot := 1
	var peers_by_id: Dictionary = {}
	var sent: Array = []
	var held: Array = []
	var hold_commands: Array[String] = []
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

	func slot_has_human_peer(slot: int) -> bool:
		return slot_to_peer.has(slot)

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
			if not is_instance_valid(other):
				continue
			if hold_commands.has(type):
				held.append({"other": other, "frame": frame, "from": my_peer, "t": type})
			else:
				(other as WiredNet).call_deferred("_on_raw_command", my_peer, frame)
		return true

	func flush_held(types: Array[String] = []) -> void:
		var keep: Array = []
		var items := held.duplicate()
		held.clear()
		for item in items:
			if not types.is_empty() and not types.has(str(item["t"])):
				keep.append(item)
				continue
			if is_instance_valid(item["other"]):
				(item["other"] as WiredNet).call_deferred("_on_raw_command", int(item["from"]), item["frame"])
		held.append_array(keep)

	func send_game_meta(_system: String, _factions: Array) -> void:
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
var _next_net_id := 6100


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_epoch_before = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 197
	SoloController.deploy_sides = {}
	_tables.clear()
	_next_net_id = 6100


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	SoloController.deploy_sides = {}
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			t["main"].network_manager = t["real_net"]
			t["main"].radial_menu_controller.network_manager = t["real_net"]
			t["main"].object_manager._network_manager = t["real_net"]
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].connected = false
			t["net"].peers_by_id.clear()
			if t["net"].get_parent() != null:
				t["net"].get_parent().remove_child(t["net"])
			t["net"].free()
	_tables.clear()
	ActionReservation.reset()
	SoloController.mission_reset("end", {})
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _attach_net(m: Node, n: WiredNet) -> Node:
	var real_net: Node = m.network_manager
	m.add_child(n)
	n.table_rebuilding = func() -> bool: return m.save_manager != null and m.save_manager.is_restore_in_flight()
	n.seat_is_watcher = real_net.seat_is_watcher
	Facade.wire_net_signals(m, n)
	m.network_manager = n
	m.radial_menu_controller.network_manager = n
	m.object_manager._network_manager = n
	return real_net


func _boot_room(extra_peers: Dictionary = {}) -> Dictionary:
	var peer_slots := {42: 2}
	for pid in extra_peers:
		peer_slots[int(pid)] = int(extra_peers[pid])
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var runs := {1: hrun}
	var mains := {1: hmain}
	var nets := {}
	var hnet := WiredNet.new()
	hnet.is_host = true
	hnet.host_seat = 1
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.owner_main = hmain
	hnet.peer_to_slot = {1: 1}
	hnet.slot_to_peer = {1: 1}
	hnet.army_manager = hmain.opr_army_manager
	hnet.table_number.open_room()
	hnet.table_number.raise()
	nets[1] = hnet
	for pid in peer_slots:
		var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
		var gmain: Node = grun.scene()
		runs[pid] = grun
		mains[pid] = gmain
		var gnet := WiredNet.new()
		gnet.is_host = false
		gnet.host_seat = 1
		gnet.my_slot = int(peer_slots[pid])
		gnet.my_peer = int(pid)
		gnet.owner_main = gmain
		gnet.army_manager = gmain.opr_army_manager
		gnet.table_number.take_over(hnet.table_number.wire())
		nets[pid] = gnet
		hnet.connected_peers.append(int(pid))
		hnet.validated_peers[int(pid)] = true
		hnet.peer_to_slot[int(pid)] = int(peer_slots[pid])
		hnet.slot_to_peer[int(peer_slots[pid])] = int(pid)
	await hrun.simulate_frames(4)
	for pid in nets:
		var m: Node = mains[pid]
		var n: WiredNet = nets[pid]
		n.peers_by_id = nets.duplicate()
		n.peer_to_slot = hnet.peer_to_slot.duplicate()
		n.slot_to_peer = hnet.slot_to_peer.duplicate()
		var real_net := _attach_net(m, n)
		_tables.append({"main": m, "net": n, "real_net": real_net})
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		m.opr_army_manager.table_system = "gff"
		m.opr_army_manager.model_library = null
		for seat in [1, 2, 3]:
			var a := OPRApiClient.OPRArmy.new()
			a.id = "army_%d" % seat
			a.name = "Army %d" % seat
			a.game_system = "gff"
			a.game_system_abbrev = "gff"
			m.opr_army_manager.armies[seat] = a
		SoloHarness.start(m, [3], n.my_slot)
		m.solo_coop_table = true
		Facade.set_human_deploy(m)
		m.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	return {"runs": runs, "mains": mains, "nets": nets}


func _add_skirmish_rosters(room: Dictionary, p1_has_aura := true, p2_has_aura := true, on_board := false) -> void:
	var rows := [
		["Bearer", 1, [RULE] if p1_has_aura else [], 50, -10.0, 10.0],
		["Veteran", 1, [], 60, -6.0, 10.0],
		["Captain", 2, [RULE] if p2_has_aura else [], 45, 6.0, 10.0],
		["Foe", 2, [], 90, 10.0, 10.0],
		["AIUnit", 3, [], 50, 0.0, -10.0],
	]
	for row in rows:
		var uid := "u_%s" % str(row[0]).to_lower()
		var nid := _next_net_id
		_next_net_id += 3
		for pid in (room["mains"] as Dictionary):
			var m: Node = room["mains"][pid]
			var u: GameUnit = ParityTable._make_unit(m, SIDE.merged({"player": row[1], "name": row[0],
				"x_in": row[4], "z_in": row[5] if on_board else 120.0, "rules": row[2]}, true), RIFLE)
			m.opr_army_manager.game_units.erase(u.unit_id)
			u.unit_id = uid
			u.unit_properties["unit_id"] = uid
			u.unit_properties["cost"] = row[3]
			u.unit_properties["faction_folder"] = SIDE["faction_folder"]
			u.unit_properties["game_system"] = "gff"
			m.opr_army_manager.game_units[uid] = u
			var mi: ModelInstance = u.models[0]
			mi.model_index = 0
			mi.node.set_meta("network_id", nid)
			mi.node.set_meta("game_unit", u)
			mi.node.set_meta("model_index", 0)
			mi.node.set_meta("player_id", row[1])
			mi.node.add_to_group("selectable")
			mi.node.add_to_group("opr_unit")
			if m.object_manager != null and mi.node.get_parent() != m.object_manager:
				mi.node.reparent(m.object_manager)


func _make_import_army(title: String, with_aura: bool, seat := 1) -> OPRApiClient.OPRArmy:
	var army := OPRApiClient.OPRArmy.new()
	army.id = title.to_lower().replace(" ", "_")
	army.name = title
	army.game_system = "gff"
	army.game_system_abbrev = "gff"
	army.faction_name = "Dwarf Guilds"
	army.faction_folder = "dwarf_guilds"
	army.player_id = seat
	var specs := [
		["ImpBearer" if with_aura else "ImpPlain1", [RULE] if with_aura else [], 50],
		["ImpFriend" if with_aura else "ImpPlain2", [], 60],
	]
	for spec in specs:
		var u := OPRApiClient.OPRUnit.new()
		u.id = str(spec[0]).to_lower()
		u.name = str(spec[0])
		u.size = 1
		u.quality = 4
		u.defense = 4
		u.cost = int(spec[2])
		u.game_system = "gff"
		var w := OPRApiClient.OPRWeapon.new()
		w.name = "Rifle"
		w.range_value = 24
		w.attacks = 1
		w.count = 1
		u.weapons.append(w)
		for rn in spec[1]:
			u.special_rules.append(str(rn))
		army.units.append(u)
	return army


func _import_replacing(main: Node, army: OPRApiClient.OPRArmy, seat: int) -> bool:
	var root := main.get_tree().root
	var auto_ok := func(node: Node) -> void:
		if node is PromptCard:
			node.call_deferred("resolve", true)
	root.child_entered_tree.connect(auto_ok)
	var ok := await Facade.import_army_handoff(main, army, seat, false)
	if root.child_entered_tree.is_connected(auto_ok):
		root.child_entered_tree.disconnect(auto_ok)
	return ok


func _await_army_synced(room: Dictionary, peer_main: Node, seat: int, expected_unit: String) -> void:
	for _i in range(60):
		for gu in peer_main.opr_army_manager.get_game_units_for_player(seat):
			if str((gu as GameUnit).unit_properties.get("name", "")) == expected_unit:
				await _settle(room, 6)
				return
		await get_tree().create_timer(0.05).timeout
		await _settle(room, 2)


func _move_seat_units_to_board(room: Dictionary, seat: int, z_m := 0.3) -> void:
	for pid in (room["mains"] as Dictionary):
		var m: Node = room["mains"][pid]
		var idx := 0
		for gu in m.opr_army_manager.get_game_units_for_player(seat):
			var pos := Vector3(-0.3 + 0.12 * idx, 0.0, z_m)
			for mi in (gu as GameUnit).models:
				if is_instance_valid(mi.node):
					mi.node.global_position = pos
			idx += 1


func _settle(room: Dictionary, frames := 8) -> void:
	for _i in range(2):
		for pid in (room["runs"] as Dictionary):
			await (room["runs"][pid] as GdUnitSceneRunner).simulate_frames(frames)


func _panel(m: Node) -> Node:
	return m.get_node_or_null("AuraPickPanel")


func _pick_and_confirm(m: Node, unit_id: String) -> void:
	var p := _panel(m)
	assert_object(p).override_failure_message("AuraPickPanel must be open before picking %s" % unit_id).is_not_null()
	if p == null:
		return
	for row in p.get_node("%Rows").get_children():
		if str(row.get_meta("unit_id", "")) == unit_id:
			row.pressed.emit()
			break
	(p.get_node("%Confirm") as Button).pressed.emit()


func _skip_picks(m: Node) -> void:
	var p := _panel(m)
	assert_object(p).override_failure_message("AuraPickPanel must be open before skipping picks").is_not_null()
	if p == null:
		return
	assert_str((p.get_node("%Confirm") as Button).text).is_equal("Skip picks")
	(p.get_node("%Confirm") as Button).pressed.emit()


func _press_continue(m: Node) -> void:
	var p := _panel(m)
	if p != null:
		(p.get_node("%Continue") as Button).pressed.emit()


func _assert_pick(m: Node, bearer_id: String, target_id: String) -> void:
	var u: GameUnit = m.opr_army_manager.get_game_unit_by_id(bearer_id)
	assert_object(u).is_not_null()
	var picks: Array = (u.unit_properties.get("aura_picks", {}) as Dictionary).get(RULE, [])
	assert_array(picks).is_equal([target_id])


## 1. Pre-guide Ready and skirmish drag are refused (no panel). Host removes its aura list and
##    starts the guide -> partner opens & confirms real panel -> both reveal -> guide enters main.
func test_pre_guide_ready_and_drag_refused_then_guide_opens_and_reveals_real_panels() -> void:
	var room := await _boot_room()
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	_add_skirmish_rosters(room, true, true, true)

	Facade.clear_toast(gmain)
	assert_bool(Facade.deployment_gate_refuses_start(gmain)).override_failure_message(
		"Partner Ready before Deploy must be refused").is_true()
	assert_str(Facade.toast_text(gmain)).contains("Deploy")
	assert_object(_panel(gmain)).override_failure_message("Pre-guide Ready must not open AuraPickPanel").is_null()
	var p2_cap: GameUnit = gmain.opr_army_manager.get_game_unit_by_id("u_captain")
	assert_bool(gmain.core_drag_blocked(p2_cap, true)).is_false()
	assert_object(_panel(gmain)).override_failure_message("Pre-guide skirmish drag must not open AuraPickPanel").is_null()

	for m in [hmain, gmain]:
		var b: GameUnit = m.opr_army_manager.get_game_unit_by_id("u_bearer")
		b.unit_properties["special_rules"] = []
	Facade.start_side_real_panel(hmain)
	await _settle(room, 8)
	assert_object(_panel(hmain)).override_failure_message("Host must open waiting AuraPickPanel").is_not_null()
	assert_object(_panel(gmain)).override_failure_message("Partner must open real AuraPickPanel from guide").is_not_null()

	_pick_and_confirm(gmain, "u_foe")
	await _settle(room, 10)
	assert_bool(bool(_panel(hmain).get("_revealed"))).is_true()
	assert_bool(bool(_panel(gmain).get("_revealed"))).is_true()
	_assert_pick(hmain, "u_captain", "u_foe")
	_assert_pick(gmain, "u_captain", "u_foe")
	_press_continue(hmain)
	_press_continue(gmain)
	await _settle(room, 10)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")


## 2. Open host army header on partner holds coop_room_state + aura_ready; crossing partner import
##    triggers locked correction closing open stream -> table_stands repeats aura_ready -> reveal.
func test_crossing_import_during_aura_picks_recovers_held_aura_ready_and_advances() -> void:
	var room := await _boot_room()
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var hnet: WiredNet = room["nets"][1]
	var gnet: WiredNet = room["nets"][42]
	_add_skirmish_rosters(room, true, true, false)

	hnet.send_command("rpc", {"m": "sync_army_header", "a": [1, "StaleHost", 1, 9]}, 42)
	await _settle(room, 4)

	Facade.start_side_real_panel(hmain)
	await _settle(room, 6)
	assert_object(_panel(hmain)).is_not_null()

	_pick_and_confirm(hmain, "u_veteran")
	await _settle(room, 6)
	assert_object(_panel(gmain)).override_failure_message(
		"Fixture: coop_room_state and aura_ready must be held behind open host army stream").is_null()

	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "CrossingP2", 1, 1]}, 1)
	await _settle(room, 14)
	assert_object(_panel(gmain)).is_not_null()
	if _panel(gmain) == null:
		return
	assert_bool(bool(_panel(gmain).get("_peer_locked"))).is_true()

	_pick_and_confirm(gmain, "u_foe")
	await _settle(room, 10)
	assert_bool(bool(_panel(hmain).get("_revealed"))).is_true()
	assert_bool(bool(_panel(gmain).get("_revealed"))).is_true()
	_assert_pick(hmain, "u_bearer", "u_veteran")
	_assert_pick(hmain, "u_captain", "u_foe")
	_assert_pick(gmain, "u_bearer", "u_veteran")
	_assert_pick(gmain, "u_captain", "u_foe")
	_press_continue(hmain)
	_press_continue(gmain)
	await _settle(room, 10)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")


## 3. Stale attempt drop: host confirms, partner hears it and confirms (both aura_ready and
##    aura_picks held in flight); host sends same-table correction before receiving them; both old
##    messages reach host before table_stands -> host drops both, stays unrevealed, and both finish.
func test_in_flight_old_ready_and_picks_dropped_when_host_sends_correction() -> void:
	var room := await _boot_room()
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var hnet: WiredNet = room["nets"][1]
	var gnet: WiredNet = room["nets"][42]
	_add_skirmish_rosters(room, true, true, false)

	Facade.start_side_real_panel(hmain)
	await _settle(room, 8)
	_pick_and_confirm(hmain, "u_veteran")
	await _settle(room, 6)
	assert_bool(bool(_panel(gmain).get("_peer_locked"))).is_true()

	# Hold P2's aura_ready and aura_picks in flight, and hold P1's sync_game_state while delivering them.
	gnet.hold_commands = ["aura_ready", "aura_picks"]
	_pick_and_confirm(gmain, "u_foe")
	await _settle(room, 4)
	assert_int(gnet.held.size()).override_failure_message(
		"Fixture: both aura_ready and aura_picks from partner must be in flight").is_equal(2)

	hnet.hold_commands = ["sync_game_state", "coop_room_state"]
	await Facade.send_join_state(hmain, 42)
	# Deliver P2's two old messages to host BEFORE P2 receives the correction or sends table_stands.
	gnet.hold_commands.clear()
	gnet.flush_held()
	await _settle(room, 6)
	assert_bool(bool(_panel(hmain).get("_revealed"))).override_failure_message(
		"Host must drop stale-attempt aura_ready and aura_picks instead of revealing old exchange").is_false()
	assert_bool(bool(_panel(hmain).get("_peer_locked"))).override_failure_message(
		"Host must have taken back partner's earlier Ready when the correction went out").is_false()

	# Now deliver the correction to partner -> partner rebuilds, sends table_stands, re-confirms.
	hnet.hold_commands.clear()
	hnet.flush_held()
	await _settle(room, 14)
	assert_object(_panel(gmain)).is_not_null()
	if _panel(gmain) == null:
		return
	assert_bool(bool(_panel(gmain).get("_peer_locked"))).is_true()

	_pick_and_confirm(gmain, "u_foe")
	await _settle(room, 10)
	assert_bool(bool(_panel(hmain).get("_revealed"))).is_true()
	assert_bool(bool(_panel(gmain).get("_revealed"))).is_true()
	_assert_pick(hmain, "u_bearer", "u_veteran")
	_assert_pick(hmain, "u_captain", "u_foe")
	_assert_pick(gmain, "u_bearer", "u_veteran")
	_assert_pick(gmain, "u_captain", "u_foe")
	_press_continue(hmain)
	_press_continue(gmain)
	await _settle(room, 10)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")


## 4. Army lists stay fixed after the guide finishes (phase == "done"): host import, partner import,
##    and an in-flight partner army stream are refused and resynced back to host truth.
func test_armies_stay_locked_after_finished_guide_for_host_partner_and_in_flight_stream() -> void:
	var room := await _boot_room()
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var gnet: WiredNet = room["nets"][42]
	_add_skirmish_rosters(room, false, false, true)

	Facade.set_deploy_fsm(hmain, {"phase": "done"})
	Facade.set_deploy_fsm(gmain, {"phase": "done"})
	await _settle(room, 4)

	# Host local import is refused and keeps original roster.
	var ok_host := await _import_replacing(hmain, _make_import_army("HostLateAura", true, 1), 1)
	assert_bool(ok_host).override_failure_message("Host import must be refused after finished guide").is_false()
	assert_bool(hmain.opr_army_manager.game_units.has("u_bearer")).is_true()

	# Partner local import is refused and keeps original roster.
	var ok_partner := await _import_replacing(gmain, _make_import_army("PartnerLateAura", true, 2), 2)
	assert_bool(ok_partner).override_failure_message("Partner import must be refused after finished guide").is_false()
	assert_bool(gmain.opr_army_manager.game_units.has("u_captain")).is_true()

	# In-flight partner army header reaching host while phase == "done" is refused and resynced back.
	var syncs_before: int = (room["nets"][1] as WiredNet).sent.filter(
		func(f): return f["t"] == "sync_game_state").size()
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "InFlightP2", 1, 1]}, 1)
	await _settle(room, 14)
	var syncs_after: int = (room["nets"][1] as WiredNet).sent.filter(
		func(f): return f["t"] == "sync_game_state").size()
	assert_int(syncs_after).override_failure_message(
		"Host must push locked correction back for in-flight army after finished guide").is_greater(syncs_before)
	assert_bool(hmain.opr_army_manager.game_units.has("u_captain")).is_true()
	assert_bool(gmain.opr_army_manager.game_units.has("u_captain")).is_true()


## 5. Loaded mid-deployment .nml save (empty guide, deploy_sides set): lists stay locked for host,
##    partner, and in-flight streams while partner Ready is still admitted.
func test_loaded_mid_deployment_save_locks_imports_and_allows_ready() -> void:
	var room := await _boot_room()
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var hnet: WiredNet = room["nets"][1]
	var gnet: WiredNet = room["nets"][42]
	_add_skirmish_rosters(room, false, false, true)

	SoloController.deploy_sides = {"axis": "z", "flipped": false}
	var save_path := "user://e2e_coop_aura_mid_deploy.nml"
	assert_int(hmain.save_manager.save_game(save_path)).is_equal(OK)
	SoloController.deploy_sides = {}
	assert_int(await hmain.save_manager.load_game(save_path)).is_equal(OK)
	await _settle(room, 14)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
	assert_dict(Facade.deploy_fsm(hmain)).is_empty()
	assert_dict(Facade.deploy_fsm(gmain)).is_empty()
	assert_bool(SoloController.deploy_sides.is_empty()).is_false()

	assert_bool(await _import_replacing(hmain, _make_import_army("LoadedHost", true, 1), 1)).override_failure_message(
		"Host import must be refused on loaded mid-deployment table").is_false()
	assert_bool(await _import_replacing(gmain, _make_import_army("LoadedPartner", true, 2), 2)).override_failure_message(
		"Partner import must be refused on loaded mid-deployment table").is_false()

	var syncs_before: int = hnet.sent.filter(func(f): return f["t"] == "sync_game_state").size()
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "LoadedInFlight", 1, 1]}, 1)
	await _settle(room, 14)
	assert_int(hnet.sent.filter(func(f): return f["t"] == "sync_game_state").size()).is_greater(syncs_before)

	# Ready is still allowed without re-pressing Deploy because deploy_sides marks deployment started.
	assert_bool(Facade.deployment_gate_refuses_start(gmain)).is_false()


## 6. Solo against the computer on one computer without a network: an import arriving while the
##    guide waits on AuraPickPanel behaves as before and does not stall deploy_begin.
func test_solo_import_while_guide_waits_for_aura_panel_behaves_unchanged_without_stalling() -> void:
	var run: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var m: Node = run.scene()
	await run.simulate_frames(4)
	m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	m.opr_army_manager.table_system = "gff"
	m.opr_army_manager.model_library = null
	var a := OPRApiClient.OPRArmy.new()
	a.id = "solo_army_1"
	a.name = "Solo Army 1"
	a.game_system = "gff"
	a.game_system_abbrev = "gff"
	m.opr_army_manager.armies[1] = a
	SoloHarness.start(m, [2], 1)
	Facade.set_human_deploy(m)
	m.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	for row in [
		["Bearer", 1, [RULE], 50, -10.0, 10.0],
		["Veteran", 1, [], 60, -6.0, 10.0],
	]:
		var uid := "u_%s" % str(row[0]).to_lower()
		var u: GameUnit = ParityTable._make_unit(m, SIDE.merged({"player": row[1], "name": row[0],
			"x_in": row[4], "z_in": 120.0, "rules": row[2]}, true), RIFLE)
		m.opr_army_manager.game_units.erase(u.unit_id)
		u.unit_id = uid
		u.unit_properties["unit_id"] = uid
		u.unit_properties["cost"] = row[3]
		u.unit_properties["faction_folder"] = SIDE["faction_folder"]
		u.unit_properties["game_system"] = "gff"
		m.opr_army_manager.game_units[uid] = u
	assert_bool(m.network_manager.is_multiplayer_active()).is_false()

	Facade.start_side_real_panel(m)
	await run.simulate_frames(8)
	var first_panel := _panel(m)
	assert_object(first_panel).override_failure_message("Solo guide must open AuraPickPanel").is_not_null()
	assert_bool(bool(Facade.deploy_fsm(m).get("aura_picks", false))).is_true()

	var ok_imp := await _import_replacing(m, _make_import_army("LateSoloAI", false, 2), 2)
	assert_bool(ok_imp).is_true()
	await run.simulate_frames(8)
	assert_object(_panel(m)).override_failure_message(
		"Offline solo import must keep the awaited AuraPickPanel alive").is_same(first_panel)

	_pick_and_confirm(m, "u_veteran")
	await run.simulate_frames(6)
	_press_continue(m)
	await run.simulate_frames(12)
	assert_bool(bool(Facade.deploy_fsm(m).get("aura_picks", false))).is_false()
	assert_str(str(Facade.deploy_fsm(m).get("phase", ""))).override_failure_message(
		"Solo guided deployment must advance to main without stalling").is_equal("main")
	CoreActivation.reset_all(m)


## 7. Watcher (seat 4) never opens AuraPickPanel, receives the host's confirmed empty Skip picks
##    result via room state so battle start grants nothing and writes no own log line, and a
##    late-joining watcher gets the stored fixed picks with the table.
func test_watcher_receives_skipped_picks_from_host_room_state_up_to_battle_start_and_late_join() -> void:
	var room := await _boot_room({44: 4})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var wmain: Node = room["mains"][44]
	var hnet: WiredNet = room["nets"][1]
	var gnet: WiredNet = room["nets"][42]
	_add_skirmish_rosters(room, false, true, true)

	Facade.start_side_real_panel(hmain)
	await _settle(room, 10)
	assert_object(_panel(hmain)).override_failure_message("Host must open waiting AuraPickPanel").is_not_null()
	assert_object(_panel(gmain)).override_failure_message("Partner (seat 2) must open real AuraPickPanel").is_not_null()
	assert_object(_panel(wmain)).override_failure_message(
		"Watcher (seat 4) must never open AuraPickPanel or partner's private draft").is_null()
	assert_bool(Facade.deploy_panel_visible(wmain)).is_true()
	assert_str(Facade.deploy_panel_text(wmain)).contains("Waiting for the aura picks")

	# Partner presses Skip picks (deliberate empty recipient list) -> host reveals and broadcasts aura_done.
	_skip_picks(gmain)
	await _settle(room, 10)
	assert_object(_panel(wmain)).override_failure_message(
		"Watcher must still have no AuraPickPanel after partner skips picks").is_null()
	if _panel(hmain) == null or _panel(gmain) == null:
		return
	assert_bool(bool(_panel(hmain).get("_revealed"))).is_true()
	assert_bool(bool(_panel(gmain).get("_revealed"))).is_true()
	_press_continue(hmain)
	_press_continue(gmain)
	await _settle(room, 10)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")

	# Watcher must have Captain's empty pick fixed already, with no grant on Foe and no own log line.
	var w_captain: GameUnit = wmain.opr_army_manager.game_units.get("u_captain")
	var w_foe: GameUnit = wmain.opr_army_manager.game_units.get("u_foe")
	assert_array(w_captain.unit_properties.get("aura_picks_fixed", [])).override_failure_message(
		"Watcher must record Captain's skipped aura as fixed from host room state").contains([RULE])
	assert_array(w_captain.unit_properties.get("aura_picks", {}).get(RULE, ["bad"])).is_empty()
	assert_array(w_foe.unit_properties.get("special_rules", [])).override_failure_message(
		"Skipped aura must not grant Infiltrate (aura) to Foe on watcher").not_contains(["Infiltrate (aura)"])
	assert_str(Facade.log_text(wmain)).override_failure_message(
		"Watcher must not write an own aura-pick log line").not_contains("Infiltrate Aura")

	# Finish deployment and start play without a rejoin -> automatic battle-start branch must grant nothing.
	Facade.set_deploy_fsm(hmain, {"phase": "done"})
	Facade.set_deploy_fsm(gmain, {"phase": "done"})
	hnet.set_local_ready(true)
	gnet.set_local_ready(true)
	await _settle(room, 12)
	assert_int(int(wmain.opr_army_manager.game_phase)).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_array(w_foe.unit_properties.get("special_rules", [])).override_failure_message(
		"Battle start on watcher must not grant declined Infiltrate (aura) to Foe").not_contains(["Infiltrate (aura)"])
	assert_str(Facade.log_text(wmain)).override_failure_message(
		"Battle start on watcher must not log a declined aura grant").not_contains("Infiltrate Aura")

	# Late-joining watcher receives the stored fixed empty pick with the table; second room state is a no-op.
	var lrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var lmain: Node = lrun.scene()
	var lnet := WiredNet.new()
	lnet.is_host = false
	lnet.host_seat = 1
	lnet.my_slot = 5
	lnet.my_peer = 45
	lnet.owner_main = lmain
	lnet.army_manager = lmain.opr_army_manager
	lnet.table_number.take_over(hnet.table_number.wire())
	await lrun.simulate_frames(4)
	hnet.connected_peers.append(45)
	hnet.validated_peers[45] = true
	hnet.peer_to_slot[45] = 5
	hnet.slot_to_peer[5] = 45
	room["runs"][45] = lrun
	room["mains"][45] = lmain
	room["nets"][45] = lnet
	for pid in (room["nets"] as Dictionary):
		var n: WiredNet = room["nets"][pid]
		n.peers_by_id = (room["nets"] as Dictionary).duplicate()
		n.peer_to_slot = hnet.peer_to_slot.duplicate()
		n.slot_to_peer = hnet.slot_to_peer.duplicate()
	var l_real := _attach_net(lmain, lnet)
	_tables.append({"main": lmain, "net": lnet, "real_net": l_real})
	lmain.opr_army_manager.model_library = null
	lmain.solo_coop_table = true
	await Facade.send_join_state(hmain, 45)
	Facade.broadcast_room_state(hmain)
	await _settle(room, 14)
	var l_captain: GameUnit = lmain.opr_army_manager.game_units.get("u_captain")
	var l_foe: GameUnit = lmain.opr_army_manager.game_units.get("u_foe")
	assert_object(l_captain).is_not_null()
	assert_array(l_captain.unit_properties.get("aura_picks_fixed", [])).override_failure_message(
		"Late watcher must receive Captain's stored aura_picks_fixed with the table").contains([RULE])
	assert_array(l_captain.unit_properties.get("aura_picks", {}).get(RULE, ["bad"])).is_empty()
	assert_array(l_foe.unit_properties.get("special_rules", [])).not_contains(["Infiltrate (aura)"])


## 8. Confirming Clear Table during EITHER pause (first or second) of a deployment roll-off (Fast
##    AI off, human winning seed) must stop the stale roll from writing phase "side" or locking
##    imports on the new cleared table.
func test_clear_table_during_roll_off_stops_stale_roll_from_locking_cleared_table(
		clear_delay_s: float, test_parameters := [[0.2], [0.8]]) -> void:
	var room := await _boot_room()
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	_add_skirmish_rosters(room, false, false, false)

	Facade.set_normal_pace(hmain)
	Facade.start_deploy_pressed(hmain)
	# Pick a deterministic seed where the human wins the first roll-off pair without a tie.
	var win_seed := 1
	for s in range(1, 200):
		var r := DeploymentRollOff.from_seed(s + 7)
		var p := DeploymentRollOffTable.outcome(r["pairs"], int(r["winner"]), 0)
		if not bool(p["tie"]) and int(p["winner"]) == 1:
			win_seed = s
			break
	Facade.set_roll_off_seed(hmain, win_seed)
	await _settle(room, 4)

	# Press Roll off -> starts the two-pause roll-off coroutine. Clear Table during first (0.2s) or second (0.8s) pause.
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await get_tree().create_timer(clear_delay_s).timeout
	await ReplacedTable.clear_table(hmain)
	await _settle(room, 6)

	# Wait well past both 0.6s roll-off pauses -> stale continuation must NOT write into the cleared table.
	await get_tree().create_timer(1.5).timeout
	await _settle(room, 6)
	assert_dict(Facade.deploy_fsm(hmain)).override_failure_message(
		"Stale roll-off must not write phase into the cleared host table").is_empty()
	assert_dict(Facade.deploy_fsm(gmain)).override_failure_message(
		"Stale roll-off must not broadcast a guide onto the cleared guest table").is_empty()
	assert_bool(Facade.deploy_panel_visible(hmain)).is_false()
	assert_bool(Facade.deploy_panel_visible(gmain)).is_false()
	assert_bool(Facade.army_import_allowed(hmain, 1)).override_failure_message(
		"Host empty seat must stay unlocked on the cleared table").is_true()
	assert_bool(Facade.army_import_allowed(gmain, 2)).override_failure_message(
		"Guest empty seat must stay unlocked on the cleared table").is_true()


## 9. Once deployment starts, computer seat toggles (both off and on) are refused at host and guest,
##    keeping seats and lists unchanged on both tables; two humans online without Deploy and an
##    offline table after leaving a room stay unlocked.
func test_computer_seats_stay_locked_after_finished_guide_at_host_and_guest() -> void:
	var room := await _boot_room()
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var hnet: WiredNet = room["nets"][1]
	var gnet: WiredNet = room["nets"][42]
	_add_skirmish_rosters(room, false, false, true)

	# Two humans online without a computer before Deploy: lists and AI toggles stay editable as on main.
	Facade.toggle_ai_seat(hmain, 3, false)
	await _settle(room, 6)
	assert_bool(hmain.solo_ai_slots.is_empty()).is_true()
	assert_bool(Facade.army_import_allowed(hmain, 1)).override_failure_message(
		"Two humans online without Deploy must keep changing lists").is_true()
	assert_bool(Facade.army_import_allowed(gmain, 2)).is_true()

	# Re-enable P3, finish the guide, then try unticking P3 (at host and guest) and ticking P4 on.
	Facade.toggle_ai_seat(hmain, 3, true)
	await _settle(room, 6)
	Facade.set_deploy_fsm(hmain, {"phase": "done"})
	Facade.set_deploy_fsm(gmain, {"phase": "done"})
	SoloController.deploy_sides = {"axis": "z", "flipped": false}

	Facade.clear_toast(hmain)
	Facade.toggle_ai_seat(hmain, 3, false)
	await _settle(room, 6)
	assert_bool(hmain.solo_ai_slots.has(3)).override_failure_message(
		"Host unticking P3 must be refused while lists are locked").is_true()
	assert_bool(gmain.solo_ai_slots.has(3)).is_true()
	assert_str(Facade.toast_text(hmain)).contains("Computer seats are locked")
	assert_str(Facade.log_text(hmain)).contains("Computer seats are locked")

	Facade.clear_toast(hmain)
	Facade.toggle_ai_seat(hmain, 4, true)
	await _settle(room, 6)
	assert_bool(hmain.solo_ai_slots.has(4)).override_failure_message(
		"Host ticking a new computer seat on must also be refused while lists are locked").is_false()

	Facade.clear_toast(gmain)
	Facade.toggle_ai_seat(gmain, 3, false)
	await _settle(room, 6)
	assert_bool(hmain.solo_ai_slots.has(3)).override_failure_message(
		"Guest request to untick P3 must be refused while lists are locked").is_true()
	assert_bool(gmain.solo_ai_slots.has(3)).is_true()
	assert_str(Facade.toast_text(gmain)).contains("Computer seats are locked")

	# Lists stay locked at host and guest, and an in-flight partner header still resyncs back.
	assert_bool(await _import_replacing(hmain, _make_import_army("SneakHost", true, 1), 1)).is_false()
	assert_bool(await _import_replacing(gmain, _make_import_army("SneakGuest", true, 2), 2)).is_false()
	var syncs_before: int = hnet.sent.filter(func(f): return f["t"] == "sync_game_state").size()
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "SneakStream", 1, 1]}, 1)
	await _settle(room, 14)
	assert_int(hnet.sent.filter(func(f): return f["t"] == "sync_game_state").size()).is_greater(syncs_before)

	# Leaving the room unlocks the offline table for both lists and AI toggles.
	hnet.connected = false
	hnet.table_number.leave_room()
	assert_bool(Facade.army_import_allowed(hmain, 1)).override_failure_message(
		"Leaving a room to play offline must not keep the table locked").is_true()
	Facade.toggle_ai_seat(hmain, 3, false)
	assert_bool(hmain.solo_ai_slots.has(3)).override_failure_message(
		"Offline table after leaving a room must allow changing computer seats again").is_false()


## 10. Duel with two humans + P3 computer: Start Deployment, leave Roll off unanswered, try to untick
##     P3, reconnect P2 to the same table, wait for full rebuild, have P2 attempt a replacement list ->
##     P2's own import must be refused at once locally (never sent to host and undone later).
func test_rejoin_before_side_choice_refuses_guest_import_at_once() -> void:
	var room := await _boot_room()
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var gnet: WiredNet = room["nets"][42]
	_add_skirmish_rosters(room, false, false, false)

	Facade.start_deploy_pressed(hmain)
	await _settle(room, 6)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("rolloff")

	Facade.toggle_ai_seat(hmain, 3, false)
	await _settle(room, 6)

	# Reconnect P2 to the same table and wait for the full rebuild.
	await Facade.send_join_state(hmain, 42)
	await _settle(room, 14)

	gnet.sent.clear()
	var ok_guest := await _import_replacing(gmain, _make_import_army("GuestAfterRejoin", false, 2), 2)
	assert_bool(ok_guest).override_failure_message(
		"P2's replacement import after rejoining before side choice must be refused at once").is_false()
	var sent_headers := gnet.sent.filter(
		func(f): return f["t"] == "rpc" and str((f["p"] as Dictionary).get("m", "")) == "sync_army_header")
	assert_array(sent_headers).override_failure_message(
		"Refused guest import must not retire/spawn locally or send sync_army_header to host").is_empty()
	assert_bool(gmain.opr_army_manager.game_units.has("u_captain")).is_true()


## 11. Manual Duel, no aura choices or reserves, both human armies on board, P3 ticked: Start
##     Deployment, try to untick P3, both humans press Ready, press Roll off -> battle must not start
##     with an open Roll off or offer deployment zones during round one.
func test_manual_duel_roll_off_cannot_enter_battle_or_show_zones_after_untick_and_ready() -> void:
	var room := await _boot_room()
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	_add_skirmish_rosters(room, false, false, true)
	hmain.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	gmain.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL

	Facade.start_deploy_pressed(hmain)
	await _settle(room, 6)
	var win_seed := 1
	for s in range(1, 200):
		var r := DeploymentRollOff.from_seed(s + 7)
		var p := DeploymentRollOffTable.outcome(r["pairs"], int(r["winner"]), 0)
		if not bool(p["tie"]) and int(p["winner"]) == 1:
			win_seed = s
			break
	Facade.set_roll_off_seed(hmain, win_seed)

	# Try unticking P3, then both humans press Ready while leaving Roll off untouched.
	Facade.toggle_ai_seat(hmain, 3, false)
	await _settle(room, 6)
	Facade.start_game_pressed(hmain)
	Facade.start_game_pressed(gmain)
	await _settle(room, 8)

	# Press the strip's Roll off button.
	if Facade.deploy_panel_visible(hmain):
		Facade.deploy_panel_btn1(hmain).pressed.emit()
		await _settle(room, 8)

	var in_battle := int(hmain.opr_army_manager.game_phase) == OPRArmyManager.GamePhase.PLAYING
	var shows_side := str(Facade.deploy_fsm(hmain).get("phase", "")) == "side"
	assert_bool(in_battle and shows_side).override_failure_message(
		"Deployment roll-off must never offer deployment zones during battle").is_false()
	assert_int(int(hmain.opr_army_manager.game_phase)).override_failure_message(
		"Untick + Ready while guided roll-off is open must keep the table in DEPLOYMENT").is_equal(
			OPRArmyManager.GamePhase.DEPLOYMENT)
