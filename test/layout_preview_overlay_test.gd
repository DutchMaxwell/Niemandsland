extends GdUnitTestSuite
## The overview map of "Prepare your table" (LayoutPreview on the layout step's rail) draws the setup the game will
## place: for every deployment type and table size (a centimetre size too) the drawn zones and objective rings equal
## the deployment-zone meshes and seize rings the table's own TerrainOverlay builds from the same editor, scaled into
## the picture; the Terrain / Zones toggle switches the view and keeps them.
## Red before: the picture drew only Front Line bands and fixed 6 px objective marks, and had no toggle.

const IN2M := 0.0254
const CM_PER_FT := 30.48
## Half a pixel: the picture and the game agree when no drawn edge is off by more than this.
const TOLERANCE_PX := 0.5
const BOX := Vector2(660, 440)
## 72 x 48 in and 180 x 120 cm, in feet as the table setup hands them over.
const SIZES := [Vector2(6, 4), Vector2(180, 120) / CM_PER_FT]
const TYPES := [0, 1, 2]   # the editor's deployment types: none, Front Line, custom zones
## Objectives in table-centred inches as fractions of the half table: centre, a mirrored pair, one near a corner.
const OBJECTIVES := [Vector2(0, 0), Vector2(-0.5, -0.5), Vector2(0.5, 0.5), Vector2(0.8, -0.7)]
## Custom zone outlines as fractions of the half table; player 2 is player 1 turned half round.
const CUSTOM_P1 := [Vector2(-0.8, -1), Vector2(0.8, -1), Vector2(0.8, -0.5), Vector2(-0.5, -0.4)]


func _layout(feet: Vector2, type: int) -> SetupLayout:
	var layout: SetupLayout = auto_free(SetupLayout.new())
	add_child(layout)
	layout.set_table(feet, "gf")
	var editor := layout.editor
	var half := feet * 6.0
	var table_in: Array = []
	for f: Vector2 in OBJECTIVES:
		table_in.append(f * half)
	editor.set_objectives_from_table_inches(table_in)
	var centre := Vector2(editor._calculate_grid_dimensions()) * 3.0 / 2.0
	var p1: Array[Vector2] = []
	var p2: Array[Vector2] = []
	for f: Vector2 in CUSTOM_P1:
		p1.append(centre + f * half)
		p2.append(centre - f * half)
	editor.custom_zone_vertices_p1 = p1
	editor.custom_zone_vertices_p2 = p2
	layout.set_deployment(type)
	return layout


## What the game places, as main.gd hands it to the table's overlay: zones as XZ rects of their meshes (metres) and
## objectives as [centre (metres), seize-ring radius (metres)].
func _game(layout: SetupLayout) -> Dictionary:
	var editor := layout.editor
	var overlay: Node3D = auto_free(preload("res://scripts/terrain_overlay.gd").new())
	overlay.set("table_size_feet", editor.table_size_feet)
	add_child(overlay)
	var zone_data: Dictionary = editor.get_custom_zone_data()
	overlay.call("set_custom_zones", zone_data.player1_world, zone_data.player2_world)
	overlay.call("set_deployment_zones", editor.deployment_type)
	overlay.call("update_objectives", editor.get_objectives_for_overlay())
	var zones: Array[Rect2] = []
	for mesh: MeshInstance3D in overlay.get("deployment_zone_meshes"):
		var box := mesh.get_aabb()
		zones.append(Rect2(Vector2(box.position.x, box.position.z) + Vector2(mesh.position.x, mesh.position.z),
			Vector2(box.size.x, box.size.z)))
	var rings: Array = []
	for ring: MeshInstance3D in overlay.get("objective_ring_meshes"):
		rings.append([Vector2(ring.position.x, ring.position.z), ring.get_aabb().size.x / 2.0])
	return {"zones": zones, "rings": rings}


## A table-centred point in metres on the picture's board.
func _to_picture(m: Vector2, feet: Vector2, board: Rect2) -> Vector2:
	var per_inch := board.size.x / (feet.x * 12.0)
	return board.position + (m / IN2M + feet * 6.0) * per_inch


func _bounds(points: PackedVector2Array) -> Rect2:
	var r := Rect2(points[0], Vector2.ZERO)
	for p in points:
		r = r.expand(p)
	return r


