extends GdUnitTestSuite
## The placement overlay's named layers (deploy-zone-overlays): each layer owns its meshes, a redraw replaces them, and
## clearing the Scout phase overlay leaves every other layer alone (the Scout sync clears at every phase change, which
## must not wipe a layer drawn for an Ambush arrival). The overlay is built without add_child(), so nothing renders.

const OverlayScript := preload("res://scripts/terrain_overlay.gd")
const OTHER := &"other_layer"


func _overlay() -> Node3D:
	return auto_free(OverlayScript.new())


## One 2" square as a layer geometry: one fill and one rim.
func _square() -> Dictionary:
	var s := 2.0 * OverlayScript.INCHES_TO_METERS
	var poly := PackedVector2Array([Vector2(0, 0), Vector2(s, 0), Vector2(s, s), Vector2(0, s)])
	return {"fills": [poly], "rims": [poly]}


func _draw(o: Node3D, layer: StringName, prefix: String) -> void:
	o.show_placement_layer(layer, _square(), prefix, OverlayScript.SCOUT_EXCLUSION_FILL_COLOR,
		OverlayScript.SCOUT_EXCLUSION_RIM_COLOR, OverlayScript.PHASE_OVERLAY_RIM_RISE_M, OverlayScript.SEIZE_RING_RENDER_PRIORITY)


func test_a_layer_holds_its_fill_and_rim_and_a_redraw_replaces_them() -> void:
	var o := _overlay()
	_draw(o, OTHER, "Other")
	_draw(o, OTHER, "Other")
	var meshes: Array[MeshInstance3D] = o.placement_layer_meshes(OTHER)
	assert_int(meshes.size()).override_failure_message("one fill + one rim after two draws, got %d" % meshes.size()).is_equal(2)
	assert_str(String(meshes[0].name)).is_equal("OtherFill_0")
	assert_str(String(meshes[1].name)).is_equal("OtherRim_0")
	assert_int(o.get_child_count()).override_failure_message("the first draw's meshes must leave the overlay").is_equal(2)


func test_clearing_the_scout_overlay_keeps_other_layers() -> void:
	var o := _overlay()
	_draw(o, OTHER, "Other")
	_draw(o, OverlayScript.PLACEMENT_SCOUT_GAP, "ScoutExcl")
	assert_int(o.scout_overlay_meshes.size()).is_equal(2)
	o.clear_scout_phase_overlay()
	assert_array(o.scout_overlay_meshes).is_empty()
	assert_int(o.placement_layer_meshes(OTHER).size()).override_failure_message("another layer must survive the Scout clear").is_equal(2)
	o.clear_placement_layer(OTHER)
	assert_array(o.placement_layer_meshes(OTHER)).is_empty()
	assert_int(o.get_child_count()).is_equal(0)
