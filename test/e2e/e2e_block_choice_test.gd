extends GdUnitTestSuite
## Owner choices on an imported block, through the same viewport as play.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Redeploy := preload("res://test/support/redeploy_facade.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const LIST := "res://test/fixtures/regiment_saurians.json"
var _before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _epoch: int
var _answers: Array
var guards: GameUnit
var tray: RegimentTray
var camera: Camera3D


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 213
	_answers = []
	Boot.arm_harness_mode()
	_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)


func after_test() -> void:
	await Boot.settle(get_tree(), 4)
	AiActRecorder.rules_epoch = _epoch
	Boot.free_stray_root_nodes(get_tree(), _before)


func _setup_block() -> void:
	var am: OPRArmyManager = _main.opr_army_manager
	var army := am.api_client.build_army_offline(JSON.parse_string(FileAccess.get_file_as_string(LIST)))
	army.player_id = 1
	am.armies[1] = army
	await am.spawn_army(army)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	guards = am.unit_to_game_unit[army.units[0]]
	tray = am.regiments[guards.unit_id].tray
	camera = Camera3D.new()
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.85
	camera.make_current()
	await _drag(guards.models[2].node)
	am.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloHarness.controller(_main)
	am.game_phase = OPRArmyManager.GamePhase.PLAYING
	am.current_round = 3
	camera.size = 0.48
	camera.global_position = tray.global_position + Vector3.UP
	camera.rotation = Vector3(-PI / 2, 0, 0)
	await Boot.settle(get_tree())


func _drag(member: Node3D) -> void:
	var vp := _main.get_viewport()
	var cam := vp.get_camera_3d()
	var start := member.global_position
	cam.global_position = start + Vector3(0, 1.5, 0.01)
	cam.look_at(start, Vector3.FORWARD)
	await Boot.settle(get_tree())
	var a := cam.unproject_position(start)
	var b := cam.unproject_position(start.move_toward(Vector3.ZERO, 0.35))
	Boot.motion_canvas(vp, a)
	await get_tree().process_frame
	Boot.click_canvas(vp, a, true)
	await get_tree().process_frame
	var last := a
	for i in range(1, 7):
		var at := a.lerp(b, i / 6.0)
		Boot.motion_canvas(vp, at, at - last)
		last = at
		await get_tree().process_frame
	Boot.click_canvas(vp, b, false)
	await get_tree().create_timer(0.4).timeout


func _ask(ctx := {}) -> void:
	_answers.append(await SoloHarness.owner_choice(_main, guards, "post_melee:" + guards.unit_id, ["3", "consolidate", "block"], ctx))


func _card() -> PromptCard:
	for child in _main.get_children():
		if child is PromptCard and child.visible:
			return child
	return null


func _key(code: Key, down := true, ctrl := false) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = down
	ev.ctrl_pressed = ctrl
	_main.get_viewport().push_input(ev)
	await Boot.settle(get_tree(), 2)


func _click(button: Button) -> void:
	var pos := button.get_global_transform_with_canvas() * (button.size / 2)
	Boot.click_canvas(_main.get_viewport(), pos, true)
	Boot.click_canvas(_main.get_viewport(), pos, false)
	await Boot.settle(get_tree(), 3)


func test_surviving_block_can_choose_to_stay() -> void:
	await _setup_block()
	var stood := tray.global_transform
	_ask.call_deferred()
	await Boot.settle(get_tree(), 5)
	var card := _card()
	assert_object(card).is_not_null()
	if card == null:
		await _key(KEY_ESCAPE)
		return
	assert_str(card.ok_button.text).is_equal("Move")
	assert_str(card.cancel_button.text).is_equal("Stay")
	assert_str(card._extra[0].text).is_equal("Turn")
	await _click(card.cancel_button)
	assert_bool(str(_answers.front()).begins_with("pose:")).is_true()
	assert_bool(tray.global_transform.is_equal_approx(stood)).is_true()


func _mouse_shift(by: Vector3) -> void:
	var vp := _main.get_viewport()
	var a := camera.unproject_position(tray.global_position)
	var b := camera.unproject_position(tray.global_position + by)
	Boot.motion_canvas(vp, a)
	Boot.click_canvas(vp, a, true)
	await get_tree().process_frame
	Boot.motion_canvas(vp, b, b - a)
	await get_tree().process_frame
	Boot.click_canvas(vp, b, false)
	await Boot.settle(get_tree(), 2)


