extends GdUnitTestSuite
## One render of the setup preview (openspec/specs/table-setup/layout-preview/spec.md, ticket 2): the stage is the scene contract the
## biome presentation reads, it is freed after its frame, and headless it makes no picture.
## Red before the ticket: there is no res://scripts/table_preview_stage.gd.

const SCRIPT := "res://scripts/table_preview_stage.gd"
## The nodes GrasslandReference.apply / table_lighting.gd / the terrain overlay look up on their "main".
const CONTRACT := ["Table", "Table/TableMesh", "Table/GrassField", "WorldEnvironment", "DirectionalLight3D", "FillLight",
	"CameraPivot/Camera3D", "ObjectManager", "TerrainOverlay"]


func _stage_script() -> GDScript:
	assert_bool(ResourceLoader.exists(SCRIPT)).override_failure_message("no preview stage").is_true()
	return load(SCRIPT) if ResourceLoader.exists(SCRIPT) else null


func _empty_layout() -> Dictionary:
	return {"way": "empty", "feet": Vector2(6, 4), "biome": "urban_ruins", "cells": {}, "walls": [], "objects": [],
		"rotation": 0.0}


func test_the_picture_keeps_the_tables_shape_at_1024_px() -> void:
	var stage := _stage_script()
	if stage == null:
		return
	assert_that(stage.call("pixels", Vector2(6, 4))).is_equal(Vector2i(1024, 683))
	assert_that(stage.call("pixels", Vector2(4, 4))).is_equal(Vector2i(1024, 1024))


func test_headless_there_is_no_picture_and_no_stage_left() -> void:
	var stage := _stage_script()
	if stage == null:
		return
	var host: Node = auto_free(Node.new())
	add_child(host)
	var picture: Variant = await stage.call("render", host, _empty_layout(), func() -> bool: return true)
	assert_object(picture).is_null()
	assert_int(host.get_child_count()).is_equal(0)


func test_the_stage_holds_every_node_the_biome_look_reads() -> void:
	var stage_script := _stage_script()
	if stage_script == null:
		return
	var stage: Node3D = stage_script.new()
	add_child(stage)
	stage.call("_skeleton", Vector2(6, 4), "urban_ruins")
	for path: String in CONTRACT:
		assert_object(stage.get_node_or_null(path)).override_failure_message("the stage has no " + path).is_not_null()
	for field: String in ["terrain_overlay", "object_manager", "lighting_controller", "camera"]:
		assert_object(stage.get(field)).override_failure_message("the stage's %s is unset" % field).is_not_null()
	assert_int(int(stage_script.get("alive"))).is_equal(1)
	stage.free()
	assert_int(int(stage_script.get("alive"))).is_equal(0)



## Tickets 4 and 5: both generated boards are rendered (their build runs on a worker thread); an editor layout only where
## the game table is dressed (density > 0).
func test_which_tables_get_a_picture() -> void:
	var stage := _stage_script()
	if stage == null or not stage.has_method("renders"):
		assert_bool(stage != null and stage.has_method("renders")).override_failure_message("no renders()").is_true()
		return
	var tiefwerk := {"way": "board", "feet": Vector2(4, 4), "board": {"id": "tiefwerk", "theme": "deepworks", "seed": 5}}
	var town := {"way": "board", "feet": Vector2(4, 4), "board": {"id": "ruined_town", "theme": "ruintown", "seed": 5}}
	assert_bool(stage.call("renders", tiefwerk, 0.0)).is_true()
	assert_bool(stage.call("renders", town, 1.0)).is_true()
	assert_bool(stage.call("renders", _empty_layout(), 1.0)).is_true()
	assert_bool(stage.call("renders", _empty_layout(), 0.0)).is_false()


## Ticket 4: the board's layout is the one the table lays (seeded, through the core).
func test_a_board_record_gives_the_tables_layout() -> void:
	var stage := _stage_script()
	if stage == null or not stage.has_method("board_layout") or not ClassDB.class_exists("NmlCore"):
		assert_bool(stage != null and stage.has_method("board_layout")).override_failure_message("no board_layout()").is_true()
		assert_bool(ClassDB.class_exists("NmlCore")).override_failure_message("NmlCore is not loaded (bash core/install_gdextension.sh, then re-import)").is_true()
		return
	var record := GeneratedBoard.resolve("tiefwerk", 1234)
	var layout: Dictionary = stage.call("board_layout", record)
	assert_bool(layout.has("cells")).is_true()
	assert_int(int(layout.get("seed", -1))).is_equal(int(record["seed"]))


## The first editor-layout preview of a session froze the menu ~7.5 s (03.12., GF jungle 6 x 4): the tree GLBs parsed on
## the main thread (2.9 s) and every overlay part ran in one frame. Red before: the stage's overlay parsed in place.
func test_the_stage_parses_its_tree_models_off_the_main_thread() -> void:
	var stage_script := _stage_script()
	if stage_script == null:
		return
	var stage: Node3D = auto_free(stage_script.new())
	add_child(stage)
	stage.call("_skeleton", Vector2(6, 4), "alien_jungle")
	assert_bool(bool(stage.get("terrain_overlay").get("defer_tree_model_parse"))).override_failure_message(
		"the preview parses tree models on the main thread").is_true()


func test_board_preview_does_not_repeat_the_startup_check() -> void:
	var source := FileAccess.get_file_as_string(SCRIPT)
	var body := source.get_slice("static func board_layout(", 1).get_slice("\nfunc ", 0)
	assert_str(body).contains("GeneratedBoard.layout(")   # its own core lookup (generated_board_test guards it)
	assert_bool(body.contains('class_exists("NmlCore")')).is_false()


func test_an_incomplete_record_or_broken_layout_has_no_preview() -> void:
	var stage := _stage_script()
	for record in [{"seed": 7}, {"theme": "deepworks"}]:
		assert_dict(stage.call("board_layout", record)).is_empty()
	var broken := {"seed": 7, "theme": "deepworks", "from_layout": true, "layout": "broken"}
	var layout: Dictionary = stage.call("board_layout", broken)
	assert_bool(layout.has("cells")).is_false()
	assert_array(layout["problems"]).contains(["not a layout"])
