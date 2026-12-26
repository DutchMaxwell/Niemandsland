extends GdUnitTestSuite
## The tutorial's movement cap step takes ObjectManager's shipped four-argument movement_capped
## signal, every seam handler fits its signal, and lesson T-06's objective step is completable
## from the tutorial board through the real right-click and radial menu. Next Round with those
## three neutral markers writes only its usual line.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const BOARD := "res://assets/tutorial/tutorial_board.nml"

var _root_before: Array
var _runner: GdUnitSceneRunner
var main: Node


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	main = null
	_runner = null


func _director_refs() -> Dictionary:
	var start := main.get_node("UI/HUD/LeftPanelScroll").find_child("StartGameButton", true, false) as Button
	var terrain_btn: Button = null
	for node in main.find_children("*", "Button", true, false):
		var button := node as Button
		if button.text == "Terrain Mode":
			terrain_btn = button
			break
	var rmc: RadialMenuController = main.radial_menu_controller
	return {
		"object_manager": main.object_manager,
		"camera_pivot": main.camera_pivot,
		"dice_tray": main.dice_roller_control,
		"dice_panel": main.get_node("UI/HUD/DiceRollerPanel"),
		"hamburger": main.hamburger_button,
		"left_panel": main.left_panel_scroll,
		"import_button": main.import_opr_btn,
		"import_dialog": main.opr_import_dialog,
		"unit_dock": main.unit_dock,
		"radial_controller": rmc,
		"army_manager": main.opr_army_manager,
		"undo_manager": main.undo_manager,
		"start_game_button": start,
		"pinned_rulers": main.pinned_rulers,
		"range_rings": main.range_ring_controller,
		"dice_controls_source": main,
		"quick_roll_button": main.quick_roll_button,
		"radial_menu": rmc.radial_menu,
		"wounds_dialog": rmc.wounds_dialog,
		"casts_dialog": rmc.casts_dialog,
		"marker_dialog": rmc.marker_dialog,
		"table": main.table,
		"map_layout": main.map_layout_editor,
		"terrain_mode_btn": terrain_btn,
	}


func _new_director() -> TutorialDirector:
	var director := auto_free(TutorialDirector.new()) as TutorialDirector
	main.add_child(director)
	director.setup(_director_refs())
	return director


func _assert_director_seam_arities(director: TutorialDirector) -> void:
	var checked := 0
	var bad: Array[String] = []
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node != null and is_instance_valid(node):
			for entry in node.get_incoming_connections():
				var callable: Callable = entry["callable"]
				if callable.get_object() != director:
					continue
				var sig: Signal = entry["signal"]
				var signal_args := -1
				for info in sig.get_object().get_signal_list():
					if StringName(info["name"]) == sig.get_name():
						signal_args = (info["args"] as Array).size()
						break
				if signal_args < 0:
					continue
				var accepts := callable.get_argument_count() + callable.get_bound_arguments_count()
				checked += 1
				if accepts < signal_args:
					bad.append("%s(%d args) -> %s(%d)" % [str(sig.get_name()), signal_args, callable.get_method(), accepts])
			for child in node.get_children():
				stack.append(child)
	assert_int(checked).override_failure_message("no signal is connected to the director").is_greater(0)
	assert_array(bad).override_failure_message("seam handlers do not fit their signals: " + " | ".join(bad)).is_empty()


func test_w7_cap_step_advances_on_the_four_argument_movement_capped_signal() -> void:
	var unit := Boot.make_unit(main, 1, "Rifles", [Vector3(-0.1, 0.0, 0.0)])
	main.opr_army_manager.game_units[unit.unit_id] = unit
	var director := _new_director()
	director.begin(null, "W7")
	await Boot.settle(get_tree())
	if String(director.flow.current_step().get("id", "")) == "start_game":
		main.opr_army_manager.start_game()
		await Boot.settle(get_tree())
	assert_str(String(director.flow.current_step().get("id", ""))) \
		.override_failure_message("fixture: W7 did not reach the trail step") \
		.is_equal("trail")
	var node: Node3D = (unit.models[0] as ModelInstance).node
	main.object_manager.selection_dropped.emit([{"node": node, "inches": 4.0}])
	assert_str(String(director.flow.current_step().get("id", ""))) \
		.override_failure_message("fixture: W7 did not reach the cap step") \
		.is_equal("cap")

	_assert_director_seam_arities(director)

	main.object_manager.movement_capped.emit(6.0, 6.0, true, "")
	await Boot.settle(get_tree())
	assert_str(String(director.flow.current_step().get("id", ""))) \
		.override_failure_message("the cap step stayed after the four-argument movement_capped signal") \
		.is_equal("spacing")


