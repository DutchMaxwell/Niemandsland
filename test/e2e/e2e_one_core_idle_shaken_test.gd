extends GdUnitTestSuite
## One core P4.D-36: an idle Shaken unit that stands in Dangerous terrain owes the test - the AI body hands it to the core
## (a Hold that tests, then recovers: the core takes the activation, `CoreActivation.ai_runs`) and the table rolls nothing
## itself (no double roll). The probe that opened this step: `step_activation` accepts the idle Shaken Hold, asks the Dangerous
## dice (one per model, 6+ is a 6, a 1 wounds) when the unit stands in the terrain and clears Shaken - as the table's idle
## path does. A Shaken unit outside the terrain asks the core for recovery without running a full activation.
## Real: the main scene, NmlCore, the AI body (`_solo_activate_one_ai`), the tray. Constructed: plain units (ParityTable) and the
## golden harness's own painted Dangerous block under the idle unit; both seats AI.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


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
	CoreActivation.ai_runs = 0
	CoreActivation.ai_refusals = 0


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## One seed: a Shaken AI unit "Att" of `models` (seat 2), standing in a painted Dangerous block when `dangerous`, and a spent
## foe; the AI body activates it.
func _run(seed: int, models: int, dangerous: bool, patch := {}) -> Dictionary:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "models": models, "x_in": -10.0}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": models, "rules": []})
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "models": 3, "x_in": 8.0}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
	foe.is_activated = true
	att.is_shaken = true
	var painted := Harness._paint_cover(_main, att, _main.terrain_overlay.TerrainType.DANGEROUS) if dangerous else {}
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(seed)
	var rng_before := str(_main._tray_rng.state)
	if not patch.is_empty():
		# Inject an inconsistent idle report between the controller and the scene.
		var sc: SoloController = _main.solo_controller
		sc.ai_unit_activated.connect(func(_u: GameUnit) -> void: sc.last_report.merge(patch, true), CONNECT_ONE_SHOT)
	var runs := CoreActivation.ai_runs
	await _main._solo_activate_one_ai()
	_main.battle_log.entry_added.disconnect(tap)
	var rec := {"rng_before": rng_before, "final": Harness._final([att]), "rng": str(_main._tray_rng.state), "lines": lines,
		"core_runs": CoreActivation.ai_runs - runs}
	if dangerous:
		Harness._unpaint_cover(_main, painted)
	Harness._free_units(_main, [att, foe])
	CoreActivation.reset_all(_main)
	_main._solo_core_ai_h = 0
	await get_tree().process_frame
	return rec


## The rows with the Shaken flag of a destroyed unit cleared.
func _alive_shaken_free(rows: Array) -> Array:
	var out: Array = (rows as Array).duplicate(true)
	for r in out:
		if int(r["alive"]) == 0:
			r["shaken"] = false
	return out


func _count(lines: Array, needle: String) -> int:
	return lines.filter(func(l: String) -> bool: return l.contains(needle)).size()


