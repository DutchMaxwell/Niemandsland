extends GdUnitTestSuite
## RULES_AUTOMATION_PLAN step 2.6b "Round start: recovery for both sides": at the start of a hotseat
## Automatic round a Shaken unit with Battleborn/Steadfast rolls its recovery die on its OWN owner's
## tray (`_owner_roll`) and gets one result line ("recovers from Shaken (4+)" / "stays Shaken") —
## instead of the old human reminder line ("roll for X to recover from Shaken"). The AI's own branch is
## untouched. This deliberately changes the human side of solo too: its Shaken Battleborn units now roll
## and may clear Shaken automatically.
##
## Real: scenes/main.tscn, the real radial activation door, the real round start (_hotseat_start_round),
## the real _solo_battleborn_recovery / _owner_roll, the real battle_log. Harness dice (_solo_batch).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main._solo_game_finished = false
	SoloHarness.instant(_main)   # instant, non-physics dice (the harness dice seam)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _register(pid: int, unit_name: String, at: Vector3, rules: Array = []) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at, at + Vector3(0.03, 0.0, 0.0)])
	if not rules.is_empty():
		u.unit_properties["special_rules"] = rules
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _hotseat_automatic() -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC


func _activate(unit: GameUnit) -> void:
	await _main.radial_menu_controller._toggle_activation({"game_unit": unit})
	await _runner.simulate_frames(4)
	if not unit.is_activated and CoreActivation.session_open(unit.unit_id):
		await _main.radial_menu_controller._toggle_activation({"game_unit": unit})   # a core activation is Start then End
		await _runner.simulate_frames(4)
	await E2EBoot.settle(get_tree())


func _lines_with(needle: String) -> int:
	var n := 0
	for e in _main.battle_log.entries():
		if str((e as Dictionary)["text"]).find(needle) != -1:
			n += 1
	return n


func test_a_shaken_battleborn_unit_rolls_at_the_hotseat_round_start(timeout := 120000) -> void:
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var p2 := _register(2, "Brothers", Vector3(0.3, 0.0, 0.0), ["Battleborn"])
	p2.is_shaken = true
	_hotseat_automatic()
	await _activate(p1)
	await _activate(p2)   # both spent -> round 2 begins; the round-start recovery runs
	assert_int(_main.opr_army_manager.current_round) \
		.override_failure_message("step 2.6b — the round did not advance").is_equal(2)
	var recovered := _lines_with("recovers from Shaken")
	var stayed := _lines_with("stays Shaken")
	assert_int(recovered + stayed) \
		.override_failure_message("step 2.6b — the human side's Battleborn unit did not roll a result line") \
		.is_equal(1)
	assert_int(_lines_with("roll for")) \
		.override_failure_message("step 2.6b — the old human reminder line is still logged") \
		.is_equal(0)
	await E2EBoot.settle(get_tree())


func test_a_shaken_unit_without_a_recovery_rule_does_not_roll(timeout := 120000) -> void:
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var p2 := _register(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	p2.is_shaken = true
	_hotseat_automatic()
	await _activate(p1)
	await _activate(p2)
	assert_int(_main.opr_army_manager.current_round) \
		.override_failure_message("step 2.6b — the round did not advance").is_equal(2)
	assert_bool(p2.is_shaken) \
		.override_failure_message("step 2.6b — a plain Shaken unit must stay Shaken (no recovery rule)") \
		.is_true()
	assert_int(_lines_with("recovers from Shaken") + _lines_with("stays Shaken")) \
		.override_failure_message("step 2.6b — a unit without the rule rolled a recovery") \
		.is_equal(0)
	await E2EBoot.settle(get_tree())


## one-core-beats 11.4: the hot-seat Automatic round start runs the core's beat order with its growth beat, so a per-round
## Growth rule ("Piercing Growth", gf Alien Hives) places its marker as at every other table. RED before the fix: the
## two-human round start had no growth beat and the counter stayed 0.
func test_a_growth_unit_ticks_at_the_hotseat_round_start(timeout := 120000) -> void:
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var p2 := _register(2, "Hive Warriors", Vector3(0.3, 0.0, 0.0), ["Piercing Growth"])
	p2.unit_properties["game_system"] = "gf"
	p2.unit_properties["faction_folder"] = "alien_hives"
	_hotseat_automatic()
	await _activate(p1)
	await _activate(p2)   # both spent -> round 2 begins; the round-start beats run
	assert_int(_main.opr_army_manager.current_round) \
		.override_failure_message("the round did not advance").is_equal(2)
	assert_int(int(p2.unit_properties.get("growth_piercing_growth", 0))) \
		.override_failure_message("the hot-seat round start placed no growth marker").is_equal(1)
	await E2EBoot.settle(get_tree())


## The first tray seed whose first die passes the 4+ recovery.
func _passing_seed() -> int:
	var rng := RandomNumberGenerator.new()
	for s in 1000:
		rng.seed = s
		if rng.randi_range(1, 6) >= 4:
			return s
	return -1


## A Shaken Battleborn grower that recovers at the round start: its growth marker for that round, by epoch.
func _grower_marker_after_recovery(epoch: int) -> Array:
	var keep := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var p1 := _register(1, "Rifles", Vector3(-0.3, 0.0, 0.0))
	var p2 := _register(2, "Hive Warriors", Vector3(0.3, 0.0, 0.0), ["Piercing Growth", "Battleborn"])
	p2.unit_properties["game_system"] = "gf"
	p2.unit_properties["faction_folder"] = "alien_hives"
	p2.is_shaken = true
	_hotseat_automatic()
	_main.seed_tray_rng(_passing_seed())
	await _activate(p1)
	await _activate(p2)   # both spent -> round 2 begins; recovery and growth run in the core's order
	AiActRecorder.rules_epoch = keep
	return [p2.is_shaken, int(p2.unit_properties.get("growth_piercing_growth", 0))]


## EPOCH_136_ROUND_START_ORDER (GF / AoF v3.6.0 p.13, the owner's order): from 136 the Shaken recovery runs before the
## growth sweep, so a grower that recovers gets its marker that round. RED before 136's order: growth swept it while
## still Shaken ("no marker this round").
func test_a_grower_that_recovers_gets_its_marker_at_epoch_136(timeout := 120000) -> void:
	var got := await _grower_marker_after_recovery(AiActRecorder.EPOCH_136_ROUND_START_ORDER)
	assert_bool(bool(got[0])).override_failure_message("the seeded recovery did not pass").is_false()
	assert_int(int(got[1])).override_failure_message("the recovered grower got no marker").is_equal(1)
	await E2EBoot.settle(get_tree())


## The old leg: below EPOCH_136_ROUND_START_ORDER the growth sweep ran first and skipped the still-Shaken grower.
func test_a_grower_that_recovers_gets_no_marker_below_epoch_136(timeout := 120000) -> void:
	var got := await _grower_marker_after_recovery(AiActRecorder.EPOCH_136_ROUND_START_ORDER - 1)
	assert_bool(bool(got[0])).override_failure_message("the seeded recovery did not pass").is_false()
	assert_int(int(got[1])).override_failure_message("below 136 the grower was swept while Shaken").is_equal(0)
	await E2EBoot.settle(get_tree())
