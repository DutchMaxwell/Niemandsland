extends GdUnitTestSuite
## The tutorial's movement cap step takes ObjectManager's shipped four-argument movement_capped
## signal, every seam handler fits its signal, and lesson T-06's objective step is completable
## from the tutorial board through the real right-click and radial menu. Next Round with those
## three neutral markers writes only its usual line.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const BOARD := "res://assets/tutorial/tutorial_board.nml"


class FakeNet extends "res://test/support/presence_stub_net.gd":
	signal remote_army_header_received(player_id: int, army_name: String, unit_count: int)
	signal remote_army_unit_received(unit_data: Dictionary, objects_data: Array, player_id: int)
	signal remote_army_complete_received(player_id: int, rule_descriptions: Dictionary, spells: Array)
	var active := true
	var host := true
	var my_slot := 1
	var is_host := true
	var sent: Array = []
	var connected_peers: Array = []
	var player_names: Dictionary = {}

	func is_multiplayer_active() -> bool:
		return active

	func _is_session_host() -> bool:
		return host

	func may_create_units_for_slot(_slot: int) -> bool:
		return true

	func slot_has_human_peer(_slot: int) -> bool:
		return false

	func get_my_peer_id() -> int:
		return 1

	func get_my_player_slot() -> int:
		return my_slot

	func _get_sender() -> int:
		return 0

	func broadcast_peer_busy(_busy: bool) -> void:
		pass

	func get_game_version() -> String:
		return "e2e-test-version"

	func send_command(command: String, data: Variant = {}, _peer: int = 0) -> bool:
		sent.append({"t": command, "p": data})
		return true

	func slot_for_peer(peer: int) -> int:
		return peer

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


func test_lesson_completion_toast_names_each_lesson_and_omits_unknown_ids() -> void:
	var director := await ArmyImportFlow.start_tutorial(main)
	assert_array(director.flow.lessons).is_not_empty()
	for lesson in director.flow.lessons:
		director.lesson_completed.emit(lesson.id)
		assert_str(ArmyImportFlow.toast(main)).is_equal("✓ Lesson complete: " + lesson.title)
	director.lesson_completed.emit("unknown")
	assert_str(ArmyImportFlow.toast(main)).is_equal("✓ Lesson complete")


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
		"battle_log_panel": main.battle_log_panel,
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


func _set_tutorial_table(on: bool) -> void:
	main.set("_tutorial_table", on)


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
				var accepts := callable.get_argument_count()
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


## ===== Lesson 8 on the bundled board: import replaces the old army and lesson 11 lights the new one =====

const PROGRESS_CFG := "user://test_tutorial_lesson_cures.cfg"
const ARMY_LIST := "res://assets/tutorial/tutorial_army_p1.json"


func _fresh_progress() -> TutorialProgress:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PROGRESS_CFG))
	var progress := TutorialProgress.new(PROGRESS_CFG)
	progress.set_assessment(true, false)
	for id in ["T-01", "T-03", "T-04", "T-05", "T-06", "T-07"]:
		progress.mark_lesson_completed(id)
	return progress


func _click_control(control: Control) -> void:
	var vp := main.get_viewport()
	var at := control.get_global_rect().get_center()
	Boot.motion_canvas(vp, at)
	Boot.click_canvas(vp, at, true)
	Boot.click_canvas(vp, at, false)


func _wait_until(check: Callable, ms: int = 15000) -> bool:
	var deadline := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < deadline:
		if bool(check.call()):
			return true
		await _runner.simulate_frames(1)
	return bool(check.call())


func _skip_button(director: TutorialDirector) -> Button:
	var coach := director.get_node_or_null("TutorialCoachMark")
	if coach == null:
		return null
	for node in coach.find_children("*", "Button", true, false):
		var button := node as Button
		if button != null and button.text == "SKIP LESSON":
			return button
	return null


func _skip_lesson(director: TutorialDirector) -> void:
	var button := _skip_button(director)
	assert_object(button).override_failure_message("fixture: no SKIP LESSON button").is_not_null()
	if button == null:
		return
	_click_control(button)
	await Boot.settle(get_tree())


func _start_at_lesson8() -> TutorialDirector:
	SoloHarness.tutorial_mode(main, true)
	_set_tutorial_table(true)
	var progress := _fresh_progress()
	var director := _new_director()
	director.begin(progress)
	await Boot.settle(get_tree())
	assert_str(String(director.flow.current_lesson().get("id", ""))) \
		.override_failure_message("fixture: resume did not land on T-02").is_equal("T-02")
	assert_object(director._target_unit).override_failure_message("fixture: T-02 did not resolve a target unit").is_not_null()
	await _skip_lesson(director)
	assert_str(String(director.flow.current_lesson().get("id", ""))) \
		.override_failure_message("fixture: skipping T-02 did not jump to T-08").is_equal("T-08")
	assert_str(String(director.flow.current_step().get("id", ""))).is_equal("menu")
	return director


func _model_point(node: Node3D) -> Vector2:
	var vp := main.get_viewport()
	var cam := vp.get_camera_3d()
	for dy in [0.016, 0.03, 0.01, 0.0]:
		var pt := cam.unproject_position(node.global_position + Vector3(0.0, dy, 0.0))
		if not vp.get_visible_rect().has_point(pt):
			continue
		if main.object_manager._get_object_at_position(pt) == node:
			return pt
	return Vector2.INF


func _right_click_model_node(node: Node3D) -> bool:
	var vp := main.get_viewport()
	for attempt in 2:
		var pt := _model_point(node)
		if pt == Vector2.INF:
			main.camera_pivot.focus_on(node.global_position)
			await Boot.settle(get_tree())
			continue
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
	return false


func _activate_p1_through_radial() -> bool:
	for unit in main.opr_army_manager.get_game_units_for_player(1):
		for raw in unit.get_alive_models():
			var node: Node3D = (raw as ModelInstance).node
			if node == null or not is_instance_valid(node):
				continue
			if not await _right_click_model_node(node):
				continue
			var menu: RadialMenu = main.radial_menu_controller.radial_menu
			if await _pick(menu, "toggle_activate"):
				await Boot.settle(get_tree())
				return true
	return false


func _open_import_dialog(director: TutorialDirector) -> OPRImportDialog:
	if not main.left_panel_scroll.visible:
		_click_control(main.hamburger_button)
		await _wait_until(func() -> bool: return main.left_panel_scroll.visible, 4000)
	await _wait_until(func() -> bool:
		return String(director.flow.current_step().get("id", "")) == "import_open", 4000)
	main.left_panel_scroll.ensure_control_visible(main.import_opr_btn)
	await _runner.simulate_frames(2)
	_click_control(main.import_opr_btn)
	var dialog := main.opr_import_dialog as OPRImportDialog
	await _wait_until(func() -> bool:
		return dialog.visible and String(director.flow.current_step().get("id", "")) == "import", 4000)
	return dialog


func _give_parsed_list(dialog: OPRImportDialog) -> OPRApiClient.OPRArmy:
	var client := OPRApiClient.new()
	var army := client.build_army_offline(JSON.parse_string(FileAccess.get_file_as_string(ARMY_LIST)))
	client.free()
	dialog.set_player(1)
	var link := "offline://tutorial_army_p1"
	dialog.share_link_input.text = link
	dialog._preview_link = link
	dialog._preview_army = army
	dialog._show_loaded()
	dialog._update_preview()
	dialog.import_btn.disabled = false
	return army


func _wait_for_replace_card() -> PromptCard:
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		for node in get_tree().root.get_children():
			var card := node as PromptCard
			if card != null and not card.is_queued_for_deletion() and card.title == "Replace the army?":
				await _runner.simulate_frames(3)
				return card
		await get_tree().process_frame
	return null


func _press_import(dialog: OPRImportDialog) -> PromptCard:
	_give_parsed_list(dialog)
	_click_control(dialog.import_btn)
	var card := await _wait_for_replace_card()
	assert_object(card).override_failure_message("Import army asked no Replace/Keep question").is_not_null()
	if card != null:
		assert_str(card.ok_button.text).is_equal("Replace")
		assert_str(card.cancel_button.text).is_equal("Keep")
	return card


func _import_p1_with_replace(director: TutorialDirector) -> bool:
	var dialog := await _open_import_dialog(director)
	var card := await _press_import(dialog)
	if card == null:
		return false
	_click_control(card.ok_button)
	var done := await _wait_until(func() -> bool:
		return String(director.flow.current_lesson().get("id", "")) != "T-08" \
			and main.opr_army_manager.armies.has(1), 30000)
	main.opr_army_manager.settle_spawn_drop()
	await Boot.settle(get_tree())
	return done


