extends GdUnitTestSuite
## A third seat only gets the owner's latest sample. There is no request on that table.

var _t: SkirmishTable
var _block: GameUnit
var _tray: RegimentTray
var _sample: Dictionary


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.need_epoch(214)
	_t.seat_guest(12.0)
	_t.net.connected_peers.append(3)
	_t.net.peer_to_slot[3] = 3
	_t.net.my_slot = 3
	_t.net.is_host = false
	SoloHarness.instant(_t.main, false)
	_block = _t.unit("aofr", 2, "Guard", 1, 1, 0.0, 0.0)
	_block.unit_properties["regiment_mode"] = true
	_tray = _t.main.opr_army_manager.form_regiment(_block).tray
	await _t.runner.simulate_frames(4)
	_sample = {"unit": _block.unit_id, "at": _tray.global_transform.rotated_local(Vector3.UP, 0.6)}
	_t.net.wire.clear()


func after_test() -> void:
	_t.teardown()
	_t = null


func _guide(tray: RegimentTray) -> RegimentFacingVisualizer:
	for child in tray.get_children():
		if child is RegimentFacingVisualizer and child != tray._facing_viz and not child.is_queued_for_deletion():
			return child
	return null


func _receive(sample: Dictionary, sender := 2) -> void:
	_t.main._on_network_command("block_preview", sample, sender)


func _messages() -> Array:
	return _t.net.wire.filter(func(f): return f.t == "block_preview")


func test_third_seat_can_join_during_still_choice_and_stay_expires() -> void:
	_t.net.my_slot = 2
	_t.main._owner_choice.call_deferred(_block, "shaken_pivot:" + _block.unit_id, [], "Turn")
	await _t.runner.simulate_frames(4)
	var picker: PromptCard = _tray.preview.picker
	var first := _messages()
	_t.net.wire.clear()
	await get_tree().create_timer(1.2).timeout
	var repeats := _messages()
	picker.resolve("stay")
	await _t.runner.simulate_frames(4)
	assert_int(first.size()).is_equal(1)
	assert_int(repeats.size()).is_equal(1)
	assert_array(_messages()).is_equal(repeats)
	if repeats.is_empty(): return
	_t.net.my_slot = 3
	assert_int(repeats[0].to).is_equal(0)
	assert_dict(repeats[0].p).is_equal({"unit": _block.unit_id, "at": _tray.global_transform})
	_receive(repeats[0].p)
	assert_object(_guide(_tray)).is_not_null()
	assert_bool(_t.toast_shows("Waiting for Guard…")).is_true()
	assert_bool(_t.main._solo_toast.visible).is_true()
	await get_tree().create_timer(3.2).timeout
	assert_object(_guide(_tray)).is_null()
	assert_bool(_t.main._solo_toast.visible).is_false()


func test_preview_needs_only_one_valid_sample_from_the_current_owner() -> void:
	var stood := _tray.global_transform
	_receive(_sample, 1)
	_receive({"unit": _block.unit_id})
	_receive({"unit": 123, "at": _sample.at})
	_receive({"unit": "unknown", "at": _sample.at})
	var loose := _t.unit("aofr", 2, "Loose", 1, 1, 5.0, 0.0)
	_receive({"unit": loose.unit_id, "at": _sample.at})
	_receive(_sample.merged({"key": "extra"}))
	for bad in [true, null, Transform3D(Basis.IDENTITY, Vector3(INF, 0, 0)),
			Transform3D(Basis(Vector3(NAN, 1, 0), Vector3.UP, Vector3.BACK), Vector3.ZERO)]:
		_receive({"unit": _block.unit_id, "at": bad})
	assert_object(_guide(_tray)).is_null()
	_receive(_sample)
	assert_object(_guide(_tray)).is_not_null()
	if _guide(_tray) == null: return
	await get_tree().create_timer(1.7).timeout
	_t.net.peer_to_slot.erase(2)
	_t.net.peer_to_slot[4] = 2
	var next := {"unit": _block.unit_id, "at": stood.rotated_local(Vector3.UP, -0.5)}
	_receive(next)
	assert_bool(_guide(_tray).global_transform.is_equal_approx(_sample.at)).is_true()
	_receive(next, 4)
	await get_tree().create_timer(1.6).timeout
	assert_bool(_guide(_tray).global_transform.is_equal_approx(next.at)).is_true()
	assert_bool(_tray.global_transform.is_equal_approx(stood)).is_true()
	assert_array(_messages()).is_empty()