## RED: the table's own call kept next to the core's -> two tests ("Dangerous terrain test" twice, two "(each 1)" dice lines).
@warning_ignore('unused_parameter')
func test_an_idle_shaken_unit_in_dangerous_terrain_takes_exactly_one_test_through_the_core(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var r := await _run(7, 5, true)
	var lines: Array = r["lines"]
	assert_int(int(r["core_runs"])).override_failure_message("the core did not take the idle activation: %s" % str(lines)).is_equal(1)
	assert_int(_count(lines, "Dangerous terrain test")).override_failure_message("not exactly one test: %s" % str(lines)).is_equal(1)
	assert_int(lines.filter(func(l: String) -> bool: return l.begins_with("AI (Att)") and l.ends_with("(each 1)")).size()) \
		.override_failure_message("not one die set: %s" % str(lines)).is_equal(1)
	assert_int(_count(lines, "recovers from Shaken")).is_equal(1)
	assert_bool(r["final"][0]["shaken"]).override_failure_message("still Shaken").is_false()
	assert_int(CoreActivation.ai_refusals).is_equal(0)


## An idle Hold on clear ground recovers without rolling or starting another activation.
@warning_ignore('unused_parameter')
func test_an_idle_shaken_unit_on_clear_ground_recovers_without_a_roll(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var r := await _run(7, 5, false)
	assert_int(int(r["core_runs"])).is_equal(0)
	assert_str(r["rng"]).is_equal(r["rng_before"])
	assert_int(_count(r["lines"], "Dangerous terrain test")).is_equal(0)
	assert_int(_count(r["lines"], "recovers from Shaken")).is_equal(1)
	assert_bool(r["final"][0]["shaken"]).is_false()


## GF Core Rules v3.6.1 p. 1, Shaken. The idle flag alone cannot authorize recovery.
@warning_ignore('unused_parameter')
func test_an_action_or_shot_cannot_count_as_a_full_idle_activation(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	for patch in [{"action": AiDecision.Action.ADVANCE}, {"shoot": true}]:
		var r := await _run(7, 5, false, patch)
		assert_bool(r["final"][0]["shaken"]).override_failure_message("recovered despite %s" % str(patch)).is_true()
		assert_int(_count(r["lines"], "recovers from Shaken")).is_equal(0)
		assert_str(r["rng"]).is_equal(r["rng_before"])


## One d6 per model. Each one kills a one-wound model, with no morale die for a Shaken unit.
## For this symmetric line the old table removed the two outer slots before the middle one.
## Use a separate seeded stream so an extra die, a lost model or a changed log still fails.
func _expected(seed_n: int, models: int) -> Dictionary:
	var tray := RandomNumberGenerator.new()
	tray.seed = seed_n
	var faces := PackedStringArray()
	var hits := 0
	for i in models:
		var face := tray.randi_range(1, 6)
		faces.append(str(face))
		hits += int(face == 1)
	faces.sort()
	faces.reverse()
	var alive := models - hits
	var wounds := "%d wound%s" % [hits, "" if hits == 1 else "s"]
	var lines := [
		"Att takes one Dangerous terrain test for the whole unit (%d dice)" % models,
		"AI (Att): %s → %s (each 1)" % [" ".join(faces), wounds],
	]
	if hits:
		lines.append("Att takes %s from dangerous terrain" % wounds)
		if alive == 0:
			lines.append("Att destroyed")
		else:
			lines.append("Att loses a model (2/3)" if hits == 1 else "Att loses 2 models (1/3)")
			if alive == 1:
				lines.append("Att is already Shaken — automatically fails morale (GF 3.6)")
				lines.append("Att fails morale — Shaken")
	if alive > 0:
		lines.append("Att spends its activation idle — recovers from Shaken")
	# Snapshot pin: slot order read from the table at 573e44137 (docs/adr/0005-snapshot-pins.md).
	var slots := []
	for i in models:
		var survives := [0, 2, 1].find(i) >= hits
		slots.append([i, survives, int(survives)])
	return {"rng": str(tray.state), "lines": lines,
		"final": [{"unit": "Att", "alive": alive, "wounds": alive, "shaken": false, "slots": slots}]}


@warning_ignore('unused_parameter')
func test_idle_shaken_activation_matches_one_die_per_model(timeout := 900000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var seeds := int(OS.get_environment("NML_ONE_CORE_SEEDS")) if OS.has_environment("NML_ONE_CORE_SEEDS") else 60
	var bad: Array = []
	var hurt := 0
	for models in [3, 1]:
		for s in seeds:
			var expected := _expected(s, models)
			var got := await _run(s, models, true)
			hurt += 1 if _count(expected["lines"], "from dangerous terrain") > 0 else 0
			if int(got["core_runs"]) != 1:
				bad.append("%d models seed %d: the core did not take the activation" % [models, s])
			if _alive_shaken_free(expected["final"]) != _alive_shaken_free(got["final"]) or expected["rng"] != got["rng"]:
				bad.append("%d models seed %d: expected %s rng %s, core %s rng %s" % [models, s, expected["final"], expected["rng"], got["final"], got["rng"]])
			var expected_lines: Array = (expected["lines"] as Array).duplicate()
			var got_lines: Array = (got["lines"] as Array).duplicate()
			expected_lines.sort()
			got_lines.sort()
			if expected_lines != got_lines:
				bad.append("%d models seed %d: lines expected %s core %s" % [models, s, str(expected_lines), str(got_lines)])
	print("ONE_CORE_IDLE_SHAKEN seeds=%d x 2 shapes hurt=%d mismatches=%d" % [seeds, hurt, bad.size()])
	for b in bad:
		print("ONE_CORE_IDLE_SHAKEN_BAD ", b)
	assert_int(hurt).override_failure_message("no seed was hurt by the test: nothing was compared").is_greater(0)
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 6))).is_empty()


## AoF: Regiments v3.6.1 p.14, p.16: a flying block recovers while its joined Hero on foot stands in Dangerous terrain. The Hero
## owes the test for the whole unit, ten wounds and his three.
@warning_ignore('unused_parameter')
func test_a_flying_block_that_recovers_tests_for_its_hero_on_foot(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var before := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 213
	var side := SIDE.merged({"player": 2, "game_system": "aofr", "z_step_in": 1.0}, true)
	var att := ParityTable._make_unit(_main, side.merged({"name": "Att", "models": 10, "x_in": -10.0, "rules": ["Flying"]}, true),
		{"name": "Blade", "range_in": 0, "attacks": 1, "count": 10, "rules": []})
	var hero := ParityTable._make_unit(_main, side.merged({"name": "Cap", "models": 1, "tough": 3, "x_in": -14.0}, true),
		{"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 3, "x_in": 20.0}, true),
		{"name": "Blade", "range_in": 0, "attacks": 1, "count": 3, "rules": []})
	hero.unit_properties["attached_to"] = att
	att.unit_properties["attached_heroes"] = [hero]
	att.unit_properties["regiment_mode"] = true
	_main.opr_army_manager.form_regiment(att)
	await _runner.simulate_frames(4)
	foe.is_activated = true
	att.is_shaken = true
	var painted := Harness._paint_cover(_main, hero, _main.terrain_overlay.TerrainType.DANGEROUS)
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(7)
	await preload("res://test/support/solo_harness.gd").activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	AiActRecorder.rules_epoch = before
	Harness._unpaint_cover(_main, painted)
	assert_int(_count(lines, "takes one Dangerous terrain test for the whole unit (13 dice)")) \
		.override_failure_message("not one test with 13 dice: %s" % str(lines)).is_equal(1)
	assert_int(_count(lines, "recovers from Shaken")).override_failure_message(str(lines)).is_equal(1)
	assert_bool(att.is_shaken).is_false()
	Harness._free_units(_main, [att, hero, foe])
	await get_tree().process_frame


## AoF: Regiments v3.6.1 p.8, p.12, p.14: the computer's Shaken block that stands in Dangerous terrain has ONE idle activation of
## the core, with the test and the turn toward the enemy in it. RED: the empty trails of models that did not walk were read as a
## way, the core refused the block and the table paid the test without the turn.
@warning_ignore('unused_parameter')
func test_a_shaken_block_in_dangerous_terrain_is_one_idle_call_with_its_turn(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	_assert_turned(await _ten_recover(222, true, true), 1)


## The same block on clear ground turns too. RED: there the table let it recover without the core, so it kept its facing.
@warning_ignore('unused_parameter')
func test_a_shaken_block_on_clear_ground_turns_in_one_idle_call(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	_assert_turned(await _ten_recover(222, true, false), 0)


## One epoch below the turn, and for ten loose models, clear ground needs no call of the core, as before.
@warning_ignore('unused_parameter')
func test_no_block_turn_below_its_epoch_and_for_loose_models(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	for case in [[213, true], [222, false]]:
		var r := await _ten_recover(case[0], case[1], false)
		assert_array([r.calls, r.shaken, _count(r.lines, "turns"), _count(r.lines, "recovers from Shaken")]) \
			.override_failure_message("%s: %s" % [case, r]).is_equal([[0, 0], false, 0, 1])
		assert_vector(r.faces).is_equal_approx(r.faced, Vector3.ONE * 0.001)


func _assert_turned(r: Dictionary, tests: int) -> void:
	assert_array([r.calls, r.shaken]).override_failure_message("[runs, refusals], shaken: %s" % r).is_equal([[1, 0], false])
	assert_int(_count(r.lines, "Dangerous terrain test")).override_failure_message(str(r.lines)).is_equal(tests)
	for once in ["Shaken: Att turns", "recovers from Shaken"]:
		assert_int(_count(r.lines, once)).override_failure_message("not once '%s': %s" % [once, r.lines]).is_equal(1)
	assert_float(r.faced.dot(Vector3.RIGHT)).override_failure_message("it faced the enemy already").is_less(0.1)
	assert_float(r.faces.dot(Vector3.RIGHT)).override_failure_message("the tray faces %s, not the enemy" % r.faces).is_greater(0.9)


## Ten Shaken models of the computer, as a `block` on its tray or loose, with the enemy at their side.
func _ten_recover(epoch: int, block: bool, dangerous: bool) -> Dictionary:
	var before := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var side := SIDE.merged({"game_system": "aofr", "z_step_in": 1.0}, true)
	var blade := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 10, "rules": []}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 10, "x_in": -10.0}, true), blade)
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 3, "x_in": 20.0}, true), blade)
	att.unit_properties["regiment_mode"] = block
	var tray: RegimentTray = _main.opr_army_manager.form_regiment(att).tray if block else null
	await _runner.simulate_frames(4)
	foe.is_activated = true
	att.is_shaken = true
	var painted := Harness._paint_cover(_main, att, _main.terrain_overlay.TerrainType.DANGEROUS) if dangerous else {}
	var rec := {"faced": tray.facing_dir() if block else Vector3.ZERO, "lines": []}
	var tap := func(e: Dictionary) -> void: rec.lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(7)
	var was := [CoreActivation.ai_runs, CoreActivation.ai_refusals]
	await assert_error(func() -> void: await SoloHarness.activate_one_ai(_main)).is_success()
	_main.battle_log.entry_added.disconnect(tap)
	AiActRecorder.rules_epoch = before
	if dangerous:
		Harness._unpaint_cover(_main, painted)
	rec.merge({"calls": [CoreActivation.ai_runs - was[0], CoreActivation.ai_refusals - was[1]], "shaken": att.is_shaken,
		"faces": tray.facing_dir() if block else Vector3.ZERO})
	Harness._free_units(_main, [att, foe])
	if block:   # the next case has a unit of the same id: it must not find this tray
		_main.opr_army_manager.regiments.erase(att.unit_id)
		tray.free()
	SoloHarness.release_ai_board(_main, 0)
	CoreActivation.reset_all(_main)   # the next case may be at another epoch
	await get_tree().process_frame
	return rec
