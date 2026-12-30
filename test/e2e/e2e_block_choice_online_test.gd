extends GdUnitTestSuite
## Exercise both sides of the actual owner exchange with the transport captured by SkirmishTable.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const HINTS := ["3", "consolidate", "block"]
const STEP := ["6", "step", "Enhanced Harassing", "3", "block"]
var _t: SkirmishTable
var _block: GameUnit
var _tray: RegimentTray
var _answer: Array


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _setup(owner: int, count := 1, joined := false, step := false) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.need_epoch(262 if step else 213)
	_t.seat_guest(12.0)
	_t.net.my_slot = 3 - owner
	_t.net.is_host = owner == 2
	SoloHarness.instant(_t.main, false)
	_block = _t.unit("aofr", owner, "Guard", count, 1, 0.0, 0.0)
	if joined:
		var hero := _t.unit("aofr", owner, "Captain", 1, 3, 0.0, -1.5)
		EquipmentDistributor.attach_hero_to_unit(hero, _block)
	_block.unit_properties["regiment_mode"] = true
	_tray = _t.main.opr_army_manager.form_regiment(_block).tray
	await _t.runner.simulate_frames(4)
	_t.net.wire.clear()
	_answer = []
	_ask.call_deferred(step)
	await _t.runner.simulate_frames(3)


func _ask(step := false) -> void:
	_answer.append(await _t.main._owner_choice(_block, "post_melee:" + _block.unit_id + (":step" if step else ""), STEP if step else HINTS,
		"Enhanced Harassing" if step else "Consolidation"))


func _frames(kind: String) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == kind)


func _card() -> PromptCard:
	for child in _t.main.get_children():
		if child is PromptCard and child.visible:
			return child
	return null


func test_casualty_during_a_two_inch_preview(owner: int, last: bool, test_parameters := [
		[1, true], [2, true], [1, false], [2, false]]) -> void:
	await _setup(owner, 1 if last else 10, last)
	var request: Dictionary = _frames("request_roll")[0].p
	_t.net.my_slot = owner
	_t.net.is_host = owner == 1
	_t.main._rpc_request_roll(request, 3 - owner)
	await _t.runner.simulate_frames(4)
	var card := _card()
	assert_object(card).is_not_null()
	if card == null:
		return
	var before := _tray.global_position
	var front: Vector3 = _tray.core_pose().anchor
	var facing := _tray.global_rotation.y
	var hero: Node3D
	var slot: Vector3
	if last:
		hero = _block.get_attached_heroes()[0].models[0].node
		assert_object(hero.get_parent()).is_same(_tray)
		slot = hero.global_position
	var vp: Viewport = _t.main.get_viewport()
	var point := card.ok_button.get_global_transform_with_canvas() * (card.ok_button.size / 2)
	E2EBoot.click_canvas(vp, point, true)
	E2EBoot.click_canvas(vp, point, false)
	await _t.runner.simulate_frames(2)
	var cam := vp.get_camera_3d()
	var a := cam.unproject_position(before)
	var b := cam.unproject_position(before + Vector3.RIGHT * 0.0508)
	E2EBoot.click_canvas(vp, a, true)
	E2EBoot.motion_canvas(vp, b, b - a)
	E2EBoot.click_canvas(vp, b, false)
	await _t.runner.simulate_frames(2)
	assert_float(_tray.global_position.distance_to(before)).is_equal_approx(0.0508, 0.0001)
	RegimentTray.broadcast_poses(_t.net, _block.get_alive_models())
	var poses := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.p is Dictionary and f.p.get("m") == "sync_regiment_pose")
	assert_int(poses.size()).is_equal(1)
	if not poses.is_empty():
		assert_bool(before.is_equal_approx(poses[0].p.a[1])).is_true()
	if owner == 1:
		_t.main.opr_army_manager.apply_regiment_wounds(_tray.get_meta("regiment"), 1 if last else 5)
	else:
		_t.main.network_manager.sync_regiment_wounds(_block.unit_id, 1 if last else 5)
	await _t.runner.simulate_frames(3)
	if last:
		assert_bool(_tray.visible).is_false()
		assert_bool(hero.global_position.is_equal_approx(slot)).is_true()
		assert_int(_frames("roll_result").size()).is_equal(1)
	else:
		assert_int(_block.get_alive_count()).is_equal(5)
		assert_float(_tray.global_position.distance_to(before)).is_greater(0.001)
		assert_bool(front.is_equal_approx(_tray.core_pose().anchor)).is_true()
		assert_object(_card()).is_same(card)
	_t.runner.simulate_key_pressed(KEY_ESCAPE)
	await _t.runner.simulate_frames(4)
	assert_object(_card()).is_null()
	if last:
		assert_bool(hero.global_position.is_equal_approx(slot)).is_true()
	else:
		assert_bool(front.is_equal_approx(_tray.core_pose().anchor)).is_true()
	var replies := _frames("roll_result")
	assert_int(replies.size()).is_equal(1)
	if replies.is_empty():
		return
	_t.net.my_slot = 3 - owner
	_t.net.is_host = owner == 2
	_t.main._on_network_command("roll_result", replies[0].p, owner)
	for i in 100:
		if not _answer.is_empty():
			break
		await _t.runner.simulate_frames(1)
	assert_array(_answer).contains_exactly(["pose:%.9f;%.9f,%.9f" % [facing, front.x, front.z]])


