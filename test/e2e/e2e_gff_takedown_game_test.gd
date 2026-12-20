extends GdUnitTestSuite
## Firefight: Takedown played through the real table with REAL imported army lists, both seats.
## The carrier list, its opponent and its carrier-free control come from the private probe manifest
## (NML_PROBE_MANIFEST; army books from NML_ARMY_BOOKS_DIR). Without that input this integration suite skips, so
## routine CI never reads private data; the dedicated run sets both and requires zero skips.
## Real: the main scene, the game's own list import (OPRApiClient) and spawn, NmlCore, CoreActivation.pending_choices
## and drive, the pick prompt, the seeded tray dice, the battle log. Constructed: only the two units' positions.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const TG := preload("res://test/support/takedown_game_table.gd")
const SEED := 7          # every dice stream starts here in before_test, whatever earlier suites left behind
const RANGE_IN := 12.0   # carrier to target, inside the 36" rifle and clear of the 1" melee gap
## The shooter of both positive tests: the probe list's Takedown carrier (the red leg used the carrier-free control).
const SHOOTER_LIST := "carrier_list"
const SHOOTER_NAME := "carrier"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _lines: Array = []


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


## Imports both sides, stands the shooter and a 3+-model target RANGE_IN apart, seats the AI, reseeds the dice.
## [shooter, target, all units].
func _table(shooter_list: String, carrier_name: String, opponent_list: String, ai_slot: int) -> Array:
	var mine := await TG.import_list(_main, shooter_list, 1)
	var theirs := await TG.import_list(_main, opponent_list, 2)
	assert_array(mine).override_failure_message("the list did not import: %s" % shooter_list).is_not_empty()
	assert_array(theirs).override_failure_message("the list did not import: %s" % opponent_list).is_not_empty()
	SoloHarness.start(_main, [ai_slot], 3 - ai_slot)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	var shooter := TG.pick_unit(mine, carrier_name, RANGE_IN)
	var target := TG.multi_model(theirs, 3)
	assert_object(shooter).override_failure_message("no shooter '%s' in %s" % [carrier_name, shooter_list]).is_not_null()
	assert_object(target).override_failure_message("no unit of 3+ models in %s" % opponent_list).is_not_null()
	TG.stand(shooter, target, RANGE_IN)
	TG.reseed(_main, SEED)
	return [shooter, target, mine + theirs]


func _shoot(shooter: GameUnit, target: GameUnit, ai: bool, pick: int) -> Dictionary:
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": target.unit_id}]
	return await TG.drive(get_tree(), _main, shooter, target, intent, ai, pick, _lines,
		"takedown_model:%s:%s" % [shooter.unit_id, target.unit_id])


## The human seat: the prompt opens, the click on a non-default model lands, only that model is wounded, the named
## line is written, no choice is left over; the same start replays to the same picks, rolls, log and wounds.
@warning_ignore('unused_parameter')
func test_takedown_game(timeout := 300000, do_skip := not TG.has_input(),
		skip_reason := TG.NO_INPUT) -> void:
	var e := TG.entry("gff")
	var runs: Array = []
	for attempt in 2:
		var t := await _table(e[SHOOTER_LIST], e[SHOOTER_NAME], e["opponent_list"], 2)
		var target: GameUnit = t[1]
		var before := TG.wounds(target)
		var r := await _shoot(t[0], target, false, target.models.size() - 1)
		r["before"] = before
		runs.append(r)
		RosterSweep.free_units(_main, t[2])
	var r: Dictionary = runs[0]
	assert_bool(r["finished"]).override_failure_message("the activation never finished: %s" % [r["lines"]]).is_true()
	assert_bool(r["prompted"]).override_failure_message("the pick prompt never opened: %s" % [r["lines"]]).is_true()
	var last: int = (r["wounds"] as Array).size() - 1
	# Seed 7, recorded: the Takedown attack hits on a 6, the defender rolls a 2 (no block) and the clicked last model
	# dies; the rifle's own hit (a 5) is blocked on a 6, so every bystander keeps all its wounds.
	assert_array(r["wounds"]).override_failure_message("the clicked last model is not the only one wounded: %s -> %s %s" % [
		r["before"], r["wounds"], r["lines"]]).is_equal((r["before"] as Array).slice(0, last) + [0])
	assert_array(r["lines"]).override_failure_message("the recorded dice changed: %s" % [r["lines"]]) \
		.contains(["You: 6 → 1 hit (3+)", "You: 5 → 1 hit (3+)"])
	assert_str("\n".join(r["lines"])).contains("defends: 2 → 0 blocks (6+)").contains("defends: 6 → 1 block (6+)")
	assert_array(TG.takedown_lines(r["lines"]).filter(func(l: String) -> bool: return l.ends_with("is killed"))) \
		.override_failure_message("no named Takedown kill line: %s" % [r["lines"]]).is_not_empty()
	assert_bool(r["open_after"] or r["stale"]).override_failure_message("a Takedown choice is left over").is_false()
	assert_array(runs[1]["lines"]).override_failure_message("the replay's log differs").is_equal(r["lines"])
	assert_array(runs[1]["wounds"]).override_failure_message("the replay's wounds differ").is_equal(r["wounds"])


## The AI seat holds the carrier: it resolves its own pick, no prompt opens for anyone, one model is wounded, the
## named line is written.
@warning_ignore('unused_parameter')
func test_takedown_game_ai_carrier(timeout := 300000, do_skip := not TG.has_input(),
		skip_reason := TG.NO_INPUT) -> void:
	var e := TG.entry("gff")
	var t := await _table(e[SHOOTER_LIST], e[SHOOTER_NAME], e["opponent_list"], 1)
	var target: GameUnit = t[1]
	var before := TG.wounds(target)
	var r := await _shoot(t[0], target, true, 0)
	assert_bool(r["finished"]).override_failure_message("the AI activation never finished: %s" % [r["lines"]]).is_true()
	assert_bool(r["prompted"]).override_failure_message("a pick prompt blocked the AI's shot").is_false()
	var hit := 0
	for i in before.size():
		if int(r["wounds"][i]) < int(before[i]):
			hit += 1
	assert_int(hit).override_failure_message("not exactly one model took the Takedown wound: %s -> %s %s" % [
		before, r["wounds"], r["lines"]]).is_equal(1)
	assert_array(TG.takedown_lines(r["lines"])).override_failure_message("no named Takedown line: %s" % [r["lines"]]).is_not_empty()
	RosterSweep.free_units(_main, t[2])


## Negative control: the identical shot from the carrier-free control list asks no pick and writes no Takedown line.
@warning_ignore('unused_parameter')
func test_the_carrier_free_control_asks_no_pick(timeout := 300000,
		do_skip := not TG.has_input(), skip_reason := TG.NO_INPUT) -> void:
	var e := TG.entry("gff")
	var t := await _table(e["control_list"], "", e["opponent_list"], 2)
	var r := await _shoot(t[0], t[1], false, 0)
	assert_bool(r["finished"]).override_failure_message("the control shot never finished: %s" % [r["lines"]]).is_true()
	assert_bool(r["prompted"]).override_failure_message("the control shot opened a pick prompt").is_false()
	assert_array(TG.takedown_lines(r["lines"])).override_failure_message("the control wrote a Takedown line: %s" % [
		r["lines"]]).is_empty()
	RosterSweep.free_units(_main, t[2])
