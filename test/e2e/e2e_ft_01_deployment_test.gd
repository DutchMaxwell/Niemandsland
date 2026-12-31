extends GdUnitTestSuite
## Feature test FT-1: deployment on a hot-seat 48 x 48 in table, Firefight (gff) and Skirmish (aofs). FF36 p.6 l.415-427
## (AS36 the same): the players alternate placing one unit each fully within 12 in of their own table edge; play starts
## when all units are down.
## Scene: DEPLOYMENT, two 1-model units a side on the trays. P1 places A 6 in from its edge (z = -24 in) and B 14 in
## from it; Start with P2's units still on the tray; P2 places both; Start.
## #3864, maintainer ruling 29.11. (warn and allow): B 14 in out stands, and Start names it in one warning line (synced like
## every rules line) and a toast. The alternation (one unit each in turn) and the Scouts' "after all others" are warned at
## the drop that breaks them, the same way.
## Real: the main scene, the table system switch, a 4 x 4 ft table, the deployment phase, the Start button's deployment gate.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const TRAY := Vector3(3.0, 0.0, 0.0)
const SAVE := "user://ft_01_deployment_round_trip.nml"

var _t: SkirmishTable


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "H")


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _deploy(sys: String) -> Array:
	assert_bool(_t.main.set_table_system(sys, "P1")).is_true()
	await _t.table_feet(Vector2(4, 4))
	SoloHarness.instant(_t.main, false)   # an instant (unattended) table skips the deployment gate
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var out: Array = []
	for spec in [[1, "Alpha"], [1, "Bravo"], [2, "Crows"], [2, "Dogs"]]:
		var u := _t.unit(sys, int(spec[0]), str(spec[1]), 1, 1, 0.0, 0.0)
		(u.models[0] as ModelInstance).node.global_position = TRAY + Vector3(0, 0, 0.1 * out.size())
		out.append(u)
	return out


func _place(u: GameUnit, x_in: float, z_in: float) -> void:
	(u.models[0] as ModelInstance).node.global_position = Vector3(x_in * INCH, 0, z_in * INCH)


func _case(sys: String) -> void:
	var us := await _deploy(sys)
	_place(us[0], -6.0, -18.0)   # 6 in from P1's edge
	_place(us[1], 6.0, -18.0)
	await _t.press_start()
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).override_failure_message("%s: P2 still on its tray" % sys).is_true()
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.find("Start refused") != -1 and l.find("Crows") != -1)) \
		.override_failure_message("%s: the refusal names a tray unit: %s" % [sys, _t.lines]).is_true()
	_place(us[2], -6.0, 18.0)
	_place(us[3], 6.0, 18.0)
	await _t.press_start()
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).override_failure_message("%s: all down: play starts" % sys).is_false()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(1)
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.begins_with("⚠") and l.contains("table edge"))) \
		.override_failure_message("%s: no zone warning inside the zones: %s" % [sys, _t.lines]).is_false()


func test_gff_play_starts_only_when_every_unit_stands(timeout := 120000) -> void:
	await _case("gff")


func test_aofs_play_starts_only_when_every_unit_stands(timeout := 120000) -> void:
	await _case("aofs")


func test_a_unit_14_in_from_its_edge_stands_with_a_warning(timeout := 120000) -> void:
	var us := await _deploy("gff")
	_place(us[0], -6.0, -18.0)
	_place(us[1], 6.0, -10.0)   # its centre 14 in from P1's edge
	_place(us[2], -6.0, 18.0)
	_place(us[3], 6.0, 18.0)
	await _t.press_start()
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).override_failure_message("play starts: %s" % [_t.lines]).is_false()
	assert_int(_t.count("⚠ Bravo stands 14.6\" from P1's table edge — units deploy fully within 12\" of it")) \
		.override_failure_message("one line names the 12 in zone: %s" % [_t.lines]).is_equal(1)
	assert_bool(_t.toast_shows("Bravo stands 14.6\"")).override_failure_message("the warning shows on screen").is_true()