## The step of a rule is asked at the table of the player it belongs to, host or guest, with the same card; the other table waits for the answer.
func test_the_step_of_a_rule_is_asked_at_its_owners_table(owner: int, test_parameters := [[1], [2]]) -> void:
	await _setup(owner, 5, false, true)
	assert_bool(_t.toast_shows("Waiting for Guard…")).is_true()
	assert_object(_card()).is_null()
	var request: Dictionary = _frames("request_roll")[0].p
	_t.net.my_slot = owner
	_t.net.is_host = owner == 1
	_t.main._rpc_request_roll(request, 3 - owner)
	await _t.runner.simulate_frames(4)
	var card := _card()
	assert_object(card).is_not_null()
	if card == null:
		return
	assert_str(card._text_label.text).is_equal("Enhanced Harassing: Guard may step out of the melee. End within 3\" of an enemy to use Retreating Strike.\n"
		+ "Move up to 6\" in any direction, or stay.")
	assert_array([card.ok_button.text, card.cancel_button.text, card._extra.size()]).is_equal(["Move", "Stay", 0])
	var front: Vector3 = _tray.core_pose().anchor
	card.resolve("move")
	_tray.global_position += Vector3.RIGHT * (5.0 * 0.0254)
	await _t.runner.simulate_frames(1)
	card.resolve("done")
	await _t.runner.simulate_frames(4)
	var replies := _frames("roll_result")
	assert_int(replies.size()).is_equal(1)
	if replies.is_empty():
		return
	_t.net.my_slot = 3 - owner
	_t.net.is_host = owner == 2
	_t.main._on_network_command("roll_result", replies[0].p, owner)
	for i in 100:
		if not _answer.is_empty():
			break
		await _t.runner.simulate_frames(1)
	assert_int(_answer.size()).is_equal(1)
	var pose := "".join(_answer).trim_prefix("pose:").replace(";", ",").split(",")
	assert_int(pose.size()).is_equal(3)
	if pose.size() == 3:
		assert_float(angle_difference(float(pose[0]), _tray.global_rotation.y)).is_equal_approx(0.0, 0.0001)
		assert_float(Vector2(float(pose[1]) - front.x, float(pose[2]) - front.z).distance_to(Vector2(5.0 * 0.0254, 0.0))).is_less(0.00001)


## Without its owner the game chooses the move after a destroyed enemy; the step of a rule is voluntary, and the block stays.
func test_lost_owner_leaves_one_automatic_answer(step: bool, test_parameters := [[false], [true]]) -> void:
	await _setup(2, 1, false, step)
	assert_bool(_t.toast_shows("Waiting for Guard…")).is_true()
	assert_object(_card()).is_null()
	_t.guest_leaves()
	for i in 100:
		if not _answer.is_empty():
			break
		await _t.runner.simulate_frames(1)
	assert_array(_answer).contains_exactly(["stay" if step else "auto"])
	assert_int(_frames("request_roll").size()).is_equal(1)
	assert_bool(_t.main._solo_toast.visible).is_false()


