extends GdUnitTestSuite
## The deployment roll-off is a visible step the player triggers (maintainer 03.12.). Each player rolls their own
## single die in turn:
##   - solo: Start Deployment waits on a "Roll off" button; pressing it shows the human die, then the AI die follows
##     after a short beat (same seeded dice and winner);
##   - online / hot-seat: each side presses for its own die, the host draws every number from the core, every table
##     shows the same dice and the winner deploys first.
## Real: scenes/main.tscn, the real handlers, the real dice tray and the real NetworkManager with its transport swapped.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const RollLog := preload("res://test/support/roll_log_facade.gd")
const TRAY_P2 := Vector3(5.0, 0.0, 0.0)


## A plain-Node FakeNet: active, host, and no `get_my_player_slot` (a CI e2e fixture shape).
class NoSlotNet extends "res://test/support/presence_stub_net.gd":
	var is_host: bool = true
	func is_multiplayer_active() -> bool:
		return true
	func is_local_ready() -> bool:
		return false
	func ready_count() -> int:
		return 0
	func seated_slots() -> Array:
		return []


class WireNet extends "res://scripts/network_manager.gd":
	var active: bool = true
	var wire: Array = []
	var me: int = 1
	func is_multiplayer_active() -> bool:
		return active
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		wire.append({"t": type, "p": JSON.parse_string(JSON.stringify(payload)), "to": target_peer})
		return true
	func get_my_peer_id() -> int:
		return me
	func get_my_player_slot() -> int:
		return me


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _f: RollOffFacade


func before_test() -> void:
	CoreActivation.offer_override = 1   # the offered solo flow, as e2e_deploy_needs_a_tick_test
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.instant(_main)
	_f = RollOffFacade.new(_main)


func after_test() -> void:
	CoreActivation.offer_override = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_f = null


func _reg(pid: int, unit_name: String, at: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at, at + Vector3(0.03, 0.0, 0.0)])
	var opr := OPRApiClient.OPRUnit.new()
	opr.cost = 100
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _log_since(n: int) -> String:
	var lines := ""
	for e in _main.battle_log.entries().slice(n):
		lines += str((e as Dictionary)["text"]) + "\n"
	return lines


func _winner_scores(want: Dictionary) -> Array:
	return [int(want["a"]), int(want["b"])] if int(want["winner"]) == 1 else [int(want["b"]), int(want["a"])]


func _tray_faces() -> Array:
	var r: Dictionary = _main.dice_roller_control.per_dice_result()
	return [int(r.get("die_0", 0)), int(r.get("die_1", 0))] if r.size() == 2 else []


func test_solo_start_deployment_waits_for_the_roll_off_button(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	_f.tick_ai(2)
	await _f.press_start_deployment()
	var seed_value := _find_roll_off_seed(7, false)
	assert_int(seed_value).override_failure_message("no non-tie seed below 500").is_greater(-1)
	if seed_value < 0:
		return
	var fsm := _f.solo_fsm().duplicate()
	fsm["seed"] = seed_value
	_f.set_solo_fsm(fsm)
	var want := DeploymentRollOff.from_seed(seed_value + 7)
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main, true)
	var n: int = _main.battle_log.entries().size()
	assert_str(_log_since(n)).override_failure_message("rolled before the button:\n%s" % _log_since(n)) \
		.not_contains("Deployment roll-off:")
	assert_str(_f.solo_phase()).is_equal("rolloff")
	assert_object(_f.strip_button()).is_not_null()
	if _f.strip_button() == null:
		return
	assert_str(_f.strip_button().text).is_equal("Roll off")
	_f.press_strip()
	var first := _log_since(n)
	assert_str(first).contains("Deployment roll-off: you roll a %d." % int(want["a"]))
	assert_str(first).not_contains("NACHTMAHR rolls")
	assert_array(_tray_values()).is_equal([int(want["a"])])
	await get_tree().create_timer(0.25).timeout
	await E2EBoot.settle(get_tree())
	var second := _log_since(n)
	assert_str(second).contains("Deployment roll-off: NACHTMAHR rolls a %d." % int(want["b"]))
	var score := _winner_scores(want)
	var winner_phrase := ("you win %d to %d" if int(want["winner"]) == 1 else "NACHTMAHR wins %d to %d") % score
	assert_str(second).contains(winner_phrase)
	assert_array(_tray_values()).is_equal([int(want["a"]), int(want["b"])])
	assert_bool(_f.solo_winner_is_ai()).is_equal(int(want["winner"]) == 2)
	assert_str(_f.solo_phase()).override_failure_message("the flow did not go on").is_not_equal("rolloff")
	await _f.press_start_deployment()   # pressed again mid-deployment: no second roll-off
	await E2EBoot.settle(get_tree())
	assert_int(_log_since(n).count("Deployment roll-off:")).is_equal(3)


