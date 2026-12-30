extends GdUnitTestSuite

const OwnerResendHarness := preload("res://test/support/owner_resend_harness.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")

var _t: SkirmishTable
var _rejoin: RefCounted
var _motion_saved := false
var _motion_before := false


func _motion_off() -> void:
	if not _motion_saved:
		_motion_before = GraphicsSettings.reduce_motion
		_motion_saved = true
	GraphicsSettings.reduce_motion = false


func _restore_motion() -> void:
	if _motion_saved:
		GraphicsSettings.reduce_motion = _motion_before
		_motion_saved = false


func after_test() -> void:
	_restore_motion()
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


func _units(rending := true, attacks := 2, parry := 1, system := "gff") -> Array:
	var weapon := {
		"name": "Blade",
		"range_in": 0,
		"attacks": attacks,
		"count": 1,
		"rules": ["Rending"] if rending else []
	}
	var attacker := _t.unit(system, 1, "Striker", 1, 1, 0.0, 0.0, weapon, [])
	var defender := _t.unit(
		system,
		2,
		"Guard",
		1,
		1,
		2.0,
		0.0,
		{"name": "Hand", "range_in": 0, "attacks": 1, "count": 1, "rules": []},
		["Parry(%d)" % parry]
	)
	return [attacker, defender]


func _transcript(
	defender: GameUnit, rending := true, attack_faces: Array = [], parry_faces: Array = []
) -> Array:
	var attack: Array = (
		attack_faces if not attack_faces.is_empty() else ([6, 4] if rending else [4, 4])
	)
	var parry: Array = parry_faces if not parry_faces.is_empty() else [6]
	return [
		{"t": "begin"},
		{"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": defender.unit_id},
		{"t": "faces", "faces": attack},
		{"t": "faces", "faces": parry},
		{"t": "faces", "faces": [1]}
	]


func _start_drive(
	attacker: GameUnit,
	defender: GameUnit,
	rending := true,
	attack_faces: Array = [],
	parry_faces: Array = []
) -> Dictionary:
	var done := {}
	(
		(func() -> void:
			done["r"] = await CoreActivation.drive(
				_t.main,
				CoreActivation.capture(_t.main),
				attacker,
				_transcript(defender, rending, attack_faces, parry_faces),
				false
			))
		. call()
	)
	return done


func _parry_two_blocks() -> Dictionary:
	return {
		"attacker": "Striker",
		"groups":
		[
			{"sources": ["Blade"], "ap": 1, "deadly": 0, "on6": false, "count": 1},
			{"sources": ["Axe"], "ap": 0, "deadly": 0, "on6": false, "count": 1}
		],
		"blocked": 2,
		"recommendation": [1, 1],
		"faces": [6],
		"mark": "mark"
	}


func _card_has_text(card: PromptCard, needle: String) -> bool:
	return card.find_children("*", "Label", true, false).any(
		func(l: Node) -> bool: return str((l as Label).text).contains(needle)
	)


func _second_card_started(after_id: int) -> bool:
	var c := _card()
	return c != null and c.get_instance_id() != after_id and c.rows.get_child_count() == 1


func _first_card_fading() -> bool:
	var c := _card()
	var face: Control = (c.find_child("Card", true, false) as Control) if c != null else null
	return c != null and not c.is_queued_for_deletion() and face != null and face.modulate.a < 1.0


func _no_owner_question() -> bool:
	return _card() == null and _rejoin.owner_cancel_keys().is_empty()


func _wait_until(check: Callable, limit_ms: int = 15000) -> bool:
	var deadline := Time.get_ticks_msec() + limit_ms
	while not check.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return bool(check.call())


func _cards() -> Array:
	var out: Array = []
	for c in _t.main.get_children():
		if (
			c is PromptCard
			and not c.is_queued_for_deletion()
			and str((c as PromptCard).title).begins_with("Parry blocks ")
		):
			out.append(c)
	return out


func _card() -> PromptCard:
	var cards := _cards()
	return cards[0] if not cards.is_empty() else null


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


