extends GdUnitTestSuite

const OwnerResendHarness := preload("res://test/support/owner_resend_harness.gd")

var _t: SkirmishTable
var _rejoin: RefCounted


func after_test() -> void:
	if _t != null:
		_t.teardown()
	CoreActivation._choice_on = {}
	_t = null
	_rejoin = null


func _boot(seat: String) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(245)
	SoloHarness.instant(_t.main, false)
	CoreActivation._choice_on["post_melee"] = false
	_rejoin = OwnerResendHarness.new(_t.main)


func _units(rending := true) -> Array:
	var weapon := {
		"name": "Blade",
		"range_in": 0,
		"attacks": 2,
		"count": 1,
		"rules": ["Rending"] if rending else []
	}
	var attacker := _t.unit("gff", 1, "Striker", 1, 1, 0.0, 0.0, weapon, [])
	var defender := _t.unit(
		"gff",
		2,
		"Guard",
		1,
		1,
		2.0,
		0.0,
		{"name": "Hand", "range_in": 0, "attacks": 1, "count": 1, "rules": []},
		["Parry(1)"]
	)
	return [attacker, defender]


func _transcript(defender: GameUnit, rending := true) -> Array:
	var attack := [6, 4] if rending else [4, 4]
	return [
		{"t": "begin"},
		{"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": defender.unit_id},
		{"t": "faces", "faces": attack},
		{"t": "faces", "faces": [6]},
		{"t": "faces", "faces": [1]}
	]


func _start_drive(attacker: GameUnit, defender: GameUnit, rending := true) -> Dictionary:
	var done := {}
	(
		(func() -> void:
			done["r"] = await CoreActivation.drive(
				_t.main,
				CoreActivation.capture(_t.main),
				attacker,
				_transcript(defender, rending),
				false
			))
		. call()
	)
	return done


func _wait_until(check: Callable, limit_ms: int = 15000) -> bool:
	var deadline := Time.get_ticks_msec() + limit_ms
	while not check.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return bool(check.call())


func _card() -> PromptCard:
	for c in _t.main.get_children():
		if c is PromptCard and not c.is_queued_for_deletion() and c.name == "ParryPickCard":
			return c
	return null


func _parry_requests() -> Array:
	return _t.net.wire.filter(
		func(f: Dictionary) -> bool:
			if str(f.get("t", "")) != "request_roll" or not f.get("p") is Dictionary:
				return false
			var choice: Dictionary = ((f["p"] as Dictionary).get("ask", {}) as Dictionary).get(
				"choice", {}
			)
			return str(choice.get("id", "")).begins_with("parry_pick:")
	)


func _guest_results() -> Array:
	return _t.net.wire.filter(
		func(f: Dictionary) -> bool: return str(f.get("t", "")) == "roll_result"
	)


func _as_host() -> void:
	_t.net.my_slot = 1
	_t.net.is_host = true


func _as_guest() -> void:
	_t.net.my_slot = 2
	_t.net.is_host = false


func _deliver_to_guest(rq: Dictionary, from_peer: int = 1) -> void:
	_as_guest()
	_rejoin.owner_receives(rq, from_peer)


func _click_other_group(card: PromptCard, parry: Dictionary) -> String:
	var rec: Array = parry.get("recommendation", [])
	var idx := 0 if int(rec[0]) == 0 else 1
	(card.rows.get_child(idx) as Button).pressed.emit()
	return ("1,0" if idx == 0 else "0,1") + "@" + str(parry.get("mark", ""))


func _parry_cancel_lines(owner: String) -> Array:
	return _t.lines.filter(
		func(l: String) -> bool: return l.begins_with("Parry: %s cancels" % owner)
	)


