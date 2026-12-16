extends GdUnitTestSuite
## Unit tests for the Game School chapter registry (Spielschule): the eleven curriculum chapters, the
## FRESH id space (no W-/T-track bleed), and the availability rule that drives the picker's disabled
## "scenario coming soon" rows.


func test_registry_has_eleven_lessons() -> void:
	var chapters := Spielschule.chapters()
	assert_int(chapters.size()).is_equal(11)
	# The spell lesson now sits between terrain (S-08) and objectives (S-09), printed-rulebook order.
	assert_array(Spielschule.ids()).is_equal(["S-01", "S-02", "S-03", "S-04", "S-05", "S-06", "S-07",
		"S-08", "S-SPELL", "S-09", "S-10"])


## Preserve the original teaching distance even if that puts a tray outside the frame.
func test_openings_stay_within_ten_percent_of_the_original_pullback() -> void:
	const DISTANCES := {
		"S-01": 0.46, "S-02": 1.65, "S-03": 1.65, "S-04": 1.32, "S-05": 1.27, "S-06": 0.53,
		"S-07": 1.05, "S-08": 0.93, "S-SPELL": 0.70, "S-09": 1.00, "S-10": 1.34,
	}
	for id in DISTANCES:
		var distance: float = Spielschule.OPENING_VIEWS[id].y
		assert_float(distance).override_failure_message("%s pulled back to %.2f m" % [id, distance]) \
			.is_less_equal(DISTANCES[id] * 1.10)


func test_chapter_ids_are_fresh_and_never_a_w_or_t_track_id() -> void:
	# The mission's HARD rule: fresh ids so progress can never migrate/collide with the old tutorial.
	for id in Spielschule.ids():
		assert_bool(id.begins_with("S-")) \
			.override_failure_message("chapter id '%s' must be a fresh Game School id (S-*)" % id) \
			.is_true()
		assert_bool(id.begins_with("W")).is_false()
		assert_bool(id.begins_with("T-")).is_false()


func test_every_chapter_has_a_title_and_a_one_line_goal() -> void:
	for c in Spielschule.chapters():
		assert_str(String(c.get("title", ""))).is_not_empty()
		assert_str(String(c.get("goal", ""))).is_not_empty()


func test_every_bundled_scenario_uses_volcanic_ash() -> void:
	for chapter in Spielschule.chapters():
		var path := String(chapter.scenario)
		var scenario = JSON.parse_string(FileAccess.get_file_as_string(path))
		assert_that(scenario).is_not_null()
		var biome := String(scenario.table.biome)
		assert_str(biome).override_failure_message("%s uses %s" % [path, biome]).is_equal("volcanic_ash")


func test_finale_dangerous_terrain_leaves_three_inches_around_each_objective() -> void:
	const Overlay := preload("res://scripts/terrain_overlay.gd")
	const CELL := Overlay.GRID_SIZE_INCHES
	var path := String(Spielschule.chapter("S-10").scenario)
	var table: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path)).table
	# On this unrotated map the objectives and grid share the same origin in inches.
	assert_float(table.grid_rotation).is_equal(0.0)
	var markers: Array[Vector2] = []
	for marker in table.mission_objectives:
		markers.append(Vector2(marker.x, marker.y))
	assert_array(markers).is_equal([Vector2(24, 36), Vector2(36, 36), Vector2(48, 36)])
	var dangerous := 0
	for key in table.grid_cells:
		if int(table.grid_cells[key]) != Overlay.TerrainType.DANGEROUS:
			continue
		dangerous += 1
		var cell := String(key).split_floats(",")
		var corner := Vector2(cell[0], cell[1]) * CELL
		for marker in markers:
			var nearest := marker.clamp(corner, corner + Vector2.ONE * CELL)
			assert_float(marker.distance_to(nearest)).override_failure_message(
				"Dangerous cell %s encroaches on objective %s" % [key, marker]).is_greater_equal(3.0)
	assert_int(dangerous).is_equal(12)
	var craters := 0
	for prop in table.placed_objects:
		if prop.object_type != "mine":
			continue
		craters += 1
		var centre := Vector2(prop.cell_x + prop.offset_x, prop.cell_y + prop.offset_y) * CELL
		for marker in markers:
			var clearance := marker.distance_to(centre) - Overlay.LAVA_CRATER_DIAMETER_INCHES / 2.0
			assert_float(clearance).override_failure_message(
				"Crater at %s encroaches on objective %s" % [centre, marker]).is_greater_equal(3.0)
	assert_int(craters).is_equal(30)


func test_chapter_one_is_available_because_its_scenario_ships() -> void:
	# Chapter 1 bundles a scenario, so it is playable.
	var s01 := Spielschule.chapter("S-01")
	assert_str(String(s01.get("scenario", ""))).is_equal("res://assets/tutorial/scenarios/s01_werkzeug_grundlagen.nml")
	assert_bool(FileAccess.file_exists(String(s01.get("scenario", "")))).is_true()
	assert_bool(Spielschule.is_available(s01)).is_true()


