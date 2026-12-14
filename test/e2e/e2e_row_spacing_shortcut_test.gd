extends GdUnitTestSuite
## E2E — Row-arrangement spacing shortcuts (+/- after 1-9, #4643).
## After a row key (1-9), +/- steps the base-edge gap in 1/4" increments from 0" (base contact)
## up to 1" (the OPR coherency limit), remembered per unit until changed. Preserves unit centres,
## never overlaps bases, handles mixed bases (incl. joined Heroes and rotated ovals), respects
## modal/text-focus guards, and retains play-time movement gates, costs, and no-gain clamping.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _make_models_unit(
	pid: int, unit_name: String, positions: Array, base_props: Dictionary = {}
) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	for k in base_props:
		u.unit_properties[k] = base_props[k]
	for m in u.models:
		var mi := m as ModelInstance
		mi.node.set_meta("model_instance", mi)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _select_units(units: Array) -> Array[Node3D]:
	var om: Node3D = _main.object_manager
	om.deselect_all()
	var nodes: Array[Node3D] = []
	for u in units:
		for m in (u as GameUnit).models:
			var n: Node3D = (m as ModelInstance).node
			om._selected_objects.append(n)
			nodes.append(n)
	return nodes


func _centroid_xz(nodes: Array[Node3D]) -> Vector2:
	var sum := Vector2.ZERO
	for n in nodes:
		sum += Vector2(n.global_position.x, n.global_position.z)
	return sum / float(nodes.size())


func _shapes(nodes: Array[Node3D]) -> Array:
	var out: Array = []
	for n in nodes:
		var mi: ModelInstance = UnitUtils.get_model_instance(n)
		out.append(SeparationChecker.shape_for_model(mi))
	return out


func _min_pair_gap_in(nodes: Array[Node3D]) -> float:
	var shapes := _shapes(nodes)
	var best := INF
	for i in range(shapes.size()):
		for j in range(i + 1, shapes.size()):
			best = minf(best, SeparationChecker.edge_distance(shapes[i], shapes[j]))
	return best


func _adjacent_gap_in(a: Node3D, b: Node3D) -> float:
	return SeparationChecker.edge_distance(
		SeparationChecker.shape_for_model(UnitUtils.get_model_instance(a)),
		SeparationChecker.shape_for_model(UnitUtils.get_model_instance(b))
	)


func _press_key(keycode: int, shift: bool = false, ctrl: bool = false) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	ev.shift_pressed = shift
	ev.ctrl_pressed = ctrl
	_main.get_viewport().push_input(ev)
	await _runner.simulate_frames(2)


func test_minus_tightens_to_base_contact_and_clamps_without_overlap(timeout := 120000) -> void:
	var u := _make_models_unit(
		1,
		"Compact",
		[
			Vector3(0.0, 0, 0.0),
			Vector3(0.06, 0, 0.0),
			Vector3(0.12, 0, 0.0),
			Vector3(0.18, 0, 0.0),
			Vector3(0.24, 0, 0.0),
		],
		{"base_size_round": 32}
	)
	var nodes := _select_units([u])
	var om: Node3D = _main.object_manager
	om.arrange_selected_in_rows(1)
	var default_gap := _adjacent_gap_in(nodes[0], nodes[1])
	assert_float(default_gap).is_equal_approx(0.25, 0.02)

	assert_bool(om.adjust_row_spacing(-1)).is_true()
	var contact_gap := _adjacent_gap_in(nodes[0], nodes[1])
	assert_float(contact_gap).is_equal_approx(0.0, 0.01)
	assert_float(_min_pair_gap_in(nodes)).is_greater_equal(0.0)
	assert_bool(CoherencyChecker.check_unit_coherency(u).valid).is_true()

	var at_min: Array = nodes.map(func(n: Node3D) -> Vector3: return n.global_position)
	assert_bool(om.adjust_row_spacing(-1)).is_true()
	assert_array(nodes.map(func(n: Node3D) -> Vector3: return n.global_position)).is_equal(at_min)
	assert_float(_min_pair_gap_in(nodes)).is_greater_equal(0.0)