func test_surviving_defender_answers_from_either_seat(owner: int, cancel_at: String, test_parameters := [
		[1, ""], [2, ""], [2, "card"], [2, "preview"]]) -> void:
	await _setup(owner)
	var requests := _frames("request_roll")
	assert_int(requests.size()).is_equal(1)
	if requests.is_empty():
		return
	assert_bool(_t.toast_shows("Waiting for Guard…")).is_true()
	assert_object(_card()).is_null()
	assert_int(requests[0].to).is_equal(owner)
	var stood := _tray.global_transform
	_t.net.my_slot = owner
	_t.net.is_host = owner == 1
	_t.main._rpc_request_roll(requests[0].p, 3 - owner)
	await _t.runner.simulate_frames(4)
	var card := _card()
	assert_object(card).is_not_null()
	if card == null:
		return
	if cancel_at == "card":
		await _cancel(requests[0].p, stood)
		return
	var button := card._extra[0]
	var pos := button.get_global_transform_with_canvas() * (button.size / 2)
	var vp: Viewport = _t.main.get_viewport()
	E2EBoot.click_canvas(vp, pos, true)
	E2EBoot.click_canvas(vp, pos, false)
	await _t.runner.simulate_frames(3)
	var cam := vp.get_camera_3d()
	var yaw := _tray.global_rotation.y + 1.0
	_t.runner.simulate_key_press(KEY_R)
	E2EBoot.motion_canvas(vp, cam.unproject_position(stood.origin + Vector3(sin(yaw), 0, cos(yaw)) * 0.15))
	_t.runner.simulate_key_release(KEY_R)
	await _t.runner.simulate_frames(2)
	var preview := _tray.global_transform
	assert_float(angle_difference(yaw, _tray.global_rotation.y)).is_equal_approx(0.0, 0.002)
	if cancel_at == "preview":
		await _cancel(requests[0].p, stood)
		return
	_t.runner.simulate_key_pressed(KEY_ENTER)
	await _t.runner.simulate_frames(5)
	var replies := _frames("roll_result")
	assert_int(replies.size()).is_equal(1)
	if replies.is_empty():
		return
	_t.net.my_slot = 3 - owner
	_t.net.is_host = owner == 2
	_t.main._on_network_command("roll_result", replies[0].p, owner)
	for i in 100:
		if not _answer.is_empty():
			break
		await _t.runner.simulate_frames(1)
	assert_int(_answer.size()).is_equal(1)
	assert_bool(_tray.global_transform.is_equal_approx(stood)).is_true()
	var poses: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.p is Dictionary and f.p.get("m") == "sync_regiment_pose")
	assert_array(poses).is_empty()
	if _answer.is_empty():
		return
	var parts := str(_answer[0]).trim_prefix("pose:").replace(";", ",").split(",")
	var model := _block.models[0] as ModelInstance
	var pose := {"unit": _block.unit_id, "facing": float(parts[0]), "anchor": Vector3(float(parts[1]), stood.origin.y, float(parts[2]))}
	await CoreActivation.land_step(_t.main, _block, [{"unit": _block.unit_id, "moved_to": [model.node.global_position], "models": [], "pose": pose}],
		[{"model": model, "at": model.node.global_position}], {})
	assert_bool(_tray.global_transform.is_equal_approx(preview)).is_true()
	_tray.global_transform = stood
	_t.net.sync_regiment_pose.callv(_t.net.wire.filter(func(f: Dictionary) -> bool: return f.p is Dictionary and f.p.get("m") == "sync_regiment_pose").back().p.a)
	assert_bool(_tray.global_transform.is_equal_approx(preview)).is_true()


