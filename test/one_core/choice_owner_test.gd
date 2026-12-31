extends GdUnitTestSuite
## P4.0-6: NeedChoice on the table and in MP. The step API's `need_choice` is answered by the choice's
## OWNER through the existing owner-request seam (a local machine answers here, another human's unit is
## asked over `request_roll`/`roll_result`), accepted once, and a timeout (or a vacant seat) leaves the
## core's automatic pick with ONE battle-log line. Every choice sits behind its own switch, OFF by
## default: with the switch off the driver sends exactly the transcript it always sent, so nothing a
## player sees changes. The core is a recording double here (the driver's contract, not the rules); the
## real extension is exercised by the step-5 binding suites.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const GUEST_PEER := 42

## The step API as the driver sees it: records every transcript, then answers a scripted result.
class FakeCore extends RefCounted:
	var steps: Array = []
	var answers: Array = []

	func step_activation(_h: int, _unit: String, t: Array, _enforce: bool) -> Dictionary:
		steps.append(t.duplicate(true))
		if not answers.is_empty():
			return answers.pop_front()
		return {"step": "done", "state": 0, "lines": [], "landings": [], "delta": [], "handle": 7}

	## The core names a unit's open picks and writes their card; these fakes have none.
	func pick_ids(_h: int, _unit: String) -> PackedStringArray:
		return PackedStringArray()

	func pick_card(_h: int, _id: String, _options: Array) -> Dictionary:
		return {}

	func release(_h: int) -> void:
		pass

	## No captured board: the driver then lands the delta's token count as the row gives it.
	func plain_of(_h: int) -> Dictionary:
		return {}

## The controller the driver asks for its core; only `_core_node_ready` matters here.
class FakeSolo extends "res://scripts/solo/solo_controller.gd":
	var fake_core: Object

	func _core_node_ready() -> Object:
		return fake_core

## A real NetworkManager with only the transport swapped out; every send is recorded.
class FakeNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return my_slot

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func slot_has_human_peer(_slot: int) -> bool:
		return false

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		return true

	func broadcast_log_event(_category: int, _text: String, _ai: bool = false, _detail: String = "") -> void:
		pass


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: FakeNet


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.solo_ai_slots = {}
	SoloHarness.instant(_main, false)
	# The core checks Hero and Versatile Defense for human units. Keep this transcript specific to Takedown.
	CoreActivation._choice_on = {"feat": false, "takedown_model": false, "wound_alloc": false, "hero_morale": false, "versatile_defense": false, "parry_pick": false}


func after_test() -> void:
	CoreActivation._choice_on = {}
	if _main != null:
		_main.network_manager = _real_net
		_main.solo_controller = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A shooter with one Takedown weapon and a two-model target on the table.
func _pair(shooter_pid: int = 1) -> Array:
	var a := E2EBoot.make_unit(_main, shooter_pid, "Sniper", [Vector3(-0.3, 0.0, 0.0)])
	var b := E2EBoot.make_unit(_main, 1, "Target", [Vector3(0.3, 0.0, 0.0), Vector3(0.4, 0.0, 0.0)])
	_main.opr_army_manager.game_units[a.unit_id] = a
	_main.opr_army_manager.game_units[b.unit_id] = b
	var src := OPRApiClient.OPRUnit.new()
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Sniper"
	w.range_value = 36
	w.special_rules = ["Takedown"]
	src.weapons = [w]
	a.source_data = src
	return [a, b]


func _fake_core(core: FakeCore) -> void:
	var sc := auto_free(FakeSolo.new()) as SoloController
	sc.fake_core = core
	_main.solo_controller = sc


func _session(peers: Dictionary) -> void:
	_net = auto_free(FakeNet.new())
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = peers
	_main.network_manager = _net


func _results() -> Array:
	return _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result")


func _requests() -> Array:
	return _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")