func _mouse_drag_model(node: Node3D, to: Vector3) -> void:
	var vp := main.get_viewport()
	var cam := vp.get_camera_3d()
	var from_px := cam.unproject_position(node.global_position + Vector3(0.0, 0.016, 0.0))
	var step := (cam.unproject_position(to) - from_px) / 10.0
	Boot.motion_canvas(vp, from_px)
	Boot.click_canvas(vp, from_px, true)
	for i in 10:
		Boot.motion_canvas(vp, from_px + step * (i + 1), step)
		await _runner.simulate_frames(2)
	Boot.click_canvas(vp, from_px + step * 10.0, false)
	await _runner.simulate_frames(4)
	await Boot.settle(get_tree())


func test_lesson8_import_replaces_the_army_and_lesson_11_lights_the_new_unit() -> void:
	await _load_board()
	if not await _activate_p1_through_radial():
		assert_bool(false).override_failure_message("activating a player 1 unit through the radial menu failed").is_true()
		return
	assert_bool(main.opr_army_manager.is_deployment_phase()).override_failure_message(
		"activating a unit left the table in deployment").is_false()
	var old_ids: Array = main.opr_army_manager.get_game_units_for_player(1).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	var director := await _start_at_lesson8()

	var completed: Array[String] = []
	director.lesson_completed.connect(func(id: String) -> void: completed.append(id))
	if not await _import_p1_with_replace(director):
		assert_bool(false).override_failure_message("the import never finished (step=%s)" % str(director.flow.current_step().get("id", ""))).is_true()
		return
	assert_array(completed).override_failure_message("lesson T-08 did not complete: %s" % str(completed)).contains(["T-08"])
	assert_str(String(director.flow.current_lesson().get("id", ""))).is_not_equal("T-08")
	var new_ids: Array = main.opr_army_manager.get_game_units_for_player(1).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	if new_ids.is_empty():
		assert_bool(false).override_failure_message("the new army spawned no units").is_true()
		return
	for old_id in old_ids:
		assert_array(new_ids).override_failure_message("an old unit survived the replace: %s" % str(old_id)).not_contains([old_id])
	assert_str(String((main.opr_army_manager.armies[1] as OPRApiClient.OPRArmy).name)).is_equal("Battle Brothers")

	await _skip_lesson(director)
	await _skip_lesson(director)
	assert_bool(await _wait_until(func() -> bool:
		return String(director.flow.current_lesson().get("id", "")) == "W7" \
			and String(director.flow.current_step().get("id", "")) == "trail", 5000)) \
		.override_failure_message("W7 did not reach the trail step (lesson=%s step=%s)" % [
			director.flow.current_lesson().get("id", ""), director.flow.current_step().get("id", "")]).is_true()
	assert_object(director._target_unit).override_failure_message("W7 trail step lit no unit").is_not_null()
	if director._target_unit == null:
		return
	if not new_ids.has(director._target_unit.unit_id):
		assert_bool(false).override_failure_message("W7 lit the old unit %s, not one of the new army" % director._target_unit.unit_id).is_true()
		return
	var target_model: ModelInstance = null
	var first_node: Node3D = null
	for raw in director._target_unit.get_alive_models():
		var model := raw as ModelInstance
		if model == null or not is_instance_valid(model.node):
			continue
		if first_node == null:
			first_node = model.node
		if _model_point(model.node) != Vector2.INF:
			target_model = model
			break
	if target_model == null and first_node != null:
		main.camera_pivot.focus_on(first_node.global_position)
		await Boot.settle(get_tree())
		for raw in director._target_unit.get_alive_models():
			var model := raw as ModelInstance
			if model != null and is_instance_valid(model.node) and _model_point(model.node) != Vector2.INF:
				target_model = model
				break
	assert_object(target_model).override_failure_message("no model of the lit unit is under the mouse").is_not_null()
	if target_model == null:
		return
	var node: Node3D = target_model.node
	await _mouse_drag_model(node, node.global_position + Vector3(0.0, 0.0, 2.0 * 0.0254))
	assert_str(String(director.flow.current_step().get("id", ""))) \
		.override_failure_message("dragging the lit unit did not end the trail step").is_equal("cap")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PROGRESS_CFG))


func test_lesson8_keep_leaves_the_old_army_and_a_second_try_with_replace_works() -> void:
	await _load_board()
	if not await _activate_p1_through_radial():
		assert_bool(false).override_failure_message("activating a player 1 unit through the radial menu failed").is_true()
		return
	var old_ids: Array = main.opr_army_manager.get_game_units_for_player(1).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	var director := await _start_at_lesson8()
	var dialog := await _open_import_dialog(director)
	var card := await _press_import(dialog)
	assert_object(card).is_not_null()
	if card == null:
		return
	_click_control(card.cancel_button)
	await Boot.settle(get_tree())
	assert_str(String(director.flow.current_step().get("id", ""))) \
		.override_failure_message("Keep moved the lesson off its import step").is_equal("import")
	var held_ids: Array = main.opr_army_manager.get_game_units_for_player(1).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	assert_array(held_ids).override_failure_message("Keep changed player 1's units").is_equal(old_ids)
	assert_bool(main.opr_army_manager.armies.has(1)).is_false()

	var second := await _open_import_dialog(director)
	var second_card := await _press_import(second)
	assert_object(second_card).is_not_null()
	if second_card == null:
		return
	_click_control(second_card.ok_button)
	assert_bool(await _wait_until(func() -> bool:
		return String(director.flow.current_lesson().get("id", "")) != "T-08" \
			and main.opr_army_manager.armies.has(1), 30000)) \
		.override_failure_message("the second try with Replace did not import").is_true()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PROGRESS_CFG))


func test_after_the_track_finished_the_same_import_is_locked_again() -> void:
	await _load_board()
	SoloHarness.tutorial_mode(main, true)
	_set_tutorial_table(true)
	if not await _activate_p1_through_radial():
		assert_bool(false).override_failure_message("activating a player 1 unit through the radial menu failed").is_true()
		return
	SoloHarness.tutorial_finished(main, true)
	await Boot.settle(get_tree())
	# No director runs now: open the dialog through the table's own button and import.
	var dialog := main.opr_import_dialog as OPRImportDialog
	main.left_panel_scroll.show()
	main.left_panel_scroll.ensure_control_visible(main.import_opr_btn)
	await _runner.simulate_frames(2)
	_click_control(main.import_opr_btn)
	assert_bool(await _wait_until(func() -> bool: return dialog.visible, 4000)).is_true()
	_give_parsed_list(dialog)
	var before: int = main.battle_log.entries().size()
	_click_control(dialog.import_btn)
	await Boot.settle(get_tree())
	for _i in 10:
		await _runner.simulate_frames(2)
	for node in get_tree().root.get_children():
		assert_bool(node is PromptCard) \
			.override_failure_message("a finished tutorial still asks Replace after the lock").is_false()
	var lines: Array[String] = []
	var entries: Array = main.battle_log.entries()
	for i in range(before, entries.size()):
		lines.append(str((entries[i] as Dictionary).get("text", "")))
	assert_array(lines).override_failure_message("the refused import wrote: %s" % str(lines)) \
		.contains(["Armies are locked once deployment starts. Start a new game to change armies."])
	assert_bool(main.opr_army_manager.armies.has(1)).is_false()


func _open_import_dialog_standalone() -> OPRImportDialog:
	var dialog := main.opr_import_dialog as OPRImportDialog
	if not main.left_panel_scroll.visible:
		_click_control(main.hamburger_button)
		await _wait_until(func() -> bool: return main.left_panel_scroll.visible, 4000)
	main.left_panel_scroll.ensure_control_visible(main.import_opr_btn)
	await _runner.simulate_frames(2)
	_click_control(main.import_opr_btn)
	await _wait_until(func() -> bool: return dialog.visible, 4000)
	return dialog


