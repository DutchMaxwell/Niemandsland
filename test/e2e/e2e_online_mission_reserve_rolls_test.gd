extends GdUnitTestSuite
## DEFECT online-mission-reserve-rolls (lead RULING Q4 choice (ii): a roles mission is a game rule, two humans may play it
## online). GF Advanced Rulebook v3.6.0 p.26, The Rescue: from round 2 on, at each round's start the players roll one
## die per reserve unit; on a 4+ it may be placed within 12" of any table edge, over 12" from enemy units and the
## objective marker. Last Stand: at a round's start, if the attacker has no unit on the table, every remaining
## reserve is destroyed.
##
## Solo and hot-seat roll the mission reserves at the round start (`_solo_mission_reserve_rolls`: core doors
## mission_reserve_round + mission_arrivals). The online host's round-start driver `_online_ambush_arrivals` never did,
## so online a mission reserve never had a winning roll and never landed, and the Last Stand loss never fired.
##
## Nor did the online AUTOMATIC round start ask anybody: the last activation's fact ends the round on the host through
## hotseat_record_activation -> _hotseat_end_round -> _hotseat_start_round, whose Ambush beat only had the local
## hot-seat driver, which returns online; ordinary Ambush reserves were never asked there either.
##
## The suite drives the REAL main.tscn doors on the host with the transport swapped out (the REAL NetworkManager, so
## the real allow-list gate applies) and reaches round 2 through the production round end (both sides' activation facts),
## then replays the host's frames into the REAL receiver for the guest's copy of the units and runs the guest's own
## hand-over prompt there: the guest never rolls, it places what the host's dice let in.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const GUEST_PEER := 42
const TRAY := Vector3(5.0, 0.0, 0.0)


class WireNet extends "res://scripts/network_manager.gd":
	var wire: Array = []
	func is_multiplayer_active() -> bool:
		return true
	func get_my_player_slot() -> int:
		return 1
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "to": target_peer})
		return true


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: WireNet


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager   # the guest's receiver
	_net = auto_free(WireNet.new())
	_net.is_host = true
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	_main.network_manager = _net
	# The agreed online Automatic room (no AI seat), round 2 starting.
	_main.solo_ai_slots = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.set("_hotseat_turn", null)
	_main.set("_ambush_turn_timeout_s", 0.3)
	SoloHarness.controller(_main)
	SoloHarness.instant(_main)
	_main.solo_controller.network_manager = _net   # the controller's own seam


func after_test() -> void:
	if _main != null:
		_main.network_manager = _real_net
	SoloController.mission_reset("end", {})
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


# --- fixtures ----------------------------------------------------------------------------------

func _unit(pid: int, unit_name: String, at: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at])
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _mission_reserve(pid: int, unit_name: String) -> GameUnit:
	var u := _unit(pid, unit_name, TRAY)
	u.unit_properties["ambush_reserve"] = true
	u.unit_properties["mission_reserve"] = true
	return u


## Round 1 ends the production way: each side's unit on the table activates and the host records the fact; the
## last one ends the round and runs the round-2 start.
func _automatic_round_end(units: Array) -> void:
	for u in units:
		var gu := u as GameUnit
		gu.activate(1)
		await _main.hotseat_record_activation(int(gu.unit_properties["player_id"]))
	assert_int(_main.opr_army_manager.current_round).override_failure_message("fixture: round 1 ended").is_equal(2)


func _mission(mission_id: String, attacker: int) -> void:
	SoloController.mission_roles = {"attacker": attacker, "defender": 3 - attacker}
	Reserve.set_mission(_main, mission_id)


## A tray seed whose first die wins (4+) and whose second loses: of two held reserves exactly one arrives.
func _seed_one_win_one_loss() -> void:
	for s in range(1, 500):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if rng.randi_range(1, 6) >= 4 and rng.randi_range(1, 6) < 4:
			_main.seed_tray_rng(s)
			return
	fail("no seed found")


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


