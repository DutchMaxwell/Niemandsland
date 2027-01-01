extends GdUnitTestSuite
## RULES_AUTOMATION_PLAN step 2.6a "Automatic round end": on a hotseat Automatic table (two humans,
## no AI seat) the round ends by itself the moment neither side has an eligible unit left — the same
## end-of-round truth as solo: objectives are seized, mission VP is booked (with a mission picked) and
## the round advances (or the summary shows after SOLO_GAME_ROUNDS). The side that did NOT take the
## round's last activation opens the next round. The Next Round button is disabled while any unit still
## has to act. Manual tables stay free: no auto-advance, no disabled button.
##
## Real: scenes/main.tscn, the real radial _toggle_activation, the real _solo_core_round_end
## (NmlCore.round_end), the real advance_round, the real battle_log.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _scoring_before: String
var _vp_before: Array
var _markers_before: Array
var _round_save: Dictionary = {}
var _net: Node
var _real_net: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_scoring_before = SoloController.mission_scoring
	_vp_before = SoloController.mission_vp.duplicate()
	_markers_before = SoloController.mission_markers.duplicate(true)
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main._solo_game_finished = false
	SoloHarness.no_autosave(_main)   # a round's end writes into the player's own save slots


func after_test() -> void:
	if _real_net != null:
		_main.network_manager = _real_net
	_net = null
	_real_net = null
	SoloController.mission_scoring = _scoring_before
	SoloController.mission_vp = _vp_before
	SoloController.mission_markers = _markers_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _register(pid: int, unit_name: String, at: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at, at + Vector3(0.03, 0.0, 0.0)])
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _hotseat_automatic() -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC


func _activate(unit: GameUnit) -> void:
	await _main.radial_menu_controller._toggle_activation({"game_unit": unit})
	await _runner.simulate_frames(4)
	if not unit.is_activated and CoreActivation.session_open(CoreActivation.acting(unit).unit_id):
		await _main.radial_menu_controller._toggle_activation({"game_unit": unit})   # a core activation is Start then End
		await _runner.simulate_frames(4)
	await E2EBoot.settle(get_tree())


func _has_line(needle: String) -> bool:
	for e in _main.battle_log.entries():
		if str((e as Dictionary)["text"]).find(needle) != -1:
			return true
	return false