func _import_refused_by_lock(old_ids: Array) -> void:
	var dialog := await _open_import_dialog_standalone()
	assert_bool(dialog.visible).override_failure_message("fixture: import dialog did not open").is_true()
	if not dialog.visible:
		return
	var before: int = main.battle_log.entries().size()
	_give_parsed_list(dialog)
	_click_control(dialog.import_btn)
	await Boot.settle(get_tree())
	for _i in 10:
		await _runner.simulate_frames(2)
	for node in get_tree().root.get_children():
		assert_bool(node is PromptCard and (node as PromptCard).title == "Replace the army?") \
			.override_failure_message("a locked import still asked Replace").is_false()
	var lines: Array[String] = []
	var entries: Array = main.battle_log.entries()
	for i in range(before, entries.size()):
		lines.append(str((entries[i] as Dictionary).get("text", "")))
	assert_array(lines).override_failure_message("the refused import wrote: %s" % str(lines)) \
		.contains(["Armies are locked once deployment starts. Start a new game to change armies."])
	var now_ids: Array = main.opr_army_manager.get_game_units_for_player(1).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	assert_array(now_ids).override_failure_message("the locked import changed player 1's units").is_equal(old_ids)


func test_loading_an_own_save_ends_the_tutorial_army_exception_and_locks_the_import() -> void:
	await _load_board()
	if not await _activate_p1_through_radial():
		assert_bool(false).override_failure_message("activating a player 1 unit through the radial menu failed").is_true()
		return
	SoloHarness.tutorial_mode(main, true)
	_set_tutorial_table(true)
	var own_save := "user://test_tutorial_own_save.nml"
	assert_int(main.save_manager.save_game(own_save)).override_failure_message("fixture: own save failed").is_equal(OK)
	await SoloHarness.load_file(main, own_save)
	await Boot.settle(get_tree())
	DirAccess.remove_absolute(ProjectSettings.globalize_path(own_save))
	var old_ids: Array = main.opr_army_manager.get_game_units_for_player(1).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	assert_bool(main.opr_army_manager.is_deployment_phase()).override_failure_message(
		"fixture: the loaded own save left the table in deployment").is_false()
	await _import_refused_by_lock(old_ids)


func test_receiving_a_hosts_table_ends_the_tutorial_army_exception_for_good() -> void:
	await _load_board()
	if not await _activate_p1_through_radial():
		assert_bool(false).override_failure_message("activating a player 1 unit through the radial menu failed").is_true()
		return
	SoloHarness.tutorial_mode(main, true)
	_set_tutorial_table(true)
	var fake := auto_free(FakeNet.new()) as FakeNet
	main.network_manager = fake
	ArmyImportFlow.send_state(main, 2)
	var state: Dictionary = {}
	for frame in fake.sent:
		if str(frame.get("t", "")) == "sync_game_state":
			state = bytes_to_var(var_to_bytes(frame["p"]["state"]))
	assert_dict(state).override_failure_message("fixture: the host sent no table").is_not_empty()
	if state.is_empty():
		return
	await ArmyImportFlow.join(main, state)
	await Boot.settle(get_tree())
	fake.active = false
	var old_ids: Array = main.opr_army_manager.get_game_units_for_player(1).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	assert_array(old_ids).override_failure_message("fixture: the host's table has no player 1 army").is_not_empty()
	assert_bool(main.opr_army_manager.is_deployment_phase()).override_failure_message(
		"fixture: the host's table left the game in deployment").is_false()
	await _import_refused_by_lock(old_ids)


func test_a_refused_load_keeps_the_lesson_autosave_and_import_exception() -> void:
	await _load_board()
	if not await _activate_p1_through_radial():
		assert_bool(false).override_failure_message("activating a player 1 unit through the radial menu failed").is_true()
		return
	SoloHarness.tutorial_mode(main, true)
	_set_tutorial_table(true)
	var autosave := SoloHarness.autosave(main)
	autosave.set_lesson_paused(true)
	var before_ids: Array = main.opr_army_manager.get_all_game_units().map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	assert_int(before_ids.size()).override_failure_message("fixture: the tutorial board did not hold 10 units").is_equal(10)
	var refused := "user://test_tutorial_refused_save.nml"
	var file := FileAccess.open(refused, FileAccess.WRITE)
	assert_object(file).override_failure_message("fixture: could not write the refused save").is_not_null()
	if file == null:
		return
	file.store_string(JSON.stringify({"version": "0.1"}))
	file.close()
	await SoloHarness.load_file(main, refused)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(refused))
	await Boot.settle(get_tree())
	var after_ids: Array = main.opr_army_manager.get_all_game_units().map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	assert_array(after_ids).override_failure_message("a refused load changed the tutorial table's units").is_equal(before_ids)
	assert_bool(autosave._lesson_paused).override_failure_message("a refused load unpaused the lesson's autosave").is_true()
	var old_ids: Array = main.opr_army_manager.get_game_units_for_player(1).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	var dialog := await _open_import_dialog_standalone()
	var card := await _press_import(dialog)
	assert_object(card).override_failure_message("a refused load ended the lesson's Replace exception").is_not_null()
	if card == null:
		return
	_click_control(card.ok_button)
	assert_bool(await _wait_until(func() -> bool:
		return main.opr_army_manager.armies.has(1), 30000)) \
		.override_failure_message("the Replace after a refused load did not import").is_true()
	main.opr_army_manager.settle_spawn_drop()
	await Boot.settle(get_tree())
	var new_ids: Array = main.opr_army_manager.get_game_units_for_player(1).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	assert_array(new_ids).override_failure_message("the Replace after a refused load changed no units").is_not_empty()
	for old_id in old_ids:
		assert_array(new_ids).override_failure_message("an old unit survived the Replace: %s" % str(old_id)).not_contains([old_id])


func test_an_active_network_session_locks_the_tutorial_table_import_as_host() -> void:
	await _load_board()
	if not await _activate_p1_through_radial():
		assert_bool(false).override_failure_message("activating a player 1 unit through the radial menu failed").is_true()
		return
	SoloHarness.tutorial_mode(main, true)
	_set_tutorial_table(true)
	var old_ids: Array = main.opr_army_manager.get_game_units_for_player(1).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	var fake := auto_free(FakeNet.new()) as FakeNet
	main.network_manager = fake
	await _import_refused_by_lock(old_ids)


func test_an_active_network_session_locks_the_tutorial_table_for_a_remote_army_stream() -> void:
	await _load_board()
	if not await _activate_p1_through_radial():
		assert_bool(false).override_failure_message("activating a player 1 unit through the radial menu failed").is_true()
		return
	SoloHarness.tutorial_mode(main, true)
	_set_tutorial_table(true)
	var fake := auto_free(FakeNet.new()) as FakeNet
	main.network_manager = fake
	ArmyImportFlow.wire_army_receivers(main, fake)
	var old_ids: Array = main.opr_army_manager.get_game_units_for_player(2).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	assert_array(old_ids).override_failure_message("fixture: player 2 has no army on the tutorial board").is_not_empty()
	await ArmyImportFlow.receive(main, "Incoming", 2000001)
	await Boot.settle(get_tree())
	assert_str(ArmyImportFlow.toast(main)).override_failure_message("the refused remote stream showed no lock line") \
		.contains("Armies are locked once deployment starts. Start a new game to change armies.")
	var now_ids: Array = main.opr_army_manager.get_game_units_for_player(2).map(
		func(unit: GameUnit) -> String: return unit.unit_id)
	assert_array(now_ids).override_failure_message("the locked remote stream changed player 2's army").is_equal(old_ids)
	assert_object(main.opr_army_manager.get_game_unit_by_id("Incoming")) \
		.override_failure_message("the locked remote stream built its unit").is_null()


## ===== The lesson card steps aside while a menu or a window is open =====

func _director_at_t06_step(step_id: String) -> TutorialDirector:
	var director := _new_director()
	director.begin(null, "T-06")
	await Boot.settle(get_tree())
	var guard := 0
	while String(director.flow.current_step().get("id", "")) != step_id and guard < 20:
		director._force_complete_current_step()
		guard += 1
	assert_str(String(director.flow.current_step().get("id", ""))) \
		.override_failure_message("fixture: T-06 did not reach step '%s'" % step_id).is_equal(step_id)
	return director


func _center_director_target(director: TutorialDirector, zoom: float = 1.5) -> void:
	var nodes: Array = director._target_nodes
	assert_array(nodes).override_failure_message("fixture: the director resolved no target nodes").is_not_empty()
	if nodes.is_empty():
		return
	var sum := Vector3.ZERO
	for node in nodes:
		if is_instance_valid(node):
			sum += (node as Node3D).global_position
	main.camera_pivot.set_zoom(zoom)
	main.camera_pivot.focus_on(sum / float(nodes.size()))
	await Boot.settle(get_tree())


