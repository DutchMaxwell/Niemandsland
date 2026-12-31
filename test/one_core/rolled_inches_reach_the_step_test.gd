extends GdUnitTestSuite
## Bounding, Wolfborn, Wave-Step and Rapid Blink (army books 3.6.1: "When this unit is activated, you may move all models with
## this rule in it by up to ..."): the table rolls the inches at the activation's start and the AI moves by them on top of its
## band. The core's one call for the activation has to know them, or its move check takes the legal move for an overrun and
## refuses the volley. RED without `bounding_in` in the transcript: "a model moved 9.0" - the Advance allowance is 6.0"".
## Real: the main scene, NmlCore, the AI's own activation. Constructed: plain units, both seats AI.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gff",
	"faction_folder": "wolf_brothers"}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const BAND_IN := 6.0

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _enforce_before: bool


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	_enforce_before = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true


func after_test() -> void:
	CoreActivation.reset_all(_main)
	GraphicsSettings.enforce_movement_limit = _enforce_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## "Att" Advances `d_in` straight ahead and shoots "Def"; `rolled_in` = the inches its report carries (0 = none).
## Returns `run_ai`'s answer and the refusals it added.
func _advance(d_in: float, rolled_in: float) -> Array:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "x_in": 0.0, "rules": ["Wolfborn"]}), RIFLE)
	var def := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "x_in": 25.0, "rules": []}), RIFLE)
	var m: ModelInstance = att.models[0]
	var from := m.node.global_position
	var h := CoreActivation.capture(_main)
	att.unit_properties["moved_round"] = 1   # the AI body stamps its move before the core's call
	m.node.global_position = from + Vector3(d_in * INCH, 0.0, 0.0)
	_main.solo_controller.last_move_paths = [{"model": m, "path": [from, m.node.global_position], "radius_m": 0.0125}]
	var report := {"action": AiDecision.Action.ADVANCE, "moved": true}
	if rolled_in > 0.0:
		report["bounding_in"] = rolled_in
	var refused := CoreActivation.ai_refusals
	var ok: bool = await CoreActivation.run_ai(_main, att, report, def, h)
	_main.solo_controller._core_node_ready().release(h)
	for u in [att, def]:
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		(u as GameUnit).models[0].node.free()
	return [ok, CoreActivation.ai_refusals - refused]


func test_a_move_by_the_band_and_the_rolled_inches_keeps_its_volley() -> void:
	assert_array(await _advance(BAND_IN + 3.0, 3.0)).override_failure_message("9 in with 3 in rolled").is_equal([true, 0])


func test_a_move_past_the_band_and_the_rolled_inches_is_refused() -> void:
	assert_array(await _advance(BAND_IN + 3.0, 0.0)).override_failure_message("9 in, nothing rolled").is_equal([false, 1])
	assert_array(await _advance(BAND_IN + 3.5, 3.0)).override_failure_message("9.5 in with 3 in rolled").is_equal([false, 1])


## The AI's own activation rolls the inches, and exactly these stand in what the table hands the core. RED: the report does not
## carry them. A unit without such a rule sends nothing, so its transcript stays as it was.
func test_the_ai_activation_hands_its_roll_to_the_core() -> void:
	ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "x_in": 18.0, "rules": []}), RIFLE)
	for rules in [["Wolfborn"], []]:
		var att := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "x_in": -14.0, "rules": rules}), RIFLE)
		_main.solo_controller._rng.seed = 3
		var report: Dictionary = _main.solo_controller._act(att)
		var paid: Dictionary = CoreActivation.ai_transcript(_main, att, report, null)[1]
		assert_str(str(paid["t"])).is_equal("paid")
		if rules.is_empty():
			assert_bool(paid.has("bounding_in")).override_failure_message("nothing rolled, nothing said: %s" % [paid]).is_false()
			continue
		var line := ""
		for note in report["rule_notes"]:
			if str((note as Dictionary)["text"]).begins_with("Wolfborn: rolled"):
				line = str((note as Dictionary)["text"])
		assert_float(float(paid.get("bounding_in", 0.0))).override_failure_message("%s, notes %s" % [paid, report["rule_notes"]]).is_between(1.0, 3.0)
		assert_str(line).contains("rolled %.0f\"" % float(paid.get("bounding_in", 0.0)))