func _aim(yaw: float) -> void:
	await _key(KEY_R)
	var p := tray.global_position + Vector3(sin(yaw), 0, cos(yaw)) * 0.095
	Boot.motion_canvas(_main.get_viewport(), camera.unproject_position(p))
	await _key(KEY_R, false)


func _open() -> PromptCard:
	_ask.call_deferred()
	await Boot.settle(get_tree(), 5)
	var card := _card()
	assert_object(card).is_not_null()
	return card


func _guide(degrees: float) -> void:
	assert_bool(tray.is_arc_visible()).is_true()
	assert_float(rad_to_deg(tray.path_preview.get("left_rad", -1.0))).is_equal_approx(degrees, 0.05)


func test_turn_then_escape_then_move() -> void:
	await _setup_block()
	var stood := tray.global_transform
	var face := tray.global_rotation.y
	var anchor: Vector3 = tray.core_pose().anchor
	var card := await _open()
	if card == null:
		return
	_guide(180.0)
	await _click(card._extra[0])
	await _aim(face + PI * 0.75)
	_guide(45.0)
	assert_float(angle_difference(face, tray.global_rotation.y)).is_equal_approx(PI * 0.75, 0.001)
	assert_bool(tray.global_position.is_equal_approx(stood.origin)).is_true()
	await _key(KEY_ESCAPE)
	assert_object(_card()).is_same(card)
	assert_bool(tray.global_transform.is_equal_approx(stood)).is_true()
	_guide(180.0)
	await _click(card.ok_button)
	assert_bool(tray.is_arc_visible()).is_false()
	await _aim(face - PI / 2)
	var inch := Vector3(0.6, 0, 0.8) * 0.0254
	await _mouse_shift(inch * 3.05)
	await _key(KEY_ENTER)
	assert_array(_answers).is_empty()
	assert_str(Redeploy.last_toast(_main)).contains('3"')
	assert_float(tray.global_position.distance_to(stood.origin) / 0.0254).is_equal_approx(3.05, 0.001)
	await _mouse_shift(-inch * 0.05)
	await _key(KEY_ENTER)
	assert_int(_answers.size()).is_equal(1)
	if _answers.size() == 1:
		var pose := str(_answers[0]).trim_prefix("pose:").replace(";", ",").split(",")
		assert_float(angle_difference(face, float(pose[0]))).is_equal_approx(0, 0.0001)
		var offset := Vector3(float(pose[1]), anchor.y, float(pose[2])) - anchor
		assert_float(offset.distance_to(inch * 3.0)).is_less(0.00001)
	assert_bool(tray.global_transform.is_equal_approx(stood)).is_true()
	assert_bool(tray.is_arc_visible()).is_false()


## The step a rule gives after a melee: the block moves by the inches of the rule in any direction, and nothing turns it.
func test_the_step_of_a_rule_moves_the_block_and_does_not_turn_it(rule: String, inches: float, strikes: bool, test_parameters := [
		["Hit & Run", 3.0, false], ["Enhanced Harassing", 6.0, true]]) -> void:
	await _setup_block()
	var stood := tray.global_transform
	var face := tray.global_rotation.y
	var anchor: Vector3 = tray.core_pose().anchor
	var far := str(int(inches))
	var hints: Array = [far, "step", rule] + (["3"] if strikes else []) + ["block"]
	var ask := func() -> void: _answers.append(await SoloHarness.owner_choice(_main, guards, "post_melee:%s:step" % guards.unit_id, hints, {}))
	ask.call_deferred()
	await Boot.settle(get_tree(), 5)
	var card := _card()
	assert_object(card).is_not_null()
	if card == null:
		return
	assert_str(card._text_label.text).is_equal("%s: %s may step out of the melee.%s\nMove up to %s\" in any direction, or stay." % [rule, guards.get_name(),
		" End within 3\" of an enemy to use Retreating Strike." if strikes else "", far])
	assert_array([card.ok_button.text, card.cancel_button.text, card._extra.size()]).is_equal(["Move", "Stay", 0])
	_guide(0.0)
	await _click(card.ok_button)
	await _aim(face + PI / 2)
	assert_float(angle_difference(face, tray.global_rotation.y)).is_equal_approx(0.0, 0.0001)
	var inch := Vector3(-0.6, 0, -0.8) * 0.0254
	await _mouse_shift(inch * (inches + 0.05))
	await _key(KEY_ENTER)
	assert_array(_answers).is_empty()
	assert_str(Redeploy.last_toast(_main)).contains('Move up to %s"' % far)
	await _mouse_shift(-inch * 0.05)
	await _key(KEY_ENTER)
	assert_int(_answers.size()).is_equal(1)
	if _answers.is_empty():
		return
	var pose := str(_answers.pop_front()).trim_prefix("pose:").replace(";", ",").split(",")
	assert_float(angle_difference(face, float(pose[0]))).is_equal_approx(0.0, 0.0001)
	assert_float((Vector3(float(pose[1]), anchor.y, float(pose[2])) - anchor).distance_to(inch * inches)).is_less(0.00001)
	assert_bool(tray.global_transform.is_equal_approx(stood)).is_true()
	# nobody answers before the round ends: the step is voluntary, so the block stays
	ask.call_deferred()
	await Boot.settle(get_tree(), 5)
	assert_object(_card()).is_not_null()
	_main.opr_army_manager.current_round += 1
	await Boot.settle(get_tree(), 4)
	assert_array(_answers).contains_exactly(["stay"])