func _log_text(since: int = 0) -> String:
	var text := ""
	var entries: Array = _main.battle_log.entries()
	for i in range(since, entries.size()):
		text += str((entries[i] as Dictionary)["text"]) + "\n"
	return text


## Switch OFF (the default): the driver hands the core exactly the transcript it was given — no probe.
func test_switch_off_sends_no_choice_input() -> void:
	var core := FakeCore.new()
	_fake_core(core)
	var pair := _pair()
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": pair[1].unit_id}]
	var r: Dictionary = await CoreActivation.drive(_main, 1, pair[0], t, true)
	assert_str(str(r["step"])).is_equal("done")
	assert_int(core.steps.size()).is_equal(1)
	assert_bool((core.steps[0] as Array).any(func(e: Dictionary) -> bool: return str(e["t"]) == "choice")) \
		.override_failure_message("switch off must send no choice at all: %s" % str(core.steps[0])).is_false()
	await E2EBoot.settle(get_tree())


## The owner answers locally: the click pick names slot 1, and that option is what reaches the core.
func test_the_owner_answers_and_the_answer_reaches_the_core(timeout := 120000) -> void:
	CoreActivation._choice_on["takedown_model"] = true
	var pair := _pair()
	var core := FakeCore.new()
	core.answers = [{"step": "need_choice", "id": "takedown_model:%s:%s" % [pair[0].unit_id, pair[1].unit_id],
		"options": ["slot:0", "slot:1"], "owner": pair[0].unit_id}]
	_fake_core(core)
	get_tree().create_timer(0.25).timeout.connect(func() -> void:
		if not _main._solo_model_pick.is_empty():
			(_main._solo_model_pick["outcome"] as Array).append({"unit": pair[1], "index": 1}))
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": pair[1].unit_id}]
	var r: Dictionary = await CoreActivation.drive(_main, 1, pair[0], t, false)
	assert_str(str(r["step"])).is_equal("done")
	assert_int(core.steps.size()).is_equal(2)
	assert_bool((core.steps[0] as Array).any(func(e: Dictionary) -> bool:
		return str(e["t"]) == "choice" and str(e["option"]) == "")).is_true()
	var last: Dictionary = (core.steps[1] as Array).back()
	assert_str(str(last["t"])).is_equal("choice")
	assert_str(str(last["option"])).override_failure_message("the owner's click must name slot 1").is_equal("slot:1")
	await E2EBoot.settle(get_tree())


