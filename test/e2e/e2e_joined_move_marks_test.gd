extends GdUnitTestSuite
## A joined Hero and the squad share one move, on a mouse drop and on replay of the core's paths.
const LIST := "res://test/fixtures/card_list_gf_custodian_brothers_1000.json"
const INCH := 0.0254

var _t: SkirmishTable
var _host: GameUnit
var _hero: GameUnit


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var am: OPRArmyManager = _t.main.opr_army_manager
	am.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LIST))
	data["units"] = [data["units"][1], data["units"][2]]
	await _t.import_data(data, 1)
	_hero = am.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.is_attached())[0]
	_host = _hero.get_attached_to()
	var i := 0
	for m: ModelInstance in _host.get_alive_models_with_attached():
		var p := m.node.global_position
		await _t.walk(_host, -p.x / INCH, (i - 3) * 1.65 - p.z / INCH, CoreActivation.CAP_OFF, [m])
		i += 1
	am.game_phase = OPRArmyManager.GamePhase.PLAYING


func after_test() -> void:
	_t.teardown()
	_t = null


func _marks(expected: int) -> void:
	for u: GameUnit in [_host, _hero]:
		assert_int(int(u.unit_properties.get("moved_round", -1))).override_failure_message(
			"%s expected round %d, saw %s" % [u.get_name(), expected, u.unit_properties.get("moved_round")]).is_equal(expected)


func test_only_the_squad_walks_after_the_hero_barely_shifts() -> void:
	assert_bool(await _t.start(_host)).override_failure_message("\n".join(_t.lines)).is_true()
	var hero_start: Vector3 = _hero.models[0].node.global_position
	await _t.walk(_host, 0.075, 0.0, CoreActivation.CAP_ADVANCE, _hero.models)
	var shift: float = (_hero.models[0].node.global_position.x - hero_start.x) / INCH
	assert_float(absf(shift)).is_less_equal(0.1)   # The drag can snap back below the movement floor.
	_marks(-1)
	var before: Vector3 = _host.models[0].node.global_position
	await _t.walk(_host, 0.5, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float((_hero.models[0].node.global_position.x - hero_start.x) / INCH).is_equal_approx(shift, 0.001)
	assert_float((_host.models[0].node.global_position.x - before.x) / INCH).is_equal_approx(0.5, 0.01)
	_marks(1)
	await _t.end(_host)
	_marks(1)


## Replay a move receipt with one changing endpoint. All the other paths stand still.
func _glide(distance_in: float) -> void:
	var sc: SoloController = _t.main.solo_controller
	var receipt := {"model_ids": [], "trails": [], "units": {}, "heights": [], "moved": true,
		"budget_in": 6.0, "arc_in": distance_in, "climb_in": 0.0, "dangerous": 0, "sidestep_spent": false,
		"notes": {"dangerous_dice": 0, "flier_cut": 0, "charge_cut": 0, "charge_torn": 0, "container_cut": 0, "wall_kept": 0}}
	for u: GameUnit in [_host, _hero]:
		receipt.units[u.unit_id] = []
		for m: ModelInstance in u.get_alive_models():
			var start := m.node.global_position
			var finish := start + Vector3.RIGHT * (distance_in * INCH if u == _hero else 0.0)
			receipt.model_ids.append("%s:%d" % [u.unit_id, receipt.units[u.unit_id].size()])
			receipt.trails.append([start, finish])
			receipt.units[u.unit_id].append(finish)
	CoreActivation.land_move(sc, _host, receipt, 6.0, Vector3.ZERO, false, false)
	await SoloHarness.glide(_t.main, sc.last_move_paths)


func test_the_largest_horizontal_step_marks_the_whole_group() -> void:
	await _glide(0.0)
	_marks(-1)
	var before: Vector3 = _hero.models[0].node.global_position
	await _glide(0.09999996)
	assert_float((_hero.models[0].node.global_position.x - before.x) / INCH).is_equal_approx(0.1, 0.000001)
	_marks(-1)
	await _glide(0.10001)
	_marks(1)