## The computer rolls on every activation, so the one its Second Wind grants rolls again as well. A roll kept for the round
## would show one number for every seed.
func test_the_computers_second_wind_activation_rolls_again() -> void:
	ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "x_in": 18.0, "rules": []}), RIFLE)
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "x_in": -14.0,
		"game_system": "gff", "faction_folder": "human_inquisition", "rules": ["Bounding", "Inquisitorial Agent"]}, true), RIFLE)
	var sc: SoloController = _main.solo_controller
	sc._rng.seed = 3
	var first := float(sc._act(att)["bounding_in"])
	assert_float(first).is_greater(0.0)
	att.is_activated = true
	assert_str(sc.spend_second_wind(att)).is_equal("Inquisitorial Agent")
	var again := {}
	for seed_value in range(1, 13):
		sc._rng.seed = seed_value
		again[float(sc._act(att)["bounding_in"])] = true
	assert_int(again.size()).override_failure_message("first %s, then %s" % [first, again.keys()]).is_greater(1)


## A joined unit whose members roll for themselves (openspec joined-model-movement, task 2.1, the computer's way): with the
## rule on the Hero alone the computer hands the core his inches under his key, and says so. Before that version the squad's
## rules decide, and it has none.
func test_the_computer_rolls_the_joined_heros_own_inches() -> void:
	ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "x_in": 18.0, "rules": [], "game_system": "gf"}, true), RIFLE)
	var squad := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Squad", "x_in": -14.0, "rules": [],
		"game_system": "gf", "models": 3}, true), RIFLE)
	var hero := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Boss", "x_in": -15.5, "rules": ["Hero", "Wolfborn"],
		"game_system": "gf"}, true), RIFLE)
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	var epoch := AiActRecorder.rules_epoch
	for at: int in [249, 248]:
		AiActRecorder.rules_epoch = at
		_main.solo_controller._rng.seed = 3
		var report: Dictionary = _main.solo_controller._act(squad)
		var paid: Dictionary = CoreActivation.ai_transcript(_main, squad, report, null)[1]
		var said := "\n".join((report.get("rule_notes", []) as Array).map(func(n: Variant) -> String: return str((n as Dictionary)["text"])))
		if at == 248:
			assert_bool(paid.has("bounding_in")).override_failure_message("%s\n%s" % [paid, said]).is_false()
			continue
		var own: Variant = paid.get("bounding_in", 0.0)
		assert_bool(own is Dictionary).override_failure_message("%s\n%s" % [paid, said]).is_true()
		if own is Dictionary:
			assert_array((own as Dictionary).keys()).contains_exactly([hero.unit_id])
			assert_float(float(own[hero.unit_id])).is_between(1.0, 3.0)
			assert_str(said).contains("Wolfborn: Boss +%.0f\"" % float(own[hero.unit_id]))
	AiActRecorder.rules_epoch = epoch


## The computer's charge is a second call with its own transcript (`run_ai_charge`), and there the core moves the charger itself.
## It rolled 1", so it charges 13"; the target stands 14.7" away, base to base. A core that rolls again (its own seed: 3") lands
## the charger in contact and it strikes. RED without `bounding_in` in that transcript: it went 13.7" (contact, one inch back).
@warning_ignore("unused_parameter")
func test_the_computers_charge_goes_by_the_inches_it_rolled(system: String, faction: String, rule: String, keyed: bool, test_parameters := [
		["gf", "wolf_brothers", "Wolfborn", false], ["aof", "deep_sea_elves", "Wave-Step", false], ["gf", "wolf_brothers", "Wolfborn", true]]) -> void:
	SoloHarness.auto_saves(_main)
	SoloHarness.fast(_main)
	var side := SIDE.merged({"game_system": system, "faction_folder": faction}, true)
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "x_in": 0.0, "rules": [rule]}, true), RIFLE)
	var def := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "x_in": 16.0, "rules": []}, true), RIFLE)
	att.unit_properties["moved_round"] = 1   # the AI body stamps its move before the core's call
	var from: float = (att.models[0] as ModelInstance).node.global_position.x
	var epoch := AiActRecorder.rules_epoch
	if keyed:   # from this version the inches can stand under the bearer's own key
		AiActRecorder.rules_epoch = 249
	await CoreActivation.run_ai_charge(_main, att, {"unit": att, "target": def, "action": AiDecision.Action.CHARGE, "moved": true,
		"bounding_in": {att.unit_id: 1.0} if keyed else 1.0})
	AiActRecorder.rules_epoch = epoch
	var went: float = ((att.models[0] as ModelInstance).node.global_position.x - from) / INCH
	assert_float(went).override_failure_message("%.2f\" on 12\" and 1\" rolled" % went).is_between(12.0, 13.05)