func _click_control_settle(control: Control) -> void:
	_click_control(control)
	await _runner.simulate_frames(3)


func _type_into_line_edit(control: LineEdit, text: String) -> void:
	await _click_control_settle(control)
	for ch in text:
		for down in [true, false]:
			var ev := InputEventKey.new()
			ev.keycode = OS.find_keycode_from_string(ch.to_upper())
			ev.unicode = ch.unicode_at(0)
			ev.shift_pressed = ch != ch.to_lower()
			ev.pressed = down
			main.get_viewport().push_input(ev)
		await _runner.simulate_frames(1)


func _panel_rect(dialog: Node) -> Rect2:
	var panel := dialog.find_child("Panel", true, false) as Control
	return panel.get_global_rect() if panel != null else Rect2()


func _coach_of(director: TutorialDirector) -> TutorialCoachMark:
	return director.get_node_or_null("TutorialCoachMark") as TutorialCoachMark


func _right_click_lit_model(director: TutorialDirector) -> ModelInstance:
	for node in director._target_nodes:
		if not is_instance_valid(node) or _model_point(node) == Vector2.INF:
			continue
		if await _right_click_model_node(node):
			for model in director._target_unit.models:
				if (model as ModelInstance).node == node:
					return model as ModelInstance
	return null


func _master_brother_model() -> ModelInstance:
	for unit in main.opr_army_manager.get_game_units_for_player(1):
		if String(unit.unit_properties.get("name", "")) == "Master Brother":
			return unit.models[0] as ModelInstance
	return null


func _closest_distance(rect: Rect2, point: Vector2) -> float:
	var closest := Vector2(
		clampf(point.x, rect.position.x, rect.end.x),
		clampf(point.y, rect.position.y, rect.end.y))
	return closest.distance_to(point)


func test_token_window_is_clickable_and_the_card_steps_aside(timeout := 120000) -> void:
	await _load_board()
	var director := await _director_at_t06_step("token")
	await _center_director_target(director, 0.15)
	var target := await _right_click_lit_model(director)
	assert_object(target).override_failure_message("fixture: no model inside the lit frame opened a radial menu").is_not_null()
	if target == null:
		return
	var menu: RadialMenu = main.radial_menu_controller.radial_menu
	assert_bool(await _pick(menu, "add_marker")) \
		.override_failure_message("the model menu has no Token entry: %s" % str(_menu_ids(menu))).is_true()
	await Boot.settle(get_tree())
	var dialog: MarkerDialog = main.radial_menu_controller.marker_dialog
	assert_bool(dialog.visible).override_failure_message("the Token entry did not open the MARKERS window").is_true()
	if not dialog.visible:
		return
	var coach := _coach_of(director)
	var card := coach._card.get_global_rect()
	assert_bool(card.intersects(_panel_rect(dialog))) \
		.override_failure_message("the card overlaps the MARKERS window: card=%s panel=%s" % [str(card), str(_panel_rect(dialog))]) \
		.is_false()
	assert_bool(coach._dim.visible).override_failure_message("the dimming stays over the MARKERS window").is_false()

	await _type_into_line_edit(dialog.custom_input, "Havoc")
	assert_str(dialog.custom_input.text).override_failure_message("typing in the token field did not land").is_equal("Havoc")
	await _click_control_settle(dialog.close_button)
	assert_bool(dialog.visible).override_failure_message("Close was blocked; the MARKERS window stayed open").is_false()
	assert_str(String(director.flow.current_step().get("id", ""))) \
		.override_failure_message("closing MARKERS without Add advanced the token step").is_equal("token")
	assert_bool(target.markers.has("Havoc")).override_failure_message("closing without Add added the marker").is_false()
	await _center_director_target(director, 0.15)
	var again := await _right_click_lit_model(director)
	assert_object(again).override_failure_message("fixture: the second right click opened no radial menu").is_not_null()
	if again == null:
		return
	assert_bool(await _pick(menu, "add_marker")).override_failure_message("the second menu has no Token entry").is_true()
	await Boot.settle(get_tree())
	assert_bool(dialog.visible).override_failure_message("the second Token entry did not open the MARKERS window").is_true()
	if not dialog.visible:
		return
	await _type_into_line_edit(dialog.custom_input, "Havoc")
	await _click_control_settle(dialog.add_custom_button)
	assert_bool(again.markers.has("Havoc")) \
		.override_failure_message("Add was blocked; the marker was not added").is_true()
	await _click_control_settle(dialog.close_button)
	assert_bool(dialog.visible).override_failure_message("Close was blocked; the MARKERS window stayed open").is_false()


func test_wounds_step_takes_a_wound_closes_by_mouse_and_returns_the_card(timeout := 120000) -> void:
	await _load_board()
	var director := await _director_at_t06_step("wounds")
	await _center_director_target(director)
	var model := _master_brother_model()
	assert_object(model).override_failure_message("fixture: the tutorial board has no Master Brother").is_not_null()
	if model == null:
		return
	if _model_point(model.node) == Vector2.INF:
		main.camera_pivot.focus_on(model.node.global_position)
		await Boot.settle(get_tree())
	assert_bool(await _right_click_model_node(model.node)) \
		.override_failure_message("right-clicking the Master Brother opened no radial menu").is_true()
	var menu: RadialMenu = main.radial_menu_controller.radial_menu
	assert_bool(_menu_ids(menu).has("wounds")) \
		.override_failure_message("the Master Brother menu has no Wounds entry: %s" % str(_menu_ids(menu))).is_true()
	assert_bool(await _pick(menu, "wounds")).is_true()
	await Boot.settle(get_tree())
	var dialog: WoundsDialog = main.radial_menu_controller.wounds_dialog
	assert_bool(dialog.visible).override_failure_message("the Wounds entry did not open the WOUNDS window").is_true()
	if not dialog.visible:
		return
	var coach := _coach_of(director)
	var card := coach._card.get_global_rect()
	assert_bool(card.intersects(_panel_rect(dialog))) \
		.override_failure_message("the card overlaps the WOUNDS window: card=%s panel=%s" % [str(card), str(_panel_rect(dialog))]) \
		.is_false()
	assert_bool(coach._dim.visible).override_failure_message("the dimming stays over the WOUNDS window").is_false()
	var before := model.wounds_current
	await _click_control_settle(dialog.minus_button)
	assert_int(model.wounds_current).override_failure_message("Minus was blocked; no wound was taken").is_equal(before - 1)
	await _click_control_settle(dialog.close_button)
	assert_bool(dialog.visible).override_failure_message("CLOSE was blocked; the WOUNDS window stayed open").is_false()
	await Boot.settle(get_tree())
	assert_str(String(director.flow.current_step().get("id", ""))) \
		.override_failure_message("taking a wound did not move T-06 to its casts step").is_equal("casts")
	assert_bool(coach._dim.visible).override_failure_message("the dimming did not return after the window closed").is_true()
	assert_bool(coach._has_target).override_failure_message("the card did not return to the unit after the window closed").is_true()


func test_the_card_overlaps_no_radial_menu_entry(timeout := 120000) -> void:
	await _load_board()
	var director := await _director_at_t06_step("token")
	await _center_director_target(director)
	var target := await _right_click_lit_model(director)
	assert_object(target).override_failure_message("fixture: no model inside the lit frame opened a radial menu").is_not_null()
	if target == null:
		return
	var menu: RadialMenu = main.radial_menu_controller.radial_menu
	assert_bool(menu.is_open()).override_failure_message("the radial menu did not open").is_true()
	await Boot.settle(get_tree())
	var coach := _coach_of(director)
	var card := coach._card.get_global_rect()
	var center_canvas: Vector2 = menu.get_global_transform_with_canvas() * menu._center_pos
	var distance := _closest_distance(card, center_canvas)
	assert_float(distance).override_failure_message(
		"the card overlaps the radial menu: card=%s center=%s distance=%.1f radius=%.1f" \
		% [str(card), str(center_canvas), distance, menu.menu_radius + 10.0]) \
		.is_greater(menu.menu_radius + 10.0)
	assert_bool(coach._dim.visible).override_failure_message("the dimming stays over the radial menu").is_false()