func test_plus_widens_in_quarter_inch_steps_up_to_one_inch_coherency_limit(
	timeout := 120000
) -> void:
	var u := _make_models_unit(
		1,
		"Spaced",
		[
			Vector3(0.0, 0, 0.0),
			Vector3(0.04, 0, 0.0),
			Vector3(0.08, 0, 0.0),
			Vector3(0.12, 0, 0.0),
			Vector3(0.16, 0, 0.0),
			Vector3(0.20, 0, 0.0),
		],
		{"base_size_round": 32}
	)
	var nodes := _select_units([u])
	var om: Node3D = _main.object_manager
	om.arrange_selected_in_rows(2)
	assert_bool(om.adjust_row_spacing(-1)).is_true()  # 0.00"

	for expected in [0.25, 0.50, 0.75, 1.00]:
		assert_bool(om.adjust_row_spacing(1)).is_true()
		# Within row 0 (0-1, 1-2) and across rows (0-3)
		assert_float(_adjacent_gap_in(nodes[0], nodes[1])).is_equal_approx(expected, 0.01)
		assert_float(_adjacent_gap_in(nodes[1], nodes[2])).is_equal_approx(expected, 0.01)
		assert_float(_adjacent_gap_in(nodes[0], nodes[3])).is_equal_approx(expected, 0.01)
		assert_float(_min_pair_gap_in(nodes)).is_greater_equal(0.0)
		var coh := CoherencyChecker.check_unit_coherency(u)
		(
			assert_bool(coh.valid)
			. override_failure_message(
				'coherency failed at %.2f" gap: %s' % [expected, str(coh.issues)]
			)
			. is_true()
		)

	# Clamped at 1.00": further '+' must not widen beyond 1" coherency.
	var at_max: Array = nodes.map(func(n: Node3D) -> Vector3: return n.global_position)
	assert_bool(om.adjust_row_spacing(1)).is_true()
	assert_array(nodes.map(func(n: Node3D) -> Vector3: return n.global_position)).is_equal(at_max)
	assert_bool(CoherencyChecker.check_unit_coherency(u).valid).is_true()


func test_centre_preserved_across_rows_and_spacing_steps(timeout := 120000) -> void:
	var u := _make_models_unit(
		1,
		"Centred",
		[
			Vector3(-0.20, 0, 0.10),
			Vector3(-0.10, 0, 0.14),
			Vector3(0.02, 0, 0.08),
			Vector3(0.11, 0, 0.22),
			Vector3(0.27, 0, 0.16),
		],
		{"base_size_round": 32}
	)
	var nodes := _select_units([u])
	var centre_before := _centroid_xz(nodes)
	var om: Node3D = _main.object_manager

	for rows in [1, 2, 3]:
		om.arrange_selected_in_rows(rows)
		assert_float(_centroid_xz(nodes).distance_to(centre_before)).is_less(0.0005)
		for delta in [-1, 1, 1, 1, 1, -1, -1]:
			om.adjust_row_spacing(delta)
			assert_float(_centroid_xz(nodes).distance_to(centre_before)).is_less(0.0005)


