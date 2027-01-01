extends GdUnitTestSuite
## Photo view (F9): one owner hides everything but the battlefield and brings it back exactly.
## Real: main.tscn, the root viewport's canvas_cull_mask (CanvasLayers, Controls, the dice tray), the scene's Windows
## (own viewports, hidden by one rule), the camera's cull mask and PhotoView.mark, the selection glow, F9/Esc and any
## other press, a PromptCard and a lost link, a Clear Table that replaces the table meanwhile.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Replaced := preload("res://test/support/replaced_table_facade.gd")
const Session := preload("res://test/support/coop_online_r3_facade.gd")
const Overlay := preload("res://scripts/terrain_overlay.gd")
const HINT := "Photo view: F9 or Esc brings everything back."
const CLOSE := "Photo view: close the open question first."
const MARK := 1 << 17

var t: SkirmishTable
var unit: GameUnit
var _tmp_saves: Array[String] = []


func after_test() -> void:
	for p in _tmp_saves:
		DirAccess.remove_absolute(p)
	_tmp_saves.clear()
	if t != null:
		t.teardown()
	t = null
	unit = null


func _table() -> void:
	t = await SkirmishTable.boot(self, "H")
	unit = t.unit("gff", 1, "Leader", 1, 3, -6, 0)
	await t.runner.simulate_frames(3)


func _online_table() -> void:
	t = await SkirmishTable.boot(self, "O")
	await t.runner.simulate_frames(3)


func _view() -> Node:
	return t.main.get_node_or_null("PhotoView")


func _on() -> bool:
	var v := _view()
	return v != null and v.has_method("is_on") and bool(v.call("is_on"))


func _key_event(code: Key, pressed: bool, ctrl := false, shift := false) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = pressed
	key.ctrl_pressed = ctrl
	key.shift_pressed = shift
	t.main.get_viewport().push_input(key)


func _key(code: Key) -> void:
	_key_event(code, true)
	_key_event(code, false)


func _chord(modifier: Key, code: Key) -> void:
	var ctrl := modifier == KEY_CTRL
	var shift := modifier == KEY_SHIFT
	_key_event(modifier, true, ctrl, shift)
	_key_event(code, true, ctrl, shift)
	_key_event(code, false, ctrl, shift)
	_key_event(modifier, false, false, false)


func _hold_key(code: Key, pressed: bool) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.physical_keycode = code
	key.pressed = pressed
	Input.parse_input_event(key)
	Input.flush_buffered_events()
	await t.runner.simulate_frames(2)


func _right_drag(at: Vector2, delta: Vector2) -> void:
	var root := t.main.get_tree().root
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_RIGHT
	press.pressed = true
	press.position = root.get_screen_transform() * at
	press.global_position = press.position
	root.push_input(press)
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_RIGHT
	motion.position = root.get_screen_transform() * (at + delta)
	motion.global_position = motion.position
	motion.relative = delta
	root.push_input(motion)
	var release := press.duplicate() as InputEventMouseButton
	release.pressed = false
	release.position = motion.position
	release.global_position = motion.position
	root.push_input(release)
	await t.runner.simulate_frames(2)


func _refused(why: String) -> void:
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("%s: F9 entered an open table" % why).is_false()
	var toast := t.main._plain_toast as Label
	assert_object(toast).override_failure_message("%s: no refusal toast" % why).is_not_null()
	assert_bool(toast.visible).override_failure_message("%s: the refusal toast is hidden" % why).is_true()
	assert_str(toast.text).override_failure_message("%s: the refusal toast has the wrong line" % why).is_equal(CLOSE)


## Press F9 and let the first-time hint wait pass.
func _hide() -> void:
	_key(KEY_F9)
	await t.main.get_tree().create_timer(1.7).timeout
	await t.runner.simulate_frames(2)


