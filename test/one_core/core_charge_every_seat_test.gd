extends GdUnitTestSuite
## One core M1 (openspec one-core-melee 1.3): every AI charge at every AI seat is the rules core's, with no switch, no slice, no size
## cap. RED on main (0dfa02d2e): the charge door is OFF unless NML_ONE_CORE_CHARGE is set and refuses every unit rule (an allow slice
## with no groups), a 10-model unit, a Dangerous test, a cast and an old epoch, so the table's `_run_ai_melee` fought those charges.
## Real: the main scene, NmlCore, the AI activation body (`_solo_activate_one_ai`) and the door's `run_ai_charge`. Constructed: OPR units
## (ParityTable) on a clear board. No env var is set by this suite.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.3, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 2, "count": 5, "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before := 0


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main)
	CoreActivation._env = 1
	CoreActivation.ai_charges = 0


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	CoreActivation._charge_landing = false
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## `Att` (seat 2, the AI) with a Blade only, `Def` (seat 1) `gap_in` away.
func _pair(att_side: Dictionary = {}, foe_side: Dictionary = {}, gap_in := 7.0, weapon_rules: Array = []) -> Array:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "models": 5, "x_in": 0.0}, true).merged(att_side, true),
		BLADE.merged({"count": int(att_side.get("models", 5)), "rules": weapon_rules}, true))
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "models": 8, "x_in": gap_in, "z_step_in": 1.4}, true).merged(foe_side, true),
		BLADE.merged({"count": int(foe_side.get("models", 8)), "attacks": 1}, true))
	return [att, foe]


## One AI activation through the real body; every strike-back prompt that comes up is answered `strike` and counted.
func _activate_answering() -> int:
	var done: Array = []
	(func() -> void: done.append(await SoloHarness.activate_one_ai(_main))).call()
	var asked := 0
	for _i in 1200:
		if not done.is_empty():
			break
		for node: Node in _main.get_tree().root.find_children("*", "", true, false):
			if node is PromptCard and not node.is_queued_for_deletion() and (node as PromptCard)._outcome.is_empty():
				asked += 1
				(node as PromptCard).resolve(true)
		await get_tree().process_frame
	assert_bool(done.is_empty()).override_failure_message("the AI activation did not end").is_false()
	return asked


func _log_from(n: int) -> String:
	var text := ""
	for i in range(n, _main.battle_log.entries().size()):
		text += str((_main.battle_log.entries()[i] as Dictionary)["text"]) + "\n"
	return text


## R1 solo: an AI charge at a human defender, no env var, through the real AI body: the core resolves it (`ai_charges` 1) and the
## human owner is asked the strike-back once. RED on main: the door is off, the table fights it (`ai_charges` 0).
func test_a_solo_ai_charge_is_the_cores_without_a_switch() -> void:
	_main.solo_ai_slots = {2: true}
	var units := _pair({}, {"models": 3, "tough": 3})   # Tough(3): the defender outlives the charger's strikes and is asked
	_main.seed_tray_rng(1)
	var n: int = _main.battle_log.entries().size()
	var asked := await _activate_answering()
	var text := _log_from(n)
	assert_int(CoreActivation.ai_charges).override_failure_message("the core did not resolve the AI charge:\n" + text).is_equal(1)
	assert_int(asked).override_failure_message("the human defender is asked the strike-back once:\n" + text).is_equal(1)
	assert_int(text.count("Melee result: ")).override_failure_message(text).is_equal(1)
	RosterSweep.free_units(_main, units)


## R1 both-AI (the arena seat): the same charge with both seats AI resolves in the core, nobody is asked. RED on main: the table.
func test_a_both_ai_charge_is_the_cores_without_a_switch() -> void:
	var units := _pair({}, {"models": 3})
	(units[1] as GameUnit).is_activated = true   # only the charger has an activation left
	_main.seed_tray_rng(2)
	var asked := await _activate_answering()
	assert_int(CoreActivation.ai_charges).override_failure_message("the core did not resolve the both-AI charge").is_equal(1)
	assert_int(asked).is_equal(0)
	RosterSweep.free_units(_main, units)


