extends GdUnitTestSuite
## Surprise Attack in the core call (OpenSpec one-core-beats, task 3.4). A Surprise Attack bearer's AI activation used to stay
## off the core (`_surprise_chain`): the table fired the burst after the planner had applied the move and the volley went to the
## core on a recapture. Now the core takes it: the AI body leaves the burst to the core's one call (`report["core_surprise"]`,
## transcript `paid {surprise: false}`), and the core fires it at the activation start from the board captured before the move
## (D-PAR1: "the first time this unit is activated" is the activation start, before the move).
## Real: the main scene, NmlCore, the AI body (`_solo_activate_one_ai`) or its seams (`_solo_ai_activation_start`,
## `_solo_ai_core_call`), the dice recorder. Constructed: gf alien_hives bearers with "Surprise Attack(2)" and plain foes.
## RED on main: `takes_ai_activation` refuses the chain, so `table_paid` is true, the volley goes through the recapture
## (`core_paid`) and the table rolls the burst.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const DICE := "user://core_surprise_dice"
const SEEDS := 8
const INCH := 0.0254
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	CoreSlice.path_override = CoreSlice.DENY_PATH
	CoreSlice.reset_cache()
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	RosterSweep.arm(_main, ProjectSettings.globalize_path(DICE))
	CoreActivation._env = 1
	CoreActivation.ai_runs = 0
	CoreActivation.ai_refusals = 0
	CoreActivation.dangerous_mismatches = 0