func _cancel(rq: Dictionary, stood: Transform3D) -> void:
	_t.main._rpc_request_cancelled(rq.req, rq.rs)
	await _t.runner.simulate_frames(4)
	assert_object(_card()).is_null()
	assert_bool(_tray.global_transform.is_equal_approx(stood)).is_true()
	assert_bool(_tray.is_arc_visible()).is_false()
	assert_array(_frames("roll_result")).is_empty()
	_t.net.my_slot = 1
	_t.net.is_host = true
	_t.guest_leaves()
	await get_tree().create_timer(0.15).timeout
	assert_array(_answer).contains_exactly(["auto"])
	assert_int(_frames("request_roll").size()).is_equal(1)


func test_another_unit_cannot_be_picked_or_deleted_during_the_choice() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(213)
	SoloHarness.instant(_t.main, false)
	_block = _t.unit("aofr", 1, "Guard", 1, 1, 0.0, 0.0)
	_block.unit_properties["regiment_mode"] = true
	_tray = _t.main.opr_army_manager.form_regiment(_block).tray
	var other := _t.unit("aofr", 1, "Other", 1, 1, -6.0, 0.0)
	var node: Node3D = other.models[0].node
	var stood := node.global_transform
	var vp: Viewport = _t.main.get_viewport()
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 0.4
	_t.main.add_child(cam)
	cam.make_current()
	cam.global_position = _tray.global_position + Vector3.UP
	cam.rotation = Vector3(-PI / 2, 0, 0)
	await _t.runner.simulate_frames(4)
	_answer = []
	_ask.call_deferred()
	await _t.runner.simulate_frames(4)
	var card := _card()
	assert_object(card).is_not_null()
	if card == null:
		return
	for placement in [false, true]:
		if placement:
			_t.runner.simulate_key_pressed(KEY_ENTER)
			await _t.runner.simulate_frames(3)
		var pos := cam.unproject_position(stood.origin)
		E2EBoot.motion_canvas(vp, pos)
		E2EBoot.click_canvas(vp, pos, true)
		E2EBoot.click_canvas(vp, pos, false)
		await _t.runner.simulate_frames(3)
		assert_bool(_t.main.object_manager.get_selected_objects().has(node)).is_false()
		_t.runner.simulate_key_pressed(KEY_DELETE)
		await _t.runner.simulate_frames(3)
		assert_bool(is_instance_valid(node) and node.is_inside_tree() and node.global_transform.is_equal_approx(stood)).is_true()
		assert_array(_answer).is_empty()
	_t.runner.simulate_key_pressed(KEY_ESCAPE)
	await _t.runner.simulate_frames(3)
	assert_object(_card()).is_same(card)
	_t.runner.simulate_key_pressed(KEY_ESCAPE)
	await _t.runner.simulate_frames(3)
	assert_int(_answer.size()).is_equal(1)


func test_replaced_table_removes_the_waiting_line() -> void:
	await _setup(2)
	assert_bool(_t.toast_shows("Waiting for Guard…")).is_true()
	_t.main._end_play_on_replaced_table()
	_t.guest_leaves()
	await get_tree().create_timer(0.2).timeout
	assert_array(_answer).contains_exactly([""])
	assert_bool(_t.main._solo_toast.visible).is_false()


func _click(button: Button) -> void:
	var pos := button.get_global_transform_with_canvas() * (button.size / 2)
	E2EBoot.click_canvas(_t.main.get_viewport(), pos, true)
	E2EBoot.click_canvas(_t.main.get_viewport(), pos, false)
	await _t.runner.simulate_frames(4)