func test_a_button_under_the_card_gets_the_click(timeout := 120000) -> void:
	await _load_board()
	var director := await _director_at_t06_step("token")
	await _center_director_target(director)
	var coach := _coach_of(director)
	var card := coach._card.get_global_rect()
	var layer := CanvasLayer.new()
	layer.layer = 10
	main.add_child(layer)
	auto_free(layer)
	var button := Button.new()
	button.position = card.position
	button.size = card.size
	layer.add_child(button)
	var presses := [0]
	button.pressed.connect(func() -> void: presses[0] += 1)
	await _runner.simulate_frames(2)
	var vp := main.get_viewport()
	var at := card.get_center()
	Boot.motion_canvas(vp, at)
	Boot.click_canvas(vp, at, true)
	Boot.click_canvas(vp, at, false)
	await _runner.simulate_frames(3)
	assert_int(presses[0]).override_failure_message("the card's box swallowed the click on the button beneath it").is_equal(1)


func test_lesson_leaves_casts_and_the_open_log_visible_at_large_scale(timeout := 120000) -> void:
	await _load_board()
	var director := await _director_at_t06_step("casts")
	var window := get_tree().root
	var old_scale := window.content_scale_factor
	window.content_scale_factor = 1.5
	await _center_director_target(director)
	var model := _master_brother_model()
	assert_bool(await _right_click_model_node(model.node)).is_true()
	assert_bool(await _pick(main.radial_menu_controller.radial_menu, "casts")).is_true()
	await Boot.settle(get_tree())
	var dialog: CastsDialog = main.radial_menu_controller.casts_dialog
	var coach := _coach_of(director)
	assert_bool(dialog.visible).is_true()
	var first_size := coach._card.size
	for factor in [1.5, 1.25, 2.0, 1.5]:
		window.content_scale_factor = factor
		await Boot.settle(get_tree(), 5)
		_assert_lesson_clear(coach, _panel_rect(dialog))
	assert_vector(coach._card.size).is_equal(first_size)
	var unit: GameUnit = model.unit
	var before := unit.casts_current
	await _click_control_settle(dialog.plus_button)
	assert_int(unit.casts_current).is_equal(before + 1)
	await _click_control_settle(dialog.close_button)
	var log_panel: BattleLogPanel = main.battle_log_panel
	log_panel.set_open(true)
	await Boot.settle(get_tree())
	assert_bool(log_panel.is_visible_in_tree()).is_true()
	_assert_lesson_clear(coach, log_panel.get_global_rect())
	log_panel.set_open(false)
	window.content_scale_factor = old_scale
	await Boot.settle(get_tree())
	assert_bool(coach._has_target).is_true()
	assert_float(coach._skip_lesson_btn.get_global_rect().end.x).is_equal_approx(
		window.get_visible_rect().get_center().x - HouseStyle.GAP_ROW * 0.5, 1.0)


func test_wounds_window_clears_the_lesson_at_scale_2(timeout := 120000) -> void:
	await _load_board()
	var director := await _director_at_t06_step("wounds")
	var window := get_tree().root
	var old_scale := window.content_scale_factor
	window.content_scale_factor = 2.0
	await Boot.settle(get_tree(), 5)
	await _center_director_target(director)
	var model := _master_brother_model()
	assert_object(model).override_failure_message("fixture: the tutorial board has no Master Brother").is_not_null()
	if model == null:
		return
	if _model_point(model.node) == Vector2.INF:
		main.camera_pivot.focus_on(model.node.global_position)
		await Boot.settle(get_tree())
	assert_bool(await _right_click_model_node(model.node)).is_true()
	assert_bool(await _pick(main.radial_menu_controller.radial_menu, "wounds")).is_true()
	await Boot.settle(get_tree(), 5)
	var dialog: WoundsDialog = main.radial_menu_controller.wounds_dialog
	assert_bool(dialog.visible).override_failure_message("the Wounds entry did not open the WOUNDS window").is_true()
	if dialog.visible:
		_assert_lesson_clear(_coach_of(director), _panel_rect(dialog))
	window.content_scale_factor = old_scale
	await Boot.settle(get_tree())


func test_markers_window_clears_skip_and_end_at_scale_2(timeout := 120000) -> void:
	await _load_board()
	var director := await _director_at_t06_step("token")
	var window := get_tree().root
	var old_scale := window.content_scale_factor
	window.content_scale_factor = 2.0
	await Boot.settle(get_tree(), 5)
	await _center_director_target(director, 0.15)
	var target := await _right_click_lit_model(director)
	assert_object(target).override_failure_message("fixture: no model inside the lit frame opened a radial menu").is_not_null()
	if target == null:
		return
	assert_bool(await _pick(main.radial_menu_controller.radial_menu, "add_marker")) \
		.override_failure_message("the model menu has no Token entry").is_true()
	await Boot.settle(get_tree(), 5)
	var dialog: MarkerDialog = main.radial_menu_controller.marker_dialog
	assert_bool(dialog.visible).override_failure_message("the Token entry did not open the MARKERS window").is_true()
	if dialog.visible:
		_assert_lesson_clear(_coach_of(director), _panel_rect(dialog))
	window.content_scale_factor = old_scale
	await Boot.settle(get_tree())


func _assert_lesson_clear(coach: TutorialCoachMark, panel: Rect2) -> void:
	assert_bool(panel.has_area()).is_true()
	for item: Control in [coach._card, coach._skip_lesson_btn, coach._end_btn]:
		var rect := item.get_global_rect()
		assert_bool(rect.intersects(panel)).override_failure_message("Lesson %s covers %s" % [rect, panel]).is_false()
		assert_bool(item.get_viewport_rect().encloses(rect)).is_true()


## ===== The controls lessons show the player the right thing =====

func _click_control_wait(control: Control) -> void:
	var vp := main.get_viewport()
	var at := control.get_global_rect().get_center()
	Boot.motion_canvas(vp, at)
	await _runner.simulate_frames(1)
	Boot.click_canvas(vp, at, true)
	Boot.click_canvas(vp, at, false)
	await _runner.simulate_frames(2)


func _coach_button(director: TutorialDirector, text: String) -> Button:
	var coach := director.get_node_or_null("TutorialCoachMark")
	if coach == null:
		return null
	for node in coach.find_children("*", "Button", true, false):
		var button := node as Button
		if button != null and button.text == text and button.is_visible_in_tree():
			return button
	return null


func _step_id(director: TutorialDirector) -> String:
	return String(director.flow.current_step().get("id", ""))


func test_t08_skip_lesson_with_the_import_dialog_open_closes_the_dialog_and_the_menu() -> void:
	await _load_board()
	var director := _new_director()
	director.begin(null, "T-08")
	await Boot.settle(get_tree())
	assert_str(_step_id(director)).is_equal("menu")
	await _click_control_wait(main.hamburger_button)
	assert_bool(await _wait_until(func() -> bool:
		return main.left_panel_scroll.visible and _step_id(director) == "import_open", 3000)) \
		.override_failure_message("fixture: menu click did not reach the import step").is_true()
	main.left_panel_scroll.ensure_control_visible(main.import_opr_btn)
	await _runner.simulate_frames(2)
	await _click_control_wait(main.import_opr_btn)
	var dialog := main.opr_import_dialog as OPRImportDialog
	assert_bool(await _wait_until(func() -> bool:
		return dialog.visible and _step_id(director) == "import", 3000)) \
		.override_failure_message("fixture: import click did not open the dialog and its step").is_true()
	var skip := _coach_button(director, "SKIP LESSON")
	assert_object(skip).override_failure_message("fixture: no SKIP LESSON button").is_not_null()
	if skip == null:
		return
	await _click_control_wait(skip)
	await _wait_until(func() -> bool:
		return not dialog.visible and not main.left_panel_scroll.visible, 3000)
	assert_bool(dialog.visible).override_failure_message("Skip lesson left the import dialog open").is_false()
	assert_bool(main.left_panel_scroll.visible).override_failure_message("Skip lesson left the game menu open").is_false()
	assert_str(String(director.flow.current_lesson().get("id", ""))).is_not_equal("T-08")


func _menu_button(label: String) -> Button:
	for node in main.left_panel_scroll.find_children("*", "Button", true, false):
		var button := node as Button
		if button != null and button.text == label:
			return button
	return null


func _open_map_layout() -> Control:
	await _click_control_wait(main.hamburger_button)
	await _wait_until(func() -> bool: return main.left_panel_scroll.visible, 3000)
	var button := _menu_button("Map Layout...")
	assert_object(button).override_failure_message("fixture: no Map Layout... button in the menu").is_not_null()
	if button == null:
		return null
	main.left_panel_scroll.ensure_control_visible(button)
	await _runner.simulate_frames(2)
	await _click_control_wait(button)
	var editor := main.map_layout_editor as Control
	await _wait_until(func() -> bool: return editor.visible, 3000)
	await _runner.simulate_frames(2)
	return editor