## Setting up is no move: a unit picked up again has its whole band, and in round 1 its range ring shows its whole reach.
func test_setting_up_takes_nothing_from_the_first_move(timeout := 120000) -> void:
	var us := await _deploy("gff")
	for i in 4:
		_place(us[i], -6.0 if i % 2 == 0 else 6.0, -18.0 if i < 2 else 18.0)
	for i in 2:
		await _t.walk(us[3], 4.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float((us[3].models[0] as ModelInstance).node.global_position.x / INCH).is_equal_approx(14.0, 0.05)
	await _t.press_start()
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("play starts: %s" % [_t.lines]).is_equal(1)
	assert_str(_t.ring(us[3].models[0])).contains("Advance 6\"")


## The player's drag of `u` from its tray to (x_in, z_in) - the drop door the deployment's placement takes.
func _drop(u: GameUnit, x_in: float, z_in: float) -> void:
	var m := u.models[0] as ModelInstance
	await _t.drop(m, Vector3(x_in * INCH, 0, z_in * INCH), 30.0)


func _order_lines() -> Array:
	return _t.lines.filter(func(l: String) -> bool: return l.begins_with("\u26a0") and (l.contains("alternate") or l.contains("Scout")))


func test_a_second_unit_in_a_row_stands_with_a_warning(timeout := 120000) -> void:
	var us := await _deploy("gff")
	await _drop(us[0], -6.0, -18.0)
	assert_array(_order_lines()).override_failure_message("the first unit is fine").is_empty()
	await _drop(us[1], 6.0, -18.0)   # P1 again before P2's first
	assert_int(_t.count("\u26a0 P1 places Bravo with 2 units down to P2's 0 \u2014 players alternate placing one unit each")) \
		.override_failure_message("one line names the alternation: %s" % [_t.lines]).is_equal(1)
	assert_bool(_t.toast_shows("players alternate")).override_failure_message("the warning shows on screen").is_true()
	await _drop(us[2], -6.0, 18.0)
	await _drop(us[3], 6.0, 18.0)
	await _drop(us[3], 7.0, 18.0)   # a nudge of a unit already down is no placement
	assert_int(_order_lines().size()).override_failure_message("only Bravo broke it: %s" % [_t.lines]).is_equal(1)
	assert_float((us[1].models[0] as ModelInstance).node.global_position.z / INCH).is_equal_approx(-18.0, 0.01)


func test_a_scout_placed_before_the_others_stands_with_a_warning(timeout := 120000) -> void:
	var us := await _deploy("gff")
	var sc := _t.unit("gff", 1, "Pathfinders", 1, 1, 0.0, 0.0, {}, ["Scout"])
	(sc.models[0] as ModelInstance).node.global_position = TRAY + Vector3(0, 0, 0.5)
	await _drop(sc, 0.0, -14.0)
	assert_int(_t.count("\u26a0 Pathfinders is a Scout placed while 4 other unit(s) are still on the trays")) \
		.override_failure_message("one line names the Scout order: %s" % [_t.lines]).is_equal(1)
	await _drop(us[0], -6.0, -18.0)   # the Scout is no unit of the alternation
	await _drop(us[2], -6.0, 18.0)
	assert_int(_order_lines().size()).override_failure_message("only the Scout broke it: %s" % [_t.lines]).is_equal(1)


## A player's real placement drag from tray to (x_in, z_in): the drop door records the take-back too.
func _drag_drop(u: GameUnit, x_in: float, z_in: float) -> void:
	var om = _t.main.object_manager
	var m := u.models[0] as ModelInstance
	om._deselect_all()
	om._add_to_selection(m.node)
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	var from: Vector3 = m.node.global_position
	om._start_dragging(cam.unproject_position(Vector3(from.x, 0.0, from.z)))
	om._update_drag(cam.unproject_position(Vector3(x_in * INCH, 0.0, z_in * INCH)))
	await _t.runner.simulate_frames(1)
	om._stop_dragging()
	await _t.runner.simulate_frames(3)
	await _t.main.get_tree().create_timer(0.3).timeout


func _scout_warning_count() -> int:
	return _t.count("\u26a0 Pathfinders is a Scout placed while")


func _find_unit(unit_name: String) -> GameUnit:
	for u in _t.main.opr_army_manager.get_all_game_units():
		if (u as GameUnit).get_name() == unit_name:
			return u
	return null


func _save() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			if model.node.get_parent() != _t.main.object_manager:
				model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)