func test_a_remote_guest_answers_with_counts_and_mark_and_logs_once() -> void:
	await _boot("O")
	_t.seat_guest(15.0)
	var pair := _units()
	var attacker: GameUnit = pair[0]
	var defender: GameUnit = pair[1]
	var done := _start_drive(attacker, defender)
	(
		assert_bool(await _wait_until(func() -> bool: return _parry_requests().size() == 1))
		. override_failure_message("the host asks the guest")
		. is_true()
	)
	if _parry_requests().is_empty():
		return
	var req: Dictionary = _parry_requests()[0]["p"]
	var choice: Dictionary = req["ask"]["choice"]
	var parry: Dictionary = choice["ctx"]["parry"]
	assert_str(str(choice["id"])).is_equal(
		"parry_pick:%s:%s:melee:strike#1" % [attacker.unit_id, defender.unit_id]
	)
	assert_str(str(parry.get("attacker", ""))).is_equal("Striker")
	assert_int((parry.get("groups", []) as Array).size()).is_equal(2)
	assert_int(int(parry.get("blocked", 0))).is_equal(1)
	assert_int((parry.get("recommendation", []) as Array).size()).is_equal(2)
	assert_array(parry.get("faces", [])).is_equal([6])
	assert_bool(str(parry.get("mark", "")).is_empty()).is_false()
	_deliver_to_guest(req)
	assert_bool(await _wait_until(func() -> bool: return _card() != null)).is_true()
	var card := _card()
	if card == null:
		return
	assert_str(card.title).contains("Striker")
	assert_int(card.rows.get_child_count()).is_equal(2)
	var want := _click_other_group(card, parry)
	assert_bool(await _wait_until(func() -> bool: return _guest_results().size() == 1)).is_true()
	if _guest_results().is_empty():
		return
	var reply: Dictionary = _guest_results()[0]["p"]
	assert_array(reply.get("faces", [])).is_equal([want])
	_as_host()
	_rejoin.route("roll_result", reply, 2)
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	var lines := _parry_cancel_lines("Guard")
	assert_int(lines.size()).is_equal(1)
	if lines.size() == 1:
		assert_str(str(lines[0])).not_contains("(suggested)")
		assert_str(str(lines[0])).contains("1 hit from Blade")
		assert_str(str(lines[0])).contains("0 hits from Blade")