func _paint_stroke(editor: Control) -> void:
	var paint := editor.find_child("ModePaintButton", true, false) as Button
	assert_object(paint).override_failure_message("fixture: no Paint mode button").is_not_null()
	if paint == null:
		return
	await _click_control_wait(paint)
	var original: Vector2 = editor.global_position
	var mouse: Vector2 = editor.get_global_mouse_position()
	var grid_center: Vector2 = editor.grid_container.get_global_rect().get_center()
	editor.global_position += mouse - grid_center
	var vp := main.get_viewport()
	Boot.click_canvas(vp, mouse, true)
	await _runner.simulate_frames(1)
	Boot.motion_canvas(vp, mouse + Vector2(0.5, 0.0))
	await _runner.simulate_frames(1)
	Boot.click_canvas(vp, mouse, false)
	await _runner.simulate_frames(1)
	editor.global_position = original
	await _runner.simulate_frames(1)

func _master_brother() -> GameUnit:
	for unit in main.opr_army_manager.get_all_game_units():
		if unit is GameUnit and String(unit.unit_properties.get("name", "")) == "Master Brother":
			return unit
	return null


func _unit_name(unit: GameUnit) -> String:
	return String(unit.unit_properties.get("name", "?")) if unit != null else "no unit"


func _assert_lit_target_is_master_brother(director: TutorialDirector, where: String) -> GameUnit:
	var caster := _master_brother()
	assert_object(caster).override_failure_message("fixture: the tutorial board has no Master Brother caster").is_not_null()
	if caster == null:
		return null
	assert_object(director._target_unit) \
		.override_failure_message("%s: the lit frame is on %s, not on the caster Master Brother" % [where, _unit_name(director._target_unit)]) \
		.is_same(caster)
	assert_int(director._target_nodes.size()) \
		.override_failure_message("%s: the lit frame covers %d models, not the single caster model" % [where, director._target_nodes.size()]) \
		.is_equal(1)
	if director._target_nodes.size() == 1:
		assert_object(director._target_nodes[0]) \
			.override_failure_message("%s: the lit frame is not on the caster model" % where) \
			.is_same(caster.models[0].node)
	return caster


func test_w7_starts_on_its_trail_step_with_the_lit_unit_on_screen_when_playing() -> void:
	await _load_board()
	main.opr_army_manager.start_game()
	await Boot.settle(get_tree())
	main.camera_pivot.focus_on(Vector3(200.0, 0.0, 200.0))
	await Boot.settle(get_tree())
	var director := _new_director()
	var shown: Array[String] = []
	director.step_changed.connect(func(_lesson: String, step: String) -> void: shown.append(step))
	director.begin(null, "W7")
	await Boot.settle(get_tree())
	assert_str(_step_id(director)) \
		.override_failure_message("W7 did not move on to its trail step when the game was already running (step=%s)" % _step_id(director)) \
		.is_equal("trail")
	assert_array(shown) \
		.override_failure_message("the W7 start_game card was shown before being skipped: %s" % str(shown)) \
		.not_contains(["start_game"])
	assert_object(director._target_unit) \
		.override_failure_message("W7 trail step lit no unit").is_not_null()
	var vp := main.get_viewport()
	var on_screen := func() -> bool:
		if director._target_nodes.is_empty():
			return false
		var rect := director._resolve_target_rect(TutorialFlow.TARGET_UNIT)
		return rect != Rect2() and vp.get_visible_rect().has_point(rect.get_center())
	assert_bool(await _wait_until(on_screen, 3000)) \
		.override_failure_message("the lit unit is off screen when W7 step 2 starts (rect=%s viewport=%s)" % [
			str(director._resolve_target_rect(TutorialFlow.TARGET_UNIT)), str(vp.get_visible_rect())]) \
		.is_true()


func test_t02_single_step_starts_with_the_lit_unit_on_screen() -> void:
	await _load_board()
	var director := _new_director()
	director.begin(null, "T-01")
	await Boot.settle(get_tree())
	director._force_complete_current_step()
	director._force_complete_current_step()
	assert_str(_step_id(director)).override_failure_message("fixture: T-01 did not reach its pan step").is_equal("pan")
	var vp := main.get_viewport()
	var at := vp.get_visible_rect().get_center()
	Boot.motion_canvas(vp, at)
	await _runner.simulate_frames(1)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_MIDDLE
	press.pressed = true
	press.position = vp.get_screen_transform() * at
	press.global_position = press.position
	vp.push_input(press)
	for i in 12:
		Boot.motion_canvas(vp, at, Vector2(120.0, 0.0))
		await _runner.simulate_frames(1)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_MIDDLE
	release.pressed = false
	release.position = press.position
	release.global_position = press.position
	vp.push_input(release)
	await Boot.settle(get_tree())
	assert_str(_step_id(director)).override_failure_message("fixture: T-02 did not start on its single step").is_equal("single")
	var rect := director._resolve_target_rect(TutorialFlow.TARGET_UNIT)
	var vp_rect := vp.get_visible_rect()
	assert_bool(rect != Rect2()).override_failure_message("the lit unit has no screen rect when T-02 step 1 starts").is_true()
	assert_bool(vp_rect.intersects(rect)) \
		.override_failure_message("the lit unit is off screen when T-02 step 1 starts (rect=%s viewport=%s)" % [str(rect), str(vp_rect)]) \
		.is_true()
	assert_bool(vp_rect.has_point(rect.get_center())) \
		.override_failure_message("the lit unit's centre is off screen when T-02 step 1 starts (rect=%s)" % str(rect)) \
		.is_true()
	if director._target_nodes.is_empty():
		return
	var pt := _hit_point(director._target_nodes[0])
	assert_bool(pt != Vector2.INF).override_failure_message("the lit model is not under a camera pick ray").is_true()
	if pt == Vector2.INF:
		return
	Boot.motion_canvas(vp, pt)
	await _runner.simulate_frames(1)
	Boot.click_canvas(vp, pt, true)
	Boot.click_canvas(vp, pt, false)
	await Boot.settle(get_tree())
	assert_str(_step_id(director)) \
		.override_failure_message("clicking the lit model did not end the T-02 single step (step=%s)" % _step_id(director)) \
		.is_equal("unit")


func test_t04_spell_step_lights_the_caster_and_completes_from_its_card() -> void:
	await _load_board()
	var director := _new_director()
	director.begin(null, "T-04")
	await Boot.settle(get_tree())
	var guard := 0
	while _step_id(director) != "spell" and guard < 20:
		director._force_complete_current_step()
		guard += 1
	assert_str(_step_id(director)).override_failure_message("fixture: T-04 did not reach its spell step").is_equal("spell")
	var caster := _assert_lit_target_is_master_brother(director, "T-04 spell")
	if caster == null:
		return
	var pt := _hit_point(caster.models[0].node)
	assert_bool(pt != Vector2.INF).override_failure_message("fixture: the caster model is not under a camera pick ray").is_true()
	if pt == Vector2.INF:
		return
	var vp := main.get_viewport()
	Boot.motion_canvas(vp, pt)
	await _runner.simulate_frames(1)
	Boot.click_canvas(vp, pt, true)
	Boot.click_canvas(vp, pt, false)
	await Boot.settle(get_tree())
	var link: Button = null
	for node in main.unit_dock.find_children("*", "Button", true, false):
		var b := node as Button
		if b != null and b.has_meta("rule_meta") and str(b.get_meta("rule_meta")).begins_with("spell:") and b.is_visible_in_tree():
			link = b
			break
	assert_object(link).override_failure_message("clicking the caster did not present a card with a spell link").is_not_null()
	if link == null:
		return
	link.mouse_entered.emit()
	assert_bool(await _wait_until(func() -> bool: return _step_id(director) == "coherency", 3000)) \
		.override_failure_message("hovering the caster's spell did not end the spell step (step=%s)" % _step_id(director)).is_true()