func test_gap_is_remembered_per_unit_until_changed(timeout := 120000) -> void:
	var unit_a := _make_models_unit(
		1,
		"UnitA",
		[Vector3(0.0, 0, 0.0), Vector3(0.05, 0, 0.0), Vector3(0.10, 0, 0.0), Vector3(0.15, 0, 0.0)],
		{"base_size_round": 32}
	)
	var unit_b := _make_models_unit(
		1,
		"UnitB",
		[Vector3(0.0, 0, 0.4), Vector3(0.05, 0, 0.4), Vector3(0.10, 0, 0.4), Vector3(0.15, 0, 0.4)],
		{"base_size_round": 32}
	)
	var om: Node3D = _main.object_manager

	# Unit A: 2 rows, tighten to base contact (0.00").
	var nodes_a := _select_units([unit_a])
	om.arrange_selected_in_rows(2)
	om.adjust_row_spacing(-1)
	assert_float(_adjacent_gap_in(nodes_a[0], nodes_a[1])).is_equal_approx(0.0, 0.01)

	# Unit B: independent default (0.25"), widen to 0.75".
	var nodes_b := _select_units([unit_b])
	om.arrange_selected_in_rows(1)
	assert_float(_adjacent_gap_in(nodes_b[0], nodes_b[1])).is_equal_approx(0.25, 0.02)
	om.adjust_row_spacing(1)
	om.adjust_row_spacing(1)
	assert_float(_adjacent_gap_in(nodes_b[0], nodes_b[1])).is_equal_approx(0.75, 0.01)

	# Return to Unit A and press a new row count (1): remembered 0.00" persists.
	_select_units([unit_a])
	om.arrange_selected_in_rows(1)
	assert_float(_adjacent_gap_in(nodes_a[0], nodes_a[1])).is_equal_approx(0.0, 0.01)

	# Return to Unit B and press 2 rows: remembered 0.75" persists.
	_select_units([unit_b])
	om.arrange_selected_in_rows(2)
	assert_float(_adjacent_gap_in(nodes_b[0], nodes_b[1])).is_equal_approx(0.75, 0.01)


func test_plus_minus_inactive_before_row_key_and_after_arrow(timeout := 120000) -> void:
	var u := _make_models_unit(
		1,
		"Idle",
		[Vector3(0.0, 0, 0.0), Vector3(0.07, 0, 0.02), Vector3(0.14, 0, -0.01)],
		{"base_size_round": 32}
	)
	var nodes := _select_units([u])
	var initial: Array = nodes.map(func(n: Node3D) -> Vector3: return n.global_position)
	var om: Node3D = _main.object_manager

	assert_bool(om.adjust_row_spacing(-1)).is_false()
	assert_bool(om.adjust_row_spacing(1)).is_false()
	assert_array(nodes.map(func(n: Node3D) -> Vector3: return n.global_position)).is_equal(initial)

	# After a row key then Shift+A (arrow), +/- stops acting until a row key is pressed again.
	om.arrange_selected_in_rows(1)
	om.arrange_selected_arrow()
	var after_arrow: Array = nodes.map(func(n: Node3D) -> Vector3: return n.global_position)
	assert_bool(om.adjust_row_spacing(-1)).is_false()
	(
		assert_array(nodes.map(func(n: Node3D) -> Vector3: return n.global_position))
		. is_equal(after_arrow)
	)


