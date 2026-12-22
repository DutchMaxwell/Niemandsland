extends GdUnitTestSuite

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5, "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 3, "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	SoloHarness.instant(_main)
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _pair(player: int, melee := false, system := "aof", faction := "change_disciples", impact := false) -> Array:
	var side := SIDE.merged({"game_system": system, "faction_folder": faction}, true)
	var weapon := RIFLE.merged({"name": "Blade", "range_in": 0}, true) if melee else RIFLE
	var att := ParityTable._make_unit(_main, side.merged({"player": 3 - player, "name": "Veterans", "models": 3,
		"x_in": 0.0, "quality": 3, "rules": ["Impact(1)"] if impact else []}, true), weapon.merged({"rules": ["AP(4)"]}, true))
	var foe := ParityTable._make_unit(_main, side.merged({"player": player, "name": "Guard", "models": 5,
		"x_in": 6.0, "defense": 6, "rules": ["Versatile Defense"]}, true), {})
	return [att, foe]


func test_only_the_human_defender_gets_the_choice() -> void:
	for player in [1, 2]:
		var units := _pair(player)
		var target: GameUnit = units[1]
		var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": target.unit_id}]
		var probes := CoreActivation.pending_choices(_main, units[0], intent)
		assert_bool(probes.has("versatile_defense:%s" % target.unit_id)).is_equal(player == 1)


func test_the_core_asks_the_target_before_dice_and_honours_either_answer(
		system: String, faction: String, melee: bool, test_parameters := [
			["aof", "change_disciples", false], ["gf", "war_disciples", true],
			["gff", "war_disciples", false], ["aofs", "havoc_dwarves", true]]) -> void:
	var pair := _pair(1, melee, system, faction)
	var att: GameUnit = pair[0]
	var foe: GameUnit = pair[1]
	var h := CoreActivation.capture(_main)
	var core: Object = _main.solo_controller._core_node_ready()
	var attack := {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": foe.unit_id} if melee else \
			{"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}
	var intent := [{"t": "begin"}, attack]
	var id := "versatile_defense:%s" % foe.unit_id
	assert_bool(CoreActivation.pending_choices(_main, att, intent).has(id)).is_true()
	for option in ["", "def", "hit", "both"]:
		var r: Dictionary = core.step_activation(h, att.unit_id, intent + [{"t": "choice", "id": id, "option": option}], false)
		if option == "":
			assert_str(r.step).override_failure_message(str(r)).is_equal("need_choice")
			assert_str(str(r.get("owner", ""))).is_equal(foe.unit_id)
			assert_array(r.get("options", [])).is_equal(["hit", "def"])
		elif option == "both":
			assert_str(r.step).is_equal("refused")
		else:
			assert_str(r.step).override_failure_message(str(r)).is_equal("need_roll")
			assert_int(int(r.get("target", 0))).is_equal(4 if option == "hit" else 3)
	core.release(h)


func test_the_owner_can_accept_or_override_the_recommendation_with_the_tables_prompt() -> void:
	_main.solo_ai_slots = {}  # Both players at one table, the second player defends.
	var defender: GameUnit = _pair(2)[1]
	SoloHarness.instant(_main, false)   # the card is asked as on the table (the headless batch keeps the core's pick)
	var attacker := "The Guardians of the Northern Reaches " + "LongCompanyName".repeat(4)
	for button in ["close", "ok", "other"]:
		var out := {}
		var ask := func() -> void:
			out["option"] = await SoloHarness.owner_choice(_main, defender,
				"versatile_defense:%s" % defender.unit_id, ["hit", "def"], {"attacker": attacker})
		ask.call()
		var card: PromptCard = null
		for _i in 300:
			for c in _main.get_children():
				card = c if c is PromptCard and not c.is_queued_for_deletion() and (c as PromptCard).title == "Versatile Defense" else card
			if card != null or out.has("option"):
				break
			await get_tree().process_frame
		assert_object(card).override_failure_message("no Versatile card was shown (%s)" % [out]).is_not_null()
		if card == null:
			return
		await _runner.simulate_frames(2)
		assert_bool(card.find_children("*", "Label", true, false).any(func(l): return l.text.contains(attacker))).is_true()
		assert_float((card.find_child("Card", true, false) as Control).size.x).is_less_equal(float(PromptCard.WIDTH + 1))
		if button == "close":
			(card.find_child("CloseButton", true, false) as Button).pressed.emit()
		else:
			(card.ok_button if button == "ok" else card.cancel_button).pressed.emit()
		for _i in 300:
			if out.has("option"):
				break
			await get_tree().process_frame
		assert_str(str(out.get("option", "still waiting"))).is_equal("def" if button == "other" else "hit")


