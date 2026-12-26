extends GdUnitTestSuite
## The terrain overlay's sight (`TerrainOverlay.sight()`, the core's `NmlSight` over the terrain line the game header
## carries): every piece of terrain the overlay knows about - registered container boxes, ruin walls and grid-painted
## zones - blocks, hides or lets through a line exactly as the rules say, and the shared object follows every change
## to the board. Lines are probed as real model cylinders ([x, y, z, r, h] rows, metres) so what the table LOOKS like
## and what the rules MEASURE cannot drift apart.
##
## The overlay is created WITHOUT add_child(), exactly like terrain_overlay_test: _ready() never runs, so the R2
## libraries stay null (every readiness helper is null-safe) and the props fall back to procedural.

const OverlayScript := preload("res://scripts/terrain_overlay.gd")
const K := OverlayScript.INCHES_TO_METERS
const TABLE := Vector2(6, 4)   # feet
const MID := Vector2i(15, 15)  # a cell near the middle of the 30x30 grid a 6x4 ft table spans
const R := 0.0125              # a 25 mm base
const H := 1.0 * K             # a 1" tall model

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36   # the epoch every live game plays


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests - restore


func _overlay() -> Node3D:
	var o: Node3D = auto_free(OverlayScript.new())
	o.table_size_feet = TABLE
	return o


## Flat world centre (metres) of a painted grid cell, in a grid turned by `rot_deg`.
func _centre(o: Node3D, cell: Vector2i, rot_deg: float = 0.0) -> Vector2:
	var dims: Vector2i = o._calculate_grid_dims(TABLE)
	var w: Vector3 = o._cell_to_world(float(cell.x), float(cell.y), dims, OverlayScript.GRID_SIZE_INCHES * K,
		deg_to_rad(rot_deg))
	return Vector2(w.x, w.z)


## Terrain-only sight between two models standing at `a` and `b`, feet `y` metres up.
func _clear(o: Node3D, a: Vector2, b: Vector2, y: float = 0.0) -> bool:
	return bool(o.sight().terrain_los(PackedFloat64Array([a.x, y, a.y, R, H]), PackedFloat64Array([b.x, y, b.y, R, H]),
		false))


## A line straight across point `p` along x, `half_in` inches each side.
func _across(o: Node3D, p: Vector2, half_in: float = 6.0, y: float = 0.0) -> bool:
	return _clear(o, p - Vector2(half_in * K, 0.0), p + Vector2(half_in * K, 0.0), y)


func _paint(o: Node3D, cells: Array, terrain_type: int, rot_deg: float = 0.0) -> void:
	var data := {}
	for c: Vector2i in cells:
		data[c] = terrain_type
	o.update_overlay(data, TABLE, rot_deg)


func _container_at(o: Node3D, cell: Vector2i) -> void:
	o.update_placed_objects([{"object_type": "container", "cell": cell,
		"offset": Vector2(0.5, 0.5), "angle_deg": 0.0}], TABLE, 0.0)


func test_a_registered_container_blocks_and_carries_a_roof_two_and_a_half_inches_up() -> void:
	# A placed container is recorded as an exact 6x3 OBB. In 3D it is that rectangle extruded to its real 2.5"
	# height: a line across it is blocked, a model on it stands on the roof, two cells away on the table.
	var o := _overlay()
	_container_at(o, MID)
	assert_bool(_across(o, _centre(o, MID))).is_false()
	assert_float(o.surface_y_at(_centre(o, MID))).is_equal_approx(OverlayScript.CONTAINER_HEIGHT_INCHES * K, 1e-9)
	assert_float(o.surface_y_at(_centre(o, MID + Vector2i(0, 2)))).is_equal_approx(0.0, 1e-9)


func test_ruin_walls_never_block_sight() -> void:
	# NML-1028 (#312 regression): the walls are movement blockers, never sight blockers. A 2.5"-tall solid wall in the
	# sight feed blinded every model standing inside a ruin. Movement keeps its walls via get_wall_segments_world.
	var o := _overlay()
	o.update_wall_models([{"edge_cell": MID, "edge_side": 0, "wall_key": "w",
		"length_inches": OverlayScript.GRID_SIZE_INCHES, "sub_position": 0}], TABLE, 0.0)
	assert_int(o.get_wall_segments_world().size()).is_greater(0)
	assert_bool(_clear(o, _centre(o, MID + Vector2i(0, -2)), _centre(o, MID + Vector2i(0, 2)))).is_true()
	assert_bool(_clear(o, _centre(o, MID + Vector2i(-2, 0)), _centre(o, MID + Vector2i(2, 0)))).is_true()


