extends GdUnitTestSuite
## K7 (Firefight): Takedown played through the real table with REAL imported army lists, both seats.
## The carrier list, its opponent and its carrier-free control come from the private probe manifest
## (NML_PROBE_MANIFEST; army books from NML_ARMY_BOOKS_DIR). Without that input this integration suite skips, so
## routine CI never reads private data; the dedicated run sets both and requires zero skips.
## Real: the main scene, the game's own list import (OPRApiClient) and spawn, NmlCore, CoreActivation.pending_choices
## and drive, the pick prompt, the seeded tray dice, the battle log. Constructed: only the two units' positions.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const SEED := 7          # every dice stream starts here in before_test, whatever earlier suites left behind
const RANGE_IN := 12.0   # carrier to target, inside the 36" rifle and clear of the 1" melee gap
## RED first: both positive tests shoot with the carrier-free control's shooter (the card's red leg).
const SHOOTER_LIST := "control_list"
const SHOOTER_NAME := "control_shooter"
const NO_INPUT := "integration input NML_PROBE_MANIFEST not set (dedicated private run only)"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _lines: Array = []
var _probe := {}


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_reseed()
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


func _reseed() -> void:
	_main.seed_tray_rng(SEED)   # the tray RNG feeds the core's bound dice stream
	seed(SEED)                  # the global RNG


## The manifest's Firefight carrier entry with absolute paths: {carrier_list, carrier, opponent_list, control_list}.
func _entry() -> Dictionary:
	var path := OS.get_environment("NML_PROBE_MANIFEST")
	var lists: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))["lists"]
	for key: String in lists:
		var e: Dictionary = lists[key]
		if str(e.get("system", "")) == "gff" and e.get("carrier") != null:
			var dir := path.get_base_dir()
			return {"carrier_list": dir.path_join(key), "carrier": str(e["carrier"]), "rule": str(e["rule"]),
				"opponent_list": dir.path_join(str(e["opponent"])), "control_list": dir.path_join(str(e["control"])), "control_shooter": ""}
	return {}


func _import(list_path: String, pid: int) -> Array:
	var am: OPRArmyManager = _main.opr_army_manager
	var army = await am.api_client._parse_tts_api_response(FileAccess.get_file_as_string(list_path))
	assert_object(army).override_failure_message("the list did not import: %s" % list_path).is_not_null()
	army.player_id = pid
	am.armies[pid] = army
	await am.spawn_army(army)
	am.settle_spawn_drop()
	return am.get_game_units_for_player(pid)


## The carrier side's shooter: the named carrier, or (control) its list's first unit with a 12"+ gun.
func _shooter(units: Array, carrier_name: String) -> GameUnit:
	for u: GameUnit in units:
		if carrier_name.is_empty():
			var guns: Array = (u.source_data as OPRApiClient.OPRUnit).weapons if u.source_data is OPRApiClient.OPRUnit else []
			if u.models.size() == 1 and guns.any(func(w: OPRApiClient.OPRWeapon) -> bool: return w.range_value >= RANGE_IN):
				return u
		elif u.get_name() == carrier_name:
			return u
	return null


## The opponent's first unit of three or more models: a pick among several models.
func _target(units: Array) -> GameUnit:
	for u: GameUnit in units:
		if u.models.size() >= 3:
			return u
	return null


## Imports both sides, stands the shooter and the target RANGE_IN apart, seats the AI. [shooter, target, all units].
func _table(shooter_list: String, carrier_name: String, opponent_list: String, ai_slot: int) -> Array:
	var mine := await _import(shooter_list, 1)
	var theirs := await _import(opponent_list, 2)
	SoloHarness.start(_main, [ai_slot], 3 - ai_slot)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	var shooter := _shooter(mine, carrier_name)
	var target := _target(theirs)
	assert_object(shooter).override_failure_message("no shooter '%s' in %s" % [carrier_name, shooter_list]).is_not_null()
	assert_object(target).override_failure_message("no unit of 3+ models in %s" % opponent_list).is_not_null()
	E2EBoot.place_unit_at(shooter, Vector3(-0.1, 0.0, -0.15))
	E2EBoot.place_unit_at(target, Vector3(-0.13, 0.0, -0.15 + RANGE_IN * 0.0254))
	_reseed()
	return [shooter, target, mine + theirs]


func _wounds(u: GameUnit) -> Array:
	return u.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)


## Drives the shot; a human seat clicks model `pick` once the prompt opens. {prompted, finished, lines, wounds}.
func _shoot(shooter: GameUnit, target: GameUnit, ai: bool, pick: int) -> Dictionary:
	var first := _lines.size()
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": target.unit_id}]
	SoloHarness.instant(_main, ai)   # a human pick waits for the click; the dice ride the seeded batch after it
	var h := CoreActivation.capture(_main)
	var done := [null]
	var on_throw := func(_kind: String, _index: int) -> void:
		SoloHarness.instant(_main, true)
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, shooter, intent, ai, on_throw)
	go.call()
	var prompted := false
	var until := Time.get_ticks_msec() + 20000   # bounded: the prompt waits on real-time pacing, not on frames
	while Time.get_ticks_msec() < until and done[0] == null:
		if SoloHarness.model_pick_open(_main):
			prompted = true
			if not ai:
				SoloHarness.click_model_pick(_main, target, pick)
		await get_tree().process_frame
	return {"prompted": prompted, "finished": done[0] != null, "lines": _lines.slice(first), "wounds": _wounds(target),
		"open_after": SoloHarness.model_pick_open(_main),
		"stale": CoreActivation.pending_choices(_main, shooter, intent).has("takedown_model:%s:%s" % [shooter.unit_id, target.unit_id])}


