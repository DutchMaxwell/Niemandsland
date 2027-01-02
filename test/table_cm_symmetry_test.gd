extends GdUnitTestSuite
## A table entered in centimetres is laid out like one entered in inches. Through the real setup path (the table
## setup's custom size, typed in the chosen unit, hands the size to its layout step, which generates a point-symmetric
## layout), every terrain cell, objective and custom deployment-zone point lies inside the table and has its
## half-turned partner about the table centre. Switching the unit back and forth without editing the numbers leaves
## the table as it was.

## Positions are compared in inches; 0.01" is far below any placement step (1" snap, 3" cell).
const TOLERANCE_IN := 0.01
const IN2M := 0.0254
const CM_PER_IN := 2.54
## [width, depth, unit] as typed into the custom size fields; unit 0 = inches, 1 = centimetres.
const SIZES := [[72, 48, 0], [180, 120, 1], [120, 120, 1], [150, 100, 1]]


func _dialog(size: Array) -> TableSizeDialog:
	var dialog: TableSizeDialog = auto_free(TableSizeDialog.new())
	dialog.layout_step = true
	add_child(dialog)
	dialog._select_size("custom")
	dialog._unit_option.select(int(size[2]))
	dialog._on_units_changed(int(size[2]))
	dialog._width_input.text = str(size[0])
	dialog._length_input.text = str(size[1])
	dialog._on_dimensions_edited("")
	return dialog


func _expected_inches(size: Array) -> Vector2:
	var factor := CM_PER_IN if int(size[2]) == 1 else 1.0
	return Vector2(float(size[0]), float(size[1])) / factor


## The table centre in the editor's 1" frame: the middle of its square grid, where the grid and the table are drawn.
func _centre(editor: Control) -> Vector2:
	return Vector2(editor._calculate_grid_dimensions()) * 3.0 / 2.0


func _inside(p: Vector2, half: Vector2) -> bool:
	return absf(p.x) <= half.x + TOLERANCE_IN and absf(p.y) <= half.y + TOLERANCE_IN


## Every terrain cell lies inside the table and its 180-degree partner carries the same terrain.
func _terrain_faults(editor: Control, label: String) -> Array[String]:
	var n: Vector2i = editor._calculate_grid_dimensions()
	var half: Vector2 = editor.table_size_feet * 6.0
	var faults: Array[String] = []
	for cell: Vector2i in editor.grid_cells:
		var kind := int(editor.grid_cells[cell])
		if kind == 0:
			continue
		var lo := (Vector2(cell) - Vector2(n) / 2.0) * 3.0
		if not (_inside(lo, half) and _inside(lo + Vector2(3, 3), half)):
			faults.append("%s: cell %s (%.2f, %.2f) in lies outside the table" % [label, cell, lo.x, lo.y])
		var partner := Vector2i(n.x - 1 - cell.x, n.y - 1 - cell.y)
		if int(editor.grid_cells.get(partner, 0)) != kind:
			faults.append("%s: cell %s has no half-turned partner at %s" % [label, cell, partner])
	return faults


## A world point (metres, table-centred) against the editor spot it was placed at.
func _world_faults(world: Vector3, spot: Vector2, centre: Vector2, half: Vector2, what: String) -> Array[String]:
	var faults: Array[String] = []
	var at := Vector2(world.x, world.z) / IN2M
	if not at.is_equal_approx(spot - centre) and at.distance_to(spot - centre) > TOLERANCE_IN:
		faults.append("%s lands at %s in, drawn at %s in" % [what, at, spot - centre])
	if not _inside(at, half):
		faults.append("%s at %s in lies outside the table" % [what, at])
	return faults


func test_every_size_lays_out_terrain_objectives_and_zones_point_symmetric_inside_the_table() -> void:
	var faults: Array[String] = []
	for size: Array in SIZES:
		var label := "%s x %s %s" % [size[0], size[1], "cm" if int(size[2]) == 1 else "in"]
		var dialog := _dialog(size)
		assert_bool(dialog._valid).override_failure_message("%s: the dialog refuses the size" % label).is_true()
		var layout: SetupLayout = dialog.layout
		var editor: Control = layout.editor
		assert_bool((editor.table_size_feet * 12.0).distance_to(_expected_inches(size)) < TOLERANCE_IN) \
			.override_failure_message("%s: the layout got %s in" % [label, editor.table_size_feet * 12.0]).is_true()
		seed(7)
		layout.set_mirror(true)
		layout.choose("generated")
		assert_int((editor.placed_pieces as Array).size()).override_failure_message("%s: no terrain" % label).is_greater(0)
		faults.append_array(_terrain_faults(editor, label))
		var centre := _centre(editor)
		var half: Vector2 = editor.table_size_feet * 6.0
		# An objective near a corner comes with its partner; both land where the editor draws them.
		var spot := centre - half + Vector2(4, 5)
		editor._toggle_objective_at_position(spot - centre)
		var objectives: Array[Vector3] = editor.get_objectives_for_overlay()
		assert_int(objectives.size()).override_failure_message("%s: no mirrored objective" % label).is_equal(2)
		if objectives.size() == 2:
			faults.append_array(_world_faults(objectives[0], spot, centre, half, label + " objective"))
			faults.append_array(_world_faults(objectives[1], 2.0 * centre - spot, centre, half, label + " mirrored objective"))
		# A custom zone point near the other corner, likewise.
		editor.deployment_type = editor.DeploymentType.CUSTOM
		editor._on_custom_zone_start()
		var vertex := centre + Vector2(half.x - 2, -half.y + 3)
		editor._handle_custom_zone_click(vertex)
		var zones: Dictionary = editor.get_custom_zone_data()
		var p1: Array = zones.get("player1_world", [])
		var p2: Array = zones.get("player2_world", [])
		assert_bool(p1.size() == 1 and p2.size() == 1).override_failure_message("%s: no mirrored zone point" % label).is_true()
		if p1.size() == 1 and p2.size() == 1:
			faults.append_array(_world_faults(p1[0], vertex, centre, half, label + " zone point"))
			faults.append_array(_world_faults(p2[0], 2.0 * centre - vertex, centre, half, label + " mirrored zone point"))
	assert_array(faults).override_failure_message("\n".join(faults)).is_empty()


func test_switching_the_unit_back_and_forth_leaves_the_table_unchanged() -> void:
	var dialog := _dialog([180, 120, 1])
	var layout: SetupLayout = dialog.layout
	layout.set_mirror(true)
	layout.choose("generated")
	var inches := dialog.chosen_inches()
	var cells: Dictionary = (layout.editor.grid_cells as Dictionary).duplicate()
	assert_int(cells.size()).is_greater(0)
	for i in 3:
		for unit in [0, 1]:
			dialog._unit_option.select(unit)
			dialog._on_units_changed(unit)
	assert_vector(dialog.chosen_inches()).is_equal(inches)
	assert_str(dialog._width_input.text).is_equal("180")
	assert_str(dialog._length_input.text).is_equal("120")
	assert_dict(layout.editor.grid_cells as Dictionary) \
		.override_failure_message("switching the unit laid out a new table").is_equal(cells)