func _calls(method: String) -> Array:
	var out: Array = []
	for w in _net.wire:
		var p: Variant = (w as Dictionary)["p"]
		if str((w as Dictionary)["t"]) == "rpc" and p is Dictionary and str((p as Dictionary).get("m", "")) == method:
			out.append((p as Dictionary)["a"])
	return out


func _ambush_requests_for(slot: int) -> int:
	var n := 0
	for w in _net.wire:
		var d := w as Dictionary
		if str(d["t"]) == "request_ambush_turn" and int((d["p"] as Dictionary).get("slot", -1)) == slot:
			n += 1
	return n


## The host's frames, replayed into the REAL receiver (the guest's table).
func _replay(calls: Array, method: String) -> void:
	for a in calls:
		_real_net.callv(method, a)


# === The Rescue: the host rolls, the guest places the winner ======================================

func test_the_online_host_rolls_the_mission_reserves_and_asks_the_owner_of_a_winner(timeout := 120000) -> void:
	_mission("the_rescue", 1)
	var holders := [_unit(1, "HostHolder", Vector3(-0.6, 0, 0)), _unit(2, "GuestHolder", Vector3(0.3, 0, -0.4))]
	var a := _mission_reserve(2, "GuestReserveA")
	var b := _mission_reserve(2, "GuestReserveB")
	_seed_one_win_one_loss()
	await _automatic_round_end(holders)
	var text := _log_text()
	assert_int(text.count("Reserve roll:")) \
		.override_failure_message("online the host rolls one die per held mission reserve (2):\n%s" % text).is_equal(2)
	var winners: Array = [a, b].filter(func(u: GameUnit) -> bool: return int(u.unit_properties.get("mission_arrival_round", 0)) == 2)
	assert_int(winners.size()).override_failure_message("one 4+ and one miss on the seeded tray:\n%s" % text).is_equal(1)
	assert_int(_ambush_requests_for(2)) \
		.override_failure_message("the host asks the guest to place its winner (wire: %s)" % str(_net.wire)).is_equal(1)
	assert_int(_ambush_requests_for(1)).override_failure_message("the host side holds no reserve").is_equal(0)
	assert_str(text).override_failure_message("a question is promised that the die may refuse:\n" + text).contains(
		"%s does not arrive: P2's answer did not come in time. It stays in reserve and rolls again next round.\n" % winners[0].get_name())
	var stamps := {}
	for c in _calls("sync_unit_property"):
		if str((c as Array)[1]) == "mission_arrival_round":
			stamps[str((c as Array)[0])] = (c as Array)[2]
	assert_dict(stamps).override_failure_message("each rolled stamp rides the wire (wire: %s)" % str(_net.wire)) \
		.is_equal({a.unit_id: int(a.unit_properties.get("mission_arrival_round", -1)),
			b.unit_id: int(b.unit_properties.get("mission_arrival_round", -1))})


func test_the_guest_places_exactly_the_reserve_the_hosts_die_let_in(timeout := 120000) -> void:
	_mission("the_rescue", 1)
	var holders := [_unit(1, "HostHolder", Vector3(-0.6, 0, 0)), _unit(2, "GuestHolder", Vector3(0.3, 0, -0.4))]
	var a := _mission_reserve(2, "GuestReserveA")
	var b := _mission_reserve(2, "GuestReserveB")
	_seed_one_win_one_loss()
	await _automatic_round_end(holders)
	var winner: GameUnit = a if int(a.unit_properties.get("mission_arrival_round", 0)) == 2 else b
	var loser: GameUnit = b if winner == a else a
	# The guest's copy of the units has no roll of its own: only the host's frames tell it who arrives.
	var frames := _calls("sync_unit_property")
	for u in [a, b]:
		(u as GameUnit).unit_properties.erase("mission_arrival_round")
	_replay(frames, "sync_unit_property")
	_net.wire.clear()
	_net.is_host = false   # from here on this table plays the guest
	Reserve.online_owner_turn(_main, 2, 2)
	await _runner.simulate_frames(4)
	var prompt := Reserve.prompt_text(_main)
	assert_str(prompt).override_failure_message("the guest's prompt offers the winner:\n%s\n%s" % [prompt, _log_text()]) \
		.contains(winner.get_name())
	assert_str(prompt).override_failure_message("the guest's prompt never offers the miss").not_contains(loser.get_name())
	E2EBoot.place_unit_at(winner, Vector3(0.75, 0, 0))   # within 12" of the right edge, far from the host's unit
	Reserve.unit_placed(_main)
	await _runner.simulate_frames(6)
	assert_bool(SoloController.unit_in_reserve(loser)).override_failure_message("the miss stays off the table").is_true()
	var named: Array = _net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "ambush_turn_done").map(
		func(f: Dictionary) -> Array: return f["p"]["units"])
	assert_array(named).override_failure_message("the answer names the winner to the host (wire: %s)" % str(_net.wire)).is_equal([[winner.unit_id]])
	assert_array(_calls("sync_unit_visible")).override_failure_message("the guest writes the arrival itself").is_empty()
	await E2EBoot.settle(get_tree())