func test_guide_ends_immediately(reason: String, test_parameters := [
		["landing"], ["local"], ["casualty"], ["exit"], ["clear"], ["load"]]) -> void:
	_receive(_sample)
	assert_object(_guide(_tray)).is_not_null()
	if _guide(_tray) == null: return
	match reason:
		"landing":
			_t.net.sync_regiment_pose(_block.unit_id, _tray.global_position, -0.5, _tray.member_offsets())
			assert_float(_tray.global_rotation.y).is_equal_approx(-0.5, 0.001)
		"local":
			RegimentTray.broadcast_poses(_t.net, _block.get_alive_models())
			var poses := _t.net.wire.filter(func(f): return f.t == "rpc" and f.p.m == "sync_regiment_pose")
			assert_int(poses.back().p.a.size()).is_equal(4)
		"casualty":
			_t.main.opr_army_manager.apply_regiment_wounds(_tray.get_meta("regiment"), 1)
			await _t.runner.simulate_frames(2)
			_receive(_sample)
		"exit":
			_tray.get_parent().remove_child(_tray)
			_tray.queue_free()
		"clear": _t.main._on_load_replacing_table()
		"load": _t.main._on_load_replacing_table(false)
	assert_object(_guide(_tray)).is_null()
	assert_bool(_t.main._solo_toast.visible).is_false()


func test_new_choice_replaces_the_old_one_and_ignores_an_unrelated_landing() -> void:
	var other := _t.unit("aofr", 2, "Horse", 2, 1, 6.0, 0.0)
	other.unit_properties["regiment_mode"] = true
	var tray: RegimentTray = _t.main.opr_army_manager.form_regiment(other).tray
	_receive(_sample)
	_receive({"unit": other.unit_id, "at": tray.global_transform})
	_t.net.sync_regiment_pose(_block.unit_id, _tray.global_position, -0.5, _tray.member_offsets())
	assert_object(_guide(_tray)).is_null()
	assert_object(_guide(tray)).is_not_null()
	assert_bool(_t.toast_shows("Waiting for Horse…")).is_true()
	_t.main._solo_show_toast("Next order", 0)
	_t.net.sync_regiment_pose(other.unit_id, tray.global_position, 0, tray.member_offsets())
	assert_bool(_t.main._solo_toast.visible).is_true()


func test_turn_sends_the_latest_position_once_for_a_burst() -> void:
	_t.net.my_slot = 2
	_t.main._owner_choice.call_deferred(_block, "post_melee:" + _block.unit_id, ["3", "consolidate", "block"], "Consolidation")
	await _t.runner.simulate_frames(4)
	var picker: PromptCard = _tray.preview.picker
	picker.resolve("turn")
	_t.net.wire.clear()
	for i in range(1, 9):
		_tray.global_rotation.y = i * 0.1
	var turned := _tray.global_transform
	await get_tree().create_timer(0.18).timeout
	picker.resolve("auto")
	await _t.runner.simulate_frames(3)
	var sent := _messages()
	assert_int(sent.size()).is_equal(1)
	if sent.size() == 1:
		assert_dict(sent[0].p).is_equal({"unit": _block.unit_id, "at": turned})


func test_timeout_cannot_be_undone_by_a_late_sample() -> void:
	_t.net.my_slot = 1
	_t.net.is_host = true
	_t.main._owner_roll_timeout_s = 0.1
	var answer: String = await _t.main._owner_choice(_block, "post_melee:" + _block.unit_id,
			["3", "consolidate", "block"], "Consolidation")
	assert_str(answer).is_equal("auto")
	assert_bool(_t.net.wire.any(func(f): return f.t == "request_cancelled")).is_true()
	_receive(_sample)
	assert_object(_guide(_tray)).is_not_null()
	assert_dict(_t.main._solo_remote_save_waiters).is_empty()
	assert_array(_messages()).is_empty()
	await get_tree().create_timer(3.2).timeout
	assert_object(_guide(_tray)).is_null()
	assert_bool(_t.main._solo_toast.visible).is_false()


func test_landing_before_first_sample_cannot_move_the_tray_back_or_block_a_repeat() -> void:
	_t.net.sync_regiment_pose(_block.unit_id, _tray.global_position, -0.5, _tray.member_offsets())
	var landed := _tray.global_transform
	_receive(_sample)
	assert_bool(_tray.global_transform.is_equal_approx(landed)).is_true()
	await get_tree().create_timer(3.2).timeout
	assert_object(_guide(_tray)).is_null()
	_receive(_sample)
	assert_object(_guide(_tray)).is_not_null()
	assert_bool(_tray.global_transform.is_equal_approx(landed)).is_true()