## Up to 0.1 inch without a turn is no move, as at every drop: the answer is the place where the block stood.
func test_a_block_that_hardly_moves_stays(inches: float, test_parameters := [[0.05], [0.2]]) -> void:
	await _setup_block()
	var anchor: Vector3 = tray.core_pose().anchor
	_ask.call_deferred()
	await Boot.settle(get_tree(), 5)
	var card := _card()
	assert_object(card).is_not_null()
	if card == null:
		return
	await _click(card.ok_button)
	await _mouse_shift(Vector3(-0.6, 0, -0.8) * inches * 0.0254)
	await _key(KEY_ENTER)
	assert_int(_answers.size()).is_equal(1)
	var pose := str(_answers.pop_front()).trim_prefix("pose:").replace(";", ",").split(",")
	assert_float((Vector3(float(pose[1]), anchor.y, float(pose[2])) - anchor).length() / 0.0254).is_equal_approx(inches if inches > 0.1 else 0.0, 0.001)


func test_half_turn_both_ways() -> void:
	await _setup_block()
	var face := tray.global_rotation.y
	var centre := tray.global_position
	for signum in [-1, 1]:
		var card := await _open()
		if card == null:
			return
		await _click(card._extra[0])
		await _aim(face + signum * PI * 0.75)
		await _aim(face + signum * PI)
		await _mouse_shift(Vector3.RIGHT * 0.0254)
		assert_bool(centre.is_equal_approx(tray.global_position)).is_true()
		await _key(KEY_ENTER)
		assert_int(_answers.size()).is_equal(1)
		if _answers.is_empty():
			return
		var yaw := float(str(_answers.pop_front()).trim_prefix("pose:").get_slice(";", 0))
		assert_float(absf(angle_difference(face, yaw))).is_equal_approx(PI, 0.0001)


func test_a_broken_retry_reopens_at_the_confirmed_pose(option: String, test_parameters := [
		["pose:0"], ["pose:1;0,1e99"], ["pose:nan;1,0"], ["pose:1;bad,0"], ["pose:0,1,2"]]) -> void:
	await _setup_block()
	var original := tray.global_transform
	_ask.call_deferred({"retry": {"option": option, "reason": "Pick another position"}})
	await Boot.settle(get_tree(), 5)
	assert_object(_card()).is_not_null()
	assert_str(Redeploy.last_toast(_main)).contains("Pick another position")
	assert_bool(tray.global_transform.is_equal_approx(original)).is_true()
	await _key(KEY_ESCAPE)
	assert_int(_answers.size()).is_equal(1)