func test_mixed_bases_and_rotated_ovals_never_overlap_and_stay_coherent(timeout := 120000) -> void:
	# Sub-case A: 4x 32 mm troops + 1x 60 mm joined Hero (mixed round bases).
	var host := _make_models_unit(
		1,
		"Troops",
		[
			Vector3(0.0, 0, 0.0),
			Vector3(0.05, 0, 0.0),
			Vector3(0.10, 0, 0.0),
			Vector3(0.15, 0, 0.0),
		],
		{"base_size_round": 32}
	)
	var hero := _make_models_unit(1, "BigHero", [Vector3(0.22, 0, 0.0)], {"base_size_round": 60})
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]

	var mixed_nodes := _select_units([host, hero])
	var mixed_centre := _centroid_xz(mixed_nodes)
	var om: Node3D = _main.object_manager

	for rows in [1, 2]:
		om.arrange_selected_in_rows(rows)
		# Step down to 0.00" (base contact)
		for _i in range(4):
			om.adjust_row_spacing(-1)
		assert_float(_min_pair_gap_in(mixed_nodes)).is_greater_equal(0.0)
		assert_float(_centroid_xz(mixed_nodes).distance_to(mixed_centre)).is_less(0.0005)
		assert_bool(CoherencyChecker.check_unit_coherency(host).valid).is_true()

		# Step up to 1.00" (coherency max)
		for _i in range(4):
			om.adjust_row_spacing(1)
		assert_float(_min_pair_gap_in(mixed_nodes)).is_greater_equal(0.0)
		assert_float(_centroid_xz(mixed_nodes).distance_to(mixed_centre)).is_less(0.0005)
		var coh_mixed := CoherencyChecker.check_unit_coherency(host)
		(
			assert_bool(coh_mixed.valid)
			. override_failure_message(
				'mixed bases (%d rows) broke coherency at 1": %s' % [rows, str(coh_mixed.issues)]
			)
			. is_true()
		)

	# Sub-case B: 4x 60x35 mm oval cavalry bases rotated 90 deg (yaw = PI/2).
	var ovals := _make_models_unit(
		1,
		"Bikers",
		[
			Vector3(0.0, 0, 0.5),
			Vector3(0.08, 0, 0.5),
			Vector3(0.16, 0, 0.5),
			Vector3(0.24, 0, 0.5),
		],
		{"base_is_oval": true, "base_width_mm": 60, "base_depth_mm": 35}
	)
	for m in ovals.models:
		(m as ModelInstance).node.rotation.y = PI * 0.5
	var oval_nodes := _select_units([ovals])
	var oval_centre := _centroid_xz(oval_nodes)

	om.arrange_selected_in_rows(2)
	om.adjust_row_spacing(-1)  # 0.00" base contact
	assert_float(_min_pair_gap_in(oval_nodes)).is_greater_equal(0.0)
	assert_float(_adjacent_gap_in(oval_nodes[0], oval_nodes[1])).is_equal_approx(0.0, 0.01)
	assert_float(_adjacent_gap_in(oval_nodes[0], oval_nodes[2])).is_equal_approx(0.0, 0.01)
	assert_float(_centroid_xz(oval_nodes).distance_to(oval_centre)).is_less(0.0005)
	assert_bool(CoherencyChecker.check_unit_coherency(ovals).valid).is_true()

	for _i in range(4):
		om.adjust_row_spacing(1)  # 1.00" max
	assert_float(_min_pair_gap_in(oval_nodes)).is_greater_equal(0.0)
	assert_float(_adjacent_gap_in(oval_nodes[0], oval_nodes[1])).is_equal_approx(1.0, 0.01)
	assert_float(_adjacent_gap_in(oval_nodes[0], oval_nodes[2])).is_equal_approx(1.0, 0.01)
	assert_bool(CoherencyChecker.check_unit_coherency(ovals).valid).is_true()