func _takedown_lines(lines: Array) -> Array:
	return lines.filter(func(l: String) -> bool: return l.begins_with("Takedown ("))


## The human seat: the prompt opens, the click on a non-default model lands, only that model is wounded, the named
## line is written, no choice is left over; the same start replays to the same picks, rolls, log and wounds.
@warning_ignore('unused_parameter')
func test_takedown_game(timeout := 300000, do_skip := OS.get_environment("NML_PROBE_MANIFEST").is_empty(),
		skip_reason := NO_INPUT) -> void:
	var e := _entry()
	var runs: Array = []
	for attempt in 2:
		var t := await _table(e[SHOOTER_LIST], e[SHOOTER_NAME], e["opponent_list"], 2)
		var target: GameUnit = t[1]
		var before := _wounds(target)
		var r := await _shoot(t[0], target, false, target.models.size() - 1)
		r["before"] = before
		runs.append(r)
		RosterSweep.free_units(_main, t[2])
	var r: Dictionary = runs[0]
	assert_bool(r["finished"]).override_failure_message("the activation never finished: %s" % [r["lines"]]).is_true()
	assert_bool(r["prompted"]).override_failure_message("the pick prompt never opened: %s" % [r["lines"]]).is_true()
	var last: int = (r["wounds"] as Array).size() - 1
	assert_int(r["wounds"][last]).override_failure_message("the clicked last model did not take the wound: %s -> %s %s" % [
		r["before"], r["wounds"], r["lines"]]).is_less(r["before"][last])
	assert_array((r["wounds"] as Array).slice(0, last)).override_failure_message("a bystander was wounded: %s -> %s" % [
		r["before"], r["wounds"]]).is_equal((r["before"] as Array).slice(0, last))
	assert_array(_takedown_lines(r["lines"])).override_failure_message("no named Takedown line: %s" % [r["lines"]]).is_not_empty()
	assert_bool(r["open_after"] or r["stale"]).override_failure_message("a Takedown choice is left over").is_false()
	assert_array(runs[1]["lines"]).override_failure_message("the replay's log differs").is_equal(r["lines"])
	assert_array(runs[1]["wounds"]).override_failure_message("the replay's wounds differ").is_equal(r["wounds"])


## The AI seat holds the carrier: it resolves its own pick, no prompt opens for anyone, one model is wounded, the
## named line is written.
@warning_ignore('unused_parameter')
func test_takedown_game_ai_carrier(timeout := 300000, do_skip := OS.get_environment("NML_PROBE_MANIFEST").is_empty(),
		skip_reason := NO_INPUT) -> void:
	var e := _entry()
	var t := await _table(e[SHOOTER_LIST], e[SHOOTER_NAME], e["opponent_list"], 1)
	var target: GameUnit = t[1]
	var before := _wounds(target)
	var r := await _shoot(t[0], target, true, 0)
	assert_bool(r["finished"]).override_failure_message("the AI activation never finished: %s" % [r["lines"]]).is_true()
	assert_bool(r["prompted"]).override_failure_message("a pick prompt blocked the AI's shot").is_false()
	var hit := 0
	for i in before.size():
		if int(r["wounds"][i]) < int(before[i]):
			hit += 1
	assert_int(hit).override_failure_message("not exactly one model took the Takedown wound: %s -> %s %s" % [
		before, r["wounds"], r["lines"]]).is_equal(1)
	assert_array(_takedown_lines(r["lines"])).override_failure_message("no named Takedown line: %s" % [r["lines"]]).is_not_empty()
	RosterSweep.free_units(_main, t[2])


## Negative control: the identical shot from the carrier-free control list asks no pick and writes no Takedown line.
@warning_ignore('unused_parameter')
func test_the_carrier_free_control_asks_no_pick(timeout := 300000,
		do_skip := OS.get_environment("NML_PROBE_MANIFEST").is_empty(), skip_reason := NO_INPUT) -> void:
	var e := _entry()
	var t := await _table(e["control_list"], "", e["opponent_list"], 2)
	var r := await _shoot(t[0], t[1], false, 0)
	assert_bool(r["finished"]).override_failure_message("the control shot never finished: %s" % [r["lines"]]).is_true()
	assert_bool(r["prompted"]).override_failure_message("the control shot opened a pick prompt").is_false()
	assert_array(_takedown_lines(r["lines"])).override_failure_message("the control wrote a Takedown line: %s" % [
		r["lines"]]).is_empty()
	RosterSweep.free_units(_main, t[2])
