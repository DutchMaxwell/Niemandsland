extends GdUnitTestSuite
## Surprise Attack in the core call (OpenSpec one-core-beats, task 3.4). A Surprise Attack bearer's AI activation used to stay
## off the core (`_surprise_chain`): the table fired the burst at the activation start (the body's models back on their route
## start, `_solo_present_move_start`) and the volley went to the core on a recapture. Now the core takes it: the AI body leaves
## the burst to the core's one call (`report["core_surprise"]`, transcript `paid {surprise: false}`), and the core fires it from
## the board captured before the move: the same moment (D-PAR1: "the first time this unit is activated" is the activation start).
## A refused call pays the burst on the table from the route start too (`_solo_surprise_from_route_start`).
## Real: the main scene, NmlCore, the AI body (`_solo_activate_one_ai`) or its seams (`_solo_ai_activation_start`,
## `_solo_ai_core_call`, the models where the body puts them: `SoloHarness.ai_core_activation`), the dice recorder.
## Constructed: gf alien_hives bearers with "Surprise Attack(2)" and plain foes.
## RED on main: `takes_ai_activation` refuses the chain, so `table_paid` is true, the volley goes through the recapture
## (`core_paid`) and the table rolls the burst; the seam cases fail because `_solo_ai_activation_start` does not exist there.

const SlicePin := preload("res://test/one_core/slice_pin.gd")
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const DICE := "user://core_surprise_dice"
const SEEDS := 8
const INCH := 0.0254
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []}

class ErrLogger extends Logger:
	var errs: PackedStringArray = PackedStringArray()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool,
			_error_type: int, _script_backtrace: Array) -> void:
		errs.append(rationale if not rationale.is_empty() else code)

	func _log_message(_message: String, _error: bool) -> void:
		pass


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _kinds: Array = []


func before_test() -> void:
	CoreSlice.path_override = CoreSlice.DENY_PATH
	CoreSlice.reset_cache()
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	RosterSweep.arm(_main, ProjectSettings.globalize_path(DICE))
	CoreActivation.ai_runs = 0
	CoreActivation.ai_refusals = 0
	CoreActivation.dangerous_mismatches = 0
	CoreActivation.land_illegal = 0


