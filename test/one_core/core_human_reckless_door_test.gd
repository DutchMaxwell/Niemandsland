extends GdUnitTestSuite
## Reckless Piercing (army books v3.6.1: a unit where most models have it "may roll one die" when activated; a 1 gives its
## enemies AP(+1) against it). A human owner is asked `reckless_piercing:<unit>` on the one prompt card; "Do not roll", closing
## the card and an owner who never answers all skip the die. The computer keeps rolling. The core decides whether the die is
## there at all; the table only asks, shows the card and hands the answer back.
## Real: the main scene, NmlCore, the door's driver and choice plumbing, the prompt card. Constructed: a 3-model aof rifle unit
## with the rule and a 5-model foe 12" away.
## RED (on main): no probe, no card, the die is rolled for the player.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const FakeNet := preload("res://test/one_core/choice_wound_alloc_test.gd").FakeNet
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5, "game_system": "aof",
	"faction_folder": "daemons_of_war", "rules": []}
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


func _pair(player: int) -> Array:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": "Gunners", "models": 3, "x_in": 0.0,
		"rules": ["Reckless Piercing"]}, true), RIFLE)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 3 - player, "name": "Foe", "models": 5, "x_in": 12.0}, true), {})
	return [att, foe]


func _intent(units: Array) -> Array:
	return [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": (units[1] as GameUnit).unit_id}]


func _free(units: Array) -> void:
	for u in units:
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		for m in (u as GameUnit).models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()
	CoreActivation.reset_all(_main)


func _lines_from(from: int) -> Array:
	return _main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"]))


func test_a_player_decides_whether_the_die_is_rolled() -> void:
	for answer: String in ["skip", "roll"]:
		var units := _pair(1)
		var att: GameUnit = units[0]
		var id := "reckless_piercing:%s" % att.unit_id
		assert_array(CoreActivation.pending_choices(_main, att, _intent(units))).contains([id])
		assert_str(CoreActivation.choice_purpose(id)).is_equal("Reckless Piercing")
		var from: int = _main.battle_log.entries().size()
		var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att,
			_intent(units) + [{"t": "choice", "id": id, "option": answer}], false)
		assert_str(str(r["step"])).override_failure_message("%s: %s" % [answer, r]).is_equal("done")
		var stamped := int(att.unit_properties.get("reckless_ap_round", -1)) == 1 \
			or int(att.unit_properties.get("reckless_backfire_round", -1)) == 1
		assert_bool(stamped).override_failure_message("%s: a die stamps the unit, no die does not" % answer).is_equal(answer == "roll")
		assert_bool(_lines_from(from).has("Reckless Piercing: Gunners does not roll")).is_equal(answer == "skip")
		_free(units)
		await get_tree().process_frame


func test_a_unit_without_the_rule_is_not_probed() -> void:
	var units := _pair(1)
	var plain := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Plain", "models": 3, "x_in": -6.0}, true), RIFLE)
	assert_bool(CoreActivation.pending_choices(_main, plain, _intent([plain, units[1]])).any(func(x: String) -> bool:
		return x.begins_with("reckless_piercing:"))).is_false()
	_free(units + [plain])


func test_the_computer_keeps_rolling() -> void:
	var units := _pair(2)
	var att: GameUnit = units[0]
	assert_bool(CoreActivation.pending_choices(_main, att, _intent(units)).any(func(x: String) -> bool:
		return x.begins_with("reckless_piercing:"))).override_failure_message("the computer is not asked").is_false()
	SoloHarness.auto_saves(_main)
	var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att, _intent(units), false)
	assert_str(str(r["step"])).is_equal("done")
	assert_bool(int(att.unit_properties.get("reckless_ap_round", -1)) == 1
		or int(att.unit_properties.get("reckless_backfire_round", -1)) == 1).is_true()
	SoloHarness.auto_saves(_main, false)
	_free(units)


## The card: "Roll" rolls, "Do not roll" and closing it skip.
func test_the_owner_answers_on_the_prompt_card() -> void:
	for pick: Array in [[true, "roll"], [false, "skip"]]:
		var units := _pair(1)
		var att: GameUnit = units[0]
		SoloHarness.instant(_main, false)
		var out := {}
		var answer := func() -> void: out["option"] = await SoloHarness.choice_local(_main, att,
			"reckless_piercing:%s" % att.unit_id, ["roll", "skip"])
		answer.call()
		var card: PromptCard = null
		for _i in 300:
			for n in _main.get_children():
				if n is PromptCard and (n as PromptCard).title == "Gunners — Reckless Piercing":
					card = n
			if card != null or out.has("option"):
				break
			await get_tree().process_frame
		assert_object(card).override_failure_message("no card (%s)" % [out]).is_not_null()
		if card == null:
			return
		assert_str(card.ok_button.text).is_equal("Roll")
		card.resolve(pick[0])
		for _i in 300:
			if out.has("option"):
				break
			await get_tree().process_frame
		assert_str(str(out.get("option", "still waiting"))).is_equal(pick[1])
		SoloHarness.instant(_main)
		_free(units)
		await get_tree().process_frame


## Online: an owner who cannot be reached does not gamble with their unit.
func test_an_owner_who_never_answers_does_not_roll() -> void:
	var units := _pair(2)
	var att: GameUnit = units[0]
	var original: Node = _main.network_manager
	var net := FakeNet.new()
	net.army_manager = _main.opr_army_manager
	_main.network_manager = net
	_main.solo_ai_slots = {}   # player 2 is another human and no peer holds the seat
	var option: String = await SoloHarness.owner_choice(_main, att, "reckless_piercing:%s" % att.unit_id, ["roll", "skip"], {})
	_main.network_manager = original
	net.free()
	assert_str(option).is_equal("skip")
	_free(units)
