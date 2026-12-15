extends GdUnitTestSuite
## E2E walk of Game School chapter 8 (S-08, Terrain) over the real scenes/main.tscn:
## move Alpha into the forest, burn the difficult cap with a real drag, read cover, shoot the enemy
## (the log names the +1), then read the dangerous-ground step and Continue — the seven
## steps complete the chapter, and an idle boot stays on step 0.
##
## The cap is driven through the PLAYER'S OWN path (ObjectManager's strict drag cap), never by
## hand-emitted signals — that is what this walk is here to pin.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Flow := preload("res://test/e2e/school_flow.gd")
const INCH := 0.0254
const TEST_CFG := "user://test_game_school_ch8.cfg"
const FLAGS := ["niemandsland/scenario_mode", "niemandsland/scenario_path",
	"niemandsland/scenario_chapter", "niemandsland/pending_load_path"]

var _saved: Dictionary = {}
var _root_before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _lesson: LessonRunner


func before_test() -> void:
	CoreActivation._env = 1   # the explicit activation (the lesson teaches it)
	_root_before = Boot.root_children(get_tree())
	for flag in FLAGS:
		_saved[flag] = ProjectSettings.get_setting(flag)
	if FileAccess.file_exists(TEST_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_CFG))
	ProjectSettings.set_setting("niemandsland/scenario_mode", true)
	ProjectSettings.set_setting("niemandsland/scenario_path", Spielschule.chapter("S-08").scenario)
	ProjectSettings.set_setting("niemandsland/scenario_chapter", "S-08")
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	_main._lesson_progress_path = TEST_CFG
	await _main.save_manager.load_completed
	_lesson = _main.get_node("LessonRunner") as LessonRunner
	SoloHarness.fast(_main)
	SoloHarness.instant(_main)


func after_test() -> void:
	CoreActivation._env = -1
	for flag in FLAGS:
		ProjectSettings.set_setting(flag, _saved[flag])
	if FileAccess.file_exists(TEST_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_CFG))
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _find(tag: String) -> GameUnit:
	for unit in _main.opr_army_manager.get_all_game_units():
		if unit is GameUnit and String(unit.unit_properties.get("lesson_tag", "")) == tag:
			return unit
	return null


func _alive_nodes(unit: GameUnit) -> Array[Node3D]:
	var out: Array[Node3D] = []
	for model in unit.models:
		var mi := model as ModelInstance
		if mi != null and mi.is_alive and is_instance_valid(mi.node):
			out.append(mi.node)
	return out


func _wait_index(target: int) -> bool:
	var deadline := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		if _lesson.current_index() == target:
			return true
		await get_tree().process_frame
	return false


func _wait_free(unit: GameUnit) -> bool:
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		if not unit.is_activated:
			return true
		await get_tree().process_frame
	return false


## Canvas point (what Camera3D.unproject_position speaks) over a live model of `unit` that the REAL
## pick ray resolves back to that unit — scanned like e2e_mp_los_line so camera framing cannot
## silently starve the suite. INF when nothing clickable was found (a fixture failure, asserted).
func _pick_point(unit: GameUnit) -> Vector2:
	var cam: Camera3D = _main.get_viewport().get_camera_3d()
	if cam == null:
		return Vector2.INF
	for node in _alive_nodes(unit):
		for dy in [0.016, 0.03, 0.0]:
			var pt: Vector2 = cam.unproject_position(node.global_position + Vector3(0.0, dy, 0.0))
			if _main._solo_pick_unit_at(pt) == unit:
				return pt
	return Vector2.INF


