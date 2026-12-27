extends GdUnitTestSuite
## The layout behind step 04 of the table setup (step 65.2): one hidden layout editor instance, run from the menu
## without a table. This is also the probe of point (b) of the spec: the editor scene works under a plain node.
## Red before the step: there is no res://scripts/setup_layout.gd.

const SCRIPT := "res://scripts/setup_layout.gd"
const KEY := "niemandsland/pending_table_layout"

var _prev: Variant


func before_test() -> void:
	_prev = ProjectSettings.get_setting(KEY, null)


func after_test() -> void:
	ProjectSettings.set_setting(KEY, _prev)


func _layout() -> Node:
	assert_bool(ResourceLoader.exists(SCRIPT)).override_failure_message("no setup layout").is_true()
	if not ResourceLoader.exists(SCRIPT):
		return null
	var layout: Node = auto_free((load(SCRIPT) as GDScript).new())
	add_child(layout)
	layout.call("set_table", Vector2(6, 4), "gf")
	return layout


func test_the_empty_table_has_no_pieces_and_commits_nothing() -> void:
	var layout := _layout()
	if layout == null:
		return
	assert_str(str(layout.get("way"))).is_equal("empty")
	assert_int(int((layout.call("facts") as Dictionary).pieces)).is_equal(0)
	assert_str(layout.call("label")).is_equal("Empty table")
	layout.call("commit")
	assert_dict(ProjectSettings.get_setting(KEY, null)).is_equal({})


func test_a_generated_layout_has_pieces_and_the_editors_lines() -> void:
	var layout := _layout()
	if layout == null:
		return
	layout.call("choose", "generated")
	var facts: Dictionary = layout.call("facts")
	assert_int(int(facts.pieces)).is_greater(0)
	assert_int((facts.lines as Array).size()).is_greater_equal(2)
	assert_str(str((facts.lines as Array)[0].text)).contains("terrain pieces")
	assert_str(layout.call("label")).is_equal("Auto-generated")


func test_commit_writes_a_file_a_second_editor_loads_with_the_same_pieces() -> void:
	var layout := _layout()
	if layout == null:
		return
	layout.call("choose", "generated")
	var pieces: int = (layout.get("editor").get("placed_pieces") as Array).size()
	layout.call("commit")
	var choice: Dictionary = ProjectSettings.get_setting(KEY, {})
	assert_bool(FileAccess.file_exists(str(choice.get("path", "")))).is_true()
	var second: Node = auto_free((load("res://scenes/map_layout.tscn") as PackedScene).instantiate())
	add_child(second)
	assert_bool(second.load_layout(str(choice.path))).is_true()
	assert_int((second.get("placed_pieces") as Array).size()).is_equal(pieces)
	DirAccess.remove_absolute(str(choice.path))


func test_a_file_for_another_size_is_refused_and_changes_nothing() -> void:
	var layout := _layout()
	if layout == null or not layout.has_method("load_file"):
		fail("no load_file")
		return
	var path := "user://setup_layout_4x4.json"
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
		"res://test/fixtures/setup_layout/three_pieces_6x4.json"))
	data.table_size = {"x": 4.0, "y": 4.0}
	FileAccess.open(path, FileAccess.WRITE).store_string(JSON.stringify(data))
	assert_str(layout.call("load_file", path)).is_equal("This layout is for a 4 × 4 ft table.")
	assert_str(str(layout.get("way"))).is_equal("empty")
	assert_str(layout.call("load_file", "res://test/fixtures/setup_layout/three_pieces_6x4.json")).is_empty()
	assert_str(layout.call("label")).is_equal("Loaded layout")
	assert_int((layout.call("facts") as Dictionary).pieces).is_greater(0)
	DirAccess.remove_absolute(path)


## A layout file that is no JSON gets the refusal line, not the size line, and changes nothing.
func test_a_non_json_layout_file_is_refused_with_its_own_line() -> void:
	var layout := _layout()
	if layout == null:
		return
	var path := "user://setup_layout_not_json.json"
	FileAccess.open(path, FileAccess.WRITE).store_string("this is not a layout")
	var line := "This layout file cannot be read. Nothing was changed."
	assert_str(layout.call("load_file", path)).is_equal(line)
	assert_str(str(layout.get("way"))).is_equal("empty")
	assert_str(layout.call("label")).is_equal("Empty table")
	assert_int(int((layout.call("facts") as Dictionary).pieces)).is_equal(0)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_a_table_size_with_a_list_is_refused_without_a_script_error() -> void:
	var layout := _layout()
	if layout == null:
		return
	var path := "user://setup_layout_bad_size.json"
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
		"res://test/fixtures/setup_layout/three_pieces_6x4.json"))
	var size: Dictionary = data.table_size
	size["x"] = []
	FileAccess.open(path, FileAccess.WRITE).store_string(JSON.stringify(data))
	var line := "This layout file cannot be read. Nothing was changed."
	assert_str(layout.call("load_file", path)).is_equal(line)
	assert_str(str(layout.get("way"))).is_equal("empty")
	assert_str(layout.call("label")).is_equal("Empty table")
	assert_int(int((layout.call("facts") as Dictionary).pieces)).is_equal(0)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## A refused layout file says so and changes nothing: not the way, not the pieces, not the note.
