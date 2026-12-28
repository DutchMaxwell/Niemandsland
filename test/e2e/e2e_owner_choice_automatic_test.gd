extends GdUnitTestSuite
## Part C of the "no answer" card: an explicit Automatic (or an answer the core does not take)
## over the wire must not read as nobody answered. Two seats: the host asks the guest's unit;
## the guest answers `roll_result` with an empty or invalid face. No line may contain
## "no answer"; a real timeout still writes it.

const SoloHarness := preload("res://test/support/solo_harness.gd")

var _t: SkirmishTable


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "O")


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _rows() -> Array:
	return [
		{"kind": "feat", "id": "feat:protection:dangerous:u", "options": ["use", "keep"]},
		{"kind": "takedown_model", "id": "takedown_model:cast:u:t", "options": ["slot:0"]},
		{"kind": "wound_alloc", "id": "wound_alloc:att:u:0", "options": ["slot:0"]},
		{"kind": "strike_back", "id": "strike_back:att:u", "options": ["strike", "hold"]},
		{"kind": "versatile_defense", "id": "versatile_defense:u:att", "options": ["def", "hit"]},
		{"kind": "reckless_piercing", "id": "reckless_piercing:u", "options": ["roll", "skip"]},
		{"kind": "versatile_mode", "id": "versatile_mode:u:w", "options": ["ap", "hit"]},
		{"kind": "spot_markers", "id": "spot_markers:att:u:tag", "options": ["0", "1"]},
		{"kind": "tag_target", "id": "tag_target:u:rule", "options": ["max:1", "other"]},
		{"kind": "blast_split", "id": "blast_split:att:u", "options": ["a", "b"]},
		{"kind": "push", "id": "push:att:u", "options": ["push", "no"]},
		{"kind": "push_to", "id": "push_to:att:u", "options": ["skip"]},
		{"kind": "push_replace", "id": "push_replace:u:0", "options": ["pushed:0"]},
		{"kind": "post_melee", "id": "post_melee:u", "options": ["3", "consolidate"]},
		{"kind": "post_melee_step", "id": "post_melee:u:step", "options": ["3", "consolidate"]},
		{"kind": "post_melee_target", "id": "post_melee:u:target", "options": ["keep"]},
		{"kind": "post_melee_block", "id": "post_melee:u", "options": ["3", "consolidate", "block"]},
		{"kind": "mind_control", "id": "mind_control:u:t", "options": ["6", "Mind Control"]},
		{"kind": "interference", "id": "interference:0:caster:2", "options": ["0", "1", "2"]},
		{"kind": "hero_morale", "id": "hero_morale:u", "options": ["hero", "unit"]},
		{"kind": "reanimation", "id": "reanimation:u", "options": ["slot:u:0"]},
	]


func _ask_one(row: Dictionary, faces: Array) -> void:
	_t.seat_guest(5.0)
	_t.reset()
	var guest := _t.unit("aofs", 2, "Guest", 1, 1, 0.0, 0.0)
	var wire_before := _t.net.wire.size()
	var done := [false]
	var answer := [""]
	var go := func() -> void:
		answer[0] = await SoloHarness.owner_choice(_t.main, guest, str(row["id"]), row["options"], {})
		done[0] = true
	go.call()
	var req := 0
	var until := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < until and req == 0:
		for i in range(wire_before, _t.net.wire.size()):
			var f: Dictionary = _t.net.wire[i]
			if str(f["t"]) == "request_roll":
				req = int((f["p"] as Dictionary).get("req", 0))
		if req == 0:
			await get_tree().process_frame
	assert_int(req).override_failure_message("%s: no owner request on the wire" % row["kind"]).is_greater(0)
	if req == 0:
		return
	_t.answer_owner(req, faces)
	until = Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < until and not done[0]:
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("%s with %s did not finish" % [row["kind"], str(faces)]).is_true()
	var expected: String = str(_t.main._owner_choice_fallback(str(row["id"]), row["options"] as Array, {}))
	if not faces.is_empty() and CoreActivation.answer_fits(str(row["id"]), row["options"] as Array, str(faces[0])):
		expected = str(faces[0])
	assert_str(str(answer[0])).override_failure_message("%s with %s answered %s, expected %s" % [
		row["kind"], str(faces), str(answer[0]), expected]).is_equal(expected)
	var false_lines := _t.lines.filter(func(l: String) -> bool: return l.find("no answer") != -1)
	assert_array(false_lines).override_failure_message("%s with %s must not read as no answer: %s" % [
		row["kind"], str(faces), str(false_lines)]).is_empty()
	var raw_lines := _t.lines.filter(func(l: String) -> bool: return l.find("zzz-not-an-option") != -1)
	assert_array(raw_lines).override_failure_message("%s with %s printed the raw answer: %s" % [
		row["kind"], str(faces), str(raw_lines)]).is_empty()
	if not faces.is_empty() and not CoreActivation.answer_fits(str(row["id"]), row["options"] as Array, str(faces[0])):
		var fitted := _t.lines.filter(func(l: String) -> bool: return l.find("does not fit any more") != -1)
		assert_array(fitted).override_failure_message("%s with %s wrote no invalid-answer line: %s" % [
			row["kind"], str(faces), str(_t.lines)]).is_not_empty()
		if row["kind"] == "feat" and not fitted.is_empty():
			assert_str(str(fitted[0])).contains("is kept for later")


func test_an_explicit_automatic_is_not_a_missing_answer(timeout := 300000) -> void:
	for row: Dictionary in _rows():
		await _ask_one(row, [])


func test_an_answer_the_core_does_not_take_is_not_a_missing_answer(timeout := 300000) -> void:
	for row: Dictionary in _rows():
		await _ask_one(row, ["zzz-not-an-option"])


func test_a_real_timeout_still_says_no_answer(timeout := 120000) -> void:
	_t.seat_guest(0.3)
	_t.reset()
	var guest := _t.unit("aofs", 2, "Guest", 1, 1, 0.0, 0.0)
	var answer = await SoloHarness.owner_choice(_t.main, guest, "wound_alloc:att:%s:0" % guest.unit_id, ["slot:0"], {})
	assert_array(_t.lines.filter(func(l: String) -> bool: return l.find("no answer") != -1)) \
		.override_failure_message("a real timeout keeps its line: %s" % [_t.lines]).is_not_empty()