func test_f9_hides_the_interface_and_brings_everything_back() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	var cam := t.main.get_viewport().get_camera_3d()
	var cam_mask := cam.cull_mask
	assert_int(cam_mask & MARK).override_failure_message("fixture: the camera does not see layer %d" % MARK).is_not_equal(0)
	assert_bool(_on()).is_false()
	# Mechanism with the real scene: CanvasLayers, Controls and the dice tray are CanvasItems in the root viewport, so
	# canvas_cull_mask 0 culls them.
	var info := t.main.get_node("UI/HUD/InfoLabel") as Label
	var tray := t.main.dice_roller_control as Control
	for item: Array in [[info, "InfoLabel"], [tray, "dice tray"]]:
		assert_object((item[0] as CanvasItem).get_viewport()).override_failure_message("%s is not in the root viewport" % item[1]).is_same(root)
	# first F9: the hint is written at once, the picture stays for 1.5 s, then everything hides
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_int(t.count(HINT)).override_failure_message("the first F9 wrote %d hint lines: %s" % [t.count(HINT), t.lines]).is_equal(1)
	assert_bool(_on()).override_failure_message("the view hid before the hint could be read").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	await t.main.get_tree().create_timer(0.8).timeout
	assert_bool(_on()).override_failure_message("the view hid before 1.5 s").is_false()
	await t.main.get_tree().create_timer(1.0).timeout
	await t.runner.simulate_frames(2)
	assert_bool(_on()).is_true()
	assert_int(root.canvas_cull_mask).override_failure_message("the root viewport still draws CanvasItems").is_equal(0)
	for item: Array in [[info, "InfoLabel"], [tray, "dice tray"]]:
		var ci := item[0] as CanvasItem
		assert_int(ci.visibility_layer & root.canvas_cull_mask).override_failure_message("%s is not culled by the root mask" % item[1]).is_equal(0)
	assert_int(cam.cull_mask & MARK).override_failure_message("the camera still sees the mark layer").is_equal(0)
	# a mark made while the view is on is switched at once
	var ruler := PinnedRuler.new()
	t.main.add_child(ruler)
	ruler.setup(1, 1, Vector3.ZERO, Vector3(0.05, 0, 0), 2.0, false, Color.WHITE)
	var line := ruler.get_node("RulerLine") as MeshInstance3D
	assert_bool(line.is_in_group("photo_mark")).override_failure_message("a mark made while on is not in photo_mark").is_true()
	assert_int(line.layers).override_failure_message("a mark made while on is not on the mark layer").is_equal(MARK)
	assert_int(cam.cull_mask & line.layers).override_failure_message("a mark made while on is still seen by the camera").is_equal(0)
	Replaced.toast(t.main, "Just a line")
	await t.runner.simulate_frames(2)
	assert_int(root.canvas_cull_mask).override_failure_message("a harmless toast left the photo view").is_equal(0)
	# second F9: leaves at once; every mask comes back; no second hint
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	assert_int(cam.cull_mask).override_failure_message("the camera's cull mask changed").is_equal(cam_mask)
	assert_int(line.layers).override_failure_message("the marked ruler did not get its own layer back").is_not_equal(MARK)
	assert_int(t.count(HINT)).override_failure_message("a later activation wrote the hint again").is_equal(1)
	# third F9 with the flag seen: hides at once, no wait
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("the seen flag did not make the next F9 immediate").is_true()
	assert_int(root.canvas_cull_mask).is_equal(0)
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).is_false()

