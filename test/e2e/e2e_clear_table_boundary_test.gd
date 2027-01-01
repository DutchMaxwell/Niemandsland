extends GdUnitTestSuite
## Clear Table names what it removes and what it keeps. Its question names models, armies, markers,
## loose table pieces and mission objectives, says the map editor's terrain, deployment zones and a
## generated board stay, and points to Clear terrain in the map editor. Cancel changes nothing; OK removes
## the table objects and keeps the map editor's sources and the generated board.
## Real: scenes/main.tscn, a loaded tutorial map, a shelf terrain prop, a unit, objectives, a generated
## board, the menu's Clear Table question and its buttons.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const MAP := "res://assets/tutorial/tutorial_board.nml"
const GENERATED := {
	"id": "tiefwerk", "theme": "deepworks", "seed": 42, "version": 1, "digest": "cbcd64fada596527"
}

var _runner: GdUnitSceneRunner
var _main: Node
var _ed: Control
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	_ed = _main.map_layout_editor
	await E2EBoot.settle(get_tree(), 6)


func after_test() -> void:
	var look: Variant = _main.get("_board_look")
	if is_instance_valid(look):
		(look as Node).queue_free()
		await get_tree().process_frame
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_ed = null


func _wait_until(ok: Callable, frames := 240) -> bool:
	for _i in frames:
		if ok.call():
			return true
		await get_tree().process_frame
	return false


func _body(card: PromptCard) -> String:
	var labels: Array[Node] = card.find_children("*", "Label", true, false)
	return (labels[1] as Label).text if labels.size() > 1 else ""


func _map_state() -> Dictionary:
	return {
		"cells": _ed.grid_cells.duplicate(true),
		"walls": _ed.free_walls.duplicate(true),
		"pieces": _ed.placed_pieces.duplicate(true),
		"objects": _ed.placed_objects.duplicate(true),
		"deployment": _ed.deployment_type,
		"zone_p1": _ed.custom_zone_vertices_p1.duplicate(),
		"zone_p2": _ed.custom_zone_vertices_p2.duplicate(),
	}


## A loaded map with a shelf terrain prop, a unit, objectives, deployment zones and a generated board.
func _loaded_table() -> Dictionary:
	assert_int(await _main.save_manager.load_game(MAP)).is_equal(OK)
	await E2EBoot.settle(get_tree())
	_main.restore_generated_board(GENERATED)
	await E2EBoot.settle(get_tree(), 2)
	_ed.point_symmetry_enabled = false
	_ed._on_deployment_type_selected(1)
	var prop: Node3D = _main.object_manager.spawn_sandbox_terrain(
		"urban_ruin_small_1f", ObjectManager.SandboxPropKind.RUIN, Vector3(1.0, 0.0, 1.0), false
	)
	(
		assert_object(prop)
		. override_failure_message("fixture: the shelf prop did not stand")
		. is_not_null()
	)
	var unit := E2EBoot.make_unit(_main.object_manager, 1, "Victim", [Vector3.ZERO])
	var model: Node = unit.models[0].node
	(
		assert_bool(is_instance_valid(model) and model.is_inside_tree())
		. override_failure_message("fixture: the unit did not stand")
		. is_true()
	)
	(
		assert_bool(not _main.generated_board().is_empty())
		. override_failure_message("fixture: no generated board stands")
		. is_true()
	)
	(
		assert_int(_ed.mission_objectives.size())
		. override_failure_message("fixture: the loaded map has no objectives")
		. is_greater(0)
	)
	(
		assert_int(_ed.grid_cells.size())
		. override_failure_message("fixture: the loaded map has no editor terrain")
		. is_greater(0)
	)
	(
		assert_int(_ed.free_walls.size())
		. override_failure_message("fixture: the loaded map has no walls")
		. is_greater(0)
	)
	return {"prop": prop, "model": model}