func test_solo_ai_win_puts_the_winners_score_first(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	_f.tick_ai(2)
	await _f.press_start_deployment()
	var fsm := _f.solo_fsm().duplicate()
	fsm["seed"] = 2   # from_seed(9): you 1, NACHTMAHR 6
	_f.set_solo_fsm(fsm)
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main, true)
	var n: int = _main.battle_log.entries().size()
	_f.press_strip()
	await get_tree().create_timer(0.25).timeout
	await E2EBoot.settle(get_tree())
	var text := _log_since(n)
	assert_str(text).contains("Deployment roll-off: NACHTMAHR wins 6 to 1.")
	assert_str(text).not_contains("NACHTMAHR wins 1 to 6")


func test_online_the_host_rolls_once_and_both_tables_see_the_same_dice(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	var real_net: Node = _main.network_manager
	var host: WireNet = auto_free(WireNet.new())
	host.is_host = true
	host.me = 1
	_main.network_manager = host
	_f.refresh_phase_ui()
	var seed_value := _find_roll_off_seed(0, false)
	assert_int(seed_value).override_failure_message("no non-tie seed below 500").is_greater(-1)
	if seed_value < 0:
		_main.network_manager = real_net
		return
	assert_bool(_f.seed_roll_off(seed_value)).is_true()
	var want := DeploymentRollOff.from_seed(seed_value)
	var btn := _main.find_child("RollOffButton", true, false) as Button
	assert_object(btn).override_failure_message("no Roll off button on an online table").is_not_null()
	if btn == null:
		_main.network_manager = real_net
		return
	assert_bool(btn.visible).is_true()
	var n: int = _main.battle_log.entries().size()
	btn.pressed.emit()
	await E2EBoot.settle(get_tree())
	assert_str(_log_since(n)).contains("Deployment roll-off: Player 1 rolls a %d." % int(want["a"]))
	assert_bool(_f.online_result().is_empty()).is_true()
	btn.pressed.emit()   # the host cannot roll player 2's die
	await E2EBoot.settle(get_tree())
	_f.deliver("request_roll_off", {"side": 2}, 2)
	await E2EBoot.settle(get_tree())
	assert_str(_log_since(n)).contains("Deployment roll-off: Player 2 rolls a %d." % int(want["b"])) \
		.contains("Deployment roll-off: P%d wins %d to %d" % [int(want["winner"]), _winner_scores(want)[0], _winner_scores(want)[1]])
	var results := host.wire.filter(func(w: Dictionary) -> bool: return w["t"] == DeploymentRollOff.CMD_RESULT)
	assert_int(results.size()).override_failure_message("host sent %d results" % results.size()).is_equal(1)
	var res: Dictionary = _f.online_result()
	assert_int(int(res["p1"])).is_equal(int(want["a"]))
	assert_int(int(res["p2"])).is_equal(int(want["b"]))
	assert_int(int(res["winner"])).is_equal(int(want["winner"]))
	assert_array(_tray_faces()).is_equal([int(want["a"]), int(want["b"])])
	assert_int(_f.deploy_first_slot()).is_equal(int(want["winner"]))
	assert_bool(btn.disabled).is_true()
	assert_str(btn.text).is_equal("Roll-off: P%d won" % int(want["winner"]))
	# The guest's table: it cannot press out of turn; its own press asks the host for its die.
	var guest: WireNet = auto_free(WireNet.new())
	guest.me = 2
	guest.is_host = false
	_main.network_manager = guest
	_f.forget_roll_off()
	_f.refresh_phase_ui()
	btn.pressed.emit()
	assert_int(guest.wire.size()).override_failure_message("the guest pressed out of turn").is_equal(0)
	var die_frames := host.wire.filter(func(w: Dictionary) -> bool: return w["t"] == DeploymentRollOff.CMD_DIE)
	assert_int(die_frames.size()).is_equal(2)
	_f.deliver(die_frames[0]["t"], die_frames[0]["p"], 1)
	btn.pressed.emit()
	assert_array(guest.wire.map(func(w: Dictionary) -> Array: return [w["t"], w["to"]])) \
		.is_equal([[DeploymentRollOff.CMD_REQUEST, 1]])
	RollLog.lay(_main, [1, 1, 1])   # the guest's tray showed something else before
	_f.deliver(die_frames[1]["t"], die_frames[1]["p"], 1)
	_f.deliver(DeploymentRollOff.CMD_RESULT, results[0]["p"], 1)
	await E2EBoot.settle(get_tree())
	assert_int(int(_f.online_result().get("winner", 0))).is_equal(int(want["winner"]))
	assert_array(_tray_faces()).is_equal([int(want["a"]), int(want["b"])])
	assert_int(_f.deploy_first_slot()).is_equal(int(want["winner"]))
	assert_bool(guest.wire.any(func(w: Dictionary) -> bool: return [DeploymentRollOff.CMD_RESULT, DeploymentRollOff.CMD_DIE].has(w["t"]))) \
		.override_failure_message("a guest broadcast roll-off state").is_false()
	_main.network_manager = real_net


## A guest that joins or rejoins after the roll-off adopts it from the host's full-state push: the same dice in its
## tray, the winner deploys first, and its button names the winner instead of offering a second roll-off.
func test_a_rejoining_guest_gets_the_roll_off_from_the_state_push(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	var real_net: Node = _main.network_manager
	var host: WireNet = auto_free(WireNet.new())
	host.is_host = true
	host.me = 1
	_main.network_manager = host
	_f.refresh_phase_ui()
	var seed_value := _find_roll_off_seed(0, false)
	assert_int(seed_value).override_failure_message("no non-tie seed below 500").is_greater(-1)
	if seed_value < 0:
		_main.network_manager = real_net
		return
	assert_bool(_f.seed_roll_off(seed_value)).is_true()
	var want := DeploymentRollOff.from_seed(seed_value)
	var btn := _main.find_child("RollOffButton", true, false) as Button
	btn.pressed.emit()
	await E2EBoot.settle(get_tree())
	_f.deliver("request_roll_off", {"side": 2}, 2)
	await E2EBoot.settle(get_tree())
	var res: Dictionary = _f.online_result().duplicate()
	host.wire.clear()
	_f.sync_state_to_peer(2)
	var pushes := host.wire.filter(func(w: Dictionary) -> bool: return w["t"] == "sync_game_state")
	assert_int(pushes.size()).is_equal(1)
	var state: Dictionary = pushes[0]["p"]["state"] if not pushes.is_empty() else {}
	assert_bool(state.has("roll_off")).override_failure_message("the full-state push does not carry the roll-off").is_true()
	# The guest's table: a fresh process that only knows what the push carried.
	var guest: WireNet = auto_free(WireNet.new())
	guest.me = 2
	_main.network_manager = guest
	_f.forget_roll_off()
	RollLog.lay(_main, [1, 1, 1])
	await _f.adopt_state(state)
	await E2EBoot.settle(get_tree())
	assert_int(int(_f.online_result().get("winner", 0))).override_failure_message("the guest has no roll-off after the push") \
		.is_equal(int(want["winner"]))
	assert_array(_tray_faces()).is_equal([int(want["a"]), int(want["b"])])
	assert_int(_f.deploy_first_slot()).is_equal(int(want["winner"]))
	assert_bool(btn.disabled).override_failure_message("the guest is offered Roll off again").is_true()
	assert_str(btn.text).is_equal("Roll-off: P%d won" % int(want["winner"]))
	assert_int(int(res["winner"])).is_equal(int(want["winner"]))
	_main.network_manager = real_net


## Hot-seat (no network, no AI seat): the book's roll-off decides who deploys first here too (GF / AoF Advanced 3.6.0
## p.6: the roll-off winner first picks the long table edge). Before, the table had no roll-off and
## counted the first placer as the winner. The table rolls itself, logs the one line and the winner deploys first.
func test_hotseat_rolls_off_with_the_same_button(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	_f.refresh_phase_ui()
	var btn := _main.find_child("RollOffButton", true, false) as Button
	assert_object(btn).is_not_null()
	if btn == null:
		return
	assert_bool(btn.visible).override_failure_message("a hot-seat table offers no Roll off").is_true()
	var seed_value := _find_roll_off_seed(0, false)
	assert_int(seed_value).override_failure_message("no non-tie seed below 500").is_greater(-1)
	if seed_value < 0:
		return
	assert_bool(_f.seed_roll_off(seed_value)).is_true()
	var want := DeploymentRollOff.from_seed(seed_value)
	var n: int = _main.battle_log.entries().size()
	btn.pressed.emit()
	await E2EBoot.settle(get_tree())
	assert_str(_log_since(n)).contains("Deployment roll-off: Player 1 rolls a %d." % int(want["a"]))
	assert_bool(_f.online_result().is_empty()).is_true()
	assert_array(_tray_values()).is_equal([int(want["a"])])
	btn.pressed.emit()
	await E2EBoot.settle(get_tree())
	var res: Dictionary = _f.online_result()
	assert_int(int(res.get("p1", 0))).is_equal(int(want["a"]))
	assert_int(int(res.get("p2", 0))).is_equal(int(want["b"]))
	assert_int(int(res.get("winner", 0))).is_equal(int(want["winner"]))
	assert_str(_log_since(n)).contains("Deployment roll-off: Player 2 rolls a %d." % int(want["b"])) \
		.contains("Deployment roll-off: P%d wins %d to %d" % [int(want["winner"]), _winner_scores(want)[0], _winner_scores(want)[1]])
	assert_array(_tray_faces()).is_equal([int(want["a"]), int(want["b"])])
	assert_int(_f.deploy_first_slot()).is_equal(int(want["winner"]))
	assert_bool(btn.disabled).is_true()
	assert_str(btn.text).is_equal("Roll-off: P%d won" % int(want["winner"]))


func test_winning_the_roll_previews_both_edges_without_changing_map_settings(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	_f.tick_ai(2)
	var overlay: Node3D = _main.terrain_overlay
	var zone_type: int = overlay.current_deployment_type
	assert_bool(overlay.deployment_zones_visible).is_false()
	assert_int(overlay.deployment_zone_meshes.size()).is_equal(0)
	await _f.press_start_deployment()
	var fsm := _f.solo_fsm().duplicate()
	fsm["seed"] = 0   # Human wins 6:2
	_f.set_solo_fsm(fsm)
	_f.press_strip()
	await E2EBoot.settle(get_tree())
	assert_str(_f.strip_text()).contains("Which deployment zone")
	assert_int(overlay.current_deployment_type).is_equal(zone_type)
	assert_int(overlay.deployment_zone_meshes.size()).is_equal(2)
	for mesh in overlay.deployment_zone_meshes:
		assert_bool(mesh.is_visible_in_tree()).is_true()
	if overlay.deployment_zone_meshes.size() == 2:
		assert_float(overlay.deployment_zone_meshes[0].position.z).is_less(0.0)
		assert_float(overlay.deployment_zone_meshes[1].position.z).is_greater(0.0)
	_f.press_strip()
	await E2EBoot.settle(get_tree())
	assert_bool(overlay.deployment_zones_visible).is_false()
	assert_int(overlay.current_deployment_type).is_equal(zone_type)
	assert_int(overlay.deployment_zone_meshes.size()).is_equal(0)


func test_vip_attacker_wins_the_choice_but_the_defender_deploys_first() -> void:
	_f.tick_ai(2)
	_f.arm_mission("vip_escort")
	var n: int = _main.battle_log.entries().size()
	await _f.press_start_deployment()
	assert_str(_f.strip_text()).contains("defender deploys first")
	_f.set_solo_fsm({"phase": "rolloff", "seed": 0})   # 6 to 2
	_f.press_strip()
	assert_str(_f.strip_button().text).is_equal("Attack")
	_f.press_strip()
	assert_str(_f.strip_button().text).is_equal("Keep my zone")
	assert_str(_f.strip_text()).contains("6:2").contains("defender deploys first").not_contains("YOU win and deploy first")
	assert_str(_log_since(n)).contains("defender deploys first").not_contains("picks a table edge and deploys first")
	SoloController.mission_reset("end", {})
	DeploymentCatalog.reset_cache()


# === Per-die roll-off: each player rolls their own single die, in turn ==========================

func _tray_values() -> Array:
	var r: Dictionary = _main.dice_roller_control.per_dice_result()
	var out: Array = []
	for i in range(r.size()):
		out.append(int(r.get("die_%d" % i, 0)))
	return out


func _find_roll_off_seed(offset: int, want_tie: bool) -> int:
	for s in range(0, 500):
		var r := DeploymentRollOff.from_seed(s + offset)
		if ((r["ties"] as Array).size() > 0) == want_tie:
			return s
	return -1


func _pairs_of(r: Dictionary) -> Array:
	var pairs: Array = (r["ties"] as Array).duplicate(true)
	pairs.append([int(r["a"]), int(r["b"])])
	return pairs


func _core_winner(a: int, b: int) -> int:
	var core: Object = ClassDB.instantiate("NmlCore")
	return int(core.call("roll_off_winner", a, b))


func test_solo_reveals_the_humans_die_then_the_ai_die_follows_after_a_beat(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	_f.tick_ai(2)
	await _f.press_start_deployment()
	var seed_value := _find_roll_off_seed(7, false)
	assert_int(seed_value).override_failure_message("no non-tie seed below 500").is_greater(-1)
	if seed_value < 0:
		return
	var fsm := _f.solo_fsm().duplicate()
	fsm["seed"] = seed_value
	_f.set_solo_fsm(fsm)
	var want := DeploymentRollOff.from_seed(seed_value + 7)
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main, true)
	var n: int = _main.battle_log.entries().size()
	_f.press_strip()
	var first := _log_since(n)
	assert_str(first).override_failure_message("the human die was not shown first:\n%s" % first) \
		.contains("you roll a %d." % int(want["a"]))
	assert_str(first).override_failure_message("the AI die landed with the human's press:\n%s" % first) \
		.not_contains("NACHTMAHR rolls")
	assert_array(_tray_values()).override_failure_message("the tray does not show the human's single die") \
		.is_equal([int(want["a"])])
	await get_tree().create_timer(0.25).timeout
	await E2EBoot.settle(get_tree())
	var second := _log_since(n)
	assert_str(second).override_failure_message("the AI die did not follow:\n%s" % second) \
		.contains("NACHTMAHR rolls a %d." % int(want["b"]))
	var score := _winner_scores(want)
	var winner_phrase := ("you win %d to %d" if int(want["winner"]) == 1 else "NACHTMAHR wins %d to %d") % score
	assert_str(second).override_failure_message("no winner line after the two dice:\n%s" % second) \
		.contains(winner_phrase)
	assert_array(_tray_values()).override_failure_message("the final tray does not show both dice") \
		.is_equal([int(want["a"]), int(want["b"])])
	assert_bool(_f.solo_winner_is_ai()).is_equal(int(want["winner"]) == 2)
	assert_str(_f.solo_phase()).is_not_equal("rolloff")


func test_solo_tie_asks_for_another_press_and_rolls_the_next_pair_in_order(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	_f.tick_ai(2)
	await _f.press_start_deployment()
	var seed_value := _find_roll_off_seed(7, true)
	assert_int(seed_value).override_failure_message("no tie seed below 500").is_greater(-1)
	if seed_value < 0:
		return
	var fsm := _f.solo_fsm().duplicate()
	fsm["seed"] = seed_value
	_f.set_solo_fsm(fsm)
	var want := DeploymentRollOff.from_seed(seed_value + 7)
	var pairs := _pairs_of(want)
	var n: int = _main.battle_log.entries().size()
	for i in pairs.size():
		var pair: Array = pairs[i]
		_f.press_strip()
		await E2EBoot.settle(get_tree())
		var text := _log_since(n)
		assert_str(text).override_failure_message("pair %d: human die missing\n%s" % [i, text]) \
			.contains("you roll a %d." % int(pair[0]))
		assert_str(text).override_failure_message("pair %d: AI die missing\n%s" % [i, text]) \
			.contains("NACHTMAHR rolls a %d." % int(pair[1]))
		if i < pairs.size() - 1:
			assert_str(_f.solo_phase()).override_failure_message(
				"pair %d tied: the flow went on" % i).is_equal("rolloff")
			assert_str(text).override_failure_message("a tied pair logged a winner").not_contains(" wins ")
		else:
			assert_str(_f.solo_phase()).is_not_equal("rolloff")
			assert_bool(_f.solo_winner_is_ai()).is_equal(int(want["winner"]) == 2)
			assert_array(_tray_values()).is_equal([int(pair[0]), int(pair[1])])


func test_hotseat_each_press_rolls_the_next_players_own_die(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	_f.refresh_phase_ui()
	var seed_value := _find_roll_off_seed(0, true)
	assert_int(seed_value).override_failure_message("no tie seed below 500").is_greater(-1)
	if seed_value < 0:
		return
	assert_bool(_f.seed_roll_off(seed_value)).override_failure_message("the wire cannot take a test seed").is_true()
	var want := DeploymentRollOff.from_seed(seed_value)
	var pairs := _pairs_of(want)
	var btn := _main.find_child("RollOffButton", true, false) as Button
	assert_object(btn).is_not_null()
	if btn == null:
		return
	var n: int = _main.battle_log.entries().size()
	for i in pairs.size():
		var pair: Array = pairs[i]
		btn.pressed.emit()
		await E2EBoot.settle(get_tree())
		var after_one := _log_since(n)
		assert_str(after_one).override_failure_message("pair %d: P1's die missing\n%s" % [i, after_one]) \
			.contains("Player 1 rolls a %d." % int(pair[0]))
		assert_bool(_f.online_result().is_empty()).override_failure_message(
			"pair %d: one press finished the roll-off" % i).is_true()
		assert_array(_tray_values()).override_failure_message("P1's own single die is not shown").is_equal([int(pair[0])])
		btn.pressed.emit()
		await E2EBoot.settle(get_tree())
		var after_two := _log_since(n)
		assert_str(after_two).override_failure_message("pair %d: P2's die missing\n%s" % [i, after_two]) \
			.contains("Player 2 rolls a %d." % int(pair[1]))
		assert_array(_tray_values()).override_failure_message("the pair is not both dice").is_equal(
			[int(pair[0]), int(pair[1])])
		if i < pairs.size() - 1:
			assert_bool(_f.online_result().is_empty()).override_failure_message(
				"pair %d tied: the hot-seat roll-off finished" % i).is_true()
	var res := _f.online_result()
	assert_int(int(res.get("p1", 0))).is_equal(int(want["a"]))
	assert_int(int(res.get("p2", 0))).is_equal(int(want["b"]))
	assert_int(int(res.get("winner", 0))).is_equal(int(want["winner"]))
	assert_int(_f.deploy_first_slot()).is_equal(int(want["winner"]))
	assert_int(_log_since(n).count("Player 1 rolls a")).is_equal(pairs.size())
	assert_int(_log_since(n).count("Player 2 rolls a")).is_equal(pairs.size())
	assert_str(_log_since(n)).contains("P%d wins %d to %d" % [int(want["winner"]), _winner_scores(want)[0], _winner_scores(want)[1]])
	assert_bool(btn.disabled).is_true()
	assert_str(btn.text).is_equal("Roll-off: P%d won" % int(want["winner"]))


func test_online_each_player_presses_only_their_own_die_and_both_tables_show_it(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	var real_net: Node = _main.network_manager
	var host: WireNet = auto_free(WireNet.new())
	host.is_host = true
	host.me = 1
	_main.network_manager = host
	_f.refresh_phase_ui()
	var seed_value := _find_roll_off_seed(0, false)
	assert_int(seed_value).override_failure_message("no non-tie seed below 500").is_greater(-1)
	if seed_value < 0:
		_main.network_manager = real_net
		return
	assert_bool(_f.seed_roll_off(seed_value)).override_failure_message("the wire cannot take a test seed").is_true()
	var want := DeploymentRollOff.from_seed(seed_value)
	var btn := _main.find_child("RollOffButton", true, false) as Button
	assert_object(btn).is_not_null()
	if btn == null:
		_main.network_manager = real_net
		return
	var n: int = _main.battle_log.entries().size()
	btn.pressed.emit()
	await E2EBoot.settle(get_tree())
	assert_str(_log_since(n)).override_failure_message("host P1 die missing:\n%s" % _log_since(n)) \
		.contains("Player 1 rolls a %d." % int(want["a"]))
	assert_bool(_f.online_result().is_empty()).override_failure_message("the host finished on P1's press").is_true()
	var host_dice := host.wire.filter(func(w: Dictionary) -> bool: return w["t"] == "roll_off_die")
	assert_int(host_dice.size()).override_failure_message("the host did not send the first die").is_equal(1)
	btn.pressed.emit()   # the host cannot roll player 2's die
	await E2EBoot.settle(get_tree())
	assert_int(_log_since(n).count("Player 2 rolls a")).override_failure_message("host rolled P2's die").is_equal(0)
	_f.deliver("request_roll_off", {"side": 2}, 2)   # player 2 presses their own die
	await E2EBoot.settle(get_tree())
	assert_str(_log_since(n)).override_failure_message("P2 die or winner line missing:\n%s" % _log_since(n)) \
		.contains("Player 2 rolls a %d." % int(want["b"])).contains(
			"P%d wins %d to %d" % [int(want["winner"]), _winner_scores(want)[0], _winner_scores(want)[1]])
	var host_res := _f.online_result()
	assert_int(int(host_res.get("p1", 0))).is_equal(int(want["a"]))
	assert_int(int(host_res.get("p2", 0))).is_equal(int(want["b"]))
	assert_int(int(host_res.get("winner", 0))).is_equal(int(want["winner"]))
	assert_array(_tray_faces()).is_equal([int(want["a"]), int(want["b"])])
	assert_int(_f.deploy_first_slot()).is_equal(int(want["winner"]))
	var frames := host.wire.duplicate(true)
	assert_int(frames.filter(func(w: Dictionary) -> bool: return w["t"] == "roll_off_result").size()).is_equal(1)
	# The guest table: it cannot press before P1's die, then its press asks the host for its own die.
	var guest: WireNet = auto_free(WireNet.new())
	guest.me = 2
	guest.is_host = false
	_main.network_manager = guest
	_f.forget_roll_off()
	_f.refresh_phase_ui()
	# Acceptance 0.3.16: the waiting button names the roll-off, so it does not read as waiting for P1's Ready.
	assert_str(btn.text).is_equal("Roll-off: waiting for Player 1")
	btn.pressed.emit()
	assert_int(guest.wire.size()).override_failure_message("the guest pressed out of turn and sent a request").is_equal(0)
	var host_die_frames := frames.filter(func(w: Dictionary) -> bool: return w["t"] == "roll_off_die")
	assert_int(host_die_frames.size()).is_equal(2)
	_f.deliver(host_die_frames[0]["t"], host_die_frames[0]["p"], 1)
	await E2EBoot.settle(get_tree())
	assert_bool(_f.online_result().is_empty()).is_true()
	assert_array(_tray_values()).override_failure_message("the guest does not show P1's die").is_equal([int(want["a"])])
	btn.pressed.emit()
	var reqs := guest.wire.filter(func(w: Dictionary) -> bool: return w["t"] == "request_roll_off")
	assert_int(reqs.size()).override_failure_message("the guest did not ask the host for P2's die").is_equal(1)
	assert_int(int(reqs[0]["to"])).is_equal(1)
	assert_int(int(reqs[0]["p"].get("side", 0))).override_failure_message("the guest asked for the wrong side").is_equal(2)
	_f.deliver(host_die_frames[1]["t"], host_die_frames[1]["p"], 1)
	var result_frame: Dictionary = frames.filter(func(w: Dictionary) -> bool: return w["t"] == "roll_off_result")[0]
	_f.deliver(result_frame["t"], result_frame["p"], 1)
	await E2EBoot.settle(get_tree())
	var guest_res := _f.online_result()
	assert_int(int(guest_res.get("winner", 0))).is_equal(int(want["winner"]))
	assert_array(_tray_faces()).is_equal([int(want["a"]), int(want["b"])])
	assert_int(_f.deploy_first_slot()).is_equal(int(want["winner"]))
	assert_bool(btn.disabled).is_true()
	assert_str(btn.text).is_equal("Roll-off: P%d won" % int(want["winner"]))
	assert_bool(guest.wire.any(func(w: Dictionary) -> bool: return w["t"] == "roll_off_result" or w["t"] == "roll_off_die")) \
		.override_failure_message("a guest broadcast roll-off state").is_false()
	_main.network_manager = real_net


## The roll-off button asks for this table's side only through methods the net seam really has: a plain-Node
## FakeNet without get_my_player_slot must not crash the phase UI.
func test_roll_off_button_survives_a_net_stub_without_a_slot_lookup(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	var real_net: Node = _main.network_manager
	var stub: NoSlotNet = auto_free(NoSlotNet.new())
	_main.network_manager = stub
	_f.refresh_phase_ui()
	var btn := _main.find_child("RollOffButton", true, false) as Button
	assert_object(btn).is_not_null()
	if btn != null:
		assert_bool(btn.visible).is_true()
		assert_bool(btn.disabled).is_false()
		assert_str(btn.text).is_equal("Roll off")
	_main.network_manager = real_net