func test_a_non_default_parry_pick_is_applied_in_all_four_systems(system: String, test_parameters := [["gf"], ["gff"], ["aof"], ["aofs"]]) -> void:
	await _boot("H")
	var pair := _units(true, 2, 1, system)
	var attacker: GameUnit = pair[0]
	var defender: GameUnit = pair[1]
	var done := _start_drive(attacker, defender)
	assert_bool(await _wait_until(func() -> bool: return _card() != null)).is_true()
	var card := _card()
	if card == null:
		return
	assert_int(card.rows.get_child_count()).is_equal(2)
	var six_idx := 0 if str((card.rows.get_child(0) as Button).text).contains("on a 6") else 1
	var plain_idx := 1 - six_idx
	(card.rows.get_child(plain_idx) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	var lines := _parry_cancel_lines("Guard")
	assert_int(lines.size()).is_equal(1)
	if lines.size() == 1:
		var line := str(lines[0])
		assert_str(line).not_contains("(suggested)")
		assert_str(line).is_equal("Parry: Guard cancels 0 hits from Blade with AP 0, on a 6 and 1 hit from Blade with AP 0")
		assert_bool(defender.models[0].is_alive).override_failure_message("%s: the picked cancellation did not leave the Rending hit standing\n%s\n%s" % [system, line, _t.lines]).is_false()


func test_a_rebuilt_guest_gets_the_same_parry_question_and_mark_after_a_final_departure() -> void:
	await _boot("O")
	_t.seat_guest(15.0)
	var pair := _units(true, 3, 2)
	var attacker: GameUnit = pair[0]
	var defender: GameUnit = pair[1]
	var done := _start_drive(attacker, defender, true, [6, 4, 4], [6, 6])
	assert_bool(await _wait_until(func() -> bool: return _parry_requests().size() == 1)).is_true()
	if _parry_requests().is_empty():
		return
	var first: Dictionary = _parry_requests()[0]["p"]
	var mark := str(first["ask"]["choice"]["ctx"]["parry"]["mark"])
	assert_bool(str(mark).is_empty()).is_false()
	_deliver_to_guest(first)
	assert_bool(await _wait_until(func() -> bool: return _card() != null)).is_true()
	var first_card := _card()
	if first_card == null:
		return
	var first_id := first_card.get_instance_id()
	assert_int(first_card.rows.get_child_count()).is_equal(2)
	(first_card.rows.get_child(0) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return _second_card_started(first_id))).is_true()
	assert_int(_guest_results().size()).is_equal(0)
	_rejoin.release_host_waits()
	assert_bool(await _wait_until(func() -> bool: return _no_owner_question())).is_true()
	assert_int(_guest_results().size()).is_equal(0)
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
	assert_int(card.rows.get_child_count()).is_equal(2)
	assert_bool(_card_has_text(card, "Choose hit 1 of 2")).is_true()
	var card_id := card.get_instance_id()
	(card.rows.get_child(0) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return _second_card_started(card_id))).is_true()
	var second := _card()
	if second == null:
		return
	assert_bool(_card_has_text(second, "Choose hit 2 of 2")).is_true()
	(second.rows.get_child(0) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return _guest_results().size() == 1)).is_true()
	if _guest_results().is_empty():
		return
	var reply: Dictionary = _guest_results()[0]["p"]
	assert_array(reply.get("faces", [])).is_equal(["1,1@" + mark])
	_as_host()
	_rejoin.route("roll_result", reply, 3)
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	assert_int(_parry_requests().size()).is_equal(2)
	assert_int(_guest_results().size()).is_equal(1)
	var lines := _parry_cancel_lines("Guard")
	assert_int(lines.size()).is_equal(1)
	if lines.size() == 1:
		assert_str(str(lines[0])).not_contains("(suggested)")


func test_a_relay_loss_keeps_the_card_and_its_mark_when_the_same_table_returns() -> void:
	await _boot("O")
	_t.seat_guest(15.0)
	var pair := _units(true, 3, 2)
	var attacker: GameUnit = pair[0]
	var defender: GameUnit = pair[1]
	var done := _start_drive(attacker, defender, true, [6, 4, 4], [6, 6])
	assert_bool(await _wait_until(func() -> bool: return _parry_requests().size() == 1)).is_true()
	if _parry_requests().is_empty():
		return
	var first: Dictionary = _parry_requests()[0]["p"]
	var mark := str(first["ask"]["choice"]["ctx"]["parry"]["mark"])
	assert_bool(str(mark).is_empty()).is_false()
	_deliver_to_guest(first)
	assert_bool(await _wait_until(func() -> bool: return _card() != null)).is_true()
	var first_card := _card()
	if first_card == null:
		return
	var first_id := first_card.get_instance_id()
	(first_card.rows.get_child(0) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return _second_card_started(first_id))).is_true()
	var second := _card()
	if second == null:
		return
	var second_id := second.get_instance_id()
	assert_bool(_card_has_text(second, "Choose hit 2 of 2")).is_true()
	assert_int(_guest_results().size()).is_equal(0)
	ReplacedTable.link_drops(_t.main)
	assert_bool(is_instance_valid(second) and not second.is_queued_for_deletion()).is_true()
	assert_bool(_card() != null and _card().get_instance_id() == second_id).is_true()
	_t.net.peer_to_slot = {1: 1, 3: 2}
	_t.net.slot_to_peer = {1: 1, 3: 2}
	_t.net.connected_peers.assign([3])
	_rejoin.peer_joined(3)
	assert_bool(await _wait_until(func() -> bool: return _parry_requests().size() == 2)).is_true()
	if _parry_requests().size() < 2:
		return
	var again: Dictionary = _parry_requests()[1]["p"]
	assert_str(str(again["ask"]["choice"]["id"])).is_equal(str(first["ask"]["choice"]["id"]))
	assert_bool(int(again.get("req", 0)) == int(first.get("req", 0))).is_true()
	assert_str(str(again["ask"]["choice"]["ctx"]["parry"]["mark"])).is_equal(mark)
	_deliver_to_guest(again, 1)
	assert_bool(_card() != null and _card().get_instance_id() == second_id).is_true()
	(second.rows.get_child(0) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return _guest_results().size() == 1)).is_true()
	if _guest_results().is_empty():
		return
	var reply: Dictionary = _guest_results()[0]["p"]
	assert_array(reply.get("faces", [])).is_equal(["1,1@" + mark])
	_as_host()
	_rejoin.route("roll_result", reply, 3)
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	assert_int(_parry_requests().size()).is_equal(2)
	assert_int(_guest_results().size()).is_equal(1)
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