func test_guest_defender_closes_the_card_and_the_recommended_effect_is_logged_once() -> void:
	var pair := _pair(2)
	var att: GameUnit = pair[0]
	var foe: GameUnit = pair[1]
	var original: Node = _main.network_manager
	var net := preload("res://test/one_core/choice_wound_alloc_test.gd").FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.peer_to_slot = {7: 2}
	_main.network_manager = net
	_main.solo_ai_slots = {}
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main)
	var h := CoreActivation.capture(_main)
	var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id},
		{"t": "faces", "faces": [1, 1, 1, 1, 1, 1]}]
	var out := {}
	var run := func() -> void: out["r"] = await CoreActivation.drive(_main, h, att, t, false)
	run.call()
	for i in 200:
		if out.has("r") or net.sent.any(func(f): return f.t == "request_roll"):
			break
		await get_tree().process_frame
	var asks := net.sent.filter(func(f): return f.t == "request_roll")
	assert_int(asks.size()).override_failure_message(str([out, net.sent])).is_equal(1)
	if asks.size() == 1:
		var rq: Dictionary = asks[0].p
		assert_int(asks[0].to).is_equal(7)
		assert_str(rq.unit).is_equal(foe.unit_id)
		assert_str(rq.ask.choice.ctx.attacker).is_equal(att.get_name())
		assert_array(rq.ask.choice.options).is_equal(["hit", "def"])
		net.my_slot = 2
		net.peer_to_slot = {7: 1}
		SoloHarness.owner_request_roll(_main, rq, 7)
		await _runner.simulate_frames(2)
		for card in _main.get_children():
			if card is PromptCard and card.title == "Versatile Defense":
				(card.find_child("CloseButton", true, false) as Button).pressed.emit()
		await _runner.simulate_frames(3)
		var answers := net.sent.filter(func(f): return f.t == "roll_result")
		assert_int(answers.size()).override_failure_message(str(net.sent)).is_equal(1)
		net.my_slot = 1
		net.peer_to_slot = {7: 2}
		if answers.size() == 1:
			assert_array(answers[0].p.faces).is_equal(["hit"])
			SoloHarness.owner_roll_result(_main, int(rq.req), answers[0].p.faces)
	for i in 300:
		if out.has("r"):
			break
		await get_tree().process_frame
	_main.network_manager = original
	var result: Dictionary = out.get("r", {})
	assert_str(str(result.get("step", ""))).override_failure_message(str(result)).is_equal("done")
	var lines: Array = _main.battle_log.entries().filter(func(l): return l.text.contains("Versatile Defense"))
	assert_int(lines.size()).override_failure_message(str(lines)).is_equal(1)
	if lines.size() == 1:
		assert_str(lines[0].text).contains("enemy gets -1 to hit")
	var core: Object = _main.solo_controller._core_node_ready()
	core.release(int(result.get("handle", 0)))
	core.release(h)


func test_split_fire_probes_each_defender_once() -> void:
	var pair := _pair(1)
	var first: GameUnit = pair[1]
	var second := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Wardens", "models": 3,
		"x_in": 9.0, "rules": ["Versatile Defense"], "game_system": "aof", "faction_folder": "change_disciples"}, true), {})
	var split := [{"target": first.unit_id}, {"target": second.unit_id}, {"target": second.unit_id}]
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": first.unit_id, "split": split}]
	var probes := CoreActivation.pending_choices(_main, pair[0], intent)
	for defender in [first, second]:
		assert_int(probes.count("versatile_defense:%s" % defender.unit_id)).is_equal(1)


func test_one_choice_before_impact_covers_the_charge() -> void:
	var pair := _pair(1, true, "gf", "war_disciples", true)
	var att: GameUnit = pair[0]
	var foe: GameUnit = pair[1]
	var h := CoreActivation.capture(_main)
	var core: Object = _main.solo_controller._core_node_ready()
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": foe.unit_id}]
	var id := "versatile_defense:%s" % foe.unit_id
	var ask: Dictionary = core.step_activation(h, att.unit_id, intent + [{"t": "choice", "id": id, "option": ""}], false)
	assert_str(ask.step).override_failure_message(str(ask)).is_equal("need_choice")
	assert_str(str(ask.get("owner", ""))).is_equal(foe.unit_id)
	assert_array(ask.get("options", [])).is_equal(["hit", "def"])
	for option in ["hit", "def", "ai"]:
		var transcript := intent.duplicate()
		if option != "ai":
			transcript.append({"t": "choice", "id": id, "option": option})
		for threshold in [2, 5 if option == "def" else 6, 3 if option == "def" else 4]:
			var r: Dictionary = core.step_activation(h, att.unit_id, transcript, false)
			assert_str(r.step).override_failure_message(str(r)).is_equal("need_roll")
			assert_int(int(r.get("target", 0))).override_failure_message("%s %s" % [option, r]).is_equal(threshold)
			transcript.append({"t": "faces", "faces": [6, 6, 6]})
	core.release(h)