## Loading a deployment save replaces the table: a Scout placed before the load is a first placement on the new table too.
func test_a_deployment_load_forgets_the_placed_scout(timeout := 120000) -> void:
	var us := await _deploy("gff")
	var sc := _t.unit("gff", 1, "Pathfinders", 1, 1, 0.0, 0.0, {}, ["Scout"])
	(sc.models[0] as ModelInstance).node.global_position = TRAY + Vector3(0, 0, 0.5)
	_save()
	await _drag_drop(sc, 0.0, -14.0)
	assert_int(_scout_warning_count()).override_failure_message("the first early placement warns: %s" % [_t.lines]).is_equal(1)
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_true()
	var before := _scout_warning_count()
	var loaded := _find_unit("Pathfinders")
	assert_object(loaded).override_failure_message("the save holds the Scout").is_not_null()
	await _drag_drop(loaded, 0.0, -14.0)
	assert_int(_scout_warning_count()).override_failure_message("the early Scout on the loaded table warns again: %s" % [_t.lines]).is_equal(before + 1)


## A second load in a row replaces the table again and forgets the placement again.
func test_a_second_deployment_load_forgets_the_placed_scout_again(timeout := 120000) -> void:
	var us := await _deploy("gff")
	var sc := _t.unit("gff", 1, "Pathfinders", 1, 1, 0.0, 0.0, {}, ["Scout"])
	(sc.models[0] as ModelInstance).node.global_position = TRAY + Vector3(0, 0, 0.5)
	_save()
	await _drag_drop(sc, 0.0, -14.0)
	for round_trip in 2:
		await SoloHarness.load_file(_t.main, SAVE)
		await E2EBoot.settle(get_tree())
		var before := _scout_warning_count()
		await _drag_drop(_find_unit("Pathfinders"), 0.0, -14.0)
		assert_int(_scout_warning_count()).override_failure_message("load %d: the early Scout warns again: %s" % [round_trip + 1, _t.lines]).is_equal(before + 1)


## Undoing an early Scout placement returns it to the tray, so placing it again is its first placement again.
func test_an_undone_scout_placement_warns_again(timeout := 120000) -> void:
	var us := await _deploy("gff")
	var sc := _t.unit("gff", 1, "Pathfinders", 1, 1, 0.0, 0.0, {}, ["Scout"])
	(sc.models[0] as ModelInstance).node.global_position = TRAY + Vector3(0, 0, 0.5)
	await _drag_drop(sc, 0.0, -14.0)
	assert_int(_scout_warning_count()).override_failure_message("the first early placement warns: %s" % [_t.lines]).is_equal(1)
	_t.main._undo()
	var before := _scout_warning_count()
	await _drag_drop(sc, 0.0, -14.0)
	assert_int(_scout_warning_count()).override_failure_message("the early Scout warns again after the undo: %s" % [_t.lines]).is_equal(before + 1)