func test_main_keyboard_shortcuts_and_modal_guards(timeout := 120000) -> void:
	var u := _make_models_unit(
		1,
		"Keys",
		[Vector3(0.0, 0, 0.0), Vector3(0.05, 0, 0.0), Vector3(0.10, 0, 0.0), Vector3(0.15, 0, 0.0)],
		{"base_size_round": 32}
	)
	var nodes := _select_units([u])

	# Row key '2' then '-' (KEY_MINUS) -> 0.00"
	await _press_key(KEY_2)
	assert_float(_adjacent_gap_in(nodes[0], nodes[1])).is_equal_approx(0.25, 0.02)
	await _press_key(KEY_MINUS)
	assert_float(_adjacent_gap_in(nodes[0], nodes[1])).is_equal_approx(0.0, 0.01)

	# German '+', US '=' (shifted '+'), Numpad '+' -> 0.25", 0.50", 0.75"
	await _press_key(KEY_PLUS)
	assert_float(_adjacent_gap_in(nodes[0], nodes[1])).is_equal_approx(0.25, 0.01)
	await _press_key(KEY_EQUAL, true)
	assert_float(_adjacent_gap_in(nodes[0], nodes[1])).is_equal_approx(0.50, 0.01)
	await _press_key(KEY_KP_ADD)
	assert_float(_adjacent_gap_in(nodes[0], nodes[1])).is_equal_approx(0.75, 0.01)

	# Numpad '-' -> 0.50"
	await _press_key(KEY_KP_SUBTRACT)
	assert_float(_adjacent_gap_in(nodes[0], nodes[1])).is_equal_approx(0.50, 0.01)

	# Modal dialog open (wounds_dialog): +/- must not change row spacing behind the dialog.
	var wd = _main.radial_menu_controller.wounds_dialog
	if wd != null:
		wd.visible = true
		var before_modal := _adjacent_gap_in(nodes[0], nodes[1])
		await _press_key(KEY_PLUS)
		await _press_key(KEY_MINUS)
		assert_float(_adjacent_gap_in(nodes[0], nodes[1])).is_equal_approx(before_modal, 0.001)
		wd.visible = false

	# ControlsOverlay lists + / - in the Unit group and renders both '+' and '-' key caps.
	assert_str(ControlsOverlay.group_of("+ / -")).is_equal("Unit")
	var overlay := ControlsOverlay.new()
	overlay.build(_main.get_node("UI/HUD"), _main.get_node("UI/HUD/InfoLabel") as Label)
	overlay.open()
	var cap_texts: Array[String] = []
	for r: Node in overlay.root.find_children("*", "HBoxContainer", true, false):
		if r.has_meta(&"keys") and String(r.get_meta(&"keys")) == "+ / -":
			for lbl in r.find_children("*", "Label", true, false):
				cap_texts.append((lbl as Label).text)
	overlay.root.queue_free()
	(
		assert_bool("+" in cap_texts and "-" in cap_texts)
		. override_failure_message(
			"expected + and - key caps in ControlsOverlay, got %s" % str(cap_texts)
		)
		. is_true()
	)


func test_play_time_movement_gate_cost_and_no_gain_clamp_retained(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var u := _make_models_unit(
		1,
		"Marchers",
		[Vector3(0.0, 0, 0.0), Vector3(0.05, 0, 0.0), Vector3(0.10, 0, 0.0), Vector3(0.15, 0, 0.0)],
		{"base_size_round": 32}
	)
	var foe := _make_models_unit(2, "Enemy", [Vector3(0.35, 0, 0.0)], {"base_size_round": 32})
	var nodes := _select_units([u])
	var om: Node3D = _main.object_manager

	# Un-activated unit: row key + +/- must both be blocked by _drag_gate.
	var before_act: Array = nodes.map(func(n: Node3D) -> Vector3: return n.global_position)
	om.arrange_selected_in_rows(1)
	assert_bool(om.adjust_row_spacing(-1)).is_false()
	(
		assert_array(nodes.map(func(n: Node3D) -> Vector3: return n.global_position))
		. is_equal(before_act)
	)

	# Activated unit: +/- moves models, logs formation drops in the movement ledger, and clamps
	# any model that would gain ground toward the enemy.
	await E2EBoot.start_activation(_main, u)
	om.arrange_selected_in_rows(1)
	var right_node := nodes[3]
	var gap_to_foe_before := right_node.global_position.distance_to(
		(foe.models[0] as ModelInstance).node.global_position
	)
	var ledger_before: int = _main.move_trails.ledger.entries_for_unit(u.unit_id).size()
	assert_bool(om.adjust_row_spacing(1)).is_true()
	assert_bool(om.adjust_row_spacing(1)).is_true()
	assert_bool(om.adjust_row_spacing(1)).is_true()  # widen to 1.00"
	assert_int(_main.move_trails.ledger.entries_for_unit(u.unit_id).size()).is_greater(
		ledger_before
	)
	(
		assert_float(
			right_node.global_position.distance_to(
				(foe.models[0] as ModelInstance).node.global_position
			)
		)
		. is_greater_equal(gap_to_foe_before - 0.002)
	)