func _faults(preview: LayoutPreview, layout: SetupLayout, label: String) -> Array[String]:
	var feet: Vector2 = layout.editor.table_size_feet
	var board := LayoutPreview.board_rect(feet, Rect2(Vector2.ZERO, preview.size))
	var per_inch := board.size.x / (feet.x * 12.0)
	var game := _game(layout)
	var drawn: Variant = preview.get("drawn")
	if not drawn is Dictionary:
		return ["%s: the picture keeps no record of its zones and objectives" % label]
	var faults: Array[String] = []
	var zones: Array = drawn.get("zones", [])
	if zones.size() != game.zones.size():
		faults.append("%s: %d zones drawn, the game places %d" % [label, zones.size(), game.zones.size()])
	for i in mini(zones.size(), game.zones.size()):
		var want := Rect2(_to_picture(game.zones[i].position, feet, board), game.zones[i].size / IN2M * per_inch)
		var got := _bounds(zones[i])
		if got.position.distance_to(want.position) > TOLERANCE_PX or got.end.distance_to(want.end) > TOLERANCE_PX:
			faults.append("%s: zone %d drawn %s, the game's %s" % [label, i, got, want])
	var rings: Array = drawn.get("objectives", [])
	if rings.size() != game.rings.size():
		faults.append("%s: %d objectives drawn, the game places %d" % [label, rings.size(), game.rings.size()])
	for i in mini(rings.size(), game.rings.size()):
		var centre := _to_picture(game.rings[i][0], feet, board)
		var radius: float = game.rings[i][1] / IN2M * per_inch
		if (rings[i][0] as Vector2).distance_to(centre) > TOLERANCE_PX or absf(float(rings[i][1]) - radius) > TOLERANCE_PX:
			faults.append("%s: objective %d drawn %s r %.2f, the game's %s r %.2f" % [label, i, rings[i][0], rings[i][1],
				centre, radius])
	return faults


func test_both_views_draw_the_games_zones_and_objectives_for_every_type_and_size() -> void:
	var faults: Array[String] = []
	for feet: Vector2 in SIZES:
		for type: int in TYPES:
			var layout := _layout(feet, type)
			var preview: LayoutPreview = auto_free(LayoutPreview.new())
			preview.size = BOX
			add_child(preview)
			preview.show_layout(layout)
			await get_tree().process_frame
			var label := "%.1fx%.1f ft type %d" % [feet.x, feet.y, type]
			faults.append_array(_faults(preview, layout, label + " terrain"))
			if not preview.has_method("set_view"):
				faults.append("%s: the picture has no Terrain / Zones toggle" % label)
				continue
			preview.call("set_view", 1)   # 1 = Zones (set/get/call: red on main without a parse error)
			await get_tree().process_frame
			assert_int(int(preview.get("view"))).is_equal(1)
			faults.append_array(_faults(preview, layout, label + " zones"))
			preview.call("set_view", 0)
			await get_tree().process_frame
			faults.append_array(_faults(preview, layout, label + " terrain again"))
	assert_array(faults).override_failure_message("\n".join(faults)).is_empty()


## The toggle is on the picture: two buttons, Terrain pressed first; a press on Zones switches the view.
func test_the_toggle_buttons_switch_the_view() -> void:
	var layout := _layout(Vector2(6, 4), 1)
	var preview: LayoutPreview = auto_free(LayoutPreview.new())
	preview.size = BOX
	add_child(preview)
	preview.show_layout(layout)
	var terrain := preview.find_child("ViewTerrain", true, false) as Button
	var zones := preview.find_child("ViewZones", true, false) as Button
	assert_object(terrain).override_failure_message("no Terrain button").is_not_null()
	assert_object(zones).override_failure_message("no Zones button").is_not_null()
	if terrain == null or zones == null:
		return
	assert_int(int(preview.get("view"))).is_equal(0)
	zones.pressed.emit()
	assert_int(int(preview.get("view"))).is_equal(1)
	terrain.pressed.emit()
	assert_int(int(preview.get("view"))).is_equal(0)


## nml-tbfa (acceptance 0.3.16): on a square board the Terrain / Zones switch stands over the board's grid, and a resting
## segment is 3 % white, so the grid's lines ran through "Zones" (red before: nothing opaque behind the switch).
func test_the_view_switch_stands_on_an_opaque_plate() -> void:
	var preview: LayoutPreview = auto_free(LayoutPreview.new())
	preview.size = Vector2(456, 456)
	add_child(preview)
	await get_tree().process_frame
	var zones := preview.find_child("ViewZones", true, false) as Button
	var plated := false
	var up := zones.get_parent()
	while up != preview:
		var box := (up as Control).get_theme_stylebox(&"panel") if up is PanelContainer else null
		plated = plated or (box is StyleBoxFlat and (box as StyleBoxFlat).bg_color.a >= 1.0
			and (up as Control).get_global_rect().encloses(zones.get_global_rect()))
		up = up.get_parent()
	assert_bool(plated).override_failure_message("no opaque plate behind the Terrain / Zones switch").is_true()
