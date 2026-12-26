extends GdUnitTestSuite
## AoF: Skirmish: Takedown Strike played through the real table with REAL imported army lists, both seats, in melee.
## The carrier list, its opponent and its carrier-free control come from the private probe manifest
## (NML_PROBE_MANIFEST; army books from NML_ARMY_BOOKS_DIR). Without that input this integration suite skips, so
## routine CI never reads private data; the dedicated run sets both and requires zero skips.
## Real: the main scene, the game's own list import (OPRApiClient) and spawn, NmlCore, CoreActivation.pending_choices
## and drive, the legal charge into melee, the pick prompt, the seeded tray dice, the battle log. Constructed: only the
## two units' positions.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const TG := preload("res://test/support/takedown_game_table.gd")
const SEED := 7          # every dice stream starts here in before_test, whatever earlier suites left behind
## The human game's seed: of seeds 1-24 the ones where only the clicked middle model falls and the target stays on the
## table (2, 5, 11, 19); at 7 the target routs and every model is gone, so a pick could not be told apart.
const HUMAN_SEED := 2
const HUMAN_PICK := 1    # the middle model: neither the first nor the core's own default (the most valuable, the last)
const CHARGE_GAP_IN := 4.0   # carrier to target: inside the charge move, clear of the 1" melee gap
## The charger of both positive tests: the probe list's Takedown carrier (the red leg used the carrier-free control).
const CHARGER_LIST := "carrier_list"
const CHARGER_NAME := "carrier"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _lines: Array = []
var _answering := false


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	TG.reseed(_main, SEED)
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	SoloHarness.instant(_main)
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


## Imports both sides, stands the charger and a 3+-model target CHARGE_GAP_IN apart, seats the AI, reseeds the dice.
## [charger, target, all units].
func _table(charger_list: String, carrier_name: String, opponent_list: String, ai_slot: int, dice_seed := SEED) -> Array:
	var mine := await TG.import_list(_main, charger_list, 1)
	var theirs := await TG.import_list(_main, opponent_list, 2)
	assert_array(mine).override_failure_message("the list did not import: %s" % charger_list).is_not_empty()
	assert_array(theirs).override_failure_message("the list did not import: %s" % opponent_list).is_not_empty()
	SoloHarness.start(_main, [ai_slot], 3 - ai_slot)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	var charger := TG.pick_unit(mine, carrier_name, 0.0)
	var target := TG.multi_model(theirs, 3)
	assert_object(charger).override_failure_message("no charger '%s' in %s" % [carrier_name, charger_list]).is_not_null()
	assert_object(target).override_failure_message("no unit of 3+ models in %s" % opponent_list).is_not_null()
	TG.stand(charger, target, CHARGE_GAP_IN)
	TG.reseed(_main, dice_seed)
	return [charger, target, mine + theirs]


## One legal charge, the way the table's own charge sends it (`no_defender_step` for a human-held defender). The two
## seats are one human and one AI, so the defender is human exactly when the charger is the AI (`ai`). A human-held
## defender answers its own strike-back card with "Strike back", as a player clicks it.
func _charge(charger: GameUnit, target: GameUnit, ai: bool, pick: int) -> Dictionary:
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": target.unit_id,
		"no_defender_step": ai}]
	_answering = true
	_strike_back_when_asked()
	var r := await TG.drive(get_tree(), _main, charger, target, intent, ai, pick, _lines,
		"takedown_model:%s:%s:melee" % [charger.unit_id, target.unit_id])
	_answering = false
	return r


func _strike_back_when_asked() -> void:
	while _answering and is_instance_valid(_main):
		for c: Node in _main.get_children():
			if c is PromptCard and (c as PromptCard).title == "Strike back?":
				(c as PromptCard).resolve(true)
		await get_tree().process_frame


