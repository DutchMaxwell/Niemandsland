extends GdUnitTestSuite
## The small systems lay their own board: Grimdark Future: Firefight (Tiefwerk) and Age of Fantasy: Skirmish (the
## ruined town) have no biome step, the steps after it move up one, and step 04's page has ONE generate card (the
## system's board). The table still gets a fixed biome for them. The full-size systems keep step 02 Biome.
## Red before: every system showed "02 Choose a biome" and both Auto-Generate Layout and Generated board.

const SMALL := {"gff": "urban_ruins", "aofs": "temperate_grassland"}


func _dialog(system: String) -> TableSizeDialog:
	var dialog: TableSizeDialog = auto_free(TableSizeDialog.new())
	dialog.set("layout_step", true)
	add_child(dialog)
	dialog.set_biomes(MenuDiorama.Battlefield.BIOMES, "alien_jungle")
	dialog.set_system(system)
	return dialog


static func _shown_texts(root: Node) -> Array:
	return root.find_children("*", "Label", true, false) \
		.filter(func(l: Label) -> bool: return l.is_visible_in_tree()) \
		.map(func(l: Label) -> String: return l.text)


func _open_layout(dialog: TableSizeDialog) -> Control:
	(dialog.find_child("LayoutRow", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	return dialog.get("_step04") as Control   # the layout page (its left column now sits in a clip, nml-4wzz)


func _generate_cards(page: Control) -> Array:
	return ["generated", "board"].filter(func(way: String) -> bool:
		var card := page.find_child("Way_" + way, true, false) as Control
		return card != null and card.is_visible_in_tree())


func test_small_systems_have_no_biome_step() -> void:
	for system: String in SMALL:
		var dialog := _dialog(system)
		var texts := _shown_texts(dialog)
		assert_array(texts).override_failure_message("%s shows the biome step: %s" % [system, texts]) \
			.not_contains(["Choose a biome"])
		assert_array(texts).override_failure_message("%s: the size is not step 02" % system) \
			.contains(["02", "Set the table size", "03   Who is at the table?", "04   Lay out the table"])
		assert_str(dialog.selected_biome).override_failure_message(system).is_equal(SMALL[system])
		assert_bool(dialog._valid).override_failure_message("%s cannot be created" % system).is_true()


func test_small_systems_lay_out_with_one_generate_card_and_no_biome_row() -> void:
	for system: String in SMALL:
		var dialog := _dialog(system)
		var page: Control = await _open_layout(dialog)
		var texts := _shown_texts(page)
		assert_array(texts).override_failure_message("%s: %s" % [system, texts]).not_contains(["Biome", "BIOME · SIZE"])
		assert_array(texts).override_failure_message("%s: %s" % [system, texts]) \
			.contains(["02", "Table size", "03", "Opponent", "04", "SIZE"])
		assert_array(_generate_cards(page)).override_failure_message(system).is_equal(["board"])


func test_the_full_size_system_keeps_its_biome_step() -> void:
	var dialog := _dialog("gf")
	assert_array(_shown_texts(dialog)).contains(["02", "Choose a biome", "03", "Set the table size",
		"04   Who is at the table?", "05   Lay out the table"])
	assert_str(dialog.selected_biome).is_equal("alien_jungle")
	var page: Control = await _open_layout(dialog)
	assert_array(_shown_texts(page)).contains(["02", "Biome", "Alien jungle", "05", "BIOME · SIZE"])
	assert_array(_generate_cards(page)).is_equal(["generated"])


## A detour through a small system keeps the biome the player had picked for the full-size one.
func test_a_detour_through_firefight_keeps_the_picked_biome() -> void:
	var dialog := _dialog("gf")
	dialog.set_system("gff")
	assert_str(dialog.selected_biome).is_equal("urban_ruins")
	dialog.set_system("gf")
	assert_str(dialog.selected_biome).is_equal("alien_jungle")


## GameSystem.board_biome through the script, so this suite still parses (and fails case by case) without it.
static func _board_biome(system: String) -> String:
	var script := load("res://scripts/game_system.gd") as GDScript
	var known := script.get_script_method_list().any(func(m: Dictionary) -> bool: return m.name == "board_biome")
	return str(script.call("board_biome", system)) if known else "<no board_biome>"


func test_the_fixed_biome_is_a_table_biome() -> void:
	for system: String in SMALL:
		assert_str(_board_biome(system)).is_equal(SMALL[system])
		assert_bool(TableSizeDialog.BIOMES.has(_board_biome(system))).is_true()
	for system: String in ["gf", "aof", "aofr"]:
		assert_str(_board_biome(system)).is_empty()


## Maintainer scope 03.12.: a generated board is never laid out by hand - no "Edit in the layout editor" on it - but the
## deployment zones (None / Front Line / Custom Zones) and the mission objectives are placed on it as on any layout,
## stay through "Generate again" (another board, same table) and go to the table with the board.
## Red before: Custom Zones was hidden on the board, the editor entry showed, and closing the editor dropped the board.
@warning_ignore('unused_parameter')
func test_zones_and_objectives_on_the_generated_board(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	for system: String in SMALL:
		var dialog := _dialog(system)
		var page: Control = await _open_layout(dialog)
		var layout: SetupLayout = dialog.layout
		(page.find_child("Way_board", true, false) as Button).pressed.emit()
		assert_str(layout.way).override_failure_message(system).is_equal("board")
		assert_bool((page.find_child("EditInEditor", true, false) as Control).visible) \
			.override_failure_message("%s: the editor entry shows on the board" % system).is_false()
		for zone: String in ["ZoneNone", "ZoneFrontLine", "ZoneCustom"]:
			assert_bool((page.find_child(zone, true, false) as Control).visible).override_failure_message(zone).is_true()
		(page.find_child("ZoneCustom", true, false) as Button).pressed.emit()   # opens the editor's Deployment tab
		layout.editor.custom_zone_vertices_p1.assign([Vector2(0, 0), Vector2(48, 0), Vector2(48, 10)])
		layout.editor.mission_objectives.assign([Vector2(24, 24), Vector2(12, 36)])
		layout.editor.layout_closed.emit()   # the editor's Close
		assert_str(layout.way).override_failure_message("%s: closing the editor dropped the board" % system).is_equal("board")
		var code := GeneratedBoard.code(layout.board)
		(page.find_child("GenerateAgain", true, false) as Button).pressed.emit()
		assert_str(GeneratedBoard.code(layout.board)).is_not_equal(code)
		assert_int(layout.editor.mission_objectives.size()).override_failure_message("objectives lost").is_equal(2)
		assert_int(int(layout.editor.deployment_type)).is_equal(2)
		layout.commit()
		var choice: Dictionary = ProjectSettings.get_setting(PendingLayout.KEY, {})
		assert_str(GeneratedBoard.code(choice.get("board", {}))).is_equal(GeneratedBoard.code(layout.board))
		var file: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(str(choice.get("path", ""))))
		assert_int(int(file.get("deployment_type", -1))).is_equal(2)
		assert_int((file.get("mission_objectives", []) as Array).size()).is_equal(2)
		assert_int((file.custom_zones.player1 as Array).size()).is_equal(3)
		ProjectSettings.set_setting(PendingLayout.KEY, null)
		DirAccess.remove_absolute(SetupLayout.FILE)


## nml-hqgb (acceptance 0.3.16): the picture of a system without a biome step is its generated board on its game table, not
## the fixed biome's photo of another table; a full-size system keeps its biome's photo (red before: the biome photo).
func test_the_picture_of_a_small_system_is_its_board() -> void:
	for system: String in SMALL:
		var dialog := _dialog(system)
		var board := str(GameSystem.generated_boards(system)[0])
		var script: Script = load("res://scripts/table_size_dialog.gd")
		var known := script.get_script_method_list().any(func(m: Dictionary) -> bool: return m.name == "board_preview_path")
		var path := str(script.callv("board_preview_path", [board])) if known else "(no board_preview_path)"
		assert_bool(ResourceLoader.exists(path)).override_failure_message("%s: no picture of %s" % [system, board]).is_true()
		var shown: Texture2D = dialog._preview.texture
		assert_str(shown.resource_path if shown != null else "").override_failure_message("%s shows %s" % [system,
			shown.resource_path if shown != null else "nothing"]).is_equal(path)
	var full := _dialog("gf")
	assert_str((full._preview.texture as Texture2D).resource_path).is_equal(TableSizeDialog.preview_path(full.selected_biome))