func test_a_refused_turn_can_be_corrected_without_changing_the_next_choice() -> void:
	await _setup_block()
	var original := tray.global_transform
	var face := tray.global_rotation.y
	var anchor: Vector3 = tray.core_pose().anchor
	var retry := "pose:%.9f;%.9f,%.9f" % [face + 1.0, anchor.x, anchor.z]
	_ask.call_deferred({"retry": {"option": retry, "reason": "Pick another position"}})
	await Boot.settle(get_tree(), 5)
	assert_object(_card()).is_null()
	assert_str(Redeploy.last_toast(_main)).contains("Pick another position")
	assert_float(angle_difference(face, tray.global_rotation.y)).is_equal_approx(1.0, 0.0001)
	await _key(KEY_ESCAPE)
	var card := _card()
	assert_object(card).is_not_null()
	if card == null:
		return
	await _click(card._extra[0])
	await _aim(face - PI / 3)
	await _key(KEY_ENTER)
	assert_int(_answers.size()).is_equal(1)
	if _answers.is_empty():
		return
	var angle := float(str(_answers.pop_front()).trim_prefix("pose:").get_slice(";", 0))
	assert_float(angle_difference(face, angle)).is_equal_approx(-PI / 3, 0.0001)
	assert_bool(tray.global_transform.is_equal_approx(original)).is_true()
	if await _open() != null:
		assert_bool(tray.global_transform.is_equal_approx(original)).is_true()
		await _key(KEY_ESCAPE)


func test_the_first_picker_cannot_reset_its_successor() -> void:
	await _setup_block()
	var original := tray.global_transform
	var first := await _open()
	if first == null:
		return
	await _click(first.ok_button)
	await _mouse_shift(Vector3.RIGHT * 0.0254)
	_ask()
	var second := _card()
	assert_object(second).is_not_null()
	if second == null:
		return
	second.resolve("turn")
	tray.rotate_y(1.0)
	var preview := tray.global_transform
	await Boot.settle(get_tree(), 4)
	assert_bool(tray.global_transform.is_equal_approx(preview)).is_true()
	assert_array(_answers).contains_exactly(["auto"])
	await _key(KEY_ESCAPE)
	assert_bool(tray.global_transform.is_equal_approx(original)).is_true()
	await _key(KEY_ESCAPE)
	assert_int(_answers.size()).is_equal(2)


func test_close_escape_and_round_change() -> void:
	await _setup_block()
	guards.unit_properties.custom_name = "A regiment with a very long unit name!"
	var original := tray.global_transform
	for scale in [1.0, 1.5]:
		GraphicsSettings.apply_ui_scale(scale)
		var card := await _open()
		if card == null:
			break
		await _key(KEY_DELETE)
		await _key(KEY_Z, true, true)
		assert_bool(tray.global_transform.is_equal_approx(original)).is_true()
		assert_bool(card._text_label.text.contains(guards.get_name())).is_true()
		assert_bool(card._text_label.size.y >= card._text_label.get_combined_minimum_size().y).is_true()
		if scale == 1.0:
			await _click(card.find_child("CloseButton", true, false))
		else:
			await _key(KEY_ESCAPE)
		assert_object(_card()).is_null()
		assert_int(_answers.size()).is_equal(1)
		if _answers.size() == 1:
			assert_str(str(_answers.pop_front())).starts_with("pose:")
	GraphicsSettings.apply_ui_scale(1.0)
	# One real move and no redo. Undo must leave exactly this one entry available.
	var history: UndoManager = _main.undo_manager
	var token := Node3D.new()
	_main.add_child(token)
	token.global_position = Vector3.RIGHT
	history.clear()
	history.push(UndoManager.MoveAction.new([token], [Vector3.ZERO], [Vector3.RIGHT], null))
	var again := await _open()
	if again == null:
		return
	await _click(again._extra[0])
	await _aim(tray.global_rotation.y - PI / 3)
	await _key(KEY_DELETE)
	await _key(KEY_Z, true, true)
	assert_bool(history.can_undo()).is_true()
	assert_bool(history.can_redo()).is_false()
	assert_bool(token.global_position.is_equal_approx(Vector3.RIGHT)).is_true()
	history.undo()
	assert_bool(token.global_position.is_equal_approx(Vector3.ZERO)).is_true()
	assert_bool(history.can_undo()).is_false()
	_main.opr_army_manager.current_round += 1
	await Boot.settle(get_tree(), 4)
	assert_bool(tray.global_transform.is_equal_approx(original)).is_true()
	assert_object(_card()).is_null()
	assert_bool(tray.is_arc_visible()).is_false()
	assert_array(_answers).contains_exactly(["auto"])


