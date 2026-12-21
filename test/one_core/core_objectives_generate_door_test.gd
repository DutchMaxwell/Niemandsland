extends GdUnitTestSuite
## One-core D2 (DOOR): the rulebook objective layout ("PLACING OBJECTIVES": D3+2 markers, the roll-off for the first
## placer, then alternate markers outside both deployment zones, over 9" apart, never on impassable terrain) comes from
## the rules core, `NmlCore.objectives_generate`. Parity: the door's stamp equals the table's `ObjectiveLayout.generate`
## stamp (frozen before the table's layout was deleted) field for field on every polygon style of the catalog, fixed and
## rolled counts and a board with containers.

const CONTAINER := 3


func _core() -> Object:
	assert_bool(ClassDB.class_exists("NmlCore")).override_failure_message("the rules core is not loaded").is_true()
	return ClassDB.instantiate("NmlCore")


## A 24 x 16 grid (3" cells over 72 x 48) with a container block in the middle and one near each long edge.
func _cells() -> Dictionary:
	var cells := {}
	for x in range(10, 14):
		for z in range(6, 10):
			cells[Vector2i(x, z)] = CONTAINER
	cells[Vector2i(3, 1)] = CONTAINER
	cells[Vector2i(20, 14)] = CONTAINER
	cells[Vector2i(5, 8)] = 1   # a non-blocking terrain type: legal ground
	return cells


## The table's `ObjectiveLayout.generate` stamps, frozen right before its deletion (one-core D2 DROP): every polygon
## style of the catalog x 5 seeds x 3 count forms on `_cells()` (n 24, 72 x 48).
const FROZEN := "res://test/fixtures/one_core/frozen_objective_layout.json"


func test_the_door_draws_the_frozen_table_layout_on_every_style() -> void:
	var core := _core()
	var cases: Array = (JSON.parse_string(FileAccess.get_file_as_string(FROZEN)) as Dictionary)["cases"]
	var compared := 0
	for c: Dictionary in cases:
		var id := str(c["style"])
		var seed_v := int(c["seed"])
		var mission: Dictionary = c["mission"]
		var table: Dictionary = c["stamp"]
		var door: Dictionary = _main_script().core_objectives_generate(core, seed_v, mission,
			DeploymentCatalog.get_style(id), _cells(), 24, 72.0, 48.0)
		for k in ["count_roll", "first_placer", "layout_seed", "edge_margin_in", "swept", "mode"]:
			assert_str(str(door.get(k))).override_failure_message("%s seed %d %s: %s" % [id, seed_v, mission, k]) \
				.is_equal(str(table[k]).trim_suffix(".0"))
		assert_str(JSON.stringify(_ints(door.get("positions")))).override_failure_message("%s seed %d %s: positions" % [id, seed_v, mission]) \
			.is_equal(JSON.stringify(_ints(table["positions"])))
		assert_str(JSON.stringify(_ints(Array(door.get("placed_by"))))).is_equal(JSON.stringify(_ints(table["placed_by"])))
		compared += 1
	assert_int(compared).override_failure_message("no case compared: the parity scan is blind").is_equal(120)


## JSON numbers come back as floats: compare both sides as integers.
func _ints(v: Variant) -> Variant:
	if v is Array:
		var out: Array = []
		for e in v:
			out.append(_ints(e))
		return out
	return int(v)


## Both guided placements must use the shared layout, which asks the rules core.
## RED: bypass the helper in either caller or replace its core call with a table layout.
func test_the_defender_markers_come_from_the_core() -> void:
	var src := FileAccess.get_file_as_string("res://scripts/main.gd")
	for caller in ["_solo_defender_places_markers", "_solo_apply_mission_if_chosen"]:
		var body := _function_body(src, caller)
		assert_str(body).contains("_solo_place_core_layout(")
		assert_bool(body.contains("core_objectives_generate(")).override_failure_message("%s bypasses the shared layout" % caller).is_false()
	assert_str(_function_body(src, "_solo_place_core_layout")).contains("core_objectives_generate(")


func _function_body(src: String, name: String) -> String:
	var at := src.find("func %s(" % name)
	assert_int(at).override_failure_message("caller not found: %s" % name).is_greater(-1)
	var end := src.find("\nfunc ", at + 1)
	var body := src.substr(at, end - at)
	assert_bool(body.contains("ObjectiveLayout.generate(")).override_failure_message("the table draws the markers itself").is_false()
	return body


func _main_script() -> GDScript:
	return load("res://scripts/main.gd")


## One-core D2 DROP: the table's own objective layout is gone; the game and the arena tool ask the core.
## RED: restore scripts/solo/objective_layout.gd, or call `ObjectiveLayout.` from any script or tool again.
func test_no_table_objective_layout_is_left() -> void:
	assert_bool(FileAccess.file_exists("res://scripts/solo/objective_layout.gd")) \
		.override_failure_message("the table's objective layout still exists").is_false()
	var seen := 0
	for dir in ["res://scripts", "res://scripts/solo", "res://tools"]:
		for f in DirAccess.get_files_at(dir):
			if not f.ends_with(".gd"):
				continue
			seen += 1
			var src := FileAccess.get_file_as_string(dir.path_join(f))
			assert_bool(src.contains("ObjectiveLayout.")).override_failure_message("%s still calls ObjectiveLayout" % f).is_false()
	assert_int(seen).override_failure_message("no script scanned: the check is blind").is_greater(50)
	assert_bool(FileAccess.get_file_as_string("res://tools/objective_doctrine.gd").contains("core_objectives_generate(")) \
		.override_failure_message("the arena's layout does not ask the core").is_true()


func test_the_door_routes_single_placer_smash_and_grab_at_epoch_191_only() -> void:
	var core := _core()
	var mission := MissionCatalog.get_mission("smash_and_grab")
	var style := DeploymentCatalog.get_style("front_line")
	var legacy: Dictionary = _main_script().core_objectives_generate(core, 42, mission, style, _cells(), 24, 72.0, 48.0)
	var before: Dictionary = _main_script().core_objectives_generate(core, 42, mission, style, _cells(), 24, 72.0, 48.0, [2], 190, 2)
	assert_str(JSON.stringify(_ints(before["positions"]))).is_equal(JSON.stringify(_ints(legacy["positions"])))
	assert_str(JSON.stringify(_ints(Array(before["placed_by"])))).is_equal(JSON.stringify(_ints(Array(legacy["placed_by"]))))
	assert_array(Array(before["log"])).is_empty()
	var live: Dictionary = _main_script().core_objectives_generate(core, 42, mission, style, _cells(), 24, 72.0, 48.0, [2], 191, 2)
	assert_int(int(live["first_placer"])).is_equal(2)
	var placed_by: Array = Array(live["placed_by"])
	assert_int(placed_by.size()).is_between(3, 5)
	assert_int(placed_by.count(2)).is_equal(placed_by.size())
	assert_int(Array(live["log"]).size()).is_equal(placed_by.size())
