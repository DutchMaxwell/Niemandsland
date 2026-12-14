extends GdUnitTestSuite
## Base-anchored range rings: pure geometry/colour/cycle helpers + per-model ring state.
## Pure logic — instantiates nodes but needs no rendering.

const RangeRingScript := preload("res://scripts/range_ring_controller.gd")


func _controller() -> RangeRingController:
	var c: RangeRingController = auto_free(RangeRingScript.new())
	add_child(c)
	return c


func _model() -> Node3D:
	var n: Node3D = auto_free(Node3D.new())
	add_child(n)
	return n


# === pure helpers ===

func test_base_radius_round() -> void:
	# 40 mm round base → 20 mm radius = 0.02 m
	assert_float(_controller().base_radius_for_props({"base_size_round": 40})).is_equal_approx(0.02, 0.0001)


func test_base_radius_oval_average() -> void:
	# oval 60 × 35 → (60+35)/4 mm = 23.75 mm = 0.02375 m
	assert_float(_controller().base_radius_for_props(
			{"base_is_oval": true, "base_width_mm": 60, "base_depth_mm": 35})).is_equal_approx(0.02375, 0.0001)


func test_base_radius_default_when_empty() -> void:
	assert_float(_controller().base_radius_for_props({})).is_equal_approx(0.016, 0.0001)


func test_ring_outer_radius_adds_range() -> void:
	# 32 mm base (0.016) + 6" (0.1524) = 0.1684 m
	assert_float(_controller().ring_outer_radius_for_props({}, 6)).is_equal_approx(0.016 + 6 * 0.0254, 0.0001)


func test_color_by_player_id() -> void:
	assert_bool(_controller().color_for_props({"player_id": 2}) == OPRArmyManager.PLAYER_COLORS[2]).is_true()


func test_color_neutral_without_player() -> void:
	assert_bool(_controller().color_for_props({}) == RangeRingController.NEUTRAL_COLOR).is_true()


func test_cycle_next_index_progression() -> void:
	var c := _controller()
	assert_int(c.cycle_next_index(-1)).is_equal(0)  # off → first (3")
	assert_int(c.cycle_next_index(0)).is_equal(1)
	assert_int(c.cycle_next_index(4)).is_equal(5)   # → last (24")
	assert_int(c.cycle_next_index(5)).is_equal(-1)  # last → off


# === per-model ring state ===

func test_cycle_turns_on_then_wraps_off() -> void:
	var c := _controller()
	var m := _model()
	c.cycle([m])
	assert_int(c.current_range_inches(m)).is_equal(3)  # off → 3"
	assert_int(c.active_count()).is_equal(1)
	assert_object(m.get_node_or_null("RangeRing")).is_not_null()
	# six more steps walk 3→6→9→12→18→24→off
	for i in range(6):
		c.cycle([m])
	assert_int(c.current_range_inches(m)).is_equal(0)
	assert_int(c.active_count()).is_equal(0)
	assert_object(m.get_node_or_null("RangeRing")).is_null()


func test_set_range_rebuilds_single_ring() -> void:
	var c := _controller()
	var m := _model()
	c.set_range_for(m, 0)
	c.set_range_for(m, 2)  # 9"
	assert_int(c.current_range_inches(m)).is_equal(9)
	var count := 0
	for child in m.get_children():
		if child.name == "RangeRing":
			count += 1
	assert_int(count).is_equal(1)  # rebuilt, not stacked


func test_clear_all() -> void:
	var c := _controller()
	var a := _model()
	var b := _model()
	c.set_range_for(a, 0)
	c.set_range_for(b, 1)
	c.clear_all()
	assert_int(c.active_count()).is_equal(0)
	assert_object(a.get_node_or_null("RangeRing")).is_null()
	assert_object(b.get_node_or_null("RangeRing")).is_null()

func _labels(nodes: Array, ring: String) -> Array:
	var labels := []
	for model in nodes:
		var root: Node = model.get_node(ring)
		assert_int(root.find_children("*", "MeshInstance3D", false, false).size()).is_equal(1)
		labels.append_array(root.find_children("*", "Label3D", false, false))
	return labels


func test_preview_marks_the_back_edge_once_per_unit_and_keeps_each_ring() -> void:
	var c := _controller()
	var a := _model()
	var b := _model()
	var other := _model()
	var unit := GameUnit.new()
	a.set_meta("game_unit", unit)
	var instance := ModelInstance.new()
	instance.unit = unit
	b.set_meta("model_instance", instance)
	other.set_meta("game_unit", GameUnit.new())
	a.rotation.y = 1.4
	b.rotation.y = 1.4
	b.position.z = 0.0381
	c.show_spell_preview([a, b, other], 12)
	var labels := _labels([a, b], "SpellRangePreview")
	assert_int(labels.size()).is_equal(1)
	var label: Label3D = labels[0]
	assert_str(label.text).is_equal("12\"")
	var radius := c.ring_outer_radius_for_props({}, 12)
	for model in [a, b]:
		var delta: Vector3 = label.global_position - model.global_position
		delta.y = 0
		assert_float(delta.dot(model.basis.z)).is_less(0.0)
		assert_float(delta.length()).is_greater(radius - 0.0001)
	assert_float(Vector2(label.position.x, label.position.z).length()).is_equal_approx(radius, 0.0001)
	var single := _labels([other], "SpellRangePreview")
	assert_int(single.size()).is_equal(1)
	assert_vector(single[0].position).is_equal_approx(Vector3(0, 0.025, radius), Vector3.ONE * 0.0001)


func test_manual_labels_split_by_distance_and_survive_preview_and_clear() -> void:
	var c := _controller()
	var a := _model()
	var b := _model()
	var unit := GameUnit.new()
	a.set_meta("game_unit", unit)
	b.set_meta("game_unit", unit)
	c.cycle([a, b])
	c.show_spell_preview([a, b], 6)
	var labels := _labels([a, b], "RangeRing")
	assert_int(labels.size()).is_equal(1)
	assert_str(labels[0].text).is_equal("3\"")
	assert_float(labels[0].position.z).is_less(0.0)
	c.clear_spell_preview()
	c.cycle([b])
	assert_str(a.get_node("RangeRing/RangeLabel").text).is_equal("3\"")
	assert_str(b.get_node("RangeRing/RangeLabel").text).is_equal("6\"")
	c.cycle([a])
	var merged := _labels([a, b], "RangeRing")
	assert_int(merged.size()).is_equal(1)
	var owner: Node3D = merged[0].get_parent().get_parent()
	c.clear(owner)
	var last := b if owner == a else a
	assert_float(last.get_node("RangeRing/RangeLabel").position.z).is_equal_approx(0.1684, 0.0001)

func test_remaining_model_keeps_both_labels_when_the_label_owner_leaves() -> void:
	var c := _controller()
	var a := _model()
	var b := _model()
	var unit := GameUnit.new()
	a.set_meta("game_unit", unit)
	b.set_meta("game_unit", unit)
	c.cycle([a, b])
	c.show_spell_preview([a, b], 12)
	var owner: Node3D = _labels([a, b], "RangeRing")[0].get_parent().get_parent()
	var last := b if owner == a else a
	owner.free()
	assert_int(c.active_count()).is_equal(1)
	assert_int(_labels([last], "RangeRing").size()).is_equal(1)
	assert_int(_labels([last], "SpellRangePreview").size()).is_equal(1)