func test_the_switch_off_keeps_the_core_suggestion_and_asks_nobody() -> void:
	await _boot("O")
	_t.seat_guest(15.0)
	CoreActivation._choice_on["parry_pick"] = false
	var pair := _units()
	var attacker: GameUnit = pair[0]
	var defender: GameUnit = pair[1]
	var done := _start_drive(attacker, defender)
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	assert_int(_parry_requests().size()).is_equal(0)
	assert_object(_card()).is_null()
	var lines := _parry_cancel_lines("Guard")
	assert_int(lines.size()).is_equal(1)
	if lines.size() == 1:
		assert_str(str(lines[0])).ends_with(" (suggested)")


func test_cancelling_during_the_first_card_fade_ends_the_parry_question() -> void:
	await _boot("H")
	_motion_off()
	var pair := _units()
	var done := {}
	(
		(func() -> void:
			done["r"] = await _rejoin.local_parry_choice(
				pair[1],
				"parry_pick:%s:%s:melee:strike#1" % [pair[0].unit_id, pair[1].unit_id],
				_parry_two_blocks()
			))
		. call()
	)
	assert_bool(await _wait_until(func() -> bool: return _card() != null)).is_true()
	var card := _card()
	if card == null:
		return
	assert_bool(_rejoin.owner_cancel_keys().is_empty()).is_false()
	card.animate = true
	(card.rows.get_child(0) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return _first_card_fading())).is_true()
	assert_bool(_rejoin.cancel_owner_question()).is_true()
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_str(str(done.get("r", "missing"))).is_equal("")
	assert_object(_card()).is_null()
	assert_bool(_rejoin.owner_cancel_keys().is_empty()).is_true()


func test_cancelling_between_two_hit_cards_ends_the_parry_question() -> void:
	await _boot("H")
	var pair := _units()
	var done := {}
	(
		(func() -> void:
			done["r"] = await _rejoin.local_parry_choice(
				pair[1],
				"parry_pick:%s:%s:melee:strike#1" % [pair[0].unit_id, pair[1].unit_id],
				_parry_two_blocks()
			))
		. call()
	)
	assert_bool(await _wait_until(func() -> bool: return _card() != null)).is_true()
	var first := _card()
	if first == null:
		return
	var cancelled := {"fired": false}
	first.tree_exiting.connect(func() -> void: cancelled["fired"] = _rejoin.cancel_owner_question())
	first.animate = false
	(first.rows.get_child(0) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return done.has("r"))).is_true()
	assert_bool(bool(cancelled["fired"])).is_true()
	assert_str(str(done.get("r", "missing"))).is_equal("")
	assert_object(_card()).is_null()
	assert_bool(_rejoin.owner_cancel_keys().is_empty()).is_true()


func test_cancelling_one_parry_question_keeps_the_other_card_open() -> void:
	await _boot("H")
	var pair := _units()
	var first_done := {}
	var second_done := {}
	var first_parry := _parry_two_blocks()
	first_parry["mark"] = "firstmark"
	var second_parry := _parry_two_blocks()
	second_parry["mark"] = "secondmark"
	var id := "parry_pick:%s:%s:melee:strike#1" % [pair[0].unit_id, pair[1].unit_id]
	(
		(func() -> void:
			first_done["r"] = await _rejoin.local_parry_choice(pair[1], id, first_parry))
		. call()
	)
	assert_bool(await _wait_until(func() -> bool: return _cards().size() == 1)).is_true()
	(
		(func() -> void:
			second_done["r"] = await _rejoin.local_parry_choice(pair[1], id, second_parry))
		. call()
	)
	assert_bool(await _wait_until(func() -> bool: return _cards().size() == 2)).is_true()
	var cards := _cards()
	if cards.size() != 2:
		return
	var first_card: PromptCard = cards[0]
	assert_bool(_rejoin.cancel_owner_question(1)).is_true()
	assert_bool(await _wait_until(func() -> bool: return second_done.has("r"))).is_true()
	assert_str(str(second_done.get("r", "missing"))).is_equal("")
	assert_bool(first_done.has("r")).is_false()
	(
		assert_bool(is_instance_valid(first_card) and not first_card.is_queued_for_deletion())
		. is_true()
	)
	first_card.animate = false
	var first_id := first_card.get_instance_id()
	(first_card.rows.get_child(0) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return _second_card_started(first_id))).is_true()
	var next_card := _card()
	if next_card == null:
		return
	next_card.animate = false
	(next_card.rows.get_child(0) as Button).pressed.emit()
	assert_bool(await _wait_until(func() -> bool: return first_done.has("r"))).is_true()
	assert_str(str(first_done.get("r", "missing"))).is_equal("1,1@firstmark")
	assert_bool(_rejoin.owner_cancel_keys().is_empty()).is_true()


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
