extends GdUnitTestSuite
## Reckless Piercing (army books v3.6.1: a unit where most models have it "may roll one die" when activated; a 1 gives its
## enemies AP(+1) against it). A human owner is asked at "Activate", on the one prompt card; "Do not roll", closing the card
## and an owner who never answers all skip the die. The answer waits in the activation's transcript until the core reaches
## the die, once per round. The computer keeps rolling. The core decides whether there is a die to ask about; the table only
## asks and hands the answer back.
## Real: the main scene, NmlCore, "Activate" (`core_activation_start`), the cast and auto-verb doors, the prompt card, the
## load hand-off and the disconnect handler. Constructed: a 3-model aof caster unit with the rule and a 5-model foe 12" away.
## RED (on main): no card, the die is rolled for the player.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const FakeNet := preload("res://test/one_core/choice_wound_alloc_test.gd").FakeNet
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5, "game_system": "aof",
	"faction_folder": "daemons_of_war", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 3, "rules": []}
const CARD := "Gunners — Reckless Piercing"
const SKIPPED := "Reckless Piercing: Gunners does not roll"
const ROLLED := "Reckless Piercing: Gunners rolls "
const MASSACRE := {"name": "Brutal Massacre", "threshold": 1, "range_in": 6, "target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 3, "weapon_rules": ["AP(1)", "Purge"]}}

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


func _pair(player: int, rules: Array = ["Reckless Piercing", "Caster"]) -> Array:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": "Gunners", "models": 3, "x_in": 0.0,
		"rules": rules}, true), RIFLE)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 3 - player, "name": "Foe", "models": 5, "x_in": 6.0}, true), {})
	var reserve := ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": "Reserve", "models": 3, "x_in": -12.0}, true), {})
	foe.is_activated = true   # the computer has no activation left to move these models while the test tears them down
	att.casts_current = 1   # exactly the cost of the threshold-1 spell: no boost dialog
	return [att, foe, reserve]   # the reserve keeps the round open behind the gunners' activation


func _free(units: Array) -> void:
	CoreActivation.reset_all(_main)
	for u in units:
		_main.move_trails.ledger.close_moves((u as GameUnit).unit_id)  # The next pair reuses these IDs in round one.
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		for m in (u as GameUnit).models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()


func _lines(from: int, text: String) -> int:
	return _main.battle_log.entries().slice(from).filter(func(e: Dictionary) -> bool: return str(e["text"]) == text).size()


func _die_stamped(unit: GameUnit) -> bool:
	return int(unit.unit_properties.get("reckless_ap_round", -1)) == 1 \
		or int(unit.unit_properties.get("reckless_backfire_round", -1)) == 1


func _card() -> PromptCard:
	for n in _main.get_children():
		if n is PromptCard and (n as PromptCard).title == CARD and not n.is_queued_for_deletion():
			return n
	return null


func _until(cond: Callable) -> void:
	for _i in 600:
		if cond.call():
			return
		await get_tree().process_frame


## Press "Activate" and wait for the card, or for the activation to have started without one. `out.done` once it returned.
func _activate(att: GameUnit) -> Dictionary:
	SoloHarness.instant(_main, false)   # the card is asked as on the table
	var out := {}
	var go := func() -> void:
		await _main.core_activation_start(att)
		out["done"] = true
	go.call()
	await _until(func() -> bool: return out.has("done") or _card() != null)
	out["card"] = _card()
	return out


## Answer the open card and let the activation start finish.
func _answer(out: Dictionary, roll: bool) -> void:
	(out["card"] as PromptCard).resolve(roll)
	await _until(func() -> bool: return out.has("done"))
	SoloHarness.instant(_main)


func _stored(att: GameUnit) -> Array:
	return (CoreActivation._sessions.get(att.unit_id, {}) as Dictionary).get("transcript", []).filter(func(e: Dictionary) -> bool:
		return str(e.get("id", "")) == "reckless_piercing:%s" % att.unit_id).map(func(e: Dictionary) -> String: return str(e["option"]))