## E: every signal the director connects in _connect_seams must fit its handler's argument count.
## The real connections are walked from the live tree, so a new signal argument is caught here.
func test_every_connected_signal_fits_the_directors_handler() -> void:
	var director := _new_director()
	director.begin(null, "T-01")
	await Boot.settle(get_tree())
	_assert_director_seam_arities(director)


func test_t08_import_step_advances_on_the_three_argument_army_imported_signal() -> void:
	var dialog := main.opr_import_dialog as OPRImportDialog
	assert_object(dialog).override_failure_message("fixture: main has no import dialog").is_not_null()
	if dialog == null:
		return
	var director := _new_director()
	director.begin(null, "T-08")
	await Boot.settle(get_tree())
	var guard := 0
	while String(director.flow.current_step().get("id", "")) != "import" and guard < 10:
		director._force_complete_current_step()
		guard += 1
	assert_str(String(director.flow.current_step().get("id", ""))) \
		.override_failure_message("fixture: T-08 did not reach its import step").is_equal("import")
	var completed: Array[String] = []
	director.lesson_completed.connect(func(id: String) -> void: completed.append(id))

	dialog.army_imported.emit(OPRApiClient.OPRArmy.new(), 1, false)
	await Boot.settle(get_tree())
	assert_array(completed) \
		.override_failure_message("the import step did not complete lesson T-08 (step=%s)" % str(director.flow.current_step().get("id", ""))) \
		.is_equal(["T-08"])
	assert_str(String(director.flow.current_lesson().get("id", ""))) \
		.override_failure_message("the lesson did not end after the three-argument army_imported signal") \
		.is_equal("T-09a")


func _load_board() -> void:
	var err: int = await main.save_manager.load_game(BOARD)
	assert_int(err).override_failure_message("fixture: the tutorial board did not load").is_equal(OK)
	await Boot.settle(get_tree())


func _hit_point(node: Node3D) -> Vector2:
	var vp := main.get_viewport()
	var cam := vp.get_camera_3d()
	for dy in [0.0, 0.002, 0.005, 0.01, 0.02]:
		var pt := cam.unproject_position(node.global_position + Vector3(0.0, dy, 0.0))
		if not vp.get_visible_rect().has_point(pt):
			continue
		var from := cam.project_ray_origin(pt)
		var dir := cam.project_ray_normal(pt)
		var hit: Dictionary = main.get_world_3d().direct_space_state.intersect_ray(
			PhysicsRayQueryParameters3D.create(from, from + dir * 100.0))
		if hit.get("collider") == node:
			return pt
	return Vector2.INF


func _right_click_node(node: Node3D) -> bool:
	var pt := _hit_point(node)
	if pt == Vector2.INF:
		return false
	var vp := main.get_viewport()
	Boot.motion_canvas(vp, pt)
	await _runner.simulate_frames(1)
	var at := vp.get_screen_transform() * pt
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_RIGHT
		ev.pressed = pressed
		ev.position = at
		ev.global_position = at
		vp.push_input(ev)
	var menu: RadialMenu = main.radial_menu_controller.radial_menu
	var deadline := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < deadline and not menu.is_open():
		await get_tree().process_frame
	await _runner.simulate_frames(2)
	return menu.is_open()


func _menu_ids(menu: RadialMenu) -> Array:
	var out: Array = []
	for item in menu._items:
		out.append(str((item as RadialMenu.RadialMenuItem).id))
	for item in (menu.get("_tier") if menu.get("_tier") != null else []):
		out.append(str((item as RadialMenu.RadialMenuItem).id))
	return out


func _reach_point(menu: RadialMenu, id: String) -> Vector2:
	var n := menu._items.size()
	for i in n:
		if (menu._items[i] as RadialMenu.RadialMenuItem).id == id:
			var angle := -PI / 2.0 + i * TAU / n
			var local := menu._center_pos + Vector2(cos(angle), sin(angle)) * (menu.menu_radius + menu.center_radius) / 2.0
			return menu.get_global_transform_with_canvas() * local
	return Vector2.INF