## The side that places first won the deployment roll-off (it deploys first, Firefight 3.6 p.6); from there one unit each in
## turn, so the other side placing twice in a row while the first still has units on its tray breaks it too.
func test_the_second_side_placing_twice_in_a_row_stands_with_a_warning(timeout := 120000) -> void:
	var us := await _deploy("gff")
	await _drop(us[0], -6.0, -18.0)
	assert_int(_t.count("Deployment: P1 places first")).override_failure_message("the first placer is named: %s" % [_t.lines]).is_equal(1)
	assert_int(_t.count("Deployment: P1 places first — no roll-off was made; first placer counted as first")) \
		.override_failure_message("without a roll-off the line says the first placer stands in for it: %s" % [_t.lines]).is_equal(1)
	await _drop(us[2], -6.0, 18.0)
	assert_array(_order_lines()).override_failure_message("P2 answers in turn").is_empty()
	await _drop(us[3], 6.0, 18.0)   # P2 again before P1's second
	assert_int(_t.count("\u26a0 P2 places Dogs with 2 units down to P1's 1 \u2014 players alternate placing one unit each")) \
		.override_failure_message("one line names the alternation: %s" % [_t.lines]).is_equal(1)
	assert_int(_t.count("\u26a0 P2 places Dogs with 2 units down to P1's 1 \u2014 players alternate placing one unit each (no roll-off was made; first placer counted as first; ")) \
		.override_failure_message("the warning says no roll-off decided the order: %s" % [_t.lines]).is_equal(1)
	await _drop(us[1], 6.0, -18.0)
	assert_int(_order_lines().size()).override_failure_message("only Dogs broke it: %s" % [_t.lines]).is_equal(1)


## Taking back a push on the table leaves the unit standing there: the next push is no first placement.
func test_taking_back_a_push_is_no_first_placement(timeout := 120000) -> void:
	var us := await _deploy("gff")
	var sc := _t.unit("gff", 1, "Pathfinders", 1, 1, 0.0, 0.0, {}, ["Scout"])
	(sc.models[0] as ModelInstance).node.global_position = TRAY + Vector3(0, 0, 0.5)
	await _drag_drop(sc, 0.0, -14.0)
	assert_int(_scout_warning_count()).override_failure_message("the first early placement warns: %s" % [_t.lines]).is_equal(1)
	await _drag_drop(sc, 0.0, -11.0)
	assert_int(_scout_warning_count()).override_failure_message("a push on the table warns not again: %s" % [_t.lines]).is_equal(1)
	_t.main._undo()
	var before := _scout_warning_count()
	await _drag_drop(sc, 0.0, -12.0)
	assert_int(_scout_warning_count()).override_failure_message("the undone push is no first placement: %s" % [_t.lines]).is_equal(before)


## A Scout saved standing on the table is no first placement when it is pushed after the load.
func test_a_loaded_scout_on_the_table_is_pushed_without_a_warning(timeout := 120000) -> void:
	var us := await _deploy("gff")
	var sc := _t.unit("gff", 1, "Pathfinders", 1, 1, 0.0, 0.0, {}, ["Scout"])
	_place(sc, 0.0, -14.0)
	_save()
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_true()
	var loaded := _find_unit("Pathfinders")
	assert_object(loaded).override_failure_message("the save holds the Scout").is_not_null()
	var before := _scout_warning_count()
	await _drag_drop(loaded, 0.0, -12.0)
	assert_int(_scout_warning_count()).override_failure_message("a push of the standing Scout is no first placement: %s" % [_t.lines]).is_equal(before)


## A guest allowed to move the host's already placed Scout pushes it on the table without a first-placement warning.
func test_a_guest_pushing_the_hosts_placed_scout_does_not_warn(timeout := 120000) -> void:
	_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	var us := await _deploy("gff")
	var sc := _t.unit("gff", 1, "Pathfinders", 1, 1, 0.0, 0.0, {}, ["Scout"])
	_place(sc, 0.0, -14.0)
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.my_peer = 2
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	_t.main.object_manager._network_manager = _t.net
	_t.main.object_manager.host_free_move = true
	var before := _scout_warning_count()
	await _drag_drop(sc, 0.0, -12.0)
	assert_int(_scout_warning_count()).override_failure_message("the guest's push of the host's standing Scout warns: %s" % [_t.lines]).is_equal(before)