func test_an_off_turn_owner_gets_the_card_and_the_same_facts() -> void:
	await _boot("H")
	var pair := _units()
	var attacker: GameUnit = pair[0]
	var defender: GameUnit = pair[1]
	var done := _start_drive(attacker, defender)
	assert_bool(await _wait_until(func() -> bool: return _card() != null)).is_true()
	var card := _card()
	if card == null:
		return
	assert_str(card.title).is_equal("Parry blocks 1 hit of Striker")
	assert_int(card.rows.get_child_count()).is_equal(2)
	(
		assert_bool(
			card.rows.get_children().any(
				func(b: Node) -> bool: return (b as Button).text.contains("on a 6")
			)
		)
		. is_true()
	)
	var idx := 0 if int((card.rows.get_child(0) as Button).text.find("on a 6")) == -1 else 1
	(card.rows.get_child(idx) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	var lines := _parry_cancel_lines("Guard")
	assert_int(lines.size()).is_equal(1)
	if lines.size() == 1:
		assert_str(str(lines[0])).not_contains("(suggested)")


func test_a_rebuilt_guest_gets_the_same_parry_question_and_mark_after_reconnect() -> void:
	await _boot("O")
	_t.seat_guest(15.0)
	var pair := _units()
	var attacker: GameUnit = pair[0]
	var defender: GameUnit = pair[1]
	var done := _start_drive(attacker, defender)
	assert_bool(await _wait_until(func() -> bool: return _parry_requests().size() == 1)).is_true()
	if _parry_requests().is_empty():
		return
	var first: Dictionary = _parry_requests()[0]["p"]
	var mark := str(first["ask"]["choice"]["ctx"]["parry"]["mark"])
	assert_bool(str(mark).is_empty()).is_false()
	_t.net.peer_to_slot = {1: 1, 3: 2}
	_t.net.slot_to_peer = {1: 1, 3: 2}
	_t.net.connected_peers.assign([3])
	_rejoin.peer_joined(3)
	assert_bool(await _wait_until(func() -> bool: return _parry_requests().size() == 2)).is_true()
	if _parry_requests().size() < 2:
		return
	var again: Dictionary = _parry_requests()[1]["p"]
	(
		assert_bool(
			(
				str((again["ask"]["choice"] as Dictionary).get("id", ""))
				== str(first["ask"]["choice"]["id"])
			)
		)
		. is_true()
	)
	assert_bool(int(again.get("req", 0)) == int(first.get("req", 0))).is_true()
	assert_str(str(again["ask"]["choice"]["ctx"]["parry"]["mark"])).is_equal(mark)
	_deliver_to_guest(again, 1)
	assert_bool(await _wait_until(func() -> bool: return _card() != null)).is_true()
	var card := _card()
	if card == null:
		return
	assert_str(card.title).contains("Striker")
	var want := _click_other_group(card, again["ask"]["choice"]["ctx"]["parry"])
	assert_bool(await _wait_until(func() -> bool: return _guest_results().size() == 1)).is_true()
	if _guest_results().is_empty():
		return
	var reply: Dictionary = _guest_results()[0]["p"]
	assert_array(reply.get("faces", [])).is_equal([want])
	_as_host()
	_rejoin.route("roll_result", reply, 3)
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	assert_int(_parry_requests().size()).is_equal(2)
	var lines := _parry_cancel_lines("Guard")
	assert_int(lines.size()).is_equal(1)
	if lines.size() == 1:
		assert_str(str(lines[0])).not_contains("(suggested)")


func test_a_stale_mark_is_refused_with_the_core_sentence_and_the_question_returns() -> void:
	await _boot("O")
	_t.seat_guest(15.0)
	var pair := _units()
	var attacker: GameUnit = pair[0]
	var defender: GameUnit = pair[1]
	var done := _start_drive(attacker, defender)
	assert_bool(await _wait_until(func() -> bool: return _parry_requests().size() == 1)).is_true()
	if _parry_requests().is_empty():
		return
	var first: Dictionary = _parry_requests()[0]["p"]
	var mark := str(first["ask"]["choice"]["ctx"]["parry"]["mark"])
	_t.answer_owner(int(first["req"]), ["0,1@oldmark"])
	assert_bool(await _wait_until(func() -> bool: return _parry_requests().size() == 2)).is_true()
	if _parry_requests().size() < 2:
		return
	var second: Dictionary = _parry_requests()[1]["p"]
	assert_str(str(second["ask"]["choice"]["ctx"]["parry"]["mark"])).is_equal(mark)
	assert_str(str(second["ask"]["choice"]["id"])).is_equal(str(first["ask"]["choice"]["id"]))
	var sentence := "this answer belongs to another Parry roll"
	var combat: Array = _t.main.battle_log.entries(BattleLog.Category.COMBAT)
	(
		assert_bool(
			combat.any(
				func(e: Dictionary) -> bool: return str(e.get("text", "")).contains(sentence)
			)
		)
		. override_failure_message(
			"the core's refusal sentence is logged under COMBAT: %s" % [combat]
		)
		. is_true()
	)
	_deliver_to_guest(second, 1)
	assert_bool(await _wait_until(func() -> bool: return _card() != null)).is_true()
	var card := _card()
	if card == null:
		return
	var want := _click_other_group(card, second["ask"]["choice"]["ctx"]["parry"])
	assert_bool(await _wait_until(func() -> bool: return _guest_results().size() == 1)).is_true()
	if _guest_results().is_empty():
		return
	var reply: Dictionary = _guest_results()[0]["p"]
	assert_array(reply.get("faces", [])).is_equal([want])
	_as_host()
	_rejoin.route("roll_result", reply, 2)
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	assert_int(_parry_requests().size()).is_equal(2)
	var lines := _parry_cancel_lines("Guard")
	assert_int(lines.size()).is_equal(1)
	if lines.size() == 1:
		assert_str(str(lines[0])).not_contains("(suggested)")


func test_a_released_question_closes_the_card_without_an_answer() -> void:
	await _boot("O")
	_t.seat_guest(15.0)
	var pair := _units()
	var attacker: GameUnit = pair[0]
	var defender: GameUnit = pair[1]
	var done := _start_drive(attacker, defender)
	assert_bool(await _wait_until(func() -> bool: return _parry_requests().size() == 1)).is_true()
	if _parry_requests().is_empty():
		return
	var req: Dictionary = _parry_requests()[0]["p"]
	_deliver_to_guest(req)
	assert_bool(await _wait_until(func() -> bool: return _card() != null)).is_true()
	var card := _card()
	if card == null:
		return
	_rejoin.release(2)
	var occ := OwnerRequests.ActivationJournal.occurrence_of(req)
	_rejoin.cancel_on_wire(int(req["req"]), str(req["rs"]), 1, occ)
	assert_bool(await _wait_until(func() -> bool: return _card() == null)).is_true()
	assert_int(_guest_results().size()).is_equal(0)
	_as_host()
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	var lines := _parry_cancel_lines("Guard")
	assert_int(lines.size()).is_equal(1)
	if lines.size() == 1:
		assert_str(str(lines[0])).ends_with(" (suggested)")


func test_a_single_group_parry_asks_no_card_and_writes_no_pick_line() -> void:
	await _boot("O")
	_t.seat_guest(15.0)
	var pair := _units(false)
	var attacker: GameUnit = pair[0]
	var defender: GameUnit = pair[1]
	var done := _start_drive(attacker, defender, false)
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	assert_int(_parry_requests().size()).is_equal(0)
	assert_object(_card()).is_null()
	assert_array(_parry_cancel_lines("Guard")).is_empty()