func after_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	RosterSweep.disarm(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The dice the activation threw, one string per roll ("count@target").
func _rolls() -> Array:
	AiDiceRecorder.close()
	return ParityTable._read_dice(ProjectSettings.globalize_path(DICE)).map(
		func(r: Dictionary) -> String: return "%d@%d" % [int(r["count"]), int(r["target"])])


## A unit of `models` in a column at `x_in`; `rules` on every model. Quality 3, so the volley's dice ("3@3") never read as the
## burst's ("2@2").
func _unit(player: int, unit_name: String, x_in: float, rules: Array, models := 3, tough := 1, defense := 4,
		faction := "alien_hives") -> GameUnit:
	return ParityTable._make_unit(_main, {"player": player, "name": unit_name, "models": models, "x_in": x_in, "z_step_in": 1.2,
		"quality": 3, "defense": defense, "tough": tough, "game_system": "gf", "faction_folder": faction, "rules": rules}, RIFLE)


func _shots(unit: GameUnit, reach: float) -> Array:
	var out: Array = []
	for pr in AiShooting.profiles_in_range([(unit.source_data as OPRApiClient.OPRUnit).weapons[0]], reach):
		out.append({"member": unit, "quality": unit.get_quality(), "alive": unit.get_alive_count(), "max": unit.models.size(),
			"reach": float(RIFLE["range_in"]), "profile": pr})
	return out


func _burst_lines(lines: Array) -> Array:
	return lines.filter(func(l: String) -> bool: return l.contains("Surprise Attack:"))


## The hits the one burst line says ("— N of 2 dice hit"), -1 without a line.
func _burst_hits(lines: Array) -> int:
	var said := _burst_lines(lines)
	return -1 if said.is_empty() else int(str(said[0]).get_slice(" — ", 1).get_slice(" of ", 0))


## The models `who` has left by the core's last loss line ("Def loses a model (2/3)", "Def destroyed"); `all` without one.
func _alive_said(lines: Array, who: String, all: int) -> int:
	var said := lines.filter(func(l: String) -> bool: return l.contains("|%s loses " % who) or l.ends_with("|%s destroyed" % who))
	if said.is_empty():
		return all
	var last := str(said[-1])
	return 0 if last.ends_with(" destroyed") else int(last.get_slice("(", 1).get_slice("/", 0))


## One whole AI activation (`_solo_activate_one_ai`) of the slot's next unit; the report and what it threw.
func _real(seed_n: int, units: Array) -> Dictionary:
	_main.seed_tray_rng(seed_n)
	var runs := CoreActivation.ai_runs
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	var done: GameUnit = await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	var report: Dictionary = _main.solo_controller.last_report
	var out := {"done": done, "ran": CoreActivation.ai_runs - runs, "rolls": _rolls(), "lines": lines,
		"table_paid": bool(report.get("table_paid", true)), "core_paid": bool(report.get("core_paid", false)),
		"alive": units.map(func(u: GameUnit) -> int: return u.get_alive_count()),
		"used": units.map(func(u: GameUnit) -> bool: return bool(u.unit_properties.get("surprise_attack_used", false)))}
	return out


func _free(units: Array) -> void:
	Harness._free_units(_main, units)
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame


## The body's seams for one Advance the test makes itself (the planner's move pinned): the board captured where the models stand,
## every model moved `move_in` along +x, then the activation start and the core call at `foe` (`SoloHarness.ai_core_activation`).
func _seamed(seed_n: int, att: GameUnit, foe: GameUnit, move_in: float, action := AiDecision.Action.ADVANCE, shoot := true) -> Dictionary:
	var h := CoreActivation.capture(_main, true)
	var paths: Array = []
	for m in att.models:
		var from: Vector3 = (m as ModelInstance).node.global_position
		var to := from + Vector3(move_in * INCH, 0.0, 0.0)
		(m as ModelInstance).node.global_position = to
		paths.append({"model": m, "path": [from, to]})
	_main.solo_controller.last_move_paths = paths if move_in != 0.0 else []
	if move_in != 0.0:
		att.unit_properties["moved_round"] = _main.opr_army_manager.current_round   # the planner's stamp of an executed move
	_main.seed_tray_rng(seed_n)
	var report := {"unit": att, "target": foe, "action": action, "moved": move_in != 0.0, "can_shoot": true}
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	var runs := CoreActivation.ai_runs
	# `shoot` false: `_run_ai_shooting`'s branch for a unit with no target in reach (the core call without a volley)
	var act: Dictionary = await SoloHarness.ai_core_activation(_main, att, report, h, foe if shoot else null,
		_shots(att, 24.0) if shoot else [], action != AiDecision.Action.CHARGE)
	_main.battle_log.entry_added.disconnect(tap)
	_main.solo_controller.last_move_paths = []
	return {"takes": bool(act["takes"]), "core_surprise": (act["start"] as Dictionary).has("core_surprise"), "report": act["start"],
		"ran": CoreActivation.ai_runs - runs, "rolls": _rolls(), "lines": lines,
		"used": bool(att.unit_properties.get("surprise_attack_used", false))}


## The red-first case: a bearer 4 in from its target, the real AI body, 8 seeds. The core takes the whole activation (no table pay,
## no recapture), the burst dice roll once (the core's), the burst is said once and the latch lands on the table.
@warning_ignore('unused_parameter')
func test_the_core_takes_a_surprise_bearer_and_fires_the_burst_once(timeout := 900000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	for s in SEEDS:
		var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"])
		var foe := _unit(1, "Def", 2.0, [])
		var r := await _real(s, [att, foe])
		await _free([att, foe])
		assert_bool(bool(r["table_paid"]) or bool(r["core_paid"])).override_failure_message(
			"seed %d: the table paid the activation (table_paid %s, core_paid %s)" % [s, r["table_paid"], r["core_paid"]]).is_false()
		assert_int(int(r["ran"])).override_failure_message("seed %d: the core did not run the activation" % s).is_equal(1)
		assert_int((r["rolls"] as Array).count("2@2")).override_failure_message("seed %d: burst dice %s" % [s, r["rolls"]]).is_equal(1)
		assert_int(_burst_lines(r["lines"]).size()).override_failure_message("seed %d: %s" % [s, _burst_lines(r["lines"])]).is_equal(1)
		assert_bool(bool((r["used"] as Array)[0])).override_failure_message("seed %d: the latch did not land" % s).is_true()
		assert_int(int((r["alive"] as Array)[1])).override_failure_message("seed %d: the table's foe is not the core's (%s)" % [s, r["lines"]]) \
			.is_equal(_alive_said(r["lines"], "Def", 3))
	assert_int(CoreActivation.ai_refusals).is_equal(0)
	assert_int(CoreActivation.dangerous_mismatches).is_equal(0)


## Geometry, pinned 1: the bearer starts 10 in from the foe (out of the burst's 6 in) and advances 5 in toward it. The core reads the
## activation start: no burst, and the latch burns all the same (the table, measuring after the move, fired one here).
@warning_ignore('unused_parameter')
func test_a_bearer_that_moves_into_range_fires_no_burst(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := _unit(2, "Att", -5.0, ["Surprise Attack(2)"])
	var foe := _unit(1, "Def", 5.0, [])
	var r := await _seamed(0, att, foe, 5.0)
	await _free([att, foe])
	assert_bool(bool(r["takes"]) and bool(r["core_surprise"])).override_failure_message("the core took no burst: %s" % [r["report"]]).is_true()
	assert_int(int(r["ran"])).is_equal(1)
	assert_int((r["rolls"] as Array).count("2@2")).override_failure_message("burst dice %s" % [r["rolls"]]).is_equal(0)
	assert_array(_burst_lines(r["lines"])).is_empty()
	assert_bool(bool(r["used"])).override_failure_message("the first activation burns the latch").is_true()
	assert_int((r["rolls"] as Array).count("3@3")).override_failure_message("the volley %s" % [r["rolls"]]).is_equal(1)


## Geometry, pinned 2: the bearer starts 4 in from the foe and advances 5.5 in away from it (9.5 in at the end). The core fires the
## burst from where the models stood (the table, measuring after the move, fired none here).
@warning_ignore('unused_parameter')
func test_a_bearer_that_moves_out_of_range_fires_the_burst(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"])
	var foe := _unit(1, "Def", 2.0, [])
	var r := await _seamed(0, att, foe, -5.5)
	await _free([att, foe])
	assert_bool(bool(r["takes"]) and bool(r["core_surprise"])).override_failure_message("the core took no burst: %s" % [r["report"]]).is_true()
	assert_int(int(r["ran"])).is_equal(1)
	assert_int((r["rolls"] as Array).count("2@2")).override_failure_message("burst dice %s" % [r["rolls"]]).is_equal(1)
	assert_int(_burst_lines(r["lines"]).size()).is_equal(1)
	assert_bool(bool(r["used"])).is_true()


## The burst destroys the volley's planned target (one Tough(1) model, Defense 6: an AP(1) hit is never saved): the activation still
## ends clean - taken, one burst roll and one burst line, the target gone from the table, no volley die, no refusal, the unit
## activated. A seed whose burst misses shoots as usual and is not counted.
@warning_ignore('unused_parameter')
func test_a_burst_that_destroys_the_target_ends_in_no_volley(timeout := 900000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var killed := 0
	for s in SEEDS:
		var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"])
		var foe := _unit(1, "Def", 2.0, [], 1, 1, 6)
		var r := await _real(s, [att, foe])
		var activated := att.is_activated
		await _free([att, foe])
		if _burst_hits(r["lines"]) <= 0:
			continue
		killed += 1
		assert_int(int((r["alive"] as Array)[1])).override_failure_message("seed %d: the burst's kill did not land" % s).is_equal(0)
		assert_object(r["done"]).override_failure_message("seed %d: the activation was lost" % s).is_not_null()
		assert_bool(activated).override_failure_message("seed %d: the unit is not activated" % s).is_true()
		assert_bool(bool(r["table_paid"])).is_false()
		assert_int(int(r["ran"])).override_failure_message("seed %d: the core did not run it" % s).is_equal(1)
		assert_int((r["rolls"] as Array).count("2@2")).override_failure_message("seed %d: %s" % [s, r["rolls"]]).is_equal(1)
		assert_int((r["rolls"] as Array).count("3@3")) \
			.override_failure_message("seed %d: a volley at a dead target %s" % [s, r["rolls"]]).is_equal(0)
		assert_int(_burst_lines(r["lines"]).size()).is_equal(1)
	assert_int(CoreActivation.ai_refusals).is_equal(0)
	assert_int(killed).override_failure_message("no seed destroyed the target: the check proved nothing").is_greater(0)


## The core refuses the call before any die (the target carries a rule the slice denies): the table pays the burst the body left
## to the core (`_solo_pay_dangerous`), once. RED: drop the burst from the refusal pay -> no burst at all.
@warning_ignore('unused_parameter')
func test_a_refused_call_pays_the_burst_on_the_table_once(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"])
	var foe := _unit(1, "Def", 2.0, ["Grounded Protection"], 3, 1, 4, "battle_brothers")
	var r := await _seamed(0, att, foe, 0.0, AiDecision.Action.HOLD)
	await _free([att, foe])
	assert_bool(bool(r["takes"]) and bool(r["core_surprise"])).override_failure_message("the core took no burst: %s" % [r["report"]]).is_true()
	assert_int(int(r["ran"])).override_failure_message("the core took a volley at a denied target").is_equal(0)
	assert_int((r["rolls"] as Array).count("2@2")).override_failure_message("burst dice %s" % [r["rolls"]]).is_equal(1)
	assert_int(_burst_lines(r["lines"]).size()).is_equal(1)
	assert_bool(bool(r["used"])).is_true()


## A bearer with no target in reach of its guns still owes the burst: the core call is made for it alone (no volley). RED: drop
## `core_surprise` from the owed list of `_solo_ai_core_call` -> no core call, the table pays the burst instead.
@warning_ignore('unused_parameter')
func test_a_bearer_with_no_shot_gets_its_burst_from_the_core(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"])
	var foe := _unit(1, "Def", 2.0, [])
	var r := await _seamed(0, att, foe, 0.0, AiDecision.Action.HOLD, false)
	await _free([att, foe])
	assert_int(int(r["ran"])).override_failure_message("the core made no call for the burst").is_equal(1)
	assert_int((r["rolls"] as Array).count("2@2")).override_failure_message("burst dice %s" % [r["rolls"]]).is_equal(1)
	assert_int((r["rolls"] as Array).count("3@3")).override_failure_message("a volley %s" % [r["rolls"]]).is_equal(0)
	assert_int(_burst_lines(r["lines"]).size()).is_equal(1)


## A Surprise bearer's CHARGE stays on the table path: the door takes no charge (the charge door is off by default), so the table
## fires the burst at the activation start. Control: the same unit holding is taken and leaves the burst to the core.
@warning_ignore('unused_parameter')
func test_a_charging_bearer_keeps_the_burst_on_the_table(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"])
	var foe := _unit(1, "Def", 2.0, [])
	var charge := await _seamed(0, att, foe, 0.0, AiDecision.Action.CHARGE)
	assert_bool(CoreActivation.charge_door_enabled()).override_failure_message("the charge door is on").is_false()
	assert_bool(bool(charge["takes"]) or bool(charge["core_surprise"])).override_failure_message("a charge was taken").is_false()
	assert_int((charge["rolls"] as Array).count("2@2")).override_failure_message("the table burst %s" % [charge["rolls"]]).is_equal(1)
	assert_bool(bool(charge["used"])).is_true()
	att.unit_properties.erase("surprise_attack_used")
	var hold := await _seamed(0, att, foe, 0.0, AiDecision.Action.HOLD)
	await _free([att, foe])
	assert_bool(bool(hold["takes"]) and bool(hold["core_surprise"])).override_failure_message("the hold was not taken").is_true()


## Both AI seats (the arena): one Surprise bearer per side, each activates once through the real body. Both are taken, each burst
## rolls once, no refusal and no Dangerous mismatch.
@warning_ignore('unused_parameter')
func test_two_ai_bearers_on_both_seats_burst_once_each(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var a := _unit(2, "Att", -2.0, ["Surprise Attack(2)"], 3, 3)
	var b := _unit(1, "Def", 2.0, ["Surprise Attack(2)"], 3, 3)
	var first := await _real(0, [a, b])
	_main.solo_controller.ai_slot = 1
	_main.solo_controller.human_slot = 2
	_main.solo_controller._peeked_unit = null
	var second := await _real(1, [a, b])
	_main.solo_controller.ai_slot = 2
	_main.solo_controller.human_slot = 1
	await _free([a, b])
	for r in [first, second]:
		assert_bool(bool(r["table_paid"])).override_failure_message("the table paid %s" % [r]).is_false()
		assert_int(int(r["ran"])).is_equal(1)
		assert_int((r["rolls"] as Array).count("2@2")).override_failure_message("burst dice %s" % [r["rolls"]]).is_equal(1)
	assert_array(second["used"]).is_equal([true, true])
	assert_int(CoreActivation.ai_refusals).is_equal(0)
	assert_int(CoreActivation.dangerous_mismatches).is_equal(0)
	assert_int(CoreActivation.land_illegal).is_equal(0)
