extends GdUnitTestSuite
## Every aid the photo view can hide carries its photo_mark group from the moment it is built.

const Overlay := preload("res://scripts/terrain_overlay.gd")
const RangeRings := preload("res://scripts/range_ring_controller.gd")
const Cursor := preload("res://scripts/remote_cursor.gd")
const Avatar := preload("res://scripts/player_avatar.gd")
const ObjectManager := preload("res://scripts/object_manager.gd")


func _assert_marked(node: Node) -> void:
	assert_object(node).is_not_null()
	if node != null:
		(
			assert_bool(node.is_in_group(PhotoView.MARK_GROUP))
			. override_failure_message("%s is not marked" % node.name)
			. is_true()
		)


func _assert_tree_marked(root: Node) -> void:
	var visuals: Array = root.find_children("*", "VisualInstance3D", true, false)
	if root is VisualInstance3D:
		visuals.append(root)
	assert_array(visuals).is_not_empty()
	for visual in visuals:
		_assert_marked(visual)


func test_base_decor_ring_is_marked() -> void:
	var base := (
		auto_free(
			BaseDecor.build_base(false, false, 0.0, 0.0, 0.0125, Color(0.2, 0.4, 0.9), true, null)
		)
		as Node3D
	)
	_assert_marked(base.get_node("AffiliationRing"))


func test_player_avatar_and_remote_cursor_are_marked() -> void:
	var avatar := auto_free(Avatar.new()) as Node3D
	add_child(avatar)
	var cursor := auto_free(Cursor.new()) as Node3D
	add_child(cursor)
	cursor.setup(2, Color.RED)
	_assert_tree_marked(avatar)
	_assert_tree_marked(cursor)


func test_range_ring_and_marker_token_are_marked() -> void:
	var c := auto_free(RangeRings.new()) as Node3D
	add_child(c)
	var model_node := auto_free(Node3D.new()) as Node3D
	add_child(model_node)
	c.set_range_for(model_node, 0)
	_assert_tree_marked(model_node.get_node("RangeRing"))

	var radial: RadialMenuController = auto_free(RadialMenuController.new())
	var unit := GameUnit.new()
	unit.unit_properties = {"base_size_round": 32}
	var model := ModelInstance.new()
	model.node = auto_free(Node3D.new()) as Node3D
	add_child(model.node)
	model.unit = unit
	unit.models.append(model)
	radial._render_marker_token(model, unit, "Pinned", Color.BLUE, true)
	_assert_tree_marked(model.node.get_node(radial._marker_token_name("Pinned")))


func test_ambush_scout_band_is_marked() -> void:
	var m: OPRArmyManager = auto_free(OPRArmyManager.new())
	var tray := auto_free(Node3D.new()) as Node3D
	m._add_ambush_scout_band(tray, Vector2(0.81, 0.81), Color.GRAY)
	_assert_tree_marked(tray)


func test_terrain_overlay_aids_are_marked() -> void:
	var overlay := auto_free(Overlay.new()) as Node3D
	add_child(overlay)
	overlay.table_size_feet = Vector2(6.0, 4.0)
	overlay.set_deployment_zones(Overlay.DeploymentType.FRONT_LINE)
	for zone in overlay.deployment_zone_meshes:
		_assert_tree_marked(zone)
	overlay.set_style_zones(DeploymentCatalog.get_style("centre_disc_12"))
	for zone in overlay.deployment_zone_meshes:
		_assert_tree_marked(zone)
	overlay.custom_zone_player1 = (
		[Vector3(-0.3, 0, -0.5), Vector3(0.3, 0, -0.5), Vector3(0.0, 0, -0.2)] as Array[Vector3]
	)
	overlay.set_deployment_zones(Overlay.DeploymentType.CUSTOM)
	for zone in overlay.deployment_zone_meshes:
		_assert_tree_marked(zone)
	overlay.show_scout_phase_overlay(true, 9.0, 0.0, [])
	_assert_tree_marked(overlay)
	overlay.update_overlay({Vector2i.ZERO: Overlay.TerrainType.RUINS}, Vector2(6, 4), 0.0)
	for mesh in overlay.overlay_meshes:
		_assert_marked(mesh)
	overlay.update_objectives([Vector3.ZERO], [0])
	_assert_tree_marked(overlay)


func test_object_manager_measurement_aids_are_marked() -> void:
	var om := auto_free(ObjectManager.new()) as Node3D
	add_child(om)
	om._create_measure_line()
	_assert_marked(om._measure_line)
	_assert_marked(om._measure_label)
	om._create_drag_line()
	_assert_marked(om._drag_line)
	_assert_marked(om._drag_label)
	om.select_objects([om.spawn_miniature(Vector3.ZERO, false)])
	om._show_rotation_label(45.0)
	_assert_marked(om._rotation_label)
	om._hide_rotation_label()
