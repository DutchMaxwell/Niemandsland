extends GdUnitTestSuite
## Maintainer ruling 29.11. (warn and allow): in the guided solo deployment's main phase the human's unit placed outside
## its zone (front line: fully within 12 in of the own table edge, Firefight 3.6 p.6) is taken at the hand-over, and one
## warning line (synced like every rules line) plus a toast name the distance. A unit inside the zone says nothing.
## Real: the main scene, the solo seat, a 4 x 4 ft table, the guided deployment's ✓ door.

const INCH := 0.0254

var _t: SkirmishTable
var _a: GameUnit


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "S")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	_a = _t.unit("gff", 1, "Alpha", 1, 1, 0.0, 0.0)
	(_a.models[0] as ModelInstance).node.global_position = Vector3(3.0, 0, 0)   # the tray
	var e := _t.unit("gff", 2, "Raiders", 1, 1, 0.0, 18.0)
	_t.main_phase([e])


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _zone_lines() -> Array:
	return _t.lines.filter(func(l: String) -> bool: return l.begins_with("⚠ Alpha stands"))


func test_a_unit_14_in_from_its_edge_is_taken_with_a_warning(timeout := 120000) -> void:
	(_a.models[0] as ModelInstance).node.global_position = Vector3(0, 0, -10.0 * INCH)   # its centre 14 in from P1's edge
	assert_bool(await _t.deploy_done(_a)).override_failure_message("taken: %s / %s" % [_t.toast_text(), _t.lines]).is_true()
	assert_int(_t.count("⚠ Alpha stands 14.6\" from P1's table edge — units deploy fully within 12\" of it")) \
		.override_failure_message("one line names the 12 in zone: %s" % [_t.lines]).is_equal(1)
	assert_bool(_t.toast_shows("Alpha stands 14.6\"")).override_failure_message("the warning shows on screen").is_true()


func test_a_unit_inside_its_zone_says_nothing(timeout := 120000) -> void:
	(_a.models[0] as ModelInstance).node.global_position = Vector3(0, 0, -18.0 * INCH)
	assert_bool(await _t.deploy_done(_a)).override_failure_message("taken: %s" % [_t.lines]).is_true()
	assert_array(_zone_lines()).override_failure_message("no warning inside the zone").is_empty()