func test_a_table_change_drops_the_preview(cause: String, during: bool, test_parameters := [
		["load", true], ["clear", false], ["end", true], ["clear", true], ["load", false], ["end", false]]) -> void:
	await _setup_block()
	var original := tray.global_transform
	var card := await _open()
	if card == null:
		return
	if during:
		await _click(card.ok_button)
		await _mouse_shift(Vector3.RIGHT * 0.0254)
		assert_float(tray.global_position.distance_to(original.origin)).is_equal_approx(0.0254, 0.00001)
	match cause:
		"load": Redeploy.load_replaces_table(_main)
		"clear": ReplacedTable.replace_table(_main)
		"end": RoundHarness.set_game_finished(_main, true)
	await Boot.settle(get_tree(), 5)
	assert_bool(tray.global_transform.is_equal_approx(original)).is_true()
	assert_object(_card()).is_null()
	assert_bool(CoreActivation.replace_pick.is_empty()).is_true()
	assert_bool(tray.is_arc_visible()).is_false()
	assert_array(_answers).contains_exactly(["auto"])


func test_shaken_turn_at_the_limit(signum: int, off_table: bool, test_parameters := [[-1, false], [1, false], [1, true]]) -> void:
	AiActRecorder.rules_epoch = 214
	await _setup_block()
	# A drag off the army tray can still leave the block outside the playing area.
	tray.global_position = Vector3(-2 if off_table else 0, tray.global_position.y, 0)
	camera.global_position = tray.global_position + Vector3.UP
	await Boot.settle(get_tree(), 3)
	# The only activation on the table closes the round and clears the spent flag.
	var ended: Array = []
	var turns: Array = []
	_main.radial_menu_controller.activation_committed.connect(func(gu: GameUnit): ended.append(gu))
	_main.battle_log.entry_added.connect(func(entry: Dictionary):
		if str(entry.text).begins_with("Shaken: "): turns.append(str(entry.text)))
	guards.is_shaken = true
	assert_bool(await Boot.start_activation(_main, guards)).is_true()
	var face := tray.global_rotation.y
	var center := tray.global_position
	_main.radial_menu_controller.card_end_activation.call_deferred(guards)
	await Boot.settle(get_tree(), 8)
	var card := _card()
	assert_object(card).is_not_null()
	if card == null:
		return
	assert_str(card.title).is_equal("End activation")
	assert_str(card._text_label.text).is_equal("%s are Shaken.\nTurn in place up to 90° or stay." % guards.get_name())
	assert_int(card._extra.size()).is_zero()
	_guide(90.0)
	await _click(card.ok_button)
	await _aim(face + signum * deg_to_rad(91))
	await _key(KEY_ENTER)
	assert_bool(guards.is_shaken).is_true()
	assert_str(Redeploy.last_toast(_main)).contains("90°")
	assert_float(rad_to_deg(angle_difference(face, tray.global_rotation.y))).is_equal_approx(signum * 91.0, 0.01)
	await _key(KEY_ESCAPE)
	assert_object(_card()).is_same(card)
	assert_float(angle_difference(face, tray.global_rotation.y)).is_equal_approx(0.0, 0.0001)
	_guide(90.0)
	await _click(card.ok_button)
	await _aim(face + signum * deg_to_rad(90))
	_guide(0.0)
	await _key(KEY_ENTER)
	await Boot.settle(get_tree(), 12)
	if off_table:
		assert_bool(guards.is_shaken).is_true()
		assert_str(Redeploy.last_toast(_main)).contains("leave the table")
		assert_float(rad_to_deg(angle_difference(face, tray.global_rotation.y))).is_equal_approx(90, 0.01)
		await _key(KEY_ESCAPE)
		assert_object(_card()).is_not_null()
		await _key(KEY_ESCAPE)
		await Boot.settle(get_tree(), 6)
	assert_bool(guards.is_shaken).override_failure_message(Redeploy.last_toast(_main)).is_false()
	assert_array(ended).contains_exactly([guards])
	assert_bool(CoreActivation.session_open(guards.unit_id)).is_false()
	assert_int(_main.opr_army_manager.current_round).is_equal(4)
	assert_array(turns).contains_exactly([] if off_table else ["Shaken: %s turns %d degrees and stays idle" % [guards.get_name(), signum * 90]])
	assert_object(_card()).is_null()
	assert_float(rad_to_deg(angle_difference(face, tray.global_rotation.y))).is_equal_approx(0.0 if off_table else signum * 90.0, 0.01)
	assert_float(center.distance_to(tray.global_position)).is_less(0.00001)
	assert_bool(tray.is_arc_visible()).is_false()
