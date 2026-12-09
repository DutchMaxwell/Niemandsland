extends GdUnitTestSuite
## One-core D2 (DOOR): the rulebook objective layout ("PLACING OBJECTIVES": D3+2 markers, the roll-off for the first
## placer, then alternate markers outside both deployment zones, over 9" apart, never on impassable terrain) comes from
## the rules core, `NmlCore.objectives_generate`. Parity: the door's stamp equals the table's `ObjectiveLayout.generate`
## stamp field for field on every polygon style of the catalog, fixed and rolled counts and a board with containers.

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


func _polygon_style(id: String) -> bool:
	var zones: Dictionary = DeploymentCatalog.get_style(id).get("zones", {})
	for pk in zones:
		for poly in zones[pk]:
			if not (poly is Array):
				return false   # a disc zone: the table's layout cannot read it (the core can)
	return true


func test_the_door_draws_the_table_layout_on_every_style() -> void:
	var core := _core()
	var compared := 0
	for id in DeploymentCatalog.style_ids():
		if not _polygon_style(str(id)):
			continue
		var style := DeploymentCatalog.get_style(str(id))
		for seed_v in [1, 7, 42, 991, 123456789]:
			for mission in [{}, {"markers": {"count": 4}}, {"markers": {"count": "d3+3"}}]:
				var table := ObjectiveLayout.generate(seed_v, mission, style, _cells(), 24)
				var door: Dictionary = _main_script().core_objectives_generate(core, seed_v, mission, style, _cells(), 24, 72.0, 48.0)
				for k in ["count_roll", "first_placer", "layout_seed", "edge_margin_in", "swept", "mode"]:
					assert_str(str(door.get(k))).override_failure_message("%s seed %d %s: %s" % [id, seed_v, mission, k]) \
						.is_equal(str(table[k]))
				assert_str(str(door.get("positions"))).override_failure_message("%s seed %d %s: positions" % [id, seed_v, mission]) \
					.is_equal(str(table["positions"]))
				assert_str(str(Array(door.get("placed_by")))).is_equal(str(table["placed_by"]))
				compared += 1
	assert_int(compared).override_failure_message("no style compared: the parity scan is blind").is_greater(10)


## The game's caller asks the door; the table's own layout is not drawn for a defender's markers any more.
## RED: put `ObjectiveLayout.generate(` back into `_solo_defender_places_markers`.
func test_the_defender_markers_come_from_the_core() -> void:
	var src := FileAccess.get_file_as_string("res://scripts/main.gd")
	var at := src.find("func _solo_defender_places_markers(")
	assert_int(at).override_failure_message("caller not found: the scan is blind").is_greater(-1)
	var end := src.find("\nfunc ", at + 1)
	var body := src.substr(at, end - at)
	assert_bool(body.contains("core_objectives_generate(")).override_failure_message("the markers do not ask the core").is_true()
	assert_bool(body.contains("ObjectiveLayout.generate(")).override_failure_message("the table draws the markers itself").is_false()


func _main_script() -> GDScript:
	return load("res://scripts/main.gd")
