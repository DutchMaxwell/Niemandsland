extends GdUnitTestSuite
## Follow-ups of the Firefight / Skirmish setup without a biome step:
## (1) the first setup page closes up where the biome step was - the table size follows the system cards with the air
##     a full-size system has between its system cards and its biome step, not the hole the biome cards left;
## (2) the layout editor opened for zones or objectives on a generated board draws that board under its grid (its levels
##     and cover cells), so objectives are not placed blind.
## Red before: a hole of several hundred px over step 02; the editor drew an empty grid (no underlay).


var _root_size: Vector2i


func before_test() -> void:
	_root_size = get_tree().root.size
	get_tree().root.size = Vector2i(1920, 1080)   # the 1080p page: spare height spreads over the left column


func after_test() -> void:
	get_tree().root.size = _root_size


func _dialog(system: String) -> TableSizeDialog:
	var dialog: TableSizeDialog = auto_free(TableSizeDialog.new())
	dialog.set("layout_step", true)
	add_child(dialog)
	dialog.set_biomes(MenuDiorama.Battlefield.BIOMES, "alien_jungle")
	dialog.set_system(system)
	for _i in 4:
		await get_tree().process_frame
	return dialog


## The air between the system cards and the next step's heading (state one).
static func _air_after_systems(dialog: TableSizeDialog, heading_text: String) -> float:
	var heading: Label = null
	for label: Label in dialog.find_children("*", "Label", true, false):
		if label.text == heading_text and label.is_visible_in_tree():
			heading = label
	if heading == null:
		return INF
	var cards := dialog._system_step.get_global_rect()
	return heading.get_global_rect().position.y - cards.end.y


func test_the_page_closes_up_without_the_biome_step() -> void:
	var full := await _dialog("gf")
	var full_air := _air_after_systems(full, "Choose a biome")
	for system: String in ["gff", "aofs"]:
		var dialog := await _dialog(system)
		var air := _air_after_systems(dialog, "Set the table size")
		assert_float(air).override_failure_message("%s: %.0f px over the table size (gf: %.0f px over its biome step)" % [
			system, air, full_air]).is_less_equal(full_air + 1.0)


func _board_editor(system: String) -> SetupLayout:
	var layout: SetupLayout = auto_free(SetupLayout.new())
	add_child(layout)
	layout.set_table(Vector2(4, 4), system)
	layout.choose("board")
	return layout


@warning_ignore('unused_parameter')
func test_the_editor_draws_the_generated_board_under_zones_and_objectives(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	for system: String in ["gff", "aofs"]:
		var layout := _board_editor(system)
		assert_str(layout.way).override_failure_message(system).is_equal("board")
		for mode: String in ["objectives", "deployment"]:
			layout.open_editor(mode)
			var grid: Control = layout.editor.grid_container
			var rects: Array = grid.call("board_underlay_rects", Rect2(0, 0, 480, 480)) if grid.has_method("board_underlay_rects") else []
			assert_int(rects.size()).override_failure_message("%s %s: no board under the grid" % [system, mode]).is_greater(100)
			for r: Rect2 in rects:
				assert_bool(Rect2(-0.01, -0.01, 480.02, 480.02).encloses(r)).override_failure_message("a board cell off the table").is_true()
			layout.editor.layout_closed.emit()
		layout.choose("empty")   # another way: the editor draws no board any more
		layout.open_editor("objectives")
		var plain: Array = layout.editor.grid_container.call("board_underlay_rects", Rect2(0, 0, 480, 480)) \
			if layout.editor.grid_container.has_method("board_underlay_rects") else []
		assert_int(plain.size()).override_failure_message("%s: the board stayed under an empty table" % system).is_equal(0)