func test_a_refused_layout_file_returns_a_line_and_changes_nothing() -> void:
	var layout := _layout()
	if layout == null:
		return
	var path := "user://setup_layout_unknown_piece.json"
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
		"res://test/fixtures/setup_layout/three_pieces_6x4.json"))
	data.placed_pieces[0].prefab_key = "piece_from_the_future"
	FileAccess.open(path, FileAccess.WRITE).store_string(JSON.stringify(data))
	var line := "This layout file cannot be read. Nothing was changed."
	assert_str(layout.call("load_file", path)).is_equal(line)
	assert_str(str(layout.get("way"))).is_equal("empty")
	assert_str(layout.call("label")).is_equal("Empty table")
	assert_int(int((layout.call("facts") as Dictionary).pieces)).is_equal(0)
	assert_str(layout.call("load_file", "res://test/fixtures/setup_layout/three_pieces_6x4.json")).is_empty()
	var pieces := int((layout.call("facts") as Dictionary).pieces)
	assert_str(layout.call("load_file", path)).is_equal(line)
	assert_str(str(layout.get("way"))).is_equal("file")
	assert_str(layout.call("label")).is_equal("Loaded layout")
	assert_int(int((layout.call("facts") as Dictionary).pieces)).is_equal(pieces)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## A new table size wipes the editor's map, so an edited layout goes back to the default way and the row says why.
## Red before: the way stayed "edited" over an empty editor and Create table laid out a bare table.
func test_a_new_size_resets_an_edited_layout_and_says_so() -> void:
	var layout := _layout()
	if layout == null:
		return
	assert_str(layout.call("load_file", "res://test/fixtures/setup_layout/three_pieces_6x4.json")).is_empty()
	layout.get("editor").layout_closed.emit()   # the editor's Close
	assert_str(layout.call("label")).is_equal("Edited layout")
	layout.call("set_table", Vector2(6, 4), "gf")   # control: the same size keeps the edited map
	assert_str(str(layout.get("way"))).is_equal("edited")
	assert_int((layout.call("facts") as Dictionary).pieces).is_greater(0)
	layout.call("set_table", Vector2(4, 4), "gf")
	assert_int((layout.call("facts") as Dictionary).pieces).is_equal(0)
	assert_str(str(layout.get("way"))).is_equal("empty")
	assert_str(str(layout.get("note"))).is_equal("The layout was made for another table size.")


func test_front_line_survives_the_commit_and_a_new_size_generates_again() -> void:
	var layout := _layout()
	if layout == null or not layout.has_method("set_deployment"):
		fail("no set_deployment")
		return
	layout.call("choose", "generated")
	layout.call("set_mirror", true)
	assert_bool(layout.get("editor").get("point_symmetry_enabled")).is_true()
	layout.call("set_deployment", 1)
	layout.call("commit")
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
		str((ProjectSettings.get_setting(KEY, {}) as Dictionary).get("path", ""))))
	assert_int(int(saved.deployment_type)).is_equal(1)
	layout.call("set_table", Vector2(4, 4), "gf")
	assert_str(str(layout.get("way"))).is_equal("generated")
	assert_int((layout.call("facts") as Dictionary).pieces).is_greater(0)