## The player's targeting click: a real left-button InputEventMouseButton through the SAME handler
## main._unhandled_input feeds (main.gd:10619) — the click runs the real pick ray and hands off to
## the armed action, not an internal resolver.
func _click_target(pt: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = pt
	ev.global_position = pt
	await _main._solo_targeting_input(ev)


## The radial wheel's own dispatch (the id the button emits), e.g. "solo_shoot" / "solo_auto_rush".
func _press(action_id: String, unit: GameUnit) -> void:
	_main.radial_menu_controller._on_action_selected(action_id, {"game_unit": unit})


func _wait_armed(key: String) -> bool:
	var deadline := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		if _main._solo_target_mode.has(key):
			return true
		await get_tree().process_frame
	return false


func _screen(wx: float, wz: float) -> Vector2:
	var cam: Camera3D = _main.get_viewport().get_camera_3d()
	return cam.unproject_position(Vector3(wx, 0.0, wz))


## A real ObjectManager drag of the whole unit through world-inch offsets from its start
## (`points_in`, (x, z) inches; +z is north) — the player's hand on the models, so the strict cap and
## its movement_capped are the SHIPPED ones (never a hand-emitted signal).
func _drag_unit(unit: GameUnit, points_in: Array) -> void:
	var om: Node3D = _main.object_manager
	var nodes := _alive_nodes(unit)
	if nodes.is_empty():
		return
	var centre := Vector3.ZERO
	for node in nodes:
		centre += node.global_position
	centre /= float(nodes.size())
	om._selected_objects.clear()
	for node in nodes:
		om._selected_objects.append(node)
	om._start_dragging(_screen(centre.x, centre.z))
	assert_bool(om._is_dragging) \
		.override_failure_message("fixture: the drag never started — %d selected, %d movable (phase=%d)" % [
			om._selected_objects.size(), om._movable_selection().size(),
			int(_main.opr_army_manager.game_phase)]) \
		.is_true()
	assert_float(om._strict_cap_meters) \
		.override_failure_message("fixture: no strict cap governs the lesson drag (phase=%d)" % int(_main.opr_army_manager.game_phase)) \
		.is_greater(0.0)
	for p in points_in:
		var off: Vector2 = p
		om._update_drag(_screen(centre.x + off.x * INCH, centre.z + off.y * INCH))
		await _runner.simulate_frames(1)
	om._stop_dragging()


func _log_text() -> String:
	var texts := ""
	for entry in _main.battle_log.entries():
		texts += String((entry as Dictionary).get("text", "")) + "\n"
	return texts


func test_s08_seven_steps_complete(timeout := 120000) -> void:
	assert_int(_lesson.current_index()).is_equal(0)

	var alpha := _find("alpha")
	assert_object(alpha).is_not_null()
	var target := _find("target")
	assert_object(target).is_not_null()

	# Activate on the card, Advance in the Movement row, then a real drag into the forest.
	Flow.select(_main, alpha)
	assert_bool(Flow.press(_main, "Activate")).override_failure_message("no Activate button on Alpha's card").is_true()
	assert_bool(await _wait_index(1)).override_failure_message("index=%d" % _lesson.current_index()).is_true()   # activation open
	Flow.set_mode(_main, ObjectManager.MovementCap.ADVANCE)
	await Flow.drag(_main, get_tree(), alpha, 0.0, -6.0)
	assert_bool(await _wait_index(2)) \
		.override_failure_message("step 0: Alpha must stand in the forest (index=%d terrain=%d)" % [
			_lesson.current_index(),
			_main.terrain_overlay.get_terrain_at_world_position(_alive_nodes(alpha)[0].global_position)]) \
		.is_true()   # Alpha stands in the forest (difficult terrain)

	# Difficult terrain hard-caps a drag: the SHIPPED strict cap governs a real drag of the unit —
	# ObjectManager._update_drag fires movement_capped off its own (capped) measurement. The hand
	# pushes well past the cap and corrects back, so Alpha keeps its lane.
	await _drag_unit(alpha, [Vector2(0, -3), Vector2(0, -8), Vector2(0, -14), Vector2(0, -7), Vector2.ZERO])
	assert_bool(await _wait_index(3)).is_true()   # the cap was experienced

	var card := _main.get_node("UI/LessonCard") as LessonCard
	card.continue_pressed.emit()
	assert_bool(await _wait_index(4)).is_true()   # cover read

	# Shoot through the radial's own "solo_shoot" id, then a real targeting click on the enemy.
	_press("solo_shoot", alpha)
	assert_bool(await _wait_armed("unit")).is_true()
	var target_pt := _pick_point(target)
	assert_vector(target_pt).override_failure_message("fixture: no clickable enemy point found").is_not_equal(Vector2.INF)
	await _click_target(target_pt)
	assert_bool(await _wait_index(5)).is_true()   # the volley fired and logged the cover bonus
	assert_bool(_log_text().contains(" is in cover: +1 Defense (saves on ")) \
		.override_failure_message("no cover line in the battle log:\n%s" % _log_text()) \
		.is_true()

	# Dangerous ground is a read-and-Continue step in 0.3.14 (the player's Rush verb is hidden until the
	# 0.3.15 preview rework), so the card is dismissed instead of a commanded Rush.
	card.continue_pressed.emit()
	assert_bool(await _wait_index(6)).is_true()

	card.continue_pressed.emit()
	var progress := SpielschuleProgress.new(TEST_CFG)
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		progress.load_from_disk()
		if progress.is_completed("S-08"):
			break
		await get_tree().process_frame
	assert_bool(progress.is_completed("S-08")) \
		.override_failure_message("S-08 not completed: index=%d" % _lesson.current_index()) \
		.is_true()
	# The automatic reply refreshes the dock. Its final card layout needs two more frames.
	await Boot.settle(get_tree(), 6)


func test_idle_s08_stays_unfinished(timeout := 60000) -> void:
	await get_tree().create_timer(3.0).timeout
	var progress := SpielschuleProgress.new(TEST_CFG)
	progress.load_from_disk()
	assert_array(SpielschuleLessons.steps_for("S-08")).is_not_empty()
	assert_int(_lesson.current_index()).is_equal(0)
	assert_bool(progress.is_completed("S-08")).is_false()
	await Boot.settle(get_tree())


## The volcanic biome turns trees into monoliths and mine markers into lava pools.
func test_landmarks_frame_both_forests_without_changing_the_rules_terrain(timeout := 60000) -> void:
	var overlay: Node3D = _main.terrain_overlay
	assert_int(overlay.grid_cells.size()).is_equal(80)
	assert_array(overlay.get_wall_segments_world()).is_empty()
	var flanks := {}
	var hazards := 0
	for prop: Dictionary in _main.map_layout_editor.placed_objects:
		var cell: Vector2i = prop.cell
		var kind: int = overlay.grid_cells.get(cell, -1)
		if prop.object_type == "tree":
			assert_int(kind).is_equal(TerrainRules.TerrainType.FOREST)
			# Leave the squads and Alpha's straight advance clear in the centre of this 4' board.
			var x := (cell.x + float(prop.offset.x) - 12.0) * 3.0
			assert_float(absf(x)).is_greater(4.0)
			flanks[Vector2i(signi(cell.x - 12), signi(cell.y - 12))] = true
		else:
			assert_str(prop.object_type).is_equal("mine")
			assert_int(kind).is_equal(TerrainRules.TerrainType.DANGEROUS)
			hazards += 1
	assert_int(flanks.size()).is_equal(4)
	assert_int(hazards).is_greater(0)

	var terrain := AiActRecorder.terrain_line_of(overlay)
	overlay.update_placed_objects([], overlay.table_size_feet, overlay.grid_rotation_degrees)
	assert_dict(AiActRecorder.terrain_line_of(overlay)).is_equal(terrain)


func test_advance_card_leaves_the_squad_and_forest_drag_clear(timeout := 60000) -> void:
	var alpha := _find("alpha")
	Flow.select(_main, alpha)
	assert_bool(Flow.press(_main, "Activate")).is_true()
	assert_bool(await _wait_index(1)).is_true()
	Flow.set_mode(_main, ObjectManager.MovementCap.ADVANCE)
	await get_tree().create_timer(0.6).timeout
	var card: Rect2 = _main.unit_dock.presented_rect()
	assert_bool(card.has_area()).is_true()
	var camera := _main.get_viewport().get_camera_3d()
	for model in _alive_nodes(alpha):
		var start := camera.unproject_position(model.global_position)
		var end := camera.unproject_position(model.global_position + Vector3.FORWARD * 6.0 * INCH)
		var path := Rect2(start, end - start).abs().grow(8.0)
		assert_bool(card.intersects(path)).override_failure_message(
			"Alpha's card covers the drag from %s to %s" % [start, end]).is_false()

	_main.hamburger_button.pressed.emit()
	await get_tree().create_timer(0.3).timeout
	assert_bool(_main.left_panel_scroll.visible).is_true()
	assert_bool(_main.unit_dock.presented_rect().intersects(_main.left_panel_scroll.get_global_rect())).is_false()
	_main.hamburger_button.pressed.emit()
	await _main.left_panel_scroll.visibility_changed
	assert_bool(card.is_equal_approx(_main.unit_dock.presented_rect())).is_true()


func test_loading_a_regular_save_in_the_same_scene_centres_cards_again(timeout := 60000) -> void:
	const SAVE := "user://test_s08_card_position.nml"
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_main, SAVE)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	assert_bool(SoloHarness.autosave(_main)._lesson_paused).is_false()
	assert_bool(_main.object_manager.lesson_drag_readout).is_false()
	var unit: GameUnit = _main.opr_army_manager.get_game_units_for_player(1).front()
	Flow.select(_main, unit)
	await get_tree().create_timer(0.6).timeout
	var card: Rect2 = _main.unit_dock.presented_rect()
	assert_bool(card.has_area()).is_true()
	assert_float(card.get_center().x).is_equal_approx(_main.get_viewport().get_visible_rect().get_center().x, 1.0)


func test_distance_reads_left_to_right_during_a_forward_drag(timeout := 60000) -> void:
	var alpha := _find("alpha")
	Flow.select(_main, alpha)
	assert_bool(Flow.press(_main, "Activate")).is_true()
	assert_bool(await _wait_index(1)).is_true()
	Flow.set_mode(_main, ObjectManager.MovementCap.ADVANCE)
	var om: Node3D = _main.object_manager
	var start := _alive_nodes(alpha)[0].global_position
	om._start_dragging(_screen(start.x, start.z))
	om._update_drag(_screen(start.x, start.z - 3.0 * INCH))
	var label := om.get_node("DragLabel") as Label3D
	assert_bool(label.is_visible_in_tree()).is_true()
	var camera := om.get_viewport().get_camera_3d()
	var centre_px := camera.unproject_position(label.global_position)
	var right_px := camera.unproject_position(label.global_position + label.global_basis.x * 0.01)
	assert_float(right_px.x).override_failure_message(
		"Forest drag distance reads right to left").is_greater(centre_px.x)
	om._stop_dragging()
