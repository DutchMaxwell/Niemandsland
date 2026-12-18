extends GdUnitTestSuite
## The table rim must not catch a pick ray aimed at a model standing just past the edge, on an army tray.
##
## THE DEFECT (acceptance run 0.3.16, online room). Player 2's tray starts right behind the table's right edge, and
## its Heroes stand in the tray corner next to the rim. An invisible 15 cm collision wall above the 5 cm visual rim
## (left over from dice that once rolled on the table; they roll in the dice roller's own world now) took the
## selection ray first, so a click or a drag on those Heroes started a box selection and they never left the
## tray - "Start refused - 2 unit(s) still on the tray" for good. The same click hits from the default camera.

const INCH := 0.0254
const TABLE_FEET := Vector2(6.0, 4.0)
## The default table camera (main.tscn): about 1.5 m above the table and 1.2 m in front of its centre.
const CAMERA := Vector3(0.0, 1.5, 1.2)
## A miniature's chest height above the tray floor, in metres (a 32 mm-scale Hero stands ~40 mm tall).
const CHEST_Y := 0.03
## How far past the table edge the tray corner model stands, in inches (the corner slot of the tray).
const PAST_EDGE_IN := 1.0


class QuietTable extends "res://scripts/table.gd":   # the real rim build without the biome build of _ready
	func _ready() -> void:
		pass


func _rim_table() -> Node3D:
	var table: Node3D = auto_free(QuietTable.new())
	add_child(table)
	table.call("_create_table_border", TABLE_FEET * 12.0 * INCH)
	return table


## The first body a ray from the camera to `target` meets before it gets there ({} = nothing in the way).
func _first_hit(table: Node3D, target: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(CAMERA, target)
	query.collision_mask = 0xFFFFFFFF   # the selection ray's mask (object_manager.gd _try_select_at_mouse)
	return table.get_world_3d().direct_space_state.intersect_ray(query)


func test_a_model_just_past_either_side_edge_is_not_hidden_by_the_rim() -> void:
	var table := _rim_table()
	await get_tree().physics_frame
	await get_tree().physics_frame
	var half_x := TABLE_FEET.x * 12.0 * INCH * 0.5
	for side: float in [1.0, -1.0]:
		var target := Vector3(side * (half_x + PAST_EDGE_IN * INCH), CHEST_Y, 0.0)
		var hit := _first_hit(table, target)
		var what := "nothing" if hit.is_empty() else "%s at %s" % [str(hit["collider"].name), str(hit["position"])]
		assert_bool(hit.is_empty()).override_failure_message(
			"a ray to a model %.0f\" past the %s edge stopped at %s" % [PAST_EDGE_IN, "right" if side > 0 else "left", what]).is_true()