func test_chapter_two_is_available_because_its_scenario_ships() -> void:
	var s02 := Spielschule.chapter("S-02")
	assert_str(String(s02.get("scenario", ""))).is_equal("res://assets/tutorial/scenarios/s02_table_setup.nml")
	assert_bool(FileAccess.file_exists(String(s02.get("scenario", "")))).is_true()
	assert_bool(Spielschule.is_available(s02)).is_true()


func test_chapter_three_is_available_because_its_scenario_ships() -> void:
	var s03 := Spielschule.chapter("S-03")
	assert_str(String(s03.get("scenario", ""))).is_equal("res://assets/tutorial/scenarios/s03_bring_your_army.nml")
	assert_bool(FileAccess.file_exists(String(s03.get("scenario", "")))).is_true()
	assert_bool(Spielschule.is_available(s03)).is_true()


func test_chapter_four_is_available_and_titled_activate_and_move() -> void:
	var s04 := Spielschule.chapter("S-04")
	assert_str(String(s04.get("title", ""))).is_equal("Activate & move")
	assert_str(String(s04.get("scenario", ""))).is_equal("res://assets/tutorial/scenarios/s04_activate_and_move.nml")
	assert_bool(FileAccess.file_exists(String(s04.get("scenario", "")))).is_true()
	assert_bool(Spielschule.is_available(s04)).is_true()


func test_chapter_five_is_available_and_titled_shooting() -> void:
	var s05 := Spielschule.chapter("S-05")
	assert_str(String(s05.get("title", ""))).is_equal("Shooting")
	assert_str(String(s05.get("scenario", ""))).is_equal("res://assets/tutorial/scenarios/s05_shooting.nml")
	assert_bool(FileAccess.file_exists(String(s05.get("scenario", "")))).is_true()
	assert_bool(Spielschule.is_available(s05)).is_true()


func test_chapter_six_is_available_and_titled_melee() -> void:
	var s06 := Spielschule.chapter("S-06")
	assert_str(String(s06.get("title", ""))).is_equal("Melee")
	assert_str(String(s06.get("scenario", ""))).is_equal("res://assets/tutorial/scenarios/s06_melee.nml")
	assert_bool(FileAccess.file_exists(String(s06.get("scenario", "")))).is_true()
	assert_bool(Spielschule.is_available(s06)).is_true()


func test_chapters_without_a_bundled_scenario_are_not_available() -> void:
	# Every chapter whose scenario file has not been authored yet stays unavailable ("coming soon").
	for c in Spielschule.chapters():
		if FileAccess.file_exists(String(c.get("scenario", ""))):
			continue
		assert_bool(Spielschule.is_available(c)) \
			.override_failure_message("%s must be unavailable until its scenario is authored" % c.get("id", "")) \
			.is_false()


func test_chapter_lookup_returns_empty_for_unknown_id() -> void:
	assert_dict(Spielschule.chapter("nope")).is_empty()
	assert_dict(Spielschule.chapter("S-01")).is_not_empty()


## Gap review 29.11. (sheet 07): the lesson titles are in sentence case as the sheet writes them ("First steps", "Build the
## table"); only names keep their capitals (red before: "First Steps", "Build the Table", ...).
func test_lesson_titles_are_in_sentence_case() -> void:
	const NAMES := ["Niemandsland", "NACHTMAHR"]
	var title_cased: Array[String] = []
	for chapter: Dictionary in Spielschule.chapters():
		var words: PackedStringArray = str(chapter.title).split(" ")
		for i in range(1, words.size()):
			if words[i] != words[i].to_lower() and not NAMES.has(words[i]):
				title_cased.append(str(chapter.title))
				break
	assert_array(title_cased).override_failure_message("title case: %s" % [title_cased]).is_empty()


## No in-game control changes the table size or the biome (both are picked only in the table setup before the
## game), so a lesson step that waits on either can never pass and strands the player until Skip. No chapter may
## gate on them (red before: S-02 waited on table_size and biome).
func test_no_chapter_waits_on_a_table_size_or_biome_change() -> void:
	const UNREACHABLE := ["table_size", "biome"]
	var stuck: Array[String] = []
	for chapter: Dictionary in Spielschule.chapters():
		var chapter_id := str(chapter.get("id", ""))
		for step: Dictionary in SpielschuleLessons.steps_for(chapter_id):
			for entry: Dictionary in step.get("all", []):
				var key := str((entry.get("args", {}) as Dictionary).get("key", ""))
				if UNREACHABLE.has(key):
					stuck.append("%s/%s (%s)" % [chapter_id, step.get("id", ""), key])
	assert_array(stuck).override_failure_message("steps no in-game control can finish: %s" % [stuck]).is_empty()