func test_t06_wounds_step_lights_the_tough_single_model_and_completes_from_its_menu() -> void:
	await _load_board()
	var director := _new_director()
	director.begin(null, "T-06")
	await Boot.settle(get_tree())
	var guard := 0
	while _step_id(director) != "wounds" and guard < 20:
		director._force_complete_current_step()
		guard += 1
	assert_str(_step_id(director)).override_failure_message("fixture: T-06 did not reach its wounds step").is_equal("wounds")
	var caster := _assert_lit_target_is_master_brother(director, "T-06 wounds")
	if caster == null:
		return
	var target_node: Node3D = caster.models[0].node
	if not director._target_nodes.is_empty():
		target_node = director._target_nodes[0]
	assert_bool(await _right_click_node(target_node)) \
		.override_failure_message("right-clicking the lit model opened no radial menu").is_true()
	var menu: RadialMenu = main.radial_menu_controller.radial_menu
	if not menu.is_open():
		return
	assert_bool(await _pick(menu, "wounds")) \
		.override_failure_message("the lit model's menu has no Wounds entry: %s" % str(_menu_ids(menu))).is_true()
	await Boot.settle(get_tree())
	var dialog: WoundsDialog = main.radial_menu_controller.wounds_dialog
	assert_bool(dialog.visible).override_failure_message("the Wounds entry opened no wounds dialog").is_true()
	if not dialog.visible:
		return
	var model := caster.models[0] as ModelInstance
	var before := model.wounds_current
	await _click_control_wait(dialog.minus_button)
	await Boot.settle(get_tree())
	assert_int(model.wounds_current) \
		.override_failure_message("pressing minus in the wounds dialog did not reduce the model's wounds") \
		.is_equal(before - 1)
	assert_str(_step_id(director)) \
		.override_failure_message("setting wounds did not end the wounds step (step=%s)" % _step_id(director)) \
		.is_equal("casts")


func _mouse_reaches(control: Control) -> bool:
	var vp := main.get_viewport()
	Boot.motion_canvas(vp, control.get_global_rect().get_center())
	return vp.gui_get_hovered_control() == control


func _t06_state_card_chip(chip: String) -> void:
	await _load_board()
	var director := _new_director()
	director.begin(null, "T-06")
	await Boot.settle(get_tree())
	var guard := 0
	while _step_id(director) != "state" and guard < 20:
		director._force_complete_current_step()
		guard += 1
	assert_str(_step_id(director)).override_failure_message("fixture: T-06 did not reach its state step").is_equal("state")
	var unit: GameUnit = director._target_unit
	assert_object(unit).override_failure_message("fixture: T-06 state step resolved no unit").is_not_null()
	if unit == null:
		return
	main.unit_dock.present_unit(unit)
	await Boot.settle(get_tree())
	var button: Button = null
	for node in main.unit_dock.find_children("*", "Button", true, false):
		var b := node as Button
		if b != null and b.text == chip and b.is_visible_in_tree() and not b.is_queued_for_deletion():
			button = b
			break
	assert_object(button).override_failure_message("the unit card has no '%s' chip" % chip).is_not_null()
	if button == null:
		return
	# Press in the same frame as the hit test. The sliding card can move the chip out from under the pointer in one frame.
	assert_bool(await _wait_until(_mouse_reaches.bind(button), 3000)).override_failure_message("fixture: the '%s' chip is not under the mouse" % chip).is_true()
	await _click_control_settle(button)
	await Boot.settle(get_tree())
	assert_bool(unit.is_fatigued if chip == "Fatigued" else unit.is_shaken) \
		.override_failure_message("clicking '%s' on the card did not toggle the unit's state" % chip).is_true()
	assert_str(_step_id(director)) \
		.override_failure_message("the T-06 state step stayed after pressing '%s' on the unit card" % chip) \
		.is_equal("token")


func test_t06_state_step_counts_a_state_pressed_on_the_unit_card(chip: String, test_parameters := [["Fatigued"], ["Shaken"]]) -> void:
	await _t06_state_card_chip(chip)


func _lit_squad_alive(director: TutorialDirector) -> int:
	return director._target_unit.get_alive_count() if director._target_unit != null else -1


## Bringing back one of two fallen models is not yet "Revive unit dead (2)".
func test_t07_squad_revive_step_waits_for_the_whole_squad(timeout := 120000) -> void:
	await _load_board()
	var director := _new_director()
	director.begin(null, "T-07")
	await Boot.settle(get_tree())
	director._force_complete_current_step()
	director._force_complete_current_step()
	assert_str(_step_id(director)).override_failure_message("fixture: T-07 did not reach its squad step").is_equal("multi_revive")
	var menu: RadialMenu = main.radial_menu_controller.radial_menu
	var squad := _lit_squad_alive(director)
	var fallen: Array[Node3D] = [director._target_nodes[0], director._target_nodes[1]]
	for node in fallen:
		assert_bool(await _right_click_model_node(node)).override_failure_message("fixture: no menu on a squad model").is_true()
		assert_bool(await _pick(menu, "delete_model")).override_failure_message("fixture: the menu has no Remove").is_true()
		await Boot.settle(get_tree())
	assert_int(_lit_squad_alive(director)).is_equal(squad - 2)
	assert_bool(await _right_click_model_node(fallen[0])).override_failure_message("fixture: no menu on the fallen model").is_true()
	assert_bool(await _pick(menu, "revive_dead")).override_failure_message("fixture: the menu has no Revive").is_true()
	await Boot.settle(get_tree())
	assert_int(_lit_squad_alive(director)).is_equal(squad - 1)
	assert_str(_step_id(director)).override_failure_message("one Revive already ended the squad step").is_equal("multi_revive")
	assert_bool(await _right_click_model_node(fallen[0])).override_failure_message("fixture: no menu on the revived model").is_true()
	assert_bool(await _pick(menu, "delete_model")).is_true()
	await Boot.settle(get_tree())
	assert_bool(await _right_click_model_node(fallen[1])).override_failure_message("fixture: no menu on the second fallen model").is_true()
	assert_bool(await _pick(menu, "revive_unit_dead")).override_failure_message("the menu has no Revive unit dead: %s" % str(_menu_ids(menu))).is_true()
	await Boot.settle(get_tree())
	assert_int(_lit_squad_alive(director)).is_equal(squad)
	assert_str(_step_id(director)).override_failure_message("Revive unit dead did not end the squad step").is_equal("return_unit")


func test_t09b_auto_step_waits_for_auto_generate_not_the_paint_stroke() -> void:
	await _load_board()
	var director := _new_director()
	director.begin(null, "T-09b")
	await Boot.settle(get_tree())
	assert_str(_step_id(director)).is_equal("open")
	var editor: Control = await _open_map_layout()
	assert_object(editor).override_failure_message("fixture: Map Layout did not open").is_not_null()
	if editor == null:
		return
	assert_bool(await _wait_until(func() -> bool: return _step_id(director) == "paint", 3000)) \
		.override_failure_message("fixture: opening the editor did not reach the paint step (%s)" % _step_id(director)).is_true()
	await _paint_stroke(editor)
	assert_str(_step_id(director)).override_failure_message("the paint stroke also ended the Auto-Generate step (step=%s)" % _step_id(director)).is_equal("auto")
	var auto_button: Button = null
	for node in editor.find_children("*", "Button", true, false):
		var button := node as Button
		if button != null and button.text == "Auto-Generate Layout":
			auto_button = button
			break
	assert_object(auto_button).override_failure_message("fixture: no Auto-Generate Layout button").is_not_null()
	if auto_button == null:
		return
	await _click_control_wait(auto_button)
	assert_bool(await _wait_until(func() -> bool: return _step_id(director) == "deploy", 3000)) \
		.override_failure_message("pressing Auto-Generate Layout did not end the auto step (%s)" % _step_id(director)).is_true()