# === Last Stand: the attacker with nothing on the table loses its reserves on both tables ==========

func test_a_last_stand_attacker_with_nothing_on_the_table_loses_its_reserve_on_both_tables(timeout := 120000) -> void:
	_mission("last_stand", 2)
	var holder := _unit(1, "DefenderHolder", Vector3(-0.6, 0, 0))
	var held := _mission_reserve(2, "AttackerReserve")
	var profile := OPRApiClient.OPRUnit.new()   # a real profile: a wrongly due Last Stand return could copy it
	profile.name = "AttackerReserve"
	profile.size = 1
	profile.quality = 4
	profile.defense = 4
	profile.base_size_round = 25
	profile.game_system = "gf"
	held.source_type = "opr"
	held.source_data = profile
	await _automatic_round_end([holder])
	assert_bool(held.is_destroyed()) \
		.override_failure_message("online the host's round start loses the reserve (p.26):\n%s" % _log_text()).is_true()
	var wounds := _calls("sync_model_wounds").filter(func(c: Array) -> bool: return str(c[0]) == held.unit_id)
	var visible := _calls("sync_unit_visible").filter(func(c: Array) -> bool: return str(c[0]) == held.unit_id)
	assert_int(wounds.size()).override_failure_message("its dead model rides the wire (wire: %s)" % str(_net.wire)).is_equal(1)
	assert_int(visible.size()).override_failure_message("its reserve flag rides the wire").is_equal(1)
	# The guest's copy: still held and alive until the host's frames arrive.
	held.unit_properties["ambush_reserve"] = true
	held.unit_properties["mission_reserve"] = true
	for m in held.models:
		(m as ModelInstance).is_alive = true
	var units_before: int = _main.opr_army_manager.get_all_game_units().size()
	_replay(visible, "sync_unit_visible")
	_replay(wounds, "sync_model_wounds")
	await _runner.simulate_frames(2)
	assert_bool(held.is_destroyed()).override_failure_message("the guest's copy is lost too").is_true()
	assert_bool(SoloController.unit_in_reserve(held)).override_failure_message("and no longer held").is_false()
	assert_int(_main.opr_army_manager.get_all_game_units().size()) \
		.override_failure_message("a lost reserve never comes back as a Last Stand copy:\n%s" % _log_text()).is_equal(units_before)


# === One Ambush path per round start ===============================================================