func test_activate_asks_and_the_answer_waits_through_a_cast_and_a_move() -> void:
	for roll: bool in [false, true]:
		_main.opr_army_manager.current_round = 1
		var units := _pair(1)
		var att: GameUnit = units[0]
		var from: int = _main.battle_log.entries().size()
		var out: Dictionary = await _activate(att)
		assert_object(out["card"]).override_failure_message("Activate shows no card").is_not_null()
		if out["card"] == null:
			return
		assert_str((out["card"] as PromptCard).ok_button.text).is_equal("Roll")
		assert_bool(_die_stamped(att)).override_failure_message("no die before the answer").is_false()
		await _answer(out, roll)
		assert_array(_stored(att)).is_equal(["roll" if roll else "skip"])
		SoloHarness.auto_saves(_main)
		await SoloHarness.cast(_main, att, MASSACRE, [units[1]])
		assert_bool(att.casts_current < 1).override_failure_message("the spell was not cast").is_true()
		assert_object(_card()).override_failure_message("asked again at the spell").is_null()
		var at: Vector3 = att.models[0].node.global_position
		await SoloHarness.auto_verb(_main, att, AiDecision.Action.ADVANCE, units[1])
		await RoundHarness.ai_reply_played(_main)
		assert_object(_card()).override_failure_message("asked again at the move and the shot").is_null()
		assert_int(_lines(from, "Gunners activated (you)")).override_failure_message("the activation did not end").is_equal(1)
		assert_vector(att.models[0].node.global_position).override_failure_message("the unit did not move").is_not_equal(at)
		assert_bool(_die_stamped(att)).override_failure_message("%s: the die follows the answer" % roll).is_equal(roll)
		assert_int(_lines(from, SKIPPED)).is_equal(0 if roll else 1)
		assert_int(_main.battle_log.entries().slice(from).filter(func(e: Dictionary) -> bool: return str(e["text"]).begins_with(ROLLED)).size()) \
			.override_failure_message("%s: a rolled die is named in the log" % roll).is_equal(1 if roll else 0)
		SoloHarness.auto_saves(_main, false)
		_free(units)
		await get_tree().process_frame


func test_a_second_activation_in_the_round_is_not_asked_again() -> void:
	var units := _pair(1)
	var att: GameUnit = units[0]
	var out: Dictionary = await _activate(att)
	assert_object(out["card"]).is_not_null()
	if out["card"] == null:
		return
	await _answer(out, false)
	SoloHarness.auto_saves(_main)
	await SoloHarness.auto_verb(_main, att, AiDecision.Action.ADVANCE, units[1])
	await RoundHarness.ai_reply_played(_main)
	att.is_activated = false   # Second Wind: the same unit activates again in this round
	var again: Dictionary = await _activate(att)
	assert_object(again["card"]).override_failure_message("asked twice in one round").is_null()
	assert_bool(CoreActivation.session_open(att.unit_id)).is_true()
	_free(units)


func test_a_load_with_the_card_open_closes_it_and_keeps_nothing() -> void:
	var units := _pair(1)
	var att: GameUnit = units[0]
	var out: Dictionary = await _activate(att)
	assert_object(out["card"]).is_not_null()
	if out["card"] == null:
		return
	var from: int = _main.battle_log.entries().size()
	SoloHarness.finish_load(_main)
	await _until(func() -> bool: return out.has("done"))
	assert_int(_lines(from, "Gunners begins its activation.")).override_failure_message("the old start goes on").is_equal(0)
	assert_bool(out.has("done")).override_failure_message("the activation start hangs").is_true()
	assert_object(_card()).override_failure_message("the card stays on the loaded table").is_null()
	assert_array(_stored(att)).is_empty()
	assert_bool(_die_stamped(att)).is_false()
	_free(units)


## The card is this table's own question: a lost connection leaves it open and the answer still counts.
func test_a_disconnect_with_the_card_open_leaves_the_question_answerable() -> void:
	var units := _pair(1)
	var att: GameUnit = units[0]
	var out: Dictionary = await _activate(att)
	assert_object(out["card"]).is_not_null()
	if out["card"] == null:
		return
	RoundHarness.network_disconnected(_main)
	await get_tree().process_frame
	assert_object(_card()).is_not_null()
	await _answer(out, false)
	assert_array(_stored(att)).is_equal(["skip"])
	_free(units)


func test_next_round_with_the_card_open_closes_it_and_the_new_round_asks_again() -> void:
	var units := _pair(1)
	var att: GameUnit = units[0]
	var out: Dictionary = await _activate(att)
	assert_object(out["card"]).is_not_null()
	if out["card"] == null:
		return
	await ArrivalFacade.next_round(_main)
	await _until(func() -> bool: return out.has("done"))
	SoloHarness.instant(_main)
	assert_int(_main.opr_army_manager.current_round).is_equal(2)
	assert_object(_card()).override_failure_message("the old round's card stays").is_null()
	CoreActivation.reset_all(_main)
	att.is_activated = false
	var again: Dictionary = await _activate(att)
	assert_object(again["card"]).override_failure_message("round 2 does not ask").is_not_null()
	if again["card"] != null:
		await _answer(again, false)
	_free(units)


func test_the_computer_keeps_rolling_and_a_unit_without_the_rule_is_not_asked() -> void:
	var plain := _pair(1, ["Caster"])
	var none: Dictionary = await _activate(plain[0])
	assert_object(none["card"]).is_null()
	_free(plain)
	assert_int(DangerousHarness.core_live_handles(_main)).override_failure_message("the question leaks a core state").is_equal(0)
	await get_tree().process_frame
	SoloHarness.instant(_main)
	var units := _pair(2)
	var att: GameUnit = units[0]
	SoloHarness.auto_saves(_main)
	var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att,
		[{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": (units[1] as GameUnit).unit_id}], false)
	assert_str(str(r["step"])).is_equal("done")
	assert_bool(_die_stamped(att)).is_true()
	SoloHarness.auto_saves(_main, false)
	_free(units)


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
