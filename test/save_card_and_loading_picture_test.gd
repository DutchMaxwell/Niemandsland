extends GdUnitTestSuite
## Acceptance 0.3.16: the menu's latest-save card and the loading picture say what the table is.
## nml-1ye2: a save of a generated board (Tiefwerk, the ruined town) was named after the fixed biome under it
## ("URBAN RUINS") and pictured with that biome's photo. nml-37p2: a practice lesson's loading screen captioned an empty
## right half "Biome reference · example arrangement".

const MenuView = preload("res://scripts/startup_menu_view.gd")
const TIEFWERK_SAVE := {"game_state": {"game_system": "gff", "current_round": 2},
	"table": {"biome": "urban_ruins", "size_feet": [4, 4],
		"generated_board": {"id": "tiefwerk", "theme": "tiefwerk", "seed": 1402630848, "version": 3, "digest": ""}}}


## A static function of `script` by name, or `missing` where the script has none (so a missing seam fails an assertion).
func _static(script: Script, name: String, args: Array, missing: Variant = null) -> Variant:
	var known := script.get_script_method_list().any(func(m: Dictionary) -> bool: return m.name == name)
	assert_bool(known).override_failure_message("%s has no %s" % [script.resource_path, name]).is_true()
	return script.callv(name, args) if known else missing


## What the save browser reads from a save holding `state`.
func _facts(state: Dictionary) -> Dictionary:
	var path := "user://save_card_test.nml"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(state))
	file.close()
	var facts := SaveManager.save_facts(path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return facts


func test_a_generated_boards_save_is_named_after_its_board() -> void:
	var facts := _facts(TIEFWERK_SAVE)
	var lines := MenuView.facts_lines(facts)
	assert_array(lines).override_failure_message(str(lines)).is_equal(["GRIMDARK FUTURE: FIREFIGHT · ROUND 2", "TIEFWERK · 4 x 4 FT"])
	assert_str(str(_static(MenuView, "save_picture_path", [facts], "?"))).override_failure_message(
		"a generated board shows a biome's photo").is_empty()


func test_a_biome_tables_save_keeps_its_biome_and_picture() -> void:
	var facts := _facts({"game_state": {"game_system": "gf", "current_round": 1},
		"table": {"biome": "temperate_grassland", "size_feet": [6, 4]}})
	assert_array(MenuView.facts_lines(facts)).is_equal(["GRIMDARK FUTURE · ROUND 1", "GRASSLAND · 6 x 4 FT"])
	assert_str(str(_static(MenuView, "save_picture_path", [facts], ""))).is_equal(TableSizeDialog.preview_path("temperate_grassland"))


func _overlay() -> LoadingOverlay:
	get_tree().root.size = Vector2i(1920, 1080)
	var overlay: LoadingOverlay = auto_free(LoadingOverlay.new())
	add_child(overlay)
	return overlay


func test_the_picture_caption_needs_a_picture() -> void:
	var overlay := _overlay()
	overlay.set_title("Preparing the table")
	var caption := overlay.find_child("PictureCaption", true, false) as Control
	assert_bool(caption.visible).override_failure_message("the caption names a picture that is not there").is_false()
	overlay.set_backdrop(load(TableSizeDialog.preview_path("volcanic_ash")) as Texture2D)
	overlay.set_title("Preparing the table")
	assert_bool(caption.visible).override_failure_message("a picture without its caption").is_true()


func test_a_lessons_loading_shows_its_tables_biome() -> void:
	var overlay := _overlay()
	_static(ScenarioLoader, "picture_the_table", [overlay, {"table": {"biome": "volcanic_ash", "size_feet": [4, 4]}}])
	assert_object(overlay.find_child("Backdrop", true, false)).override_failure_message("no picture of the table").is_not_null()
	var board := _overlay()
	_static(ScenarioLoader, "picture_the_table", [board, TIEFWERK_SAVE])
	assert_object(board.find_child("Backdrop", true, false)).override_failure_message("a generated board under a biome photo") \
		.is_null()
