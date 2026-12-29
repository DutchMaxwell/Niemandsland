extends GdUnitTestSuite
## D4 door, every table: a hot-seat (or online) table has no automated round start, so its "Next Round" runs the
## Reinforcement beat itself. It asks the rules core as the solo round starts do (3.6.1 army books: "At the beginning of
## the next round ... you may place a new copy of it fully within 9" of any table edge"; RULING 08.12.b: the whole copy
## at that moment, or the return is lost). A manual hot-seat table has no solo controller; the beat builds one for the
## core's board only (no AI seat, so no NACHTMAHR turn follows). RED on main: the round advance ran the table's own beat,
## which kept the promise's date in a full strip and tried again every round.
## Real: scenes/main.tscn, main._do_next_round, NmlCore. Constructed: the carrier and a wall of own models.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.solo_ai_slots = {}   # a hot-seat table: two humans, no AI seat, Manual
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A factory-built carrier of P1 (the same profile shape as e2e_reinforcement_test.gd), origin "spawn".
func _carrier(unit_name: String, count: int) -> GameUnit:
	var src := OPRApiClient.OPRUnit.new()
	src.name = unit_name
	src.size = count
	src.quality = 4
	src.defense = 4
	src.cost = 130
	src.base_size_round = 25
	src.base_width_mm = 25
	src.base_depth_mm = 25
	src.game_system = "gf"
	src.special_rules.assign(["Tough(1)", "Reinforcement"])
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rusty Blade"
	w.attacks = 2
	src.weapons.append(w)
	var pos: Array = []
	for i in count:
		pos.append(Vector3(float(i) * 1.2 * INCH, 0.0, 0.0))
	return _main.opr_army_manager.create_runtime_unit({"opr_unit": src, "faction_folder": "ratmen_clans"}, 1, pos, "spawn")


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


func _copy_of(original: GameUnit) -> GameUnit:
	for g in _main.opr_army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu != null and gu != original and str(gu.unit_properties.get("origin", "")) == "reinforcement":
			return gu
	return null


## A full strip at the hot-seat "Next Round": no room for the whole copy, so the return is LOST - the promise cleared,
## the original spent, one rule line - and nothing comes back a round later.
func test_a_hotseat_next_round_loses_the_return_in_a_full_strip(timeout := 120000) -> void:
	assert_object(_main.solo_controller).override_failure_message("the fixture is not a manual hot-seat table").is_null()
	var u := _carrier("Clan Rats", 4)
	assert_object(u).is_not_null()
	if u == null:
		return
	u.is_shaken = true
	await _main.solo_begin_reinforcement(u)
	var due := SoloController.reinforcement_due_round(u)
	assert_int(due).override_failure_message("no promise was made").is_equal(2)
	var trect: Rect2 = ArrivalFacade.table_rect(_main)
	var margin: float = float(SoloController.reinforcement_zone_of(u)["edge_m"])
	var wall: Array = []
	var x: float = trect.position.x
	while x <= trect.end.x:
		var z: float = trect.position.y
		while z <= trect.end.y:
			var p := Vector3(x, 0.0, z)
			if ArrivalFacade.spot_in_edge_strip(p, 0.016, trect, margin):
				wall.append(p)
			z += 0.9 * INCH
		x += 0.9 * INCH
	var w := E2EBoot.make_unit(_main, 1, "OwnWall", wall)
	_main.opr_army_manager.game_units[w.unit_id] = w
	await ArrivalFacade.next_round(_main)
	assert_int(_main.opr_army_manager.current_round).is_equal(2)
	assert_object(_copy_of(u)).override_failure_message("a copy was placed in a full strip").is_null()
	assert_int(SoloController.reinforcement_due_round(u)).override_failure_message("the promise kept its date").is_equal(-1)
	assert_bool(bool(u.unit_properties.get("reinforcement_spent", false))).is_true()
	assert_str(_log_text()).contains("so the return is lost")
	assert_bool(_main.solo_ai_slots.is_empty()).override_failure_message("the beat gave the table an AI seat").is_true()
	await ArrivalFacade.next_round(_main)
	assert_object(_copy_of(u)).override_failure_message("the lost return came back a round later").is_null()


## No promise due: the round advance builds no controller (a manual table stays without one).
func test_a_hotseat_next_round_without_a_promise_builds_nothing(timeout := 120000) -> void:
	await ArrivalFacade.next_round(_main)
	assert_int(_main.opr_army_manager.current_round).is_equal(2)
	assert_object(_main.solo_controller).override_failure_message("a controller was built with nothing due").is_null()