## The human seat: the charge lands, the prompt opens, the click on a non-default model lands, the named line is
## written, no choice is left over; the same start replays to the same picks, rolls, log and wounds.
@warning_ignore('unused_parameter')
func test_takedown_game(timeout := 300000, do_skip := not TG.has_input(),
		skip_reason := TG.NO_INPUT) -> void:
	var e := TG.entry("aofs")
	var runs: Array = []
	for attempt in 2:
		var t := await _table(e[CHARGER_LIST], e[CHARGER_NAME], e["opponent_list"], 2, HUMAN_SEED)
		var target: GameUnit = t[1]
		var before := TG.wounds(target)
		var r := await _charge(t[0], target, false, HUMAN_PICK)
		r["before"] = before
		runs.append(r)
		RosterSweep.free_units(_main, t[2])
	var r: Dictionary = runs[0]
	assert_bool(r["finished"]).override_failure_message("the activation never finished: %s" % [r["lines"]]).is_true()
	assert_bool(r["prompted"]).override_failure_message("the pick prompt never opened: %s" % [r["lines"]]).is_true()
	# Seed 2, recorded: the Dual Throwing Weapons hit twice (5 4 3 1 at 4+) and both are blocked on 5 5; the Takedown
	# Strike hits twice at 2+ (5 2). Neither 1 blocks at 6+, and both attacks stay on the clicked model.
	assert_array(r["lines"]).override_failure_message("the recorded dice changed: %s" % [r["lines"]]) \
		.contains(["You: 5 4 3 1 → 2 hits (4+)", "You: 5 2 → 2 hits (2+)", "AI (Marksmen) defends: 5 5 → 2 blocks (5+)",
			"AI (Marksmen) defends: 1 1 → 0 blocks (6+)"])
	var want: Array = (r["before"] as Array).duplicate()
	want[HUMAN_PICK] = 0
	assert_array(r["wounds"]).override_failure_message("the clicked middle model is not the only one that fell: %s -> %s %s" % [
		r["before"], r["wounds"], r["lines"]]).is_equal(want)
	assert_array(TG.takedown_lines(r["lines"])).override_failure_message("the pick prompt line is missing: %s" % [r["lines"]]) \
		.is_not_empty()
	assert_array(_rule_lines(r["lines"], e["rule"])).override_failure_message("no named %s line: %s" % [e["rule"], r["lines"]]) \
		.is_not_empty()
	assert_array(_pick_lines(r["lines"], e["rule"])).override_failure_message("no line names the model the %s took: %s" % [
		e["rule"], r["lines"]]).is_not_empty()
	assert_bool(r["open_after"] or r["stale"]).override_failure_message("a Takedown choice is left over").is_false()
	assert_array(runs[1]["lines"]).override_failure_message("the replay's log differs").is_equal(r["lines"])
	assert_array(runs[1]["wounds"]).override_failure_message("the replay's wounds differ").is_equal(r["wounds"])


## The AI seat holds the carrier: it resolves its own pick in melee, no prompt opens for anyone, the named line is
## written.
@warning_ignore('unused_parameter')
func test_takedown_game_ai_carrier(timeout := 300000, do_skip := not TG.has_input(),
		skip_reason := TG.NO_INPUT) -> void:
	var e := TG.entry("aofs")
	var t := await _table(e[CHARGER_LIST], e[CHARGER_NAME], e["opponent_list"], 1)
	var r := await _charge(t[0], t[1], true, 0)
	assert_bool(r["finished"]).override_failure_message("the AI activation never finished: %s" % [r["lines"]]).is_true()
	assert_bool(r["prompted"]).override_failure_message("a pick prompt blocked the AI's charge").is_false()
	assert_array(_pick_lines(r["lines"], e["rule"])).override_failure_message("no line names the model the %s took: %s" % [
		e["rule"], r["lines"]]).is_not_empty()
	assert_array(_rule_lines(r["lines"], e["rule"])).override_failure_message("no named %s line: %s" % [e["rule"], r["lines"]]) \
		.is_not_empty()
	RosterSweep.free_units(_main, t[2])


## The lines that name the carrier's rule ("Takedown Strike: ..." and "Takedown Strike (Limited) is used up ...").
func _rule_lines(lines: Array, rule: String) -> Array:
	return lines.filter(func(l: String) -> bool: return l.begins_with(rule + ":") or l.begins_with(rule + " ("))


## Rules must log: the line that names the model a melee Takedown took, in the volley's shape
## ("Takedown (<weapon>): the <label> of <unit> is killed").
func _pick_lines(lines: Array, weapon: String) -> Array:
	return lines.filter(func(l: String) -> bool:
		return l.begins_with("Takedown (%s): the " % weapon) and (l.ends_with(" is killed") or l.ends_with(" is wounded")))


## Negative control: the identical charge from the carrier-free control list asks no pick and writes no Takedown line.
@warning_ignore('unused_parameter')
func test_the_carrier_free_control_asks_no_pick(timeout := 300000,
		do_skip := not TG.has_input(), skip_reason := TG.NO_INPUT) -> void:
	var e := TG.entry("aofs")
	var t := await _table(e["control_list"], "", e["opponent_list"], 2)
	var r := await _charge(t[0], t[1], false, 0)
	assert_bool(r["finished"]).override_failure_message("the control charge never finished: %s" % [r["lines"]]).is_true()
	assert_bool(r["prompted"]).override_failure_message("the control charge opened a pick prompt").is_false()
	assert_array(TG.takedown_lines(r["lines"]) + _rule_lines(r["lines"], e["rule"])) \
		.override_failure_message("the control wrote a Takedown line: %s" % [r["lines"]]).is_empty()
	RosterSweep.free_units(_main, t[2])