func test_the_last_activation_ends_the_round_and_the_other_side_opens(timeout := 120000) -> void:
	var p1a := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var p2 := _register(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	var p1b := _register(1, "Guards", Vector3(0.0, 0.0, -0.3))
	_hotseat_automatic()
	await _activate(p1a)          # P1 opens
	assert_int(_main.opr_army_manager.current_round).override_failure_message(
		"step 2.6a — the round advanced before both sides were spent").is_equal(1)
	await _activate(p2)           # P2 answers; P1 still has Guards -> TAIL back to P1
	await _activate(p1b)          # P1's last unit -> the round is over
	assert_int(_main.opr_army_manager.current_round).override_failure_message(
		"step 2.6a — the round did not advance when both sides were spent").is_equal(2)
	assert_bool(_has_line("Round 2 begins")).override_failure_message(
		"step 2.6a — no round-start line was logged").is_true()
	assert_bool(p1b.is_activated).override_failure_message(
		"step 2.6a — the spent activations were not reset by the new round").is_false()
	# P1 took the round's last activation -> P2 opens round 2.
	assert_int(_main._hotseat_turn.side_on_turn).override_failure_message(
		"step 2.6a — the wrong side opens the new round").is_equal(2)
	await E2EBoot.settle(get_tree())


func test_a_mission_books_its_vp_at_the_hotseat_round_end(timeout := 120000) -> void:
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var p2 := _register(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	_hotseat_automatic()
	SoloController.mission_scoring = "round_vp"
	SoloController.mission_vp = [0, 0]
	await _activate(p1)
	await _activate(p2)           # both spent -> round end books the round's VP
	assert_bool(_has_line("Mission VP after round 1")).override_failure_message(
		"step 2.6a — the mission VP was not booked at the hotseat round end").is_true()
	await E2EBoot.settle(get_tree())


## At round_advanced (the autosave's moment): is the activation-start snapshot armed, and what does save_game write?
func _record_round_save(_round: int) -> void:
	_round_save["snapshot_empty"] = _main.save_manager.activation_start.is_empty()
	var path := "user://e2e_hotseat_round_autosave_%d.nml" % Time.get_ticks_usec()
	_round_save["err"] = _main.save_manager.save_game(path)   # the autosave's own writer
	_round_save["state"] = JSON.parse_string(FileAccess.get_file_as_string(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## The round-end autosave fires inside the last activation's door: round_advanced goes out before unit_activated
## closes the core session. What it writes must be the board as it stands (round 2, the last activation kept), not the
## activation-start snapshot with a restart marker that makes Continue resume round 1 with that activation undone.
func test_the_round_end_autosave_keeps_the_last_activation(timeout := 120000) -> void:
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var p2 := _register(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	_hotseat_automatic()
	assert_bool(CoreActivation.is_lifecycle_unit(_main, p2)).override_failure_message(
		"the rules core does not run this table (build it: core/install_gdextension.sh); this case needs it").is_true()
	await _activate(p1)
	_round_save = {}
	_main.opr_army_manager.round_advanced.connect(_record_round_save)
	await _activate(p2)           # both spent -> the round ends inside P2's door
	_main.opr_army_manager.round_advanced.disconnect(_record_round_save)
	assert_int(int(_round_save.get("err", FAILED))).override_failure_message(
		"the round did not advance, or its save failed (%s)" % str(_round_save.get("err"))).is_equal(OK)
	var state: Variant = _round_save.get("state", {})
	var gs: Dictionary = state.get("game_state", {}) if state is Dictionary else {}
	assert_bool(bool(_round_save.get("snapshot_empty", false))).override_failure_message(
		"the round ended with the last activation's start snapshot still armed").is_true()
	assert_int(int(gs.get("current_round", 0))).override_failure_message(
		"the round-end autosave stores round %s, not round 2" % str(gs.get("current_round"))).is_equal(2)
	assert_bool(gs.has("core_activation_restart")).override_failure_message(
		"the round-end autosave restarts %s: Continue would undo it" % str(gs.get("core_activation_restart"))).is_false()
	await E2EBoot.settle(get_tree())


class HotseatProbe extends RefCounted:
	func hotseat_round(_rows) -> Dictionary:
		return {"counts": {1: 0, 2: 0}, "spent": false}


func _round_button() -> Button:
	_main._update_round_button()
	return _main.next_round_btn


func test_only_an_unspent_unit_on_the_table_keeps_the_button_disabled() -> void:
	var reserve := _register(1, "Reserve", Vector3(-0.4, 0.0, 0.0))
	reserve.unit_properties["ambush_reserve"] = true
	var dead := _register(1, "Lost", Vector3(-0.2, 0.0, 0.0))
	for model in dead.models:
		model.is_alive = false
	var last := _register(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	last.is_activated = true
	_hotseat_automatic()
	assert_bool(_round_button().disabled).is_false()
	var real := AiEv.core
	AiEv.core = HotseatProbe.new()
	var disabled := _round_button().disabled
	AiEv.core = real
	assert_bool(disabled).is_true()
	last.is_activated = false
	assert_bool(_round_button().disabled).is_true()


func test_the_next_round_button_is_disabled_while_a_unit_remains(timeout := 120000) -> void:
	_register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var p1b := _register(1, "Guards", Vector3(0.0, 0.0, -0.3))
	_register(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	_hotseat_automatic()
	var btn := _round_button()
	assert_bool(btn.disabled).override_failure_message(
		"step 2.6a — the Next Round button is live while units still have to act").is_true()
	assert_bool(str(btn.tooltip_text).find("the round ends when every unit has acted") != -1) \
		.override_failure_message("step 2.6a — the disabled button does not say why").is_true()
	await _activate(p1b)
	assert_bool(btn.disabled).override_failure_message(
		"step 2.6a — the button went live while a unit remained").is_true()
	await E2EBoot.settle(get_tree())


func test_manual_tables_do_not_auto_advance(timeout := 120000) -> void:
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var p2 := _register(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	await _activate(p1)
	await _activate(p2)
	assert_int(_main.opr_army_manager.current_round).override_failure_message(
		"step 2.6a — a Manual table advanced by itself").is_equal(1)
	assert_bool(p2.is_activated).override_failure_message(
		"step 2.6a — a Manual table was reset like an Automatic one").is_true()
	var btn: Button = _main.next_round_btn
	assert_bool(btn.disabled if btn != null else false).override_failure_message(
		"step 2.6a — a Manual table had its Next Round button disabled").is_false()
	await E2EBoot.settle(get_tree())


# === units that wait off the table, with what belongs to them =============================================

## P2's unit in Ambush reserve with somebody who carries no reserve flag of their own: a joined Hero, or a squad inside a transport.
func _waiting(kind: String) -> GameUnit:
	var held := _register(2, "Held", Vector3(3.0, 0.0, 0.0))
	var other := _register(2, "Riders" if kind == "passenger" else "Captain", Vector3(3.0, 0.0, 0.1))
	if kind != "passenger":
		EquipmentDistributor.attach_hero_to_unit(other, held)
	else:
		held.unit_properties["special_rules"] = ["Transport(6)"]
		assert_bool(_main.opr_army_manager.set_unit_embarked(other, held, true)).is_true()
	if kind == "hero alone aboard":   # its unit boarded, then lost its last model
		var truck := _register(2, "Truck", Vector3(3.0, 0.0, 0.2))
		truck.unit_properties.merge({"special_rules": ["Transport(6)"], "ambush_reserve": true}, true)
		assert_bool(_main.opr_army_manager.set_unit_embarked(held, truck, true)).is_true()
		for model in held.models:
			model.is_alive = false
		return truck
	held.unit_properties["ambush_reserve"] = true
	if kind == "hero alone":   # all that is left of its unit, which went back to reserve (Ambush Re-Deployment)
		held.unit_properties.merge({"ambush_redeploy_used": true, "ambush_return_round": 2})
		for model in held.models:
			model.is_alive = false
	return held


## An online Automatic room seen from the host (P1); the guest plays P2. An arrival question it does not answer ends after `wait` seconds.
func _online_host(wait := 0.3) -> void:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn 1\n" \
		+ "func disconnect_game() -> void:\n\tpass\n" \
		+ "func _validate_rpc_ready(_context: String = \"\") -> bool:\n\treturn true\n" \
		+ "func _remote_call(_method: String, _args: Array, _target_peer: int = 0) -> void:\n\tpass\n" \
		+ "func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:\n" \
		+ "\tsent.append(type)\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	_net = auto_free(src.new())
	_net.is_host = true
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = {1: 1, 42: 2}
	_real_net = _main.network_manager
	_main.network_manager = _net
	RoundHarness.hear_the_other_table(_main, _net)
	RoundHarness.set_online_wait_bound(_main, wait)


## The activation without waiting for it: the next round opens inside it and asks P2 for the unit in reserve.
## Online the guest's activation arrives as its message.
func _press(unit: GameUnit) -> void:
	if _net != null and int(unit.unit_properties["player_id"]) == 2:
		_net.sync_unit_activation(unit.unit_id, true, _main.opr_army_manager.current_round)
		await _runner.simulate_frames(10)
		return
	_main.radial_menu_controller._toggle_activation({"game_unit": unit})
	await _runner.simulate_frames(6)
	if not unit.is_activated and CoreActivation.session_open(CoreActivation.acting(unit).unit_id):
		_main.radial_menu_controller._toggle_activation({"game_unit": unit})
	await _runner.simulate_frames(10)


func _log_text() -> String:
	return "\n".join(_main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"])))


## GF Core Rules v3.6.1 p. 1, Ambush, and p. 2, Hero and Transport: what waits off the table takes its Hero and its passengers
## along. When everybody on the table has acted, the round ends.
@warning_ignore("unused_parameter")
func test_nobody_waits_for_a_unit_in_reserve(kind: String, online: bool,
		test_parameters := [["hero", false], ["hero", true], ["passenger", false], ["passenger", true],
			["hero alone", false], ["hero alone", true], ["hero alone aboard", false]]) -> void:
	var p2 := _register(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	_waiting(kind)
	p2.is_activated = true
	_hotseat_automatic()
	if online:
		_online_host()
	assert_bool(_round_button().disabled).is_true()   # Rifles still have to act
	await _press(p1)
	assert_int(_main.opr_army_manager.current_round).override_failure_message(
		"the round waits for a unit that is not on the table:\n" + _log_text()).is_equal(2)
	if online and kind != "hero alone":
		assert_array(_net.sent).contains(["request_ambush_turn"])


## With another unit left the same side goes on, instead of a turn for somebody who has nobody to play.
@warning_ignore("unused_parameter")
func test_the_turn_does_not_go_to_a_side_that_only_waits(kind: String, online: bool,
		test_parameters := [["hero", false], ["hero", true], ["passenger", false], ["passenger", true],
			["hero alone", false], ["hero alone", true]]) -> void:
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var last := _register(1, "Guards", Vector3(0.0, 0.0, -0.3))
	_register(2, "Raiders", Vector3(0.3, 0.0, 0.0)).is_activated = true
	_waiting(kind)
	_hotseat_automatic()
	if online:
		_online_host()
	await _press(p1)
	assert_int(_main.opr_army_manager.current_round).is_equal(1)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message(_log_text()).is_equal(1)
	await _press(last)
	assert_int(_main.opr_army_manager.current_round).override_failure_message(_log_text()).is_equal(2)


## P2 puts the whole unit on the table and hands over, as the prompt asks.
func _place(held: GameUnit) -> void:
	var drops: Array = []
	for m: ModelInstance in held.models + (held.get_attached_heroes()[0] as GameUnit).models:
		var from := m.node.global_position
		var to := from + Vector3(-2.6, 0.0, 0.3)
		m.node.global_position = to
		drops.append({"node": m.node, "from": from, "to": to, "inches": from.distance_to(to) / 0.0254,
			"path": PackedVector2Array([Vector2(from.x, from.z), Vector2(to.x, to.z)]), "arc_in": from.distance_to(to) / 0.0254,
			"climb_in": 0.0, "max_step_in": 0.0, "radius_m": 0.016, "drop_id": 1, "from_raw": from, "from_rot": 0.0})
	_main.object_manager.selection_dropped.emit(drops)
	await _runner.simulate_frames(2)
	Reserve.confirm_placed(_main)


## Once the unit has arrived it counts again, as one unit with its Hero: the next round waits for it and for nobody else.
@warning_ignore("unused_parameter")
func test_an_arrived_unit_counts_again(online: bool, test_parameters := [[false], [true]]) -> void:
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var held := _waiting("hero")
	_hotseat_automatic()
	if online:
		_online_host(60.0)
	await _press(p1)
	assert_int(_main.opr_army_manager.current_round).override_failure_message(_log_text()).is_equal(2)
	if _main.opr_army_manager.current_round != 2:
		return   # nobody was asked to place the unit
	if online:   # the guest places it and says so
		_net.sync_unit_visible(held.unit_id, true, false)
		_net.sync_unit_property(held.unit_id, "ambush_arrived_round", 2)
		RoundHarness.network_command(_main, "ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(_main)}, 42)
		await get_tree().create_timer(0.3).timeout   # the host looks for the answer ten times a second
	else:
		await _place(held)
	await _runner.simulate_frames(10)
	assert_bool(SoloController.unit_in_reserve(held)).override_failure_message(_log_text()).is_false()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message(_log_text()).is_equal(2)
	await _press(held)
	assert_int(_main.opr_army_manager.current_round).is_equal(2)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message(_log_text()).is_equal(1)
	await _press(p1)
	assert_int(_main.opr_army_manager.current_round).override_failure_message(_log_text()).is_equal(3)


## A Hero that is all that is left of its unit is a unit to play: the round waits for it.
@warning_ignore("unused_parameter")
func test_a_hero_whose_unit_is_gone_still_has_its_turn(online: bool, test_parameters := [[false], [true]]) -> void:
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var host := _register(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	var hero := _register(2, "Captain", Vector3(0.3, 0.0, 0.1))
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	for model in host.models:
		model.is_alive = false
	_hotseat_automatic()
	if online:
		_online_host()
	await _press(p1)
	assert_int(_main.opr_army_manager.current_round).override_failure_message(_log_text()).is_equal(1)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(2)
	await _press(hero)
	assert_int(_main.opr_army_manager.current_round).override_failure_message(_log_text()).is_equal(2)