func _pick(menu: RadialMenu, id: String) -> bool:
	if not _menu_ids(menu).has(id):
		return false
	var at := _reach_point(menu, id)
	if at == Vector2.INF:
		return false
	var vp := menu.get_viewport()
	Boot.motion_canvas(vp, at)
	await _runner.simulate_frames(1)
	Boot.click_canvas(vp, at, true)
	Boot.click_canvas(vp, at, false)
	await _runner.simulate_frames(3)
	return true


func test_the_objective_step_completes_from_a_right_click_and_owner_pick() -> void:
	await _load_board()
	assert_int(main.terrain_overlay.get_objectives().size()) \
		.override_failure_message("fixture: the loaded tutorial board has no objective markers").is_equal(3)
	var director := _new_director()
	director.begin(null, "T-06")
	await Boot.settle(get_tree())
	var guard := 0
	while String(director.flow.current_step().get("id", "")) != "objective" and guard < 20:
		director._force_complete_current_step()
		guard += 1
	assert_str(String(director.flow.current_step().get("id", ""))) \
		.override_failure_message("fixture: T-06 did not reach its objective step").is_equal("objective")
	var completed: Array[String] = []
	director.lesson_completed.connect(func(id: String) -> void: completed.append(id))

	var token: Node3D = null
	for candidate in get_tree().get_nodes_in_group("objective"):
		var node := candidate as Node3D
		if node != null and _hit_point(node) != Vector2.INF:
			token = node
			break
	assert_object(token) \
		.override_failure_message("no objective marker on the tutorial board is under a camera pick ray") \
		.is_not_null()
	if token == null:
		return
	var index := int(token.get_meta("objective_index", -1))
	assert_bool(await _right_click_node(token)) \
		.override_failure_message("right-clicking objective marker %d opened no radial menu" % (index + 1)).is_true()
	var menu: RadialMenu = main.radial_menu_controller.radial_menu
	if not menu.is_open():
		return
	assert_bool(await _pick(menu, "set_owner_1")) \
		.override_failure_message("the objective menu has no set_owner_1 entry: %s" % str(_menu_ids(menu))).is_true()
	await Boot.settle(get_tree())
	assert_array(completed) \
		.override_failure_message("the objective step did not complete lesson T-06 (step=%s)" % str(director.flow.current_step().get("id", ""))) \
		.is_equal(["T-06"])
	assert_str(String(director.flow.current_lesson().get("id", ""))) \
		.override_failure_message("the lesson did not end after the objective owner was set") \
		.is_equal("T-07")
	assert_int(main.terrain_overlay.get_objective_owner(index)) \
		.override_failure_message("objective %d kept its neutral owner" % (index + 1)) \
		.is_equal(1)


func test_next_round_with_three_neutral_markers_writes_only_its_usual_lines() -> void:
	await _load_board()
	assert_int(main.terrain_overlay.get_objectives().size()).is_equal(3)
	assert_array(main.terrain_overlay.get_objective_owners()).is_equal([0, 0, 0])
	var before: int = main.battle_log.entries().size()
	var next_button := main.get_node("UI/HUD/TopBar").items()["next"] as Button
	next_button.pressed.emit()
	await _runner.simulate_frames(2)
	var card: PromptCard = SoloHarness.action_confirm(main)
	assert_object(card).override_failure_message("Next Round opened no confirmation card").is_not_null()
	if card == null:
		return
	card.ok_button.pressed.emit()
	await _runner.simulate_frames(4)
	await Boot.settle(get_tree())
	var after: Array = main.battle_log.entries()
	var lines: Array[String] = []
	for i in range(before, after.size()):
		lines.append(str((after[i] as Dictionary).get("text", "")))
	assert_array(lines) \
		.override_failure_message("Next Round with three neutral markers wrote: %s" % str(lines)) \
		.is_equal(["— Round 2 —"])
	assert_int(main.opr_army_manager.current_round).is_equal(2)
	assert_array(main.terrain_overlay.get_objective_owners()).is_equal([0, 0, 0])