## GEN-5: the way "board" - a generated board for a 4 x 4 ft table of a system that is offered one (gff: Tiefwerk).
## Commit hands the record and Front Line to the table; off 4 x 4 or off-system the way is refused or dropped.
@warning_ignore('unused_parameter')
func test_a_generated_board_is_a_way_on_4_by_4_for_its_system(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var layout := _layout()
	if layout == null:
		return
	assert_bool(layout.call("choose", "board")).override_failure_message("6 x 4 gf took a board").is_false()
	layout.call("set_table", Vector2(4, 4), "gf")
	assert_bool(layout.call("choose", "board")).override_failure_message("gf has no generated board").is_false()
	layout.call("set_table", Vector2(4, 4), "gff")
	assert_bool(layout.call("choose", "board")).is_true()
	assert_str(layout.call("label")).is_equal("Generated board")
	var first: Dictionary = layout.get("board")
	assert_dict(first).override_failure_message("no board record (does the core name its boards?)").is_not_empty()
	if first.is_empty():
		return
	assert_str(str(first.get("id", ""))).is_equal("tiefwerk")
	assert_int(int(layout.get("editor").deployment_type)).is_equal(1)
	layout.call("generate")
	assert_int(int((layout.get("board") as Dictionary).get("seed", -1))).is_not_equal(int(first["seed"]))
	layout.call("commit")
	var stored: Dictionary = ProjectSettings.get_setting(KEY, {})
	assert_dict(stored.get("board", {})).is_equal(layout.get("board"))
	assert_str(str(stored.get("path", ""))).is_not_empty()
	layout.call("set_table", Vector2(6, 4), "gff")
	assert_str(str(layout.get("way"))).is_equal("empty")
	assert_dict(layout.get("board")).is_empty()


## GEN-17: a pasted share code lays that board on way "board"; a foreign system's board, another version's code and
## text that is no code are refused with their reason and change nothing. Red before: SetupLayout had no use_code.
@warning_ignore('unused_parameter')
func test_a_pasted_board_code_lays_that_board(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var layout := _layout()
	if layout == null:
		return
	assert_bool(layout.has_method("use_code")).override_failure_message("no use_code").is_true()
	if not layout.has_method("use_code"):
		return
	layout.call("set_table", Vector2(4, 4), "gff")
	var code := "tw-%d-42" % int(GeneratedBoard.resolve("tiefwerk", 42).get("version", -1))
	assert_str(layout.call("use_code", " %s " % code)).is_empty()
	assert_str(str(layout.get("way"))).is_equal("board")
	assert_str(GeneratedBoard.code(layout.get("board"))).is_equal(code.to_upper())
	assert_int(int(layout.get("editor").deployment_type)).is_equal(1)
	for refused: String in ["RT-1-42", "TW-99-42", "hello"]:
		assert_str(layout.call("use_code", refused)).override_failure_message(refused + " was taken").is_not_empty()
		assert_str(GeneratedBoard.code(layout.get("board"))).is_equal(code.to_upper())


## Startup already requires the rules core. A failed board draw still reports its own error.
func test_choosing_a_board_does_not_repeat_the_startup_check() -> void:
	var source := FileAccess.get_file_as_string(SCRIPT)
	assert_str(source).contains("func choose(")
	assert_bool(source.contains("core_loaded") or source.contains('class_exists("NmlCore")')).is_false()


## GENCLICK: a board drawn for one system does not travel to another - Tiefwerk (gff) chosen, then the system changed
## to aofs (offered the ruined town) left way "board" with the Tiefwerk record. Red before: only the size was checked.
@warning_ignore('unused_parameter')
func test_a_board_of_another_system_is_dropped(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var layout := _layout()
	if layout == null:
		return
	layout.call("set_table", Vector2(4, 4), "gff")
	assert_bool(layout.call("choose", "board")).is_true()
	layout.call("set_table", Vector2(4, 4), "aofs")
	assert_str(str(layout.get("way"))).is_equal("empty")
	assert_dict(layout.get("board")).is_empty()
	assert_str(str(layout.get("note"))).contains("Tiefwerk")


func test_setup_deployment_matches_the_editor_selector_after_objectives() -> void:
	var layout := _layout() as SetupLayout
	layout.set_deployment(1)
	layout.open_editor("objectives")
	layout.editor.mission_objectives.assign([Vector2(12, 24), Vector2(36, 24), Vector2(60, 24)])
	layout.open_editor("deployment")
	assert_bool(layout.editor.show_deployment_zones).is_true()
	assert_int(layout.editor.deployment_type_option.selected).is_equal(1)
	layout.set_deployment(2)
	assert_int(layout.editor.deployment_type_option.selected).is_equal(2)
	layout.set_deployment(0)
	assert_int(layout.editor.deployment_type_option.selected).is_equal(0)
	assert_int(layout.editor.mission_objectives.size()).is_equal(3)


## Acceptance 0.3.16: the rail's facts line and the editor's guideline line named two coverages for one layout
## (12.9 % and 30.2 %): the facts line divided by the whole square grid, rotation padding included, and counted cells
## outside the table. Both are now the editor's one figure (red before: the facts line was far below the guideline's).
func test_the_facts_coverage_is_the_guideline_lines_coverage() -> void:
	for feet: Vector2 in [Vector2(6, 4), Vector2(4, 4)]:
		var layout := _layout()
		if layout == null:
			return
		layout.call("set_table", feet, "gf")
		layout.call("choose", "generated")
		var facts: Dictionary = layout.call("facts")
		var said := ""
		for line: Dictionary in facts.lines:
			if "table coverage" in str(line.text):
				said = str(line.text).get_slice("(", 1).get_slice("%", 0)
		assert_str(said).override_failure_message("%s: no coverage guideline line in %s" % [feet, facts.lines]).is_not_empty()
		assert_str("%.1f" % float(facts.coverage_pct)).override_failure_message("%s: facts %.1f %%, guideline %s %%" % [
			feet, float(facts.coverage_pct), said]).is_equal(said)