## A request for a unit that is not ours is refused: no prompt, no answer on the wire.
func test_a_non_owner_does_not_answer(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	var pair := _pair(2)
	var rq := {"req": 5, "rs": "s", "unit": pair[0].unit_id,
		"ask": {"choice": {"id": "takedown_model:x:y", "options": ["slot:0"]}}}
	await _main._rpc_request_roll(rq, GUEST_PEER)
	assert_array(_results()).override_failure_message("a foreign unit answered a choice").is_empty()
	assert_bool(_main._solo_model_pick.is_empty()).is_true()
	await E2EBoot.settle(get_tree())


## Nobody answers in time: the automatic pick stands, with exactly one battle-log line and no choice
## input in the next call.
func test_a_timeout_falls_back_to_the_automatic_pick_with_one_line(timeout := 120000) -> void:
	CoreActivation._choice_on["takedown_model"] = true
	_session({GUEST_PEER: 2})
	_main._owner_roll_timeout_s = 0.2
	var pair := _pair(2)
	var core := FakeCore.new()
	core.answers = [{"step": "need_choice", "id": "takedown_model:%s:%s" % [pair[0].unit_id, pair[1].unit_id],
		"options": ["slot:0", "slot:1"], "owner": pair[0].unit_id}]
	_fake_core(core)
	var since: int = _main.battle_log.entries().size()
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": pair[1].unit_id}]
	var r: Dictionary = await CoreActivation.drive(_main, 1, pair[0], t, false)
	assert_str(str(r["step"])).is_equal("done")
	assert_int(_requests().size()).override_failure_message("the remote owner was asked first").is_equal(1)
	assert_bool((core.steps[1] as Array).any(func(e: Dictionary) -> bool: return str(e["t"]) == "choice")) \
		.override_failure_message("an unanswered choice must leave the automatic pick").is_false()
	var text := _log_text(since)
	assert_int(text.count("no answer to the Takedown model pick")).override_failure_message(text).is_equal(1)
	await E2EBoot.settle(get_tree())


## A duplicate request opens no second prompt; a re-sent one replays the stored answer.
func test_a_duplicate_answer_is_ignored(timeout := 120000) -> void:
	_session({})
	var pair := _pair()
	var rq := {"req": 9, "rs": "s", "unit": pair[0].unit_id,
		"ask": {"choice": {"id": "takedown_model:%s:%s" % [pair[0].unit_id, pair[1].unit_id],
			"options": ["slot:0", "slot:1"]}}}
	var call := func() -> void: await _main._rpc_request_roll(rq, GUEST_PEER)
	call.call()
	call.call()   # the duplicate must return on `_solo_owner_open`
	await _runner.simulate_frames(4)
	if not _main._solo_model_pick.is_empty():
		(_main._solo_model_pick["outcome"] as Array).append({"unit": pair[1], "index": 1})
	for _i in 20:
		if not _results().is_empty():
			break
		await get_tree().create_timer(0.1).timeout
	assert_int(_results().size()).override_failure_message("the pick was asked twice").is_equal(1)
	assert_array((_results()[0]["p"] as Dictionary)["faces"]).is_equal(["slot:1"])
	call.call()   # a re-sent request replays the stored answer, no prompt
	await _runner.simulate_frames(4)
	assert_int(_results().size()).override_failure_message("the stored answer was not replayed").is_equal(2)
	assert_array((_results()[1]["p"] as Dictionary)["faces"]).is_equal(["slot:1"])
	await E2EBoot.settle(get_tree())


func test_feat_card_names_the_owner_and_keeps_on_close() -> void:
	var unit: GameUnit = _pair(2)[0]
	for row in [
		["precision", "Precision Feat", "for +1 to hit on this attack", "use"],
		["piercing", "Piercing Feat", "for AP(+1) on this attack", "keep"],
		["protection", "Protection Feat", "to ignore these wounds on 5+", "close"],
		["takedown_shot", "Takedown Shot", "for 1 extra attack on this target", "keep"],
		["takedown_strike", "Takedown Strike", "for 2 extra attacks on this target", "use"],
	]:
		var options := ["use", "keep"]
		if str(row[0]).begins_with("takedown"):
			options.append("1" if row[0] == "takedown_shot" else "2")
		var out := {}
		var ask := func() -> void:
			out.answer = await SoloHarness.owner_choice(_main, unit,
				"feat:%s:melee:%s" % [row[0], unit.unit_id], options, {})
		ask.call()
		await _runner.simulate_frames(2)
		var cards := _main.get_children().filter(func(c): return c is PromptCard and not c.is_queued_for_deletion())
		assert_int(cards.size()).override_failure_message("missing card for %s" % row[1]).is_equal(1)
		if cards.is_empty():
			return
		var card: PromptCard = cards[0]
		assert_str(card.title).is_equal("Sniper — %s" % row[1])
		var text := "Use %s once this game %s?" % [row[1], row[2]]
		assert_bool(card.find_children("*", "Label", true, false).any(func(l): return l.text == text)).is_true()
		assert_str(card.ok_button.text).is_equal("Use now")
		assert_str(card.cancel_button.text).is_equal("Keep for later")
		if row[3] == "close":
			(card.find_child("CloseButton", true, false) as Button).pressed.emit()
		else:
			(card.ok_button if row[3] == "use" else card.cancel_button).pressed.emit()
		await _runner.simulate_frames(2)
		assert_str(str(out.get("answer", ""))).is_equal("use" if row[3] == "use" else "keep")


func test_an_absent_owner_keeps_the_feat() -> void:
	var unit: GameUnit = _pair(2)[0]
	_session({})
	var since: int = _main.battle_log.entries().size()
	var answer := await SoloHarness.owner_choice(_main, unit,
		"feat:protection:shoot:%s" % unit.unit_id, ["use", "keep"], {})
	assert_str(answer).is_equal("keep")
	var text := _log_text(since)
	assert_int(text.count("no answer from")).is_equal(1)
	assert_str(text).contains("%s: no answer from player 2 - Protection Feat is kept for later" % unit.get_name())
	assert_bool(CoreActivation.answer_fits("feat:takedown_shot:shoot:a", ["use", "keep", "2"], "2")).is_false()


func test_late_protection_does_not_resume_a_cancelled_action(
		stop: String, test_parameters := [["round"], ["load"], ["undo"]]) -> void:
	var pair := _pair(2)
	var ai := stop != "undo"
	if ai:
		_main.solo_ai_slots = {2: true}
	else:
		CoreActivation._sessions[pair[0].unit_id] = {"handle": 1}
	var core := FakeCore.new()
	core.answers = [{"step": "need_choice", "id": "feat:protection:shoot:%s" % pair[1].unit_id,
		"options": ["use", "keep"], "owner": pair[1].unit_id}]
	_fake_core(core)
	var out := {}
	var drive := func() -> void:
		var t: Array = [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": pair[1].unit_id}]
		out.reply = await CoreActivation.drive(_main, 1, pair[0], t, ai)
	drive.call()
	await _runner.simulate_frames(2)
	match stop:
		"round": _main.opr_army_manager.current_round += 1
		"load": CoreActivation.reset_all(_main)
		"undo": CoreActivation.close_session(_main, pair[0].unit_id)
	for c in _main.get_children():
		if c is PromptCard:
			c.ok_button.pressed.emit()
	await _runner.simulate_frames(2)
	assert_str(str(out.get("reply", {}).get("step", ""))).is_equal("cancelled")
	assert_int(core.steps.size()).is_equal(1)


func test_online_owner_uses_once_even_if_the_request_is_repeated() -> void:
	_session({})
	var unit: GameUnit = _pair()[0]
	var rq := {"req": 10, "rs": "s", "unit": unit.unit_id,
		"ask": {"choice": {"id": "feat:precision:shoot:%s" % unit.unit_id, "options": ["use", "keep"]}}}
	var receive := func() -> void: await SoloHarness.owner_request_roll(_main, rq, GUEST_PEER)
	receive.call()
	receive.call()
	await _runner.simulate_frames(3)
	var cards := _main.get_children().filter(func(c): return c is PromptCard)
	assert_int(cards.size()).is_equal(1)
	if cards.is_empty():
		return
	cards[0].ok_button.pressed.emit()
	await _runner.simulate_frames(3)
	assert_int(_results().size()).is_equal(1)
	assert_array(_results()[0].p.faces).is_equal(["use"])
	receive.call()
	await _runner.simulate_frames(3)
	assert_int(_results().size()).is_equal(2)
	assert_array(_results()[1].p.faces).is_equal(["use"])


func test_remote_timeout_keeps_the_feat() -> void:
	_session({GUEST_PEER: 2})
	SoloHarness.set_owner_timeout(_main, 0.2)
	var unit: GameUnit = _pair(2)[0]
	var id := "feat:precision:shoot:%s" % unit.unit_id
	var since: int = _main.battle_log.entries().size()
	var answer := await SoloHarness.owner_choice(_main, unit, id, ["use", "keep"], {})
	assert_int(_requests().size()).is_equal(1)
	assert_str(answer).is_equal("keep")
	var text := _log_text(since)
	assert_int(text.count("no answer from")).is_equal(1)
	assert_str(text).contains("%s: no answer from player 2 - Precision Feat is kept for later" % unit.get_name())
