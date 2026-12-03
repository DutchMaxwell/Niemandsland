extends GdUnitTestSuite
## One render of the setup preview (docs/specs/setup-preview-render.md, ticket 2): the stage is the scene contract the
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

