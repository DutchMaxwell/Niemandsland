extends GdUnitTestSuite
## The deployment roll-off is a visible step the player triggers (maintainer 03.12.). Before, "Start Deployment" rolled
## both dice at once and the player only read the result; online there was no roll-off at all (the side that placed
## first counted as the winner). Now:
##   - solo: Start Deployment waits on a "Roll off" button; pressing it shows both dice in the tray, logs one line and
##     goes on to the winner's side pick exactly as before (same seeded dice, same winner);
##   - online: either player presses "Roll off", the host rolls once, every table shows the same dice and the winner
##     deploys first; a second press is ignored.
## Real: scenes/main.tscn, the real handlers, the real dice tray and the real NetworkManager with its transport swapped.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const TRAY_P2 := Vector3(5.0, 0.0, 0.0)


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


func _tray_faces() -> Array:
	var r: Dictionary = _main.dice_roller_control.per_dice_result()
	return [int(r.get("die_0", 0)), int(r.get("die_1", 0))] if r.size() == 2 else []


func test_solo_start_deployment_waits_for_the_roll_off_button(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	_f.tick_ai(2)
	var n: int = _main.battle_log.entries().size()
	await _f.press_start_deployment()
	await E2EBoot.settle(get_tree())
	assert_str(_log_since(n)).override_failure_message("rolled before the button:\n%s" % _log_since(n)).not_contains("roll-off: you")
	assert_str(_f.solo_phase()).is_equal("rolloff")
	assert_object(_f.strip_button()).is_not_null()
	if _f.strip_button() == null:
		return
	assert_str(_f.strip_button().text).is_equal("Roll off")
	_f.press_strip()
	await E2EBoot.settle(get_tree())
	var m := RegEx.create_from_string("Deployment roll-off: you (\\d) — NACHTMAHR (\\d)").search(_log_since(n))
	assert_object(m).override_failure_message("no roll-off line:\n%s" % _log_since(n)).is_not_null()
	if m == null:
		return
	var you := int(m.get_string(1))
	var ai := int(m.get_string(2))
	assert_array(_tray_faces()).override_failure_message("the tray does not show the logged dice").is_equal([you, ai])
	assert_bool(_f.solo_winner_is_ai()).is_equal(ai > you)
	assert_str(_f.solo_phase()).override_failure_message("the flow did not go on").is_not_equal("rolloff")
	await _f.press_start_deployment()   # pressed again mid-deployment: no second roll-off
	await E2EBoot.settle(get_tree())
	assert_int(_log_since(n).count("Deployment roll-off:")).is_equal(1)


func test_online_the_host_rolls_once_and_both_tables_see_the_same_dice(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	var real_net: Node = _main.network_manager
	var host: WireNet = auto_free(WireNet.new())
	host.is_host = true
	_main.network_manager = host
	_f.refresh_phase_ui()
	var btn := _main.find_child("RollOffButton", true, false) as Button
	assert_object(btn).override_failure_message("no Roll off button on an online table").is_not_null()
	if btn == null:
		_main.network_manager = real_net
		return
	assert_bool(btn.visible).is_true()
	var n: int = _main.battle_log.entries().size()
	btn.pressed.emit()
	await E2EBoot.settle(get_tree())
	btn.pressed.emit()   # a second press
	await E2EBoot.settle(get_tree())
	var results := host.wire.filter(func(w: Dictionary) -> bool: return w["t"] == DeploymentRollOff.CMD_RESULT)
	assert_int(results.size()).override_failure_message("host sent %d results" % results.size()).is_equal(1)
	var res: Dictionary = _f.online_result()
	assert_int(_log_since(n).count("Deployment roll-off: P1 %d — P2 %d. P%d wins" % [res["p1"], res["p2"], res["winner"]])).is_equal(1)
	assert_array(_tray_faces()).is_equal([int(res["p1"]), int(res["p2"])])
	assert_int(_f.deploy_first_slot()).is_equal(int(res["winner"]))
	assert_bool(btn.disabled).is_true()
	# The guest's table: a fresh roll-off state; its own press only asks the host, the host's frame decides.
	var guest: WireNet = auto_free(WireNet.new())
	guest.me = 2
	_main.network_manager = guest
	_f.forget_roll_off()
	btn.pressed.emit()
	assert_array(guest.wire.map(func(w: Dictionary) -> Array: return [w["t"], w["to"]])) \
		.is_equal([[DeploymentRollOff.CMD_REQUEST, 1]])
	_main.dice_roller_control.show_faces([1, 1, 1])   # the guest's tray showed something else before
	_f.deliver(DeploymentRollOff.CMD_RESULT, results[0]["p"], 1)
	await E2EBoot.settle(get_tree())
	assert_int(int(_f.online_result().get("winner", 0))).is_equal(int(res["winner"]))
	assert_array(_tray_faces()).is_equal([int(res["p1"]), int(res["p2"])])
	assert_int(_f.deploy_first_slot()).is_equal(int(res["winner"]))
	assert_bool(guest.wire.any(func(w: Dictionary) -> bool: return w["t"] == DeploymentRollOff.CMD_RESULT)) \
		.override_failure_message("a guest broadcast a roll-off result").is_false()
	_main.network_manager = real_net


## A guest that joins or rejoins after the roll-off adopts it from the host's full-state push: the same dice in its
## tray, the winner deploys first, and its button names the winner instead of offering a second roll-off.
func test_a_rejoining_guest_gets_the_roll_off_from_the_state_push(timeout := 120000) -> void:
	_reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	var real_net: Node = _main.network_manager
	var host: WireNet = auto_free(WireNet.new())
	host.is_host = true
	_main.network_manager = host
	_f.refresh_phase_ui()
	var btn := _main.find_child("RollOffButton", true, false) as Button
	btn.pressed.emit()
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
	_main.dice_roller_control.show_faces([1, 1, 1])
	await _f.adopt_state(state)
	await E2EBoot.settle(get_tree())
	assert_int(int(_f.online_result().get("winner", 0))).override_failure_message("the guest has no roll-off after the push") \
		.is_equal(int(res["winner"]))
	assert_array(_tray_faces()).is_equal([int(res["p1"]), int(res["p2"])])
	assert_int(_f.deploy_first_slot()).is_equal(int(res["winner"]))
	assert_bool(btn.disabled).override_failure_message("the guest is offered Roll off again").is_true()
	assert_str(btn.text).is_equal("Roll-off: P%d won" % int(res["winner"]))
	_main.network_manager = real_net


## Hot-seat (no network, no AI seat): the book's roll-off decides who deploys first here too (GF / AoF Advanced 3.6.0
## p.6 "The winning player first chooses one long table edge to deploy on"). Before, the table had no roll-off and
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
	var n: int = _main.battle_log.entries().size()
	btn.pressed.emit()
	await E2EBoot.settle(get_tree())
	btn.pressed.emit()   # a second press
	await E2EBoot.settle(get_tree())
	var res: Dictionary = _f.online_result()
	assert_int(int(res.get("winner", 0))).override_failure_message("no roll-off result on the hot-seat table").is_not_equal(0)
	assert_int(_log_since(n).count("Deployment roll-off: P1 %d — P2 %d. P%d wins" % [res.get("p1", 0), res.get("p2", 0), res.get("winner", 0)])) \
		.override_failure_message("one roll-off line:\n%s" % _log_since(n)).is_equal(1)
	assert_array(_tray_faces()).is_equal([int(res.get("p1", 0)), int(res.get("p2", 0))])
	assert_int(_f.deploy_first_slot()).is_equal(int(res.get("winner", 0)))
	assert_bool(btn.disabled).is_true()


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