## The AUTOMATIC hot-seat (and agreed-automatic online) round start, `_hotseat_start_round`, runs the same beat after the
## Ambush arrivals: a due promise with an open table edge brings the whole copy back. RED before the fix: that path ran
## only the recovery and the Ambush arrivals, so the promise was silently skipped (copy none, due still 2, not spent).
func test_the_automatic_hotseat_round_start_brings_the_copy_back(timeout := 120000) -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var u := _carrier("Clan Rats", 4)
	assert_object(u).is_not_null()
	if u == null:
		return
	u.is_shaken = true
	await _main.solo_begin_reinforcement(u)
	assert_int(SoloController.reinforcement_due_round(u)).override_failure_message("no promise was made").is_equal(2)
	_main.opr_army_manager.current_round = 2
	await ArrivalFacade.hotseat_start_round(_main, TwoHumanTurn.NONE)
	assert_object(_copy_of(u)).override_failure_message("the automatic round start skipped the due copy").is_not_null()
	assert_int(SoloController.reinforcement_due_round(u)).override_failure_message("the promise is still open").is_equal(-1)


## The owner took the unit off for its copy and brings it back by hand, whole or one model of it: the unit stands itself, so
## the next round brings no copy beside it. Removed again, it is promised its copy anew.
func test_a_unit_revived_by_hand_gets_no_copy(action: String, back: int, test_parameters := [["revive_dead", 4], ["revive_selected", 1]]) -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var u := _carrier("Clan Rats", 4)
	u.is_shaken = true
	await _main.solo_begin_reinforcement(u)
	assert_int(SoloController.reinforcement_due_round(u)).override_failure_message("fixture: no promise").is_equal(2)
	assert_int(u.get_alive_count()).is_zero()
	var first := u.models[0] as ModelInstance
	_main.radial_menu_controller.radial_menu.action_selected.emit(action, {"revive_unit": u, "revive_model": first, "selection_dead": [first.node]})
	await _runner.simulate_frames(3)
	assert_int(u.get_alive_count()).override_failure_message("fixture: not revived").is_equal(back)
	assert_int(SoloController.reinforcement_due_round(u)).override_failure_message("the copy is still promised").is_equal(-1)
	assert_str(_log_text()).contains("Reinforcement: Clan Rats is back on the table by hand")
	u.is_shaken = true
	await _main.solo_begin_reinforcement(u)
	assert_int(SoloController.reinforcement_due_round(u)).override_failure_message("it cannot be used again").is_equal(2)
	_main.radial_menu_controller.radial_menu.action_selected.emit(action, {"revive_unit": u, "revive_model": first, "selection_dead": [first.node]})
	await _runner.simulate_frames(3)
	_main.opr_army_manager.current_round = 2
	await ArrivalFacade.hotseat_start_round(_main, TwoHumanTurn.NONE)
	assert_object(_copy_of(u)).override_failure_message("the unit stands here twice\n" + _log_text()).is_null()


## Reinforcement has no tray drag. The owner clicks the placement ghost before either side activates.
func test_a_due_reinforcement_lands_where_the_owner_clicks() -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var u := _carrier("Clan Rats", 1)
	u.is_shaken = true
	await _main.solo_begin_reinforcement(u)
	_main.opr_army_manager.current_round = 2
	assert_int(SoloController.reinforcement_due_round(u)).is_equal(2)
	SoloHarness.turn_to(_main, 0)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_zero()
	ArrivalFacade.reinforcement_from_ghost(_main, u)
	var ghosts := _main.get_children().filter(func(child: Node) -> bool: return child is PlacementGhost)
	assert_int(ghosts.size()).is_equal(1)
	if ghosts.size() != 1:
		return
	var ghost := ghosts[0] as PlacementGhost
	var aim := Vector3(6 * INCH, 0.0, ArrivalFacade.table_rect(_main).end.y - 4 * INCH)
	var motion := InputEventMouseMotion.new()
	motion.position = _main.get_viewport().get_camera_3d().unproject_position(aim)
	ghost._unhandled_input(motion)
	assert_bool(ghost.is_valid_now()).is_true()
	var click := InputEventMouseButton.new()
	click.position = motion.position
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	ghost._unhandled_input(click)
	await _runner.simulate_frames(4)
	var copy := _copy_of(u)
	assert_object(copy).is_not_null()
	if copy != null:
		var landed: Vector3 = copy.models[0].node.global_position
		assert_float(landed.x).is_equal_approx(aim.x, 0.001)
		assert_float(landed.z).is_equal_approx(aim.z, 0.001)
		assert_int(SoloController.reinforcement_due_round(u)).is_equal(-1)
