extends GdUnitTestSuite
## An Auto move that ends where it began must say so, and must not repeat the numbers of another unit's
## earlier move. A shortened Auto Rush leaves the controller's movement facts behind; the next unit's
## zero move used to read them (and the previous decision record) as its own, printed the earlier
## unit's distance line again and the battle log still said the second unit "rushes".

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const LIST := "res://test/fixtures/wolf_brothers_3000.json"
const INCH := 0.0254

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _import(names: Array, player: int) -> Array[GameUnit]:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LIST))
	data["units"] = (data["units"] as Array).filter(func(u: Dictionary) -> bool: return u["name"] in names)
	for u: Dictionary in data["units"]:
		u["rules"] = (u["rules"] as Array).filter(func(r: Dictionary) -> bool: return r["name"] != "Wolfborn")
	var had: Array = _t.main.opr_army_manager.game_units.values()
	await _t.import_data(data, player)
	var out: Array[GameUnit] = []
	for wanted: String in names:
		for u: GameUnit in _t.main.opr_army_manager.game_units.values():
			if u not in had and u.get_name().begins_with(wanted):
				out.append(u)
	return out


## Place `unit`'s single model with its base edge `gap_in` inches from `other`'s model on its side facing `away` (+x).
func _place_beside(unit: GameUnit, other: ModelInstance, gap_in: float) -> void:
	var radius := SoloController.model_base_radius_m(unit.models[0] as ModelInstance) \
		+ SoloController.model_base_radius_m(other)
	(unit.models[0] as ModelInstance).node.global_position = other.node.global_position + Vector3(radius + gap_in * INCH, 0.0, 0.0)


func test_a_zero_auto_move_reports_staying_put_without_the_previous_move_numbers() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var mine := await _import(["Wolf Rookies", "Wolf Master Brother"], 1)
	var theirs := await _import(["Wolf Veteran Battle Brothers", "Wolf Veteran Combat Walker"], 2)
	var rookies := mine[0]
	var lone := mine[1]
	var foe := theirs[0]
	var walker := theirs[1]
	assert_int(rookies.models.size()).is_equal(10)
	for i in 10:
		(rookies.models[i] as ModelInstance).node.global_position = Vector3((-20.0 - 1.4 * (i / 5)) * INCH, 0.0,
			(1.4 * (i % 5) - 2.8) * INCH)
	(foe.models[0] as ModelInstance).node.global_position = Vector3(25.0 * INCH, 0.0, 0.0)
	(lone.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 12.0 * INCH)
	var o: Node3D = _t.main.terrain_overlay
	for z in range(-24, 25, 3):
		o.grid_cells[o.world_to_cell(Vector3(-14.0 * INCH, 0.0, z * INCH))] = TerrainRules.TerrainType.FOREST
	assert_bool(await _t.start(rookies)).override_failure_message("\n".join(_t.lines)).is_true()
	await SoloHarness.auto_verb(_t.main, rookies, AiDecision.Action.RUSH, foe)
	await E2EBoot.settle(get_tree())
	assert_int(_t.count("Auto: moved 6.0\" of 12.0\" — difficult cap")) \
		.override_failure_message("the shortened Rush did not name its numbers:\n%s" % "\n".join(_t.lines)).is_equal(1)
	_place_beside(walker, lone.models[0] as ModelInstance, 1.0)
	var before := _t.lines.size()
	assert_bool(await _t.start(walker)).override_failure_message("\n".join(_t.lines)).is_true()
	await SoloHarness.auto_verb(_t.main, walker, AiDecision.Action.RUSH, lone)
	await E2EBoot.settle(get_tree())
	var said := "\n".join(_t.lines.slice(before))
	assert_int(_t.count("Auto: moved 6.0\" of 12.0\" — difficult cap")) \
		.override_failure_message("the zero move repeated the earlier unit's numbers:\n%s" % said).is_equal(1)
	assert_str(said).override_failure_message("the zero move did not say it stayed put:\n%s" % said).contains("stays put")
	assert_str(said).override_failure_message("the zero move still said it rushes:\n%s" % said).not_contains("rushes (→")
	assert_float(_t.main.solo_controller.last_move_budget_in) \
		.override_failure_message("the zero move kept the earlier move's budget").is_equal_approx(0.0, 0.001)


func test_a_player_advance_to_its_own_spot_says_stays_put() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var mine := await _import(["Wolf Master Brother"], 1)
	var theirs := await _import(["Wolf Veteran Battle Brothers"], 2)
	var lone := mine[0]
	(theirs[0].models[0] as ModelInstance).node.global_position = Vector3(25.0 * INCH, 0.0, 0.0)
	(lone.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.0)
	assert_bool(await _t.start(lone)).override_failure_message("\n".join(_t.lines)).is_true()
	var before := _t.lines.size()
	await _t.main._run_player_intent(lone, AiDecision.Action.ADVANCE, null,
		_t.main.solo_controller.unit_centre(lone))
	await E2EBoot.settle(get_tree())
	var said := "\n".join(_t.lines.slice(before))
	assert_str(said).override_failure_message("a player Advance on the spot did not say it stays put:\n%s" % said) \
		.contains("Auto: %s stays put" % lone.get_name())
	assert_str(said).override_failure_message("a player Advance on the spot printed a move line:\n%s" % said) \
		.not_contains("Auto: moved")