func _assert_question(body: String) -> void:
	for line: String in ["models", "armies", "markers", "loose table pieces", "mission objectives"]:
		(
			assert_str(body)
			. override_failure_message(
				"Clear Table does not name what it removes (%s):\n%s" % [line, body]
			)
			. contains(line)
		)
	for line: String in ["map editor's terrain", "deployment zones", "generated board"]:
		(
			assert_str(body)
			. override_failure_message(
				"Clear Table does not name what it keeps (%s):\n%s" % [line, body]
			)
			. contains(line)
		)
	(
		assert_str(body)
		. override_failure_message("Clear Table does not point to Clear terrain:\n%s" % body)
		. contains("Clear terrain")
	)
	(
		assert_str(body)
		. override_failure_message("Clear Table no longer warns it cannot be undone:\n%s" % body)
		. contains("cannot be undone")
	)
	(
		assert_str(_ed.clear_button.text)
		. override_failure_message("the map editor's own command is not Clear terrain")
		. is_equal("Clear terrain")
	)


@warning_ignore("unused_parameter")
func test_clear_table_names_its_boundary_and_cancel_keeps_everything(
	do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded"
) -> void:
	var standing := await _loaded_table()
	var before := _map_state()
	var before_objectives: Array = _ed.mission_objectives.duplicate()
	var board_before: Dictionary = _main.generated_board()
	ReplacedTable.open_clear_question(_main)
	await E2EBoot.settle(get_tree(), 2)
	var card := ReplacedTable.clear_question(_main)
	assert_object(card).override_failure_message("Clear Table opened no question").is_not_null()
	if card == null:
		return
	_assert_question(_body(card))
	card.cancel_button.pressed.emit()
	await E2EBoot.settle(get_tree(), 2)
	(
		assert_bool(
			(
				is_instance_valid(standing["prop"])
				and not (standing["prop"] as Node).is_queued_for_deletion()
			)
		)
		. override_failure_message("Cancel removed the shelf terrain")
		. is_true()
	)
	(
		assert_bool(
			(
				is_instance_valid(standing["model"])
				and not (standing["model"] as Node).is_queued_for_deletion()
			)
		)
		. override_failure_message("Cancel removed the unit")
		. is_true()
	)
	(
		assert_array(_ed.mission_objectives)
		. override_failure_message("Cancel removed the objectives")
		. is_equal(before_objectives)
	)
	(
		assert_dict(_main.generated_board())
		. override_failure_message("Cancel removed the generated board")
		. is_equal(board_before)
	)
	assert_dict(_map_state()).override_failure_message("Cancel changed the map editor").is_equal(
		before
	)


@warning_ignore("unused_parameter")
func test_clear_table_removes_table_objects_and_keeps_the_map_and_board(
	do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded"
) -> void:
	var standing := await _loaded_table()
	var before := _map_state()
	var board_before: Dictionary = _main.generated_board()
	ReplacedTable.open_clear_question(_main)
	await E2EBoot.settle(get_tree(), 2)
	var card := ReplacedTable.clear_question(_main)
	assert_object(card).override_failure_message("Clear Table opened no question").is_not_null()
	if card == null:
		return
	card.ok_button.pressed.emit()
	var gone: bool = await _wait_until(
		func() -> bool:
			var prop: Node = standing["prop"]
			var model: Node = standing["model"]
			return (
				(not is_instance_valid(prop) or prop.is_queued_for_deletion())
				and (not is_instance_valid(model) or model.is_queued_for_deletion())
				and _ed.mission_objectives.is_empty()
			)
	)
	(
		assert_bool(gone)
		. override_failure_message("Clear Table left the unit, shelf terrain or objective")
		. is_true()
	)
	await E2EBoot.settle(get_tree())
	(
		assert_int(_ed.mission_objectives.size())
		. override_failure_message("Clear Table left the objective in the editor")
		. is_equal(0)
	)
	(
		assert_int(_main.terrain_overlay.get_objectives().size())
		. override_failure_message("Clear Table left the objective marker")
		. is_equal(0)
	)
	(
		assert_dict(_main.generated_board())
		. override_failure_message("Clear Table removed the generated board")
		. is_equal(board_before)
	)
	(
		assert_dict(_map_state())
		. override_failure_message("Clear Table changed the map editor's terrain or zones")
		. is_equal(before)
	)