## The camera helps once, when the step starts and the player does not hold it. After that a middle-button pan belongs to the player: the
## camera stays where the pan left it.
func test_t02_pan_after_the_lit_unit_was_seen_leaves_the_camera_alone() -> void:
	await _load_board()
	var director := _new_director()
	director.begin(null, "T-02")
	await Boot.settle(get_tree())
	assert_str(_step_id(director)).override_failure_message("fixture: T-02 did not start on its single step").is_equal("single")
	var vp := main.get_viewport()
	var vp_rect := vp.get_visible_rect()
	var rect := director._resolve_target_rect(TutorialFlow.TARGET_UNIT)
	assert_bool(rect != Rect2() and vp_rect.has_point(rect.get_center())) \
		.override_failure_message("the lit unit is off screen when T-02 step 1 starts (rect=%s viewport=%s)" % [str(rect), str(vp_rect)]) \
		.is_true()
	await _runner.simulate_frames(2)   # the camera has done its one move
	var at := vp_rect.get_center()
	Boot.motion_canvas(vp, at)
	await _runner.simulate_frames(1)
	var before: Vector3 = main.camera_pivot.global_position
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_MIDDLE
	press.pressed = true
	press.position = vp.get_screen_transform() * at
	press.global_position = press.position
	vp.push_input(press)
	for i in 12:
		Boot.motion_canvas(vp, at, Vector2(120.0, 0.0))
		await _runner.simulate_frames(1)
	var held: Vector3 = main.camera_pivot.global_position
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_MIDDLE
	release.pressed = false
	release.position = press.position
	release.global_position = press.position
	vp.push_input(release)
	await Boot.settle(get_tree())
	var after: Vector3 = main.camera_pivot.global_position
	assert_float(held.distance_to(before)).override_failure_message("the middle-button pan did not move the camera").is_greater(0.5)
	assert_float(after.distance_to(held)).override_failure_message("the camera jumped back when the pan ended").is_less(0.01)
	var now := director._resolve_target_rect(TutorialFlow.TARGET_UNIT)
	assert_bool(now != Rect2() and vp_rect.has_point(now.get_center())) \
		.override_failure_message("the camera was pulled back to the lit unit after the player panned (rect=%s viewport=%s)" % [str(now), str(vp_rect)]) \
		.is_false()


## A W7 trail drag to the screen edge does not move the camera.
func test_w7_trail_dragged_to_the_screen_edge_does_not_move_the_camera() -> void:
	await _load_board()
	main.opr_army_manager.start_game()
	await Boot.settle(get_tree())
	main.camera_pivot.focus_on(Vector3(0.0, 0.0, 0.0))
	main.camera_pivot.set_zoom(0.06)
	await Boot.settle(get_tree())
	var director := _new_director()
	director.begin(null, "W7")
	await Boot.settle(get_tree())
	assert_str(_step_id(director)) \
		.override_failure_message("fixture: W7 did not start on its trail step (step=%s)" % _step_id(director)) \
		.is_equal("trail")
	assert_object(director._target_unit).override_failure_message("W7 trail step lit no unit").is_not_null()
	if director._target_unit == null or director._target_nodes.is_empty():
		return
	var vp := main.get_viewport()
	var vp_rect := vp.get_visible_rect()
	var on_screen := func() -> bool:
		var rect := director._resolve_target_rect(TutorialFlow.TARGET_UNIT)
		return rect != Rect2() and vp_rect.has_point(rect.get_center())
	assert_bool(await _wait_until(on_screen, 3000)) \
		.override_failure_message("the lit unit is off screen when W7 step 2 starts (rect=%s viewport=%s)" % [
			str(director._resolve_target_rect(TutorialFlow.TARGET_UNIT)), str(vp_rect)]) \
		.is_true()
	await _runner.simulate_frames(2)   # the camera has done its one move
	var target_model: ModelInstance = null
	for raw in director._target_unit.get_alive_models():
		var model := raw as ModelInstance
		if model == null or not is_instance_valid(model.node):
			continue
		if _model_point(model.node) != Vector2.INF:
			target_model = model
			break
	assert_object(target_model).override_failure_message("no model of the lit unit is under the mouse").is_not_null()
	if target_model == null:
		return
	var node: Node3D = target_model.node
	assert_bool(await _right_click_model_node(node)).override_failure_message("right-clicking the lit model opened no radial menu").is_true()
	var menu: RadialMenu = main.radial_menu_controller.radial_menu
	assert_bool(await _pick(menu, "toggle_activate")).override_failure_message("the lit model's radial menu has no toggle_activate entry").is_true()
	await Boot.settle(get_tree())
	var from_px := _model_point(node)
	assert_bool(from_px != Vector2.INF and vp_rect.has_point(from_px)).override_failure_message("the lit model is not on screen before the drag").is_true()
	if from_px == Vector2.INF:
		return
	var before: Vector3 = main.camera_pivot.global_position
	Boot.motion_canvas(vp, from_px)
	await _runner.simulate_frames(1)
	Boot.click_canvas(vp, from_px, true)
	await _runner.simulate_frames(1)
	var end := Vector2(vp_rect.end.x + 80.0, from_px.y)
	var step := (end - from_px) / 12.0
	var off_screen := false
	for i in 12:
		Boot.motion_canvas(vp, from_px + step * (i + 1), step)
		await _runner.simulate_frames(2)
		var rect := director._resolve_target_rect(TutorialFlow.TARGET_UNIT)
		if rect == Rect2() or not vp_rect.has_point(rect.get_center()):
			off_screen = true
		assert_float(main.camera_pivot.global_position.distance_to(before)) \
			.override_failure_message("the camera moved during the W7 trail drag at step %d (unit rect=%s, move=%.3f m)" % [
				i + 1, str(rect), main.camera_pivot.global_position.distance_to(before)]) \
			.is_less(0.01)
	Boot.click_canvas(vp, end, false)
	await _runner.simulate_frames(4)
	assert_bool(off_screen).override_failure_message("the drag never carried the lit unit's centre off screen").is_true()


func _key(code: Key, pressed: bool, shift := false, ctrl := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	event.shift_pressed = shift
	event.ctrl_pressed = ctrl
	Input.parse_input_event(event)
	await _runner.simulate_frames(2)


## The turn reads where the cursor is, not the event that reaches the window.
func _cursor_to(at: Vector2) -> void:
	var move := InputEventMouseMotion.new()
	move.position = main.get_viewport().get_screen_transform() * at
	move.global_position = move.position
	Input.parse_input_event(move)
	await _runner.simulate_frames(1)


var _aims_to := -5.0   # the cursor goes to the other side each time, else the unit looks there already


## Turns or arranges the selected unit as the player does.
func _by_hand(action: String) -> void:
	var at := main.get_viewport().get_visible_rect().get_center()
	match action:
		"aim":
			await _cursor_to(at + Vector2(-300.0, 190.0))
			await _key(KEY_R, true)
			for i in 20:
				await _cursor_to(at + Vector2(-300.0 + _aims_to * i, 190.0))
			await _key(KEY_R, false)
			_aims_to = -_aims_to
		"group_rotate":
			await _key(KEY_SHIFT, true, true)
			await _key(KEY_R, true, true)
			await _runner.simulate_frames(20)
			await _key(KEY_R, false, true)
			await _key(KEY_SHIFT, false)
		"snap":
			await _key(KEY_CTRL, true, false, true)
			await _key(KEY_R, true, false, true)
			await _key(KEY_R, false, false, true)
			await _key(KEY_CTRL, false)
		"arrange":
			await _key(KEY_2, true)
			await _key(KEY_2, false)
		"arrow":
			await _key(KEY_SHIFT, true, true)
			await _key(KEY_A, true, true)
			await _key(KEY_A, false, true)
			await _key(KEY_SHIFT, false)
	await Boot.settle(get_tree())


## T-03: each turning step and each arranging step is done by its own action and by no other.
func test_t03_every_step_waits_for_the_action_it_names(timeout := 120000) -> void:
	await _load_board()
	main.opr_army_manager.start_game()
	await Boot.settle(get_tree())
	var director := _new_director()
	director.begin(null, "T-03")
	await Boot.settle(get_tree())
	await _center_director_target(director)
	director._force_complete_current_step()
	var unit: Array[Node3D] = director._target_nodes
	var done := []
	main.object_manager.rotation_committed.connect(func(_nodes: Array[Node3D]) -> void: done.append("turn"))
	main.object_manager.arrangement_applied.connect(func(kind: String) -> void: done.append(kind))
	for row: Array in [["aim", "group_rotate"], ["group_rotate", "aim"], ["snap", "aim"], ["arrange", "arrow"], ["arrow", "arrange"]]:
		assert_str(_step_id(director)).is_equal(row[0])
		main.object_manager.select_objects(unit)
		for action: String in [row[1], row[0]]:
			done.clear()
			await _by_hand(action)
			assert_array(done).override_failure_message("fixture: '%s' did nothing in the step '%s'" % [action, row[0]]).is_not_empty()
			if action == row[1]:
				assert_str(_step_id(director)).override_failure_message("the step '%s' was done by '%s'" % [row[0], action]).is_equal(row[0])
	assert_str(_step_id(director)).is_equal("duplicate")
	await _cursor_to(Vector2.ZERO)