## R2: one case per entry the melee deny slice (and the allow slice before it) refused - the eight deny names, the ten groups and the
## size cap: the door takes each (`charge_refusals` empty) and the core resolves the charge. RED on main: refused with its label.
func test_every_former_deny_entry_is_taken() -> void:
	var cases := [
		["Angelic Blessing", {"rules": ["Angelic Blessing"]}, {}, []], ["Unmovable", {}, {"rules": ["Unmovable"]}, []],
		["Power Shrooms", {"rules": ["Power Shrooms"]}, {}, []], ["Cleric", {"rules": ["Cleric"]}, {}, []],
		["Furious Buff", {"rules": ["Furious Buff"]}, {}, []], ["Precision Attacks Buff", {"rules": ["Precision Attacks Buff"]}, {}, []],
		["Hold the Line", {"rules": ["Hold the Line"]}, {}, []], ["Destroyer", {}, {}, ["Destroyer"]],
		["Unpredictable Fighter", {"rules": ["Unpredictable Fighter"]}, {}, []], ["Strafing", {}, {}, ["Strafing"]],
		["Evasive", {}, {"rules": ["Evasive"]}, []], ["Breath Attack", {"rules": ["Breath Attack"]}, {}, []],
		["Ravage", {"rules": ["Ravage(1)"]}, {}, []], ["Armor", {}, {"rules": ["Armor(3)"]}, []],
		["Hit & Run", {"rules": ["Hit & Run"]}, {}, []], ["Ambush flying", {"rules": ["Ambush", "Flying"]}, {}, []],
		["Reanimation", {"rules": ["Reanimation"]}, {}, []], ["10 models", {"models": 10}, {}, []], ["10 defenders", {}, {"models": 10}, []]]
	var bad: Array = []
	for c in cases:
		var units := _pair(c[1], c[2], 7.0, c[3])
		var att: GameUnit = units[0]
		att.unit_properties["moved_round"] = 1
		var report := {"unit": att, "target": units[1], "action": AiDecision.Action.CHARGE, "moved": true, "charge_from_in": 7.0}
		var why: Array = CoreActivation.charge_refusals(_main, att, report)
		var before := CoreActivation.ai_charges
		_main.seed_tray_rng(3)
		CoreActivation.reset_all(_main)
		var ok: bool = why.is_empty() and await CoreActivation.run_ai_charge(_main, att, report)
		if not ok or CoreActivation.ai_charges != before + 1:
			bad.append("%s: refused %s" % [c[0], why])
		RosterSweep.free_units(_main, units)
	assert_array(bad).override_failure_message("not the door's:\n" + "\n".join(bad)).is_empty()


## R5: a Hit & Run (Fighter) charger takes its step after the melee exactly once (the core's), not a second time by the body's tail.
## RED on main: the door refuses the bearer and the table's runner plus the body tail step it.
func test_a_hit_and_run_charger_steps_once() -> void:
	var units := _pair({"faction_folder": "high_elf_fleets", "rules": ["Hit & Run"]}, {"models": 3, "tough": 3, "quality": 6})   # Tough(3) + Q6: winning charge (ONNX and hand-leaf both charge) and defender survives so tray_hit_and_run fires
	(units[1] as GameUnit).is_activated = true
	_main.seed_tray_rng(4)
	var n: int = _main.battle_log.entries().size()
	await _activate_answering()
	var text := _log_from(n)
	assert_int(CoreActivation.ai_charges).override_failure_message(text).is_equal(1)
	assert_int(text.count("steps up to 3\" after its attack")).override_failure_message("one step:\n" + text).is_equal(1)
	RosterSweep.free_units(_main, units)


## R6: a charge at a target with no statline (a hand-written foreign save) is HELD at the door: one battle-log line, no die, nothing
## moves or dies (the body's charge branch has no table melee behind it). RED on main: no held line (the door sends the charge to
## the core unchecked; the body hands a refusal to the table's `_run_ai_melee`).
func test_a_charge_at_a_statline_less_target_is_held() -> void:
	var units := _pair({}, {"quality": 0, "defense": 0, "models": 3})
	var att: GameUnit = units[0]
	att.unit_properties["moved_round"] = 1
	var report := {"unit": att, "target": units[1], "action": AiDecision.Action.CHARGE, "moved": true, "charge_from_in": 7.0}
	var n: int = _main.battle_log.entries().size()
	var alive := [att.get_alive_count(), (units[1] as GameUnit).get_alive_count()]
	_main.seed_tray_rng(5)
	var charges_before := CoreActivation.ai_charges
	var took: bool = await CoreActivation.run_ai_charge(_main, att, report)
	var text := _log_from(n)
	assert_bool(took).override_failure_message(text).is_false()
	assert_int(text.count("Att holds its charge at Def: the rules core cannot resolve it (no_statline)")).override_failure_message(text).is_equal(1)
	assert_str(text).not_contains("strikes with Blade")
	assert_array([att.get_alive_count(), (units[1] as GameUnit).get_alive_count()]).is_equal(alive)
	assert_int(CoreActivation.ai_charges).is_equal(charges_before)
	assert_bool(Array(text.split("\n")).any(func(l: String) -> bool: return CoreShadow.is_roll_line("COMBAT|" + l))) \
		.override_failure_message("no die was thrown:\n" + text).is_false()
	RosterSweep.free_units(_main, units)