## Each round start runs the online handshake exactly once, whichever way the round ended: the automatic end (the last
## activation's fact) and the host's Next Round each roll every held mission reserve once and ask its owner once. An
## ordinary Ambush reserve waits in the same hand-over.
func test_each_round_start_runs_one_ambush_path_once(timeout := 120000) -> void:
	_mission("the_rescue", 1)
	var holders := [_unit(1, "HostHolder", Vector3(-0.6, 0, 0)), _unit(2, "GuestHolder", Vector3(0.3, 0, -0.4))]
	var mission := _mission_reserve(2, "GuestReserve")
	var ambush := _unit(2, "GuestAmbusher", TRAY)
	ambush.unit_properties["ambush_reserve"] = true
	ambush.unit_properties["special_rules"] = ["Ambush"]
	await _automatic_round_end(holders)
	var text := _log_text()
	assert_int(text.count("Reserve roll:")).override_failure_message("automatic end: one die for the one mission reserve:\n%s" % text).is_equal(1)
	assert_int(_ambush_requests_for(2)).override_failure_message("automatic end: the owner asked once (wire: %s)" % str(_net.wire)).is_equal(1)
	assert_int(text.count("Waiting for P2 — Ambush (round 2)")).is_equal(1)
	mission.unit_properties["mission_arrival_round"] = 0
	_net.wire.clear()
	_main.battle_log.clear()
	await Reserve.next_round(_main)   # the host's Next Round, round 2 -> 3
	text = _log_text()
	assert_int(_main.opr_army_manager.current_round).is_equal(3)
	assert_int(text.count("Reserve roll:")).override_failure_message("Next Round: one die again:\n%s" % text).is_equal(1)
	assert_int(_ambush_requests_for(2)).override_failure_message("Next Round: the owner asked once (wire: %s)" % str(_net.wire)).is_equal(1)


func test_round_zero_cannot_open_an_online_turn_even_with_ready_reserves() -> void:
	# The room already sees round two. A stale round-zero request must stop before the owner lookup.
	_main.opr_army_manager.current_round = 2
	_mission("the_rescue", 1)
	var held := _mission_reserve(2, "Held")
	var guest := _unit(2, "Guest", TRAY)
	guest.unit_properties["ambush_reserve"] = true
	await Reserve.online_ambush_arrivals(_main, 0, 2)
	assert_str(_log_text()).not_contains("Reserve roll:")
	assert_bool(held.unit_properties.has("mission_arrival_round")).is_false()
	assert_int(_ambush_requests_for(2)).is_equal(0)
	assert_bool(SoloController.unit_in_reserve(guest)).is_true()


func test_guest_timeout_keeps_the_guest_out_while_the_host_continues() -> void:
	_main.opr_army_manager.current_round = 2
	var first := _unit(1, "HostFirst", TRAY)
	var second := _unit(1, "HostSecond", TRAY)
	var guest := _unit(2, "Guest", TRAY)
	for unit in [first, second, guest]:
		unit.unit_properties["ambush_reserve"] = true
	Reserve.online_ambush_arrivals(_main, 2, 2)
	var deadline := Time.get_ticks_msec() + 5000
	while not Reserve.prompt_open(_main) and Time.get_ticks_msec() < deadline:
		await _runner.simulate_frames(2)
	assert_int(_ambush_requests_for(2)).is_equal(1)
	for frame in _net.wire:
		if frame["t"] == "request_ambush_turn":
			assert_int(frame["to"]).is_equal(GUEST_PEER)
			assert_int(frame["p"]["round"]).is_equal(2)
	assert_str(_log_text()).contains("P2 Ambush (round 2): no answer")
	assert_str(Reserve.prompt_text(_main)).contains(first.get_name()).contains(second.get_name())
	E2EBoot.place_unit_at(first, Vector3.ZERO)
	Reserve.unit_placed(_main)
	await _runner.simulate_frames(6)
	assert_bool(SoloController.unit_in_reserve(first)).is_false()
	assert_bool(SoloController.unit_in_reserve(second)).is_true()
	assert_bool(SoloController.unit_in_reserve(guest)).is_true()
	assert_bool(Reserve.prompt_open(_main)).is_true()
	assert_str(Reserve.prompt_text(_main)).contains(second.get_name()).not_contains(first.get_name())
	Reserve.keep_waiting(_main)
	await _runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(_main)).is_false()
	assert_int(_ambush_requests_for(1)).is_equal(0)
	assert_int(_ambush_requests_for(2)).is_equal(1)