func test_guest_can_click_stay_while_turning(host_left: bool, test_parameters := [[true], [false]]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.need_epoch(214)
	_t.seat_guest(12.0)
	_t.net.my_slot = 2
	_t.net.is_host = false
	_t.net.human_slots = [1]
	_t.net.connected_peers.assign([1])
	_t.main._apply_turn_token(2)
	_block = _t.unit("aofr", 2, "Guard", 6, 1, 0.0, 0.0)
	_t.unit("aofr", 1, "Foe", 1, 1, 20.0, 14.0)
	_block.unit_properties["regiment_mode"] = true
	_tray = _t.main.opr_army_manager.form_regiment(_block).tray
	_block.is_shaken = true
	await _t.runner.simulate_frames(4)
	assert_bool(await _t.start(_block)).is_true()
	SoloHarness.instant(_t.main, false)
	var ended: Array = []
	_t.main.radial_menu_controller.activation_committed.connect(func(gu: GameUnit): ended.append(gu))
	_t.end.call_deferred(_block)
	await _t.runner.simulate_frames(6)
	var picker := _card()
	assert_object(picker).is_not_null()
	if picker == null: return
	assert_str(picker.title).is_equal("End activation")
	await _click(picker.ok_button)
	assert_bool(picker.visible).is_false()
	var vp: Viewport = _t.main.get_viewport()
	var stood := _tray.global_transform
	var target := vp.get_camera_3d().unproject_position(stood * Vector3(0.06, 0, 0.06))
	_t.runner.simulate_key_press(KEY_R)
	if host_left:
		_t.main._on_network_command("session_ended", {}, 1)
	else:
		var cover := PromptCard.new("Another question", "Leave?", "Leave", "Stay")
		_t.main.add_child(cover)
		cover.answer(false)
	await _t.runner.simulate_frames(5)
	var departure := _card()
	assert_str(departure.title).is_equal("Host left" if host_left else "Another question")
	E2EBoot.motion_canvas(vp, target)
	_t.runner.simulate_key_release(KEY_R)
	assert_bool(_tray.global_transform.is_equal_approx(stood)).is_true()
	await _click(departure.cancel_button)
	assert_object(_card()).is_null()
	if _card() != null: return
	if host_left:
		assert_bool(_t.main._copy_only).is_true()
		assert_bool(_tray.preview.is_empty()).is_true()
		assert_bool(_tray.global_transform.is_equal_approx(stood)).is_true()
		return
	assert_object(_tray.preview.picker).is_same(picker)
	assert_array(ended).is_empty()
	_t.runner.simulate_key_press(KEY_R)
	E2EBoot.motion_canvas(vp, target)
	_t.runner.simulate_key_release(KEY_R)
	_t.runner.simulate_key_pressed(KEY_ENTER)
	await _t.runner.simulate_frames(10)
	assert_array(ended).contains_exactly([_block])
	assert_bool(_block.is_shaken).is_false()
	assert_float(rad_to_deg(angle_difference(stood.basis.get_euler().y, _tray.global_rotation.y))).is_equal_approx(45.0, 0.1)
	assert_bool(_tray.preview.is_empty()).is_true()


func test_host_leaving_during_move_releases_the_mouse_for_stay() -> void:
	await _setup(2)
	var stood := _tray.global_transform
	_t.net.my_slot = 2
	_t.net.is_host = false
	_t.main._rpc_request_roll(_frames("request_roll")[0].p, 1)
	await _t.runner.simulate_frames(4)
	await _click(_card().ok_button)
	var vp: Viewport = _t.main.get_viewport()
	var camera := vp.get_camera_3d()
	E2EBoot.click_canvas(vp, camera.unproject_position(stood.origin), true)
	E2EBoot.motion_canvas(vp, camera.unproject_position(stood.origin + Vector3.RIGHT * 0.04))
	E2EBoot.click_canvas(vp, camera.unproject_position(stood.origin + Vector3.RIGHT * 0.04), false)
	await _t.runner.simulate_frames(3)
	assert_bool(_tray.global_transform.is_equal_approx(stood)).is_false()
	_t.main._on_network_command("session_ended", {}, 1)
	await _t.runner.simulate_frames(6)
	assert_bool(_tray.global_transform.is_equal_approx(stood)).is_true()
	assert_bool(CoreActivation.replace_pick.is_empty()).is_true()
	assert_array(_frames("roll_result")).is_empty()
	assert_str(_card().cancel_button.text).is_equal("Stay")
	await _click(_card().cancel_button)
	assert_object(_card()).is_null()
