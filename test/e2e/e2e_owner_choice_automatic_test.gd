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
		{"kind": "feat", "id": "feat:protection:dangerous:u", "options": ["use", "keep"], "expected": "keep"},
		{"kind": "takedown_model", "id": "takedown_model:cast:u:t", "options": ["slot:0"], "expected": ""},
		{"kind": "wound_alloc", "id": "wound_alloc:att:u:0", "options": ["slot:0"], "expected": ""},
		{"kind": "strike_back", "id": "strike_back:att:u", "options": ["strike", "hold"], "expected": ""},
		{"kind": "versatile_defense", "id": "versatile_defense:u:att", "options": ["def", "hit"], "expected": ""},
		{"kind": "reckless_piercing", "id": "reckless_piercing:u", "options": ["roll", "skip"], "expected": "skip"},
		{"kind": "versatile_mode", "id": "versatile_mode:u:w", "options": ["ap", "hit"], "expected": ""},
		{"kind": "spot_markers", "id": "spot_markers:att:u:tag", "options": ["0", "1"], "expected": ""},
		{"kind": "tag_target", "id": "tag_target:u:rule", "options": ["max:1", "other"], "expected": ""},
		{"kind": "blast_split", "id": "blast_split:att:u", "options": ["a", "b"], "expected": ""},
		{"kind": "push", "id": "push:att:u", "options": ["push", "no"], "expected": ""},
		{"kind": "push_to", "id": "push_to:att:u", "options": ["skip"], "expected": ""},
		{"kind": "push_replace", "id": "push_replace:u:0", "options": ["pushed:0"], "expected": ""},
		{"kind": "post_melee", "id": "post_melee:u", "options": ["3", "consolidate"], "expected": ""},
		{"kind": "post_melee_step", "id": "post_melee:u:step", "options": ["3", "consolidate"], "expected": "stay"},
		{"kind": "post_melee_target", "id": "post_melee:u:target", "options": ["keep"], "expected": "auto"},
		{"kind": "post_melee_block", "id": "post_melee:u", "options": ["3", "consolidate", "block"], "expected": "auto"},
		{"kind": "mind_control", "id": "mind_control:u:t", "options": ["6", "Mind Control"], "expected": ""},
		{"kind": "interference", "id": "interference:0:caster:2", "options": ["0", "1", "2"], "expected": ""},
		{"kind": "hero_morale", "id": "hero_morale:u", "options": ["hero", "unit"], "expected": ""},
		{"kind": "reanimation", "id": "reanimation:u", "options": ["slot:u:0"], "expected": ""},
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
	var expected: String = str(row["expected"])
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


func _blast_request(req: int, id: String, unit: GameUnit) -> Dictionary:
	return {"req": req, "rs": "occ", "unit": unit.unit_id, "who": unit.get_name(), "kind": "choice", "count": 0,
		"target": 0, "purpose": "Blast split",
		"ask": {"choice": {"id": id, "options": ["a", "b"], "wounds": 0, "ctx": {}}}}


func _blast_cards() -> Array:
	var out: Array = []
	for n in _t.main.find_children("*", "PromptCard", true, false):
		if not n.is_queued_for_deletion() and (n as PromptCard).visible and str((n as PromptCard).title) == "Blast split":
			out.append(n)
	return out


func _owner_results() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result")


func test_an_empty_blast_answer_is_remembered_for_the_same_occurrence_only(timeout := 600000) -> void:
	_t.seat_guest(5.0)
	_t.reset()
	SoloHarness.instant(_t.main, false)   # the owner's own card must open; the headless batch answers "" before cards
	_t.net.is_host = false
	_t.net.my_slot = 2
	var guest := _t.unit("aofs", 2, "Guest", 1, 1, 0.0, 0.0)
	var first := _blast_request(501, "blast_split:att:u", guest)
	var first_done := [false]
	(func() -> void:
		await _t.main._rpc_request_roll(first, 2)
		first_done[0] = true).call()
	for _i in 120:
		if not _blast_cards().is_empty():
			break
		await get_tree().process_frame
	assert_int(_blast_cards().size()).override_failure_message("the first Blast question opens its card").is_equal(1)
	if _blast_cards().is_empty():
		return
	(_blast_cards()[0] as PromptCard).resolve("")   # Automatic
	for _i in 240:
		if first_done[0] and _owner_results().size() >= 1:
			break
		await get_tree().process_frame
	assert_bool(first_done[0]).override_failure_message("the owner's empty Blast answer is sent").is_true()
	assert_array((_owner_results()[0]["p"] as Dictionary).get("faces", [])).is_empty()
	# The empty answer is lost on the wire; the same request comes again and is answered from memory, no second card.
	_t.net.wire.clear()
	var replay_done := [false]
	(func() -> void:
		await _t.main._rpc_request_roll(first, 2)
		replay_done[0] = true).call()
	for _i in 120:
		if replay_done[0]:
			break
		await get_tree().process_frame
	assert_bool(replay_done[0]).override_failure_message("the repeated request is answered at once").is_true()
	assert_int(_blast_cards().size()).override_failure_message("the repeated request opened a second card").is_equal(0)
	assert_int(_owner_results().size()).override_failure_message("the remembered empty answer was not sent").is_equal(1)
	assert_array((_owner_results()[0]["p"] as Dictionary).get("faces", [])).is_empty()
	# A different occurrence of the same question is not that answer: it gets its own card and answer.
	_t.net.wire.clear()
	var next := _blast_request(501, "blast_split:att:u:1", guest)
	var next_done := [false]
	(func() -> void:
		await _t.main._rpc_request_roll(next, 2)
		next_done[0] = true).call()
	for _i in 120:
		if not _blast_cards().is_empty():
			break
		await get_tree().process_frame
	assert_int(_blast_cards().size()).override_failure_message("the second occurrence asks its own card").is_equal(1)
	if _blast_cards().is_empty():
		return
	(_blast_cards()[0] as PromptCard).resolve("a")
	for _i in 240:
		if next_done[0] and _owner_results().size() >= 1:
			break
		await get_tree().process_frame
	assert_bool(next_done[0]).override_failure_message("the second occurrence's answer is sent").is_true()
	assert_array((_owner_results()[0]["p"] as Dictionary).get("faces", [])).is_equal(["a"])