func test_camera_passes_and_any_other_press_leaves_and_is_consumed() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	var cam := t.main.get_viewport().get_camera_3d()
	await _hide()
	assert_bool(_on()).is_true()
	# the wheel zooms the camera and keeps the view on
	var zoom: float = t.main.camera_pivot.get_zoom()
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = root.get_screen_transform() * Vector2(960, 540)
	wheel.global_position = wheel.position
	root.push_input(wheel)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("the wheel ended the view").is_true()
	assert_float(t.main.camera_pivot.get_zoom()).override_failure_message("the wheel did not zoom the camera").is_not_equal(zoom)
	# a left click on a model is taken and selects nothing; the view stays on
	var model := unit.models[0] as ModelInstance
	var node: Node3D = model.node
	var at := cam.unproject_position(node.global_position + Vector3(0, 0.016, 0))
	assert_array(t.main.object_manager.get_selected_objects()).is_empty()
	Boot.click_canvas(root, at, true)
	Boot.click_canvas(root, at, false)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("a left click ended the view").is_true()
	assert_array(t.main.object_manager.get_selected_objects()).override_failure_message("the click selected a model").is_empty()
	assert_int(root.canvas_cull_mask).is_equal(0)
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	# a game key ends the view and is consumed: Delete leaves the selection standing
	t.main.object_manager.select_objects([node])
	await _hide()
	_key(KEY_DELETE)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("Delete did not end the view").is_false()
	assert_bool(is_instance_valid(node) and node.is_inside_tree()).override_failure_message("Delete acted through the photo view").is_true()
	assert_array(t.main.object_manager.get_selected_objects()).override_failure_message("Delete dropped the selection").is_not_empty()
	t.main.object_manager.deselect_all()
	# a question of the partner ends it at once
	await _hide()
	var card := PromptCard.new("Strike back?", "Choose", "Strike back", "Hold")
	t.main.add_child(card)
	await t.runner.simulate_frames(3)
	assert_bool(_on()).override_failure_message("a prompt card did not end the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	card.queue_free()
	await t.runner.simulate_frames(2)
	# a lost link ends it at once
	await _hide()
	Session.set_reconnecting(t.main, true)
	await t.runner.simulate_frames(3)
	assert_bool(_on()).override_failure_message("a lost link did not end the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	Session.set_reconnecting(t.main, false)


func test_ctrl_d_and_shift_a_end_the_view_and_are_consumed() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	var line := t.unit("gff", 1, "Line", 3, 3, 4, 4)
	var nodes: Array = []
	for model in line.models:
		nodes.append((model as ModelInstance).node)
	t.main.object_manager.select_objects(nodes)
	var first: Node3D = nodes[0]
	var before_count: int = t.main.object_manager.get_child_count()
	await _hide()
	_chord(KEY_CTRL, KEY_D)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("Ctrl+D did not end the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	assert_int(t.main.object_manager.get_child_count()).override_failure_message("Ctrl+D duplicated through the photo view").is_equal(before_count)
	await _hide()
	var before := first.global_position
	_chord(KEY_SHIFT, KEY_A)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("Shift+A did not end the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	assert_bool(first.global_position.is_equal_approx(before)).override_failure_message("Shift+A rearranged through the photo view").is_true()


func test_f9_is_refused_while_a_key_is_held() -> void:
	await _table()
	await _hold_key(KEY_W, true)
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("F9 entered while W was held").is_false()
	await _hold_key(KEY_W, false)

func test_a_hidden_strip_shown_during_the_view_ends_it() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	Replaced.show_strip(t.main)
	Replaced.hide_strip(t.main)
	await t.runner.simulate_frames(2)
	await _hide()
	assert_bool(_on()).is_true()
	Replaced.show_strip(t.main)
	await t.runner.simulate_frames(3)
	assert_bool(_on()).override_failure_message("the Ambush strip did not end the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	assert_bool(Replaced.strip_visible(t.main)).override_failure_message("the Ambush strip stayed hidden").is_true()


func test_host_lost_and_game_over_end_the_view() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	await _hide()
	Replaced.set_host_away(t.main, true)
	await t.runner.simulate_frames(3)
	assert_bool(_on()).override_failure_message("a lost host did not end the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	Replaced.set_host_away(t.main, false)
	await _hide()
	var layer := GameOverPanel.open(t.main, "Game over", Callable())
	await t.runner.simulate_frames(3)
	assert_bool(_on()).override_failure_message("the game-over panel did not end the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	assert_bool(layer.visible).override_failure_message("the game-over panel stayed hidden").is_true()
	layer.queue_free()


func test_a_window_during_the_first_delay_blocks_entry_and_stays_visible() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	_key(KEY_F9)
	await t.main.get_tree().create_timer(0.2).timeout
	var dialog := t.main.save_game_dialog as Window
	dialog.open(false)
	await t.main.get_tree().create_timer(1.6).timeout
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("a new window did not block entry after the delay").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	assert_bool(dialog.visible).override_failure_message("the new window was hidden").is_true()
	dialog.visible = false


func test_a_pick_started_while_on_ends_the_view() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	await _hide()
	assert_bool(_on()).is_true()
	t.main._solo_target_mode = {"unit": unit, "melee": false}
	await t.runner.simulate_frames(3)
	assert_bool(_on()).override_failure_message("a pick that started while on left the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	t.main._solo_target_mode = {}


func test_leaving_drops_a_held_camera_turn_or_pan() -> void:
	await _table()
	await _hide()
	assert_bool(_on()).is_true()
	var root := t.main.get_tree().root
	var cam: Node3D = t.main.camera_pivot
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_RIGHT
	press.pressed = true
	press.position = root.get_screen_transform() * Vector2(960, 540)
	press.global_position = press.position
	root.push_input(press)
	var pan := press.duplicate() as InputEventMouseButton
	pan.button_index = MOUSE_BUTTON_MIDDLE
	root.push_input(pan)
	await t.runner.simulate_frames(2)
	assert_bool(cam._is_rotating).override_failure_message("fixture: the right button did not start a turn").is_true()
	assert_bool(cam._is_panning).override_failure_message("fixture: the middle button did not start a pan").is_true()
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).is_false()
	assert_bool(cam._is_rotating).override_failure_message("the held turn outlived the view").is_false()
	assert_bool(cam._is_panning).override_failure_message("the held pan outlived the view").is_false()


func test_entry_releases_focus_and_the_camera_stops_asking_the_ui() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	t.main._set_chat_visible(true)
	var field := t.main._chat_input as LineEdit
	field.grab_focus()
	await t.runner.simulate_frames(2)
	assert_bool(field.has_focus()).override_failure_message("fixture: the chat field did not take focus").is_true()
	await _hide()
	assert_bool(_on()).is_true()
	assert_object(t.main.get_viewport().gui_get_focus_owner()).override_failure_message("the chat field kept focus into the photo view").is_null()
	assert_bool(t.main.camera_pivot.get("_photo") == true).override_failure_message("the camera did not get the photo flag").is_true()
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).is_false()
	assert_bool(t.main.camera_pivot.get("_photo") == true).override_failure_message("the camera kept the photo flag after the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	t.main._set_chat_visible(false)


func test_any_new_panel_ends_the_view_while_a_toast_does_not() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	await _hide()
	Replaced.toast(t.main, "Just a line")
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("a harmless toast ended the view").is_true()
	var view := _view()
	var panels_before: int = (view.get("_panels") as Array).size()
	var panel := ColorRect.new()
	t.main.get_node("UI").add_child(panel)
	await t.runner.simulate_frames(3)
	assert_int((view.get("_panels") as Array).size()).is_equal(panels_before + 1)
	assert_bool(_on()).override_failure_message("a new visible panel did not end the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	assert_bool(panel.visible).override_failure_message("the new panel was hidden").is_true()
	panel.queue_free()
	await t.runner.simulate_frames(2)
	assert_int((view.get("_panels") as Array).size()).override_failure_message("a freed panel stayed in _panels").is_equal(panels_before)


func test_esc_ends_the_view_and_is_consumed() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	await _hide()
	assert_bool(_on()).is_true()
	_key(KEY_ESCAPE)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("Esc did not end the view").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)


## The bare model node of the fixture gets a mesh, as a spawned figure has: the selection glow lives on mesh overlays.
func _with_mesh(node: Node3D) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.name = "Body"
	mesh.mesh = BoxMesh.new()
	node.add_child(mesh)
	return mesh


func test_selection_glow_and_masks_survive_a_replaced_table() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	var cam := t.main.get_viewport().get_camera_3d()
	var cam_mask := cam.cull_mask
	var node: Node3D = (unit.models[0] as ModelInstance).node
	var mesh := _with_mesh(node)
	t.main.object_manager.select_objects([node])
	assert_object(mesh.material_overlay).override_failure_message("fixture: the selected model has no glow").is_not_null()
	await _hide()
	assert_bool(_on()).is_true()
	assert_object(mesh.material_overlay).override_failure_message("the selection glow is still on the model").is_null()
	assert_array(t.main.object_manager.get_selected_objects()).override_failure_message("the selection itself changed").is_not_empty()
	# the table is replaced while the view is on
	await Replaced.clear_table(t.main)
	await t.runner.simulate_frames(3)
	assert_bool(_on()).override_failure_message("the clear ended the view; the masks must hold across the replacement").is_true()
	assert_array(t.main.object_manager.get_selected_objects()).is_empty()
	var fresh: GameUnit = t.unit("gff", 1, "Fresh", 1, 3, 4, 4)
	await t.runner.simulate_frames(3)
	var fresh_node: Node3D = (fresh.models[0] as ModelInstance).node
	var fresh_mesh := _with_mesh(fresh_node)
	t.main.object_manager.select_objects([fresh_node])
	assert_object(fresh_mesh.material_overlay).override_failure_message("a selection made while on glows through the photo view").is_null()
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).is_false()
	assert_int(root.canvas_cull_mask).override_failure_message("the root mask was not restored after the replacement").is_equal(full)
	assert_int(cam.cull_mask).override_failure_message("the camera mask was not restored after the replacement").is_equal(cam_mask)
	assert_array(t.main.object_manager.get_selected_objects()).override_failure_message("the new selection was lost on exit").is_not_empty()
	assert_object(fresh_mesh.material_overlay).override_failure_message("the selection glow did not come back on the current selection").is_not_null()

func test_f9_is_refused_while_a_question_is_open() -> void:
	await _table()
	var dialog := t.main.save_game_dialog as Window
	dialog.open(false)
	await t.runner.simulate_frames(2)
	assert_bool(dialog.visible).is_true()
	await _refused("save dialog")
	assert_bool(dialog.visible).override_failure_message("the open save dialog was hidden").is_true()
	dialog.visible = false
	var editor: Control = t.main.map_layout_editor
	editor.visible = true
	await t.runner.simulate_frames(2)
	await _refused("wall editor")
	assert_bool(editor.visible).override_failure_message("the open wall editor was hidden").is_true()
	editor.visible = false
	var toast := t.main._plain_toast as Label
	toast.hide()
	var card := PromptCard.new("Strike back?", "Choose", "Strike back", "Hold")
	t.main.add_child(card)
	await t.runner.simulate_frames(2)
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("prompt card: F9 entered an open table").is_false()
	assert_bool(card.visible).override_failure_message("the open card was hidden").is_true()
	assert_bool(toast.visible).override_failure_message("the prompt card let a refusal toast through").is_false()
	card.queue_free()
	await t.runner.simulate_frames(2)
	t.main._solo_model_pick = {"unit": unit, "chain": [unit], "outcome": []}
	await _refused("Takedown waiting")
	t.main._solo_model_pick = {}
	t.main._solo_deploy_ui_show("Waiting for the other table…", "", Callable())
	await t.runner.simulate_frames(2)
	await _refused("waiting strip")
	assert_bool(Replaced.strip_visible(t.main)).override_failure_message("the waiting strip was hidden").is_true()
	Replaced.hide_strip(t.main)
	t.main._solo_target_mode = {"unit": unit, "melee": false}
	await _refused("attack target pick")
	t.main._solo_target_mode = {}


func test_right_click_on_a_figure_and_a_wall_only_turns_the_camera() -> void:
	await _table()
	await _hide()
	assert_bool(_on()).is_true()
	var root := t.main.get_tree().root
	var cam := t.main.get_viewport().get_camera_3d()
	var node: Node3D = (unit.models[0] as ModelInstance).node
	var at := cam.unproject_position(node.global_position + Vector3(0, 0.016, 0))
	var yaw: float = t.main.camera_pivot._yaw
	await _right_drag(at, Vector2(24, 0))
	assert_bool(_on()).override_failure_message("the right drag ended the view").is_true()
	assert_array(t.main.object_manager.get_selected_objects()).override_failure_message("the right click selected a figure").is_empty()
	assert_bool(t.main.is_radial_menu_open()).override_failure_message("the right click opened the menu").is_false()
	assert_float(t.main.camera_pivot._yaw).override_failure_message("the right drag did not turn the camera").is_not_equal(yaw)
	var wall := StaticBody3D.new()
	wall.name = "TestWall"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.08, 0.05, 0.02)
	shape.shape = box
	wall.add_child(shape)
	t.main.table.add_child(wall)
	wall.global_position = Vector3(0.0, 0.025, 0.0)
	await t.runner.simulate_frames(2)
	var wall_at := cam.unproject_position(wall.global_position)
	yaw = t.main.camera_pivot._yaw
	await _right_drag(wall_at, Vector2(24, 0))
	assert_bool(_on()).override_failure_message("the wall right drag ended the view").is_true()
	assert_array(t.main.object_manager.get_selected_objects()).override_failure_message("the right click selected a wall").is_empty()
	assert_bool(t.main.is_radial_menu_open()).override_failure_message("the wall right click opened the menu").is_false()
	assert_float(t.main.camera_pivot._yaw).override_failure_message("the wall right drag did not turn the camera").is_not_equal(yaw)


func test_coloured_areas_are_marked_and_areas_built_during_the_view_are_marked_at_once() -> void:
	await _table()
	var overlay = t.main.terrain_overlay
	overlay.set_deployment_zones_visible(true)
	overlay.set_deployment_zones(Overlay.DeploymentType.FRONT_LINE)
	overlay.update_objectives([Vector3.ZERO], [0])
	overlay.show_scout_phase_overlay(true, 9.0, 0.0, [])
	overlay.update_overlay({Vector2i.ZERO: Overlay.TerrainType.RUINS}, Vector2(6, 4), 0.0)
	await t.runner.simulate_frames(2)
	await _hide()
	assert_bool(_on()).is_true()
	var before: Array = []
	before.append_array(overlay.deployment_zone_meshes)
	before.append_array(overlay.scout_overlay_meshes)
	before.append_array(overlay.overlay_meshes)
	before.append_array(overlay.objective_ring_meshes)
	for token in overlay.objective_meshes:
		before.append(token.get_node("Border"))
		before.append(token.get_node("Fill"))
		before.append(token.get_node("Number"))
	for node in before:
		assert_bool(node.is_in_group("photo_mark")).override_failure_message("%s is not marked for the photo view" % node.get_path()).is_true()
		assert_int((node as VisualInstance3D).layers).override_failure_message("%s is not on the mark layer" % node.get_path()).is_equal(MARK)
	overlay.set_deployment_zones(Overlay.DeploymentType.FRONT_LINE)
	overlay.update_objectives([Vector3(0.25, 0.0, 0.0)], [0])
	overlay.show_scout_phase_overlay(true, 9.0, 0.0, [])
	overlay.update_overlay({Vector2i.ZERO: Overlay.TerrainType.FOREST}, Vector2(6, 4), 0.0)
	await t.runner.simulate_frames(2)
	var fresh: Array = []
	fresh.append_array(overlay.deployment_zone_meshes)
	fresh.append_array(overlay.scout_overlay_meshes)
	fresh.append_array(overlay.overlay_meshes)
	fresh.append_array(overlay.objective_ring_meshes)
	for token in overlay.objective_meshes:
		fresh.append(token.get_node("Border"))
		fresh.append(token.get_node("Fill"))
		fresh.append(token.get_node("Number"))
	for node in fresh:
		assert_bool(node.is_in_group("photo_mark")).override_failure_message("%s built during the view is not marked" % node.get_path()).is_true()
		assert_int((node as VisualInstance3D).layers).override_failure_message("%s built during the view is not on the mark layer" % node.get_path()).is_equal(MARK)


func test_a_tinted_map_and_a_deployment_zone_come_back_after_the_view_and_a_save_keeps_the_tint() -> void:
	await _table()
	var overlay = t.main.terrain_overlay
	var editor = t.main.map_layout_editor
	var cell := Vector2i(10, 12)
	editor.grid_cells[cell] = Overlay.TerrainType.RUINS
	t.main._on_map_layout_updated(editor.grid_cells, Vector2(6, 4), 0.0, [], [])
	overlay.set_deployment_zones_visible(true)
	overlay.set_deployment_zones(Overlay.DeploymentType.FRONT_LINE)
	await t.runner.simulate_frames(2)
	assert_array(overlay.overlay_meshes).override_failure_message("fixture: the tinted map built no tint mesh").is_not_empty()
	assert_array(overlay.deployment_zone_meshes).override_failure_message("fixture: no deployment zone was built").is_not_empty()
	var tint := overlay.overlay_meshes[0] as MeshInstance3D
	var zone := overlay.deployment_zone_meshes[0] as MeshInstance3D
	var tint_layers := tint.layers
	var zone_layers := zone.layers
	assert_bool(tint.visible).is_true()
	assert_bool(zone.visible).is_true()
	await _hide()
	assert_bool(_on()).is_true()
	assert_int(tint.layers).override_failure_message("the tint is not marked for the photo view").is_equal(MARK)
	assert_int(zone.layers).override_failure_message("the deployment zone is not marked for the photo view").is_equal(MARK)
	var path := "user://e2e_photo_view_tint_%d.nml" % Time.get_ticks_usec()
	_tmp_saves.append(path)
	assert_int(t.main.save_manager.save_game(path)).override_failure_message("saving during the photo view failed").is_equal(OK)
	var file := FileAccess.open(path, FileAccess.READ)
	assert_object(file).override_failure_message("the save made during the view cannot be read").is_not_null()
	if file != null:
		var parsed = JSON.parse_string(file.get_as_text())
		file.close()
		assert_bool(parsed is Dictionary).override_failure_message("the save made during the view is not JSON").is_true()
		if parsed is Dictionary:
			var cells: Dictionary = (parsed as Dictionary).get("table", {}).get("grid_cells", {})
			assert_int(int(cells.get("%d,%d" % [cell.x, cell.y], -1))).override_failure_message("the save made during the view lost the tint cell: %s" % str(cells)).is_equal(Overlay.TerrainType.RUINS)
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).is_false()
	assert_int(tint.layers).override_failure_message("the tint did not get its layer back").is_equal(tint_layers)
	assert_int(zone.layers).override_failure_message("the deployment zone did not get its layer back").is_equal(zone_layers)
	assert_bool(tint.visible).override_failure_message("the tint was hidden after the view").is_true()
	assert_bool(zone.visible).override_failure_message("the deployment zone was hidden after the view").is_true()


func test_an_objective_the_host_changes_during_the_view_on_a_guest_table_is_hidden_at_once_and_stands_after() -> void:
	await _online_table()
	t.net.is_host = false
	t.net.my_slot = 2
	t.main._on_remote_table_settings_changed({"objectives": [[0.0, 0.0, 0.0, 0]]})
	await t.runner.simulate_frames(2)
	var overlay = t.main.terrain_overlay
	assert_int(overlay.objective_meshes.size()).override_failure_message("fixture: the host's objective was not placed").is_equal(1)
	await _hide()
	assert_bool(_on()).is_true()
	var spot := Vector3(0.25, 0.0, 0.0)
	t.main._on_remote_table_settings_changed({"objectives": [[spot.x, spot.y, spot.z, 1]]})
	await t.runner.simulate_frames(2)
	assert_bool(_on()).override_failure_message("the host's objective change ended the guest's view").is_true()
	assert_int(overlay.objective_meshes.size()).is_equal(1)
	var token := overlay.objective_meshes[0] as Node3D
	var ring := overlay.objective_ring_meshes[0] as MeshInstance3D
	assert_array(overlay.get_objective_owners()).is_equal([1])
	assert_bool(overlay.get_objectives()[0].is_equal_approx(spot)).is_true()
	var meshes: Array = [ring, token.get_node("Border"), token.get_node("Fill"), token.get_node("Number")]
	for mesh in meshes:
		assert_bool((mesh as Node).is_in_group("photo_mark")).override_failure_message("%s built while the host changed the objective is not marked" % (mesh as Node).get_path()).is_true()
		assert_int((mesh as VisualInstance3D).layers).override_failure_message("%s built while the host changed the objective is not on the mark layer" % (mesh as Node).get_path()).is_equal(MARK)
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).is_false()
	for i in range(3):
		assert_int((meshes[i] as VisualInstance3D).layers).override_failure_message("%s kept the mark layer after the view" % (meshes[i] as Node).get_path()).is_not_equal(MARK)
	assert_bool(token.visible).is_true()
	assert_bool(ring.visible).is_true()
	assert_array(overlay.get_objective_owners()).is_equal([1])
	assert_bool(overlay.get_objectives()[0].is_equal_approx(spot)).is_true()


func test_a_camera_whose_mark_bit_was_off_gets_it_back_off() -> void:
	await _table()
	var cam := t.main.get_viewport().get_camera_3d()
	var was := cam.cull_mask & ~MARK
	cam.cull_mask = was
	await _hide()
	assert_bool(_on()).is_true()
	assert_int(cam.cull_mask).override_failure_message("the camera mask changed while on").is_equal(was)
	_key(KEY_F9)
	await t.runner.simulate_frames(2)
	assert_bool(_on()).is_false()
	assert_int(cam.cull_mask).override_failure_message("the camera got a mark bit it never had").is_equal(was)


func test_w_held_when_a_card_ends_the_view_does_not_keep_it_on() -> void:
	await _table()
	var root := t.main.get_tree().root
	var full := root.canvas_cull_mask
	await _hide()
	assert_bool(_on()).is_true()
	await _hold_key(KEY_W, true)
	var card := PromptCard.new("Strike back?", "Choose", "Strike back", "Hold")
	t.main.add_child(card)
	await t.runner.simulate_frames(3)
	assert_bool(_on()).override_failure_message("the card did not end the view while W was held").is_false()
	assert_int(root.canvas_cull_mask).is_equal(full)
	await _hold_key(KEY_W, false)
	card.queue_free()