func after_test() -> void:
	if _main != null and _main.solo_controller != null:
		_main.solo_controller.lesson_hold = false
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	RosterSweep.disarm(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The dice the activation threw, one string per roll ("count@target"); `_kinds` keeps each roll's recorded tray kind as well
## ("count@target kind").
func _rolls() -> Array:
	AiDiceRecorder.close()
	var recs := ParityTable._read_dice(ProjectSettings.globalize_path(DICE))
	_kinds = recs.map(func(r: Dictionary) -> String: return "%d@%d %s" % [int(r["count"]), int(r["target"]), str(r["kind"])])
	return recs.map(func(r: Dictionary) -> String: return "%d@%d" % [int(r["count"]), int(r["target"])])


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
		"can_shoot": bool(report.get("can_shoot", false)),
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
## `dangerous`: a Dangerous block under the bearer before the capture, its test left to the core (the body's `core_dangerous`).
func _seamed(seed_n: int, att: GameUnit, foe: GameUnit, move_in: float, action := AiDecision.Action.ADVANCE, shoot := true,
		dangerous := false) -> Dictionary:
	var painted := Harness._paint_cover(_main, att, _main.terrain_overlay.TerrainType.DANGEROUS) if dangerous else {}
	var dice := OPRArmyManager.dangerous_dice_for(att) if dangerous else 0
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
	if dice > 0:
		report["dangerous_dice"] = dice
		report["core_dangerous"] = dice   # the body's deferral of a taken unit's test: the core's one call pays it
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	var runs := CoreActivation.ai_runs
	var mismatches := CoreActivation.dangerous_mismatches
	# `shoot` false: `_run_ai_shooting`'s branch for a unit with no target in reach (the core call without a volley)
	var act: Dictionary = await SoloHarness.ai_core_activation(_main, att, report, h, foe if shoot else null,
		_shots(att, 24.0) if shoot else [], action != AiDecision.Action.CHARGE)
	_main.battle_log.entry_added.disconnect(tap)
	_main.solo_controller.last_move_paths = []
	Harness._unpaint_cover(_main, painted)
	return {"takes": bool(act["takes"]), "core_surprise": (act["start"] as Dictionary).has("core_surprise"), "report": act["start"],
		"ran": CoreActivation.ai_runs - runs, "rolls": _rolls(), "lines": lines, "dice": dice,
		"mismatches": CoreActivation.dangerous_mismatches - mismatches,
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
		# the dice record is the table's own: the core's `surprise` die is recorded as tray kind attack (`CAST_KINDS`)
		assert_int(_kinds.count("2@2 attack")).override_failure_message("seed %d: burst record %s" % [s, _kinds]).is_equal(1)
		assert_int(_burst_lines(r["lines"]).size()).override_failure_message("seed %d: %s" % [s, _burst_lines(r["lines"])]).is_equal(1)
		assert_bool(bool((r["used"] as Array)[0])).override_failure_message("seed %d: the latch did not land" % s).is_true()
		assert_int(int((r["alive"] as Array)[1])).override_failure_message("seed %d: the table's foe is not the core's (%s)" % [s, r["lines"]]) \
			.is_equal(_alive_said(r["lines"], "Def", 3))
	assert_int(CoreActivation.ai_refusals).is_equal(0)
	assert_int(CoreActivation.dangerous_mismatches).is_equal(0)


## A Shaken Surprise bearer spends its once-per-game chance when the computer idles to recover, on clear ground and in the
## Dangerous Hold route. Two real computer activations: the first spends the latch and says the lost-chance line once; neither
## activation rolls the burst. RED: the idle branch returns before the activation start, so the burst fires next activation.
@warning_ignore('unused_parameter')
func test_an_idle_shaken_bearer_spends_the_burst_once_over_two_computer_activations(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	for dangerous in [false, true]:
		var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"], 5)
		var foe := _unit(1, "Def", 2.0, [])
		att.is_shaken = true
		var painted := Harness._paint_cover(_main, att, _main.terrain_overlay.TerrainType.DANGEROUS) if dangerous else {}
		_main.solo_controller._peeked_unit = att
		var first := await _real(0, [att, foe])
		var label := "dangerous" if dangerous else "clear"
		assert_bool(att.is_shaken).override_failure_message("%s: the first idle activation did not recover" % label).is_false()
		if dangerous:
			Harness._unpaint_cover(_main, painted)
		_main.solo_controller._peeked_unit = att
		att.is_activated = false
		_main.opr_army_manager.current_round += 1
		var second := await _real(1, [att, foe])
		await _free([att, foe])
		var lines: Array = (first["lines"] as Array) + (second["lines"] as Array)
		var rolls: Array = (first["rolls"] as Array) + (second["rolls"] as Array)
		var lost := lines.filter(func(l: String) -> bool: return l.contains("Surprise Attack:") \
			and l.contains("activates Shaken") and l.contains("burst is spent"))
		var bursts := lines.filter(func(l: String) -> bool: return l.contains("Surprise Attack:") and l.contains("strikes unawares"))
		assert_int(int(first["ran"])).override_failure_message("%s: the core did not take the idle activation: %s" % [label, first["lines"]]) \
			.is_equal(1)
		assert_bool(bool((first["used"] as Array)[0])).override_failure_message("%s: the latch did not land on the first activation" % label).is_true()
		assert_int(lost.size()).override_failure_message("%s: lost-chance lines %s in %s" % [label, lost, lines]).is_equal(1)
		assert_array(bursts).override_failure_message("%s: a burst was rolled: %s" % [label, bursts]).is_empty()
		assert_int(rolls.count("2@2")).override_failure_message("%s: burst dice %s" % [label, rolls]).is_equal(0)
		assert_int(lines.filter(func(l: String) -> bool: return l.contains("Dangerous terrain test")).size()) \
			.override_failure_message("%s: dangerous test count in %s" % [label, lines]).is_equal(1 if dangerous else 0)
		assert_int(CoreActivation.ai_refusals).is_equal(0)
		assert_int(CoreActivation.dangerous_mismatches).is_equal(0)


## A Shaken Surprise bearer the core does not take - an Aircraft, or a unit without book data - spends its once-per-game
## chance in the idle activation (the Shaken idle line, no burst die) and still flies if it is an Aircraft; the next steady
## activation must not fire the burst. RED: the idle branch routes the burst to the core only for a unit the core takes,
## so the latch stays unspent and the second activation rolls the burst.
@warning_ignore('unused_parameter')
func test_an_idle_shaken_bearer_the_core_does_not_take_spends_the_chance(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	for kind in ["aircraft", "no_book"]:
		var rules := ["Surprise Attack(2)"]
		if kind == "aircraft":
			rules.append("Aircraft")
		var att := _unit(2, "Att", -2.0, rules)
		if kind == "no_book":
			att.source_type = "generic"
			att.source_data = null
		var foe := _unit(1, "Def", 2.0, [])
		att.is_shaken = true
		_main.solo_controller._peeked_unit = att
		var first := await _real(0, [att, foe])
		assert_bool(att.is_shaken).override_failure_message("%s: the first idle activation did not recover" % kind).is_false()
		assert_bool(bool((first["used"] as Array)[0])).override_failure_message("%s: the latch did not land on the first activation" % kind).is_true()
		_main.solo_controller._peeked_unit = att
		att.is_activated = false
		_main.opr_army_manager.current_round += 1
		var second := await _real(1, [att, foe])
		await _free([att, foe])
		var lines: Array = (first["lines"] as Array) + (second["lines"] as Array)
		var rolls: Array = (first["rolls"] as Array) + (second["rolls"] as Array)
		var lost := lines.filter(func(l: String) -> bool: return l.contains("Surprise Attack:") \
			and l.contains("activates Shaken") and l.contains("burst is spent"))
		var bursts := lines.filter(func(l: String) -> bool: return l.contains("Surprise Attack:") and l.contains("strikes unawares"))
		assert_int(lost.size()).override_failure_message("%s: lost-chance lines %s in %s" % [kind, lost, lines]).is_equal(1)
		assert_array(bursts).override_failure_message("%s: a burst was rolled: %s" % [kind, bursts]).is_empty()
		assert_int(rolls.count("2@2")).override_failure_message("%s: burst dice %s" % [kind, rolls]).is_equal(0)
		var flew := (first["lines"] as Array).filter(func(l: String) -> bool: return l.contains("makes its mandatory"))
		assert_int(flew.size()).override_failure_message("%s: mandatory flight lines %s in %s" % [kind, flew, first["lines"]]) \
			.is_equal(1 if kind == "aircraft" else 0)
		assert_int(CoreActivation.ai_refusals).is_equal(0)


## Geometry, pinned 1: the bearer starts 10 in from the foe (out of the burst's 6 in) and advances 5 in toward it. The core reads the
## activation start: no burst, and the latch burns all the same. This pins the core's reading; main's table body read the same start
## (the case is red on main only because `_solo_ai_activation_start` does not exist there).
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
## burst from where the models stood at the activation start. This pins the core's reading; main's table body read the same start
## (the case is red on main only because `_solo_ai_activation_start` does not exist there).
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


## The core refuses the call before any die (the target carries a state the slice denies): the table pays the burst the body left
## to the core (`_solo_pay_dangerous`), once. RED: drop the burst from the refusal pay -> no burst at all.
@warning_ignore('unused_parameter')
func test_a_refused_call_pays_the_burst_on_the_table_once(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"])
	var foe := _unit(1, "Def", 2.0, [], 3, 1, 4, "battle_brothers")
	SlicePin.deny(foe)
	var r := await _seamed(0, att, foe, 0.0, AiDecision.Action.HOLD)
	await _free([att, foe])
	assert_bool(bool(r["takes"]) and bool(r["core_surprise"])).override_failure_message("the core took no burst: %s" % [r["report"]]).is_true()
	assert_int(int(r["ran"])).override_failure_message("the core took a volley at a denied target").is_equal(0)
	assert_int((r["rolls"] as Array).count("2@2")).override_failure_message("burst dice %s" % [r["rolls"]]).is_equal(1)
	assert_int(_burst_lines(r["lines"]).size()).is_equal(1)
	assert_bool(bool(r["used"])).is_true()


## A refused call whose move crosses the burst's 6 in, both ways: the table pays the burst from the route start, where the body's
## own table burst measures it (`_solo_surprise_from_route_start`), and the models then stand on their route end again. Starts 4 in
## away and advances 5.5 in away: one burst. Starts 10 in away and advances 5 in toward the foe: none, the latch burnt. RED: pay the
## burst where the move left the models -> no burst on the first, one on the second.
@warning_ignore('unused_parameter')
func test_a_refused_call_measures_the_burst_from_the_route_start(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	for c in [{"att": -2.0, "foe": 2.0, "move": -5.5, "bursts": 1}, {"att": -5.0, "foe": 5.0, "move": 5.0, "bursts": 0}]:
		var att := _unit(2, "Att", float(c["att"]), ["Surprise Attack(2)"])
		var foe := _unit(1, "Def", float(c["foe"]), [], 3, 1, 4, "battle_brothers")
		SlicePin.deny(foe)
		var ends: Array = att.models.map(func(m: ModelInstance) -> float: return m.node.global_position.x + float(c["move"]) * INCH)
		var r := await _seamed(0, att, foe, float(c["move"]))
		var at: Array = att.models.map(func(m: ModelInstance) -> float: return m.node.global_position.x)
		await _free([att, foe])
		var why := "move %s: %s %s" % [c["move"], r["rolls"], _burst_lines(r["lines"])]
		assert_bool(bool(r["takes"]) and bool(r["core_surprise"])).override_failure_message("the core took no burst: %s" % [r["report"]]).is_true()
		assert_int(int(r["ran"])).override_failure_message("the core took a volley at a denied target").is_equal(0)
		assert_int((r["rolls"] as Array).count("2@2")).override_failure_message(why).is_equal(int(c["bursts"]))
		assert_int(_burst_lines(r["lines"]).size()).override_failure_message(why).is_equal(int(c["bursts"]))
		assert_bool(bool(r["used"])).override_failure_message("the first activation burns the latch").is_true()
		assert_array(_main.object_manager.walks.get("_legs")).override_failure_message("the walk is never over").is_empty()
		for i in ends.size():
			assert_float(float(at[i])).override_failure_message("model %d is not back on its route end" % i).is_equal_approx(float(ends[i]), 0.0001)


## The burst's saves and morale open the core's call before the Dangerous test: `run_ai`'s stage skips them, so the test is still
## read from its own throw (one Dangerous line, no mismatch). A taken bearer standing in Dangerous terrain, 4 in from its target;
## seeds whose burst missed are not counted. RED: drop the burst skip in `run_ai`'s beat -> the burst's save throw is read as the
## test (a mismatch, no Dangerous line).
@warning_ignore('unused_parameter')
func test_a_burst_before_the_dangerous_test_leaves_the_test_whole(timeout := 900000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var hit := 0
	for s in SEEDS:
		var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"])
		var foe := _unit(1, "Def", 2.0, [])
		var r := await _seamed(s, att, foe, 0.0, AiDecision.Action.HOLD, true, true)
		await _free([att, foe])
		assert_int(int(r["dice"])).override_failure_message("no Dangerous dice under the bearer").is_greater(0)
		assert_bool(bool(r["takes"]) and bool(r["core_surprise"])).override_failure_message("seed %d: %s" % [s, r["report"]]).is_true()
		assert_int(int(r["ran"])).override_failure_message("seed %d: the core did not run it" % s).is_equal(1)
		if _burst_hits(r["lines"]) <= 0:
			continue
		hit += 1
		var tests: Array = (r["lines"] as Array).filter(func(l: String) -> bool: return l.contains("Dangerous terrain test"))
		assert_int(tests.size()).override_failure_message("seed %d: Dangerous lines %s\n%s" % [s, tests, "\n".join(r["lines"])]).is_equal(1)
		assert_int(int(r["mismatches"])).override_failure_message("seed %d: the burst's throw was read as the test" % s).is_equal(0)
	assert_int(hit).override_failure_message("no seed's burst hit: the check proved nothing").is_greater(0)
	assert_int(CoreActivation.dangerous_mismatches).is_equal(0)


## A seed whose cast roll succeeds (measured): the effect then has to land.
const SURPRISE_CAST_SEED := 1


## One-core-beats 3.5b: the cast door (switch ON) takes a casting Surprise Attack bearer too; the burst runs at
## activation start before the cast leg without closing `cx` early, and the cast runs right after and lands its effect.
@warning_ignore('unused_parameter')
func test_the_cast_door_takes_a_casting_surprise_bearer_and_runs_burst_then_casts(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var spell: Dictionary = SpellsRegistry.entry_for("gf", "alien_hives", "Terror Seeker")
	var att := _unit(2, "Att", -2.0, ["Caster(2)", "Surprise Attack(2)"])
	var foe := _unit(1, "Def", 2.0, [])
	att.casts_current = 2
	var cast := {"caster": att, "caster_unit": att, "name": str(spell["name"]), "spell": spell, "targets": [att],
		"boost": 0, "interference": 0, "base_target": 4, "threshold": 1, "owner_label": "AI (Att)",
		"interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": [cast]}
	var h := CoreActivation.capture(_main, true)
	att.spend_caster_points(1)
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(SURPRISE_CAST_SEED)
	var runs_before := CoreActivation.ai_runs
	var casting: Dictionary = await SoloHarness.ai_cast_and_beats(_main, att, report, h, false)
	_main.battle_log.entry_added.disconnect(tap)
	var burst_used: bool = bool(att.unit_properties.get("surprise_attack_used", false))
	var burst_lines: Array = _burst_lines(lines)
	var cast_lines: Array = lines.filter(func(l: String) -> bool: return l.contains("Terror Seeker"))
	var landed: Array = lines.filter(func(l: String) -> bool: return l.contains("Terror Seeker on Att is ACTIVE"))
	SoloHarness.clear_spell_mods(_main)
	await _free([att, foe])
	assert_bool(bool(casting["takes"]) and (casting["start"] as Dictionary).has("core_surprise")) \
		.override_failure_message("the cast door must take a casting Surprise Attack bearer").is_true()
	assert_bool(bool(casting["marked"]) and bool(casting["ran"])) \
		.override_failure_message("the core one-call must resolve both burst and cast").is_true()
	assert_int(CoreActivation.ai_runs - runs_before).is_equal(1)
	assert_bool(burst_used).override_failure_message("Surprise Attack latch must land").is_true()
	assert_int(burst_lines.size()).override_failure_message("expected 1 Surprise Attack line: %s" % [lines]).is_equal(1)
	assert_int(cast_lines.size()).override_failure_message("cast must still run after the burst: %s" % [lines]).is_greater(0)
	# The cast's effect lands after the burst (the burst's roll must not close the cast leg before it began: `cx["began"]` in
	# `drive`). The seed's cast roll succeeds. Planted fault P5: drop `bool(cx["began"])` -> the leg ends on the burst, its effect never lands.
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("Terror Seeker: cast roll") and l.ends_with("SUCCESS"))) \
		.override_failure_message("fixture: the seed's cast must succeed: %s" % [lines]).is_true()
	assert_int(landed.size()).override_failure_message("the Terror Seeker effect did not land (no ACTIVE line): %s" % [lines]).is_equal(1)


## P5 (the reviewer's path for `cx["began"]` in `drive`): a casting Surprise Attack bearer that ALSO shoots. The burst's victim
## rolls its saves and its morale (kinds outside CAST_KINDS) BEFORE the cast leg begins; without the `began` check the first of those
## rolls closes the not-yet-begun cast leg, so the cast's effect never lands (a shotless Hold hides it: its landing re-lands the
## effect). Planted fault P5: drop `bool(cx["began"])` -> no ACTIVE line for the cast.
@warning_ignore('unused_parameter')
func test_a_shooting_surprise_caster_lands_its_cast_after_the_victims_rolls(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var spell: Dictionary = SpellsRegistry.entry_for("gf", "alien_hives", "Terror Seeker")
	var att := _unit(2, "Att", -2.0, ["Caster(2)", "Surprise Attack(2)"])
	var foe := _unit(1, "Def", 2.0, [])
	att.casts_current = 2
	var cast := {"caster": att, "caster_unit": att, "name": str(spell["name"]), "spell": spell, "targets": [att],
		"boost": 0, "interference": 0, "base_target": 4, "threshold": 1, "owner_label": "AI (Att)",
		"interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"unit": att, "target": foe, "action": AiDecision.Action.HOLD, "moved": false, "can_shoot": true,
		"casts": [cast]}
	var h := CoreActivation.capture(_main, true)
	att.spend_caster_points(1)
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(SURPRISE_CAST_SEED)
	var act: Dictionary = await SoloHarness.ai_cast_and_beats(_main, att, report, h, false, foe, _shots(att, 24.0))
	var takes := bool(act["takes"])
	var after_casts := bool(act["after_casts"])
	var ran := bool(act["ran"])
	_main.battle_log.entry_added.disconnect(tap)
	var saves: Array = lines.filter(func(l: String) -> bool: return l.contains("AI (Def) defends"))
	var success: bool = lines.any(func(l: String) -> bool: return l.contains("Terror Seeker: cast roll") and l.ends_with("SUCCESS"))
	var active: Array = lines.filter(func(l: String) -> bool: return l.contains("Terror Seeker on Att is ACTIVE"))
	SoloHarness.clear_spell_mods(_main)
	await _free([att, foe])
	var why := "\n".join(lines)
	assert_bool(takes and after_casts and ran).override_failure_message("not one core call: " + why).is_true()
	assert_bool(saves.size() > 0 and success).override_failure_message("fixture: the victim must roll saves and the cast succeed: " + why).is_true()
	assert_int(active.size()).override_failure_message("the cast effect did not land after the victim's rolls: " + why).is_equal(1)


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


## Real AI body (`_solo_activate_one_ai`) with `can_shoot` false (lesson hold: Hold, no target, no shot): the body's `elif` branch
## (`or report.has("core_surprise")`) still makes the core call for the burst alone. RED: drop `or report.has("core_surprise")` from
## `main.gd` -> no core call, no burst, and the latch stays open.
@warning_ignore('unused_parameter')
func test_a_real_body_bearer_that_cannot_shoot_fires_the_burst_in_the_core(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	_main.solo_controller.lesson_hold = true
	for s in 4:
		var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"])
		var foe := _unit(1, "Def", 2.0, [])
		var r := await _real(s, [att, foe])
		await _free([att, foe])
		assert_bool(bool(r["can_shoot"])).override_failure_message("seed %d: fixture expected can_shoot=false" % s).is_false()
		assert_bool(bool(r["table_paid"]) or bool(r["core_paid"])).override_failure_message(
			"seed %d: the table paid the activation (table_paid %s, core_paid %s)" % [s, r["table_paid"], r["core_paid"]]).is_false()
		assert_int(int(r["ran"])).override_failure_message("seed %d: the core did not run the activation" % s).is_equal(1)
		assert_int((r["rolls"] as Array).count("2@2")).override_failure_message("seed %d: burst dice %s" % [s, r["rolls"]]).is_equal(1)
		assert_int((r["rolls"] as Array).count("3@3")).override_failure_message("seed %d: unexpected volley %s" % [s, r["rolls"]]).is_equal(0)
		assert_int(_burst_lines(r["lines"]).size()).override_failure_message("seed %d: %s" % [s, _burst_lines(r["lines"])]).is_equal(1)
		assert_bool(bool((r["used"] as Array)[0])).override_failure_message("seed %d: the latch did not land" % s).is_true()
		assert_int(int((r["alive"] as Array)[1])).override_failure_message("seed %d: the table's foe is not the core's (%s)" % [s, r["lines"]]) \
			.is_equal(_alive_said(r["lines"], "Def", 3))
	_main.solo_controller.lesson_hold = false
	assert_int(CoreActivation.ai_refusals).is_equal(0)
	assert_int(CoreActivation.dangerous_mismatches).is_equal(0)


## DOOR-2a (3.5, charge half): a Surprise bearer's CHARGE leaves the activation-start burst to the core's charge call
## (`charge_door`; `run_ai_charge` sends the burst unpaid): no table burst at the start, then one core burst line and the latch
## landed by the charge call. RED (main): the table bursts at the start. Plant: `surprise: true` in `run_ai_charge` -> no burst.
@warning_ignore('unused_parameter')
func test_a_charging_bearer_leaves_the_burst_to_the_core_charge(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)"])
	var foe := _unit(1, "Def", 2.0, [])
	var charge := await _seamed(0, att, foe, 0.0, AiDecision.Action.CHARGE)
	var report: Dictionary = charge["report"]
	assert_bool(bool(charge["takes"]) or bool(charge["core_surprise"])).override_failure_message("the hold door took a charge").is_false()
	assert_bool(report.has("charge_door")).override_failure_message("the charge door did not take it %s" % [report]).is_true()
	assert_int((charge["rolls"] as Array).count("2@2")).override_failure_message("the table burst %s" % [charge["rolls"]]).is_equal(0)
	assert_bool(bool(charge["used"])).override_failure_message("the table spent the burst").is_false()
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	var ok: bool = await CoreActivation.run_ai_charge(_main, att, report)
	_main.battle_log.entry_added.disconnect(tap)
	var bursts: Array = lines.filter(func(l: String) -> bool: return l.contains("Surprise Attack: ") and l.contains("strikes unawares"))
	var used: bool = bool(att.unit_properties.get("surprise_attack_used", false))
	await _free([att, foe])
	assert_bool(ok).override_failure_message("the core did not resolve the charge: " + "\n".join(lines)).is_true()
	assert_int(bursts.size()).override_failure_message("core burst lines: " + "\n".join(lines)).is_equal(1)
	assert_bool(used).override_failure_message("the charge call did not land the latch").is_true()


## #4313 R-RULES: a charging Precision Tag + Surprise bearer through the charge door: the core places the tag once and the table
## lands its markers as the core's own first write (`_beat_actor` set around the charge call): no stamp split, the Precision Tag
## line once, the markers on the foe. Plants: `_beat_actor` not set -> a stamp split; `beats: true` in `run_ai_charge` -> no tag.
@warning_ignore('unused_parameter')
func test_a_charging_tag_bearer_tags_once_through_the_charge_call(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)", "Precision Tag"], 3, 1, 4, "jackals")
	var foe := _unit(1, "Def", 2.0, [], 3, 3)
	var charge := await _seamed(0, att, foe, 0.0, AiDecision.Action.CHARGE)
	var report: Dictionary = charge["report"]
	att.unit_properties["moved_round"] = _main.opr_army_manager.current_round   # the planner's stamp of the executed charge move
	var splits := CoreActivation.stamp_splits
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	var log := ErrLogger.new()
	OS.add_logger(log)
	var ok: bool = await CoreActivation.run_ai_charge(_main, att, report)
	OS.remove_logger(log)
	_main.battle_log.entry_added.disconnect(tap)
	var land_errs := Array(log.errs).filter(func(e: String) -> bool: return e.contains("land_delta"))
	var tags: Array = lines.filter(func(l: String) -> bool: return l.contains("Precision Tag: Att places"))
	var markers := int(foe.unit_properties.get("tag_markers", 0))
	await _free([att, foe])
	var why := "\n".join(lines)
	assert_bool(report.has("charge_door") and ok).override_failure_message("the charge door did not resolve it: " + why).is_true()
	assert_int(tags.size()).override_failure_message("Precision Tag lines: " + why).is_equal(1)
	assert_int(markers).override_failure_message("no tag markers on the foe: " + why).is_greater(0)
	assert_int(CoreActivation.stamp_splits - splits).override_failure_message("a stamp split: " + why).is_equal(0)
	assert_array(land_errs).override_failure_message("land_delta splits: %s" % [land_errs]).is_empty()


## #4313 R-RULES: a charge the core took and then held before any die (no tray: `no_core`) holds what it deferred with the
## charge: one held line naming the beat and the unspent Surprise Attack burst. RED: no `_hold_charge_beats` on that path.
@warning_ignore('unused_parameter')
func test_a_charge_held_before_any_die_holds_its_deferred_beats(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := _unit(2, "Att", -2.0, ["Surprise Attack(2)", "Precision Tag"], 3, 1, 4, "jackals")
	var foe := _unit(1, "Def", 2.0, [], 3, 3)
	var charge := await _seamed(0, att, foe, 0.0, AiDecision.Action.CHARGE)
	var report: Dictionary = charge["report"]
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	var roller = _main.dice_roller_control
	_main.dice_roller_control = null
	var ok: bool = await CoreActivation.run_ai_charge(_main, att, report)
	_main.dice_roller_control = roller
	_main.battle_log.entry_added.disconnect(tap)
	await _free([att, foe])
	var held: Array = lines.filter(func(l: String) -> bool: return l.contains("is held - the rules core") and l.contains("charge_no_core"))
	var why := "\n".join(lines)
	assert_bool(ok).override_failure_message("the charge was not held").is_false()
	assert_int(held.size()).override_failure_message("held lines: " + why).is_equal(1)
	assert_bool(held.size() == 1 and str(held[0]).contains("Precision Tag") and str(held[0]).contains("Surprise Attack")) \
		.override_failure_message(why).is_true()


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


## A container wall (a free terrain piece) centred at `c_in`, half extents `he_in` (inches, table x / z); `Vector2.ZERO`
## takes it away.
func _wall(c_in: Vector2, he_in: Vector2) -> void:
	var o = _main.terrain_overlay
	var box := {"type": int(o.TerrainType.CONTAINER), "c": c_in * INCH, "he": he_in * INCH, "yaw": 0.0}
	o.sandbox_shapes_provider = (func() -> Array: return [box]) if he_in != Vector2.ZERO else Callable()
	o._sight_dirty = true


## LOS seam (`EPOCH_119_RULE_SIGHT`, U-2): "pick one enemy unit within 6\" in line of sight". The bearer stands between a
## small foe in the open (x +4") and a big foe behind a container wall (x -4"); the burst takes the largest unit it may
## pick. In the open that is the big foe; behind the wall only the small one may be picked. RED on main: the core's gate
## read only a `los_pairs` matrix the door never sends, so the burst hit the hidden unit.
@warning_ignore('unused_parameter')
func test_the_burst_picks_no_unit_behind_a_wall(timeout := 900000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var hit := {"open_big": 0, "open_near": 0, "wall_big": 0, "wall_near": 0}
	for walled in [false, true]:
		for s in SEEDS:
			_wall(Vector2(-2.0, 3.0), Vector2(0.3, 6.0) if walled else Vector2.ZERO)
			var att := _unit(2, "Att", 0.0, ["Surprise Attack(2)"])
			var near := _unit(1, "Near", 4.0, [], 2)
			var big := _unit(1, "Big", -4.0, [], 6)
			var r := await _seamed(s, att, near, 0.0, AiDecision.Action.HOLD, false)
			var side := "wall" if walled else "open"
			assert_int(_burst_lines(r["lines"]).size()).override_failure_message("%s seed %d: %s" % [side, s, r["lines"]]).is_equal(1)
			hit[side + "_big"] += 6 - big.get_alive_count()
			hit[side + "_near"] += 2 - near.get_alive_count()
			await _free([att, near, big])
	_wall(Vector2.ZERO, Vector2.ZERO)
	assert_int(int(hit["open_big"])).override_failure_message("in the open the big foe is the pick: %s" % hit).is_greater(0)
	assert_int(int(hit["open_near"])).override_failure_message("in the open the small foe is not hit: %s" % hit).is_equal(0)
	assert_int(int(hit["wall_big"])).override_failure_message("behind the wall the big foe is hit: %s" % hit).is_equal(0)
	assert_int(int(hit["wall_near"])).override_failure_message("behind the wall the seen foe is the pick: %s" % hit).is_greater(0)