func test_a_painted_forest_is_area_terrain_of_tree_height() -> void:
	# Forests are AREA terrain (see in/out, not through), and only as tall as the trees: a line above them is clear.
	var o := _overlay()
	_paint(o, [MID, MID + Vector2i(1, 0)], OverlayScript.TerrainType.FOREST)
	var inside := _centre(o, MID)
	assert_bool(_across(o, inside, 9.0)).is_false()                                  # through: blocked
	assert_bool(_clear(o, inside, inside - Vector2(9.0 * K, 0.0))).is_true()         # out of it: clear
	assert_bool(_across(o, inside, 9.0, (OverlayScript.TREE_HEIGHT_INCHES + 0.2) * K)).is_true()


## The line cuts a corner of the wood, 0.1" deep, from start points 0.05" apart: it is hidden from all of them. Up to 198 the
## line was looked at point by point, and between two points the corner was seen through.
func test_a_cut_corner_of_a_wood_hides_whatever_the_length_of_the_line(epoch: int, some_see: bool, test_parameters := [
	[198, true], [199, false]
]) -> void:
	AiActRecorder.rules_epoch = epoch
	var o := _overlay()
	_paint(o, [MID], OverlayScript.TerrainType.FOREST)
	var corner := _centre(o, MID) - Vector2(1.5, 1.5) * K
	var seen := 0
	for k in 40:
		var x := 6.0 + 0.05 * k
		seen += int(_clear(o, corner + Vector2(-x, 0.141 + x) * K, corner + Vector2(8.0, 0.141 - 8.0) * K))
	assert_bool(seen > 0).override_failure_message("%d of 40 see through the corner at %d" % [seen, epoch]).is_equal(some_see)


func test_painted_ruins_block_through_before_rules_3_6_and_are_six_inches_tall() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var o := _overlay()
	_paint(o, [MID], OverlayScript.TerrainType.RUINS)
	assert_bool(_across(o, _centre(o, MID))).is_false()
	assert_bool(_across(o, _centre(o, MID), 6.0, (OverlayScript.RUIN_ZONE_HEIGHT_INCHES + 0.2) * K)).is_true()


func test_painted_dangerous_ground_never_blocks() -> void:
	var o := _overlay()
	_paint(o, [MID], OverlayScript.TerrainType.DANGEROUS)
	assert_bool(_across(o, _centre(o, MID))).is_true()


func test_painted_container_cells_without_a_registered_box_block() -> void:
	# A map layout can paint CONTAINER ground without any object placed on it; that ground still hard-blocks.
	var o := _overlay()
	_paint(o, [MID], OverlayScript.TerrainType.CONTAINER)
	assert_bool(_across(o, _centre(o, MID))).is_false()


func test_a_registered_box_owns_its_painted_cells() -> void:
	# NML-965 double-block trap: a placed container paints its cells AND registers its OBB. The box is the truth (it
	# alone has a roof); the cells beyond it still block.
	var o := _overlay()
	_paint(o, [MID, MID + Vector2i(0, 1), MID + Vector2i(0, 2)], OverlayScript.TerrainType.CONTAINER)
	_container_at(o, MID)
	assert_float(o.surface_y_at(_centre(o, MID))).is_equal_approx(OverlayScript.CONTAINER_HEIGHT_INCHES * K, 1e-9)
	assert_bool(_across(o, _centre(o, MID + Vector2i(0, 2)))).is_false()


func test_the_shared_sight_follows_every_registration() -> void:
	# The sight object is shared (it is read on every sight query); every change to the board must rebuild it, or the
	# table would keep blocking sight with terrain that has already been cleared away.
	var o := _overlay()
	var p := _centre(o, MID)
	assert_bool(_across(o, p)).is_true()
	_container_at(o, MID)
	assert_bool(_across(o, p)).is_false()
	o.update_placed_objects([], TABLE, 0.0)
	assert_bool(_across(o, p)).is_true()
	_paint(o, [MID, MID + Vector2i(1, 0)], OverlayScript.TerrainType.FOREST)
	assert_bool(_across(o, p, 9.0)).is_false()


func test_a_rotated_painted_grid_keeps_its_own_cell_frame() -> void:
	# The map layout's rotation slider turns the painted grid against the world. Probed on a cell 5 rows out from the
	# table centre: 30 degrees moves it ~8.6", far more than a cell diagonal, so the two frames cannot be confused.
	var o := _overlay()
	var far_cell := MID + Vector2i(0, 5)
	_paint(o, [far_cell], OverlayScript.TerrainType.FOREST, 30.0)
	assert_bool(_across(o, _centre(o, far_cell, 30.0), 4.0)).is_false()
	# The SAME cell's un-rotated position is now bare table - the zone travelled with the grid.
	assert_bool(_across(o, _centre(o, far_cell, 0.0), 4.0)).is_true()
