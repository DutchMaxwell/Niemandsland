extends GdUnitTestSuite
## one-core-beats DOOR-1b: the Surprise Attack bursts the table used to roll by hand (a human bearer the core did not resolve, an
## AI bearer the core did not take, a refused core call) go through `CoreActivation.run_surprise` -> `NmlCore.step_surprise`: the
## core's latch, automatic pick, burst dice, saves and wounds. Real: the main scene, NmlCore, the tray, the battle log.
## Constructed: a gf alien_hives bearer with "Surprise Attack(2)" and a three-model Defense 6 foe (a hit shows as a table loss).
## RED on main: `CoreActivation.run_surprise` does not exist (the table's `_solo_apply_surprise_attack` rolled it).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "alien_hives", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const SEEDS := 6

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
	SoloHarness.auto_saves(_main)
	CoreActivation._env = 1


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, x_in: float, rules: Array, models := 1, defense := 4) -> GameUnit:
	return ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": unit_name, "x_in": x_in, "rules": rules,
		"models": models, "defense": defense}, true), RIFLE)


## One `run_surprise` of `bearer`: the dice the tray threw, the battle-log lines, the core runs it counted.
func _burst(bearer: GameUnit, seed_n: int) -> Dictionary:
	_main.seed_tray_rng(seed_n)
	var dice: Array = []
	var lines: Array = []
	var roll := func(_total: int) -> void: dice.append(SoloHarness.tray_roll(_main))
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.dice_roller_control.roll_finnished.connect(roll)
	_main.battle_log.entry_added.connect(tap)
	var runs := CoreActivation.surprise_core_runs
	await CoreActivation.run_surprise(_main, bearer)
	await E2EBoot.settle(get_tree(), 4)
	_main.dice_roller_control.roll_finnished.disconnect(roll)
	_main.battle_log.entry_added.disconnect(tap)
	return {"dice": dice, "lines": lines, "runs": CoreActivation.surprise_core_runs - runs,
		"burst": lines.filter(func(l: String) -> bool: return l.begins_with("Surprise Attack:")).size(),
		"used": bool(bearer.unit_properties.get("surprise_attack_used", false))}


func _said_alive(lines: Array, who: String, all: int) -> int:
	var said := lines.filter(func(l: String) -> bool: return l.contains("%s loses " % who) or l.ends_with("%s destroyed" % who))
	if said.is_empty():
		return all
	var last := str(said[-1])
	return 0 if last.ends_with(" destroyed") else int(last.get_slice("(", 1).get_slice("/", 0))


## R6 / R8: an AI bearer and a human bearer, each 4" from a foe: the core runs the burst once (2 dice at 2+), says it once,
## lands the latch, and the table's foe equals the core's loss lines.
@warning_ignore('unused_parameter')
func test_the_core_runs_a_table_site_burst_once_and_lands_it(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var hits := 0
	for pid in [2, 1]:
		for s in SEEDS:
			var bearer := _unit(pid, "Lurker", 0.0, ["Surprise Attack(2)"])
			var foe := _unit(3 - pid, "Foe", 4.0, [], 3, 6)
			var r := await _burst(bearer, s)
			var why := "player %d seed %d: %s %s" % [pid, s, r["dice"], r["lines"]]
			assert_int(int(r["runs"])).override_failure_message(why).is_equal(1)
			assert_int((r["dice"] as Array).count("2@2")).override_failure_message(why).is_equal(1)
			assert_int(int(r["burst"])).override_failure_message(why).is_equal(1)
			assert_bool(bool(r["used"])).override_failure_message(why).is_true()
			assert_int(foe.get_alive_count()).override_failure_message(why).is_equal(_said_alive(r["lines"], "Foe", 3))
			hits += 3 - foe.get_alive_count()
			for u in [bearer, foe]:
				_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
	assert_int(hits).override_failure_message("no seed cost the foe a model: the landing was never checked").is_greater(0)


## The automatic pick (sim.rs `surprise_strike`, the table's old `surprise_attack_pick`): of two foes in range the one with the
## most living models takes the burst, whichever was found first. Small (2 models) is made first, on the other side of the bearer.
@warning_ignore('unused_parameter')
func test_the_burst_picks_the_foe_with_the_most_living_models(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var hits := 0
	for s in SEEDS:
		var bearer := _unit(2, "Lurker", 0.0, ["Surprise Attack(2)"])
		var small := _unit(1, "Small", 3.0, [], 2, 6)
		var big := _unit(1, "Big", -4.0, [], 5, 6)
		var r := await _burst(bearer, s)
		var why := "seed %d: %s %s" % [s, r["dice"], r["lines"]]
		assert_int(int(r["burst"])).override_failure_message(why).is_equal(1)
		assert_int(small.get_alive_count()).override_failure_message(why).is_equal(2)
		assert_int(big.get_alive_count()).override_failure_message(why).is_equal(_said_alive(r["lines"], "Big", 5))
		hits += 5 - big.get_alive_count()
		for u in [bearer, small, big]:
			_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
	assert_int(hits).override_failure_message("no seed cost the big foe a model: the pick was never checked").is_greater(0)


## R2 + the latch: no enemy within 6" -> no die, no line, the latch burns (D19 (a)); a second call (the bearer's later activation)
## with a foe now in range does nothing.
@warning_ignore('unused_parameter')
func test_the_latch_burns_without_a_target_and_never_fires_again(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var bearer := _unit(2, "Lurker", 0.0, ["Surprise Attack(2)"])
	_unit(1, "Far", 40.0, [], 3, 6)
	var first := await _burst(bearer, 0)
	assert_bool(bool(first["used"])).override_failure_message("%s" % [first]).is_true()
	assert_int((first["dice"] as Array).size() + int(first["burst"])).override_failure_message("%s" % [first]).is_equal(0)
	var near := _unit(1, "Near", 3.0, [], 3, 6)
	var second := await _burst(bearer, 1)
	assert_int((second["dice"] as Array).size() + int(second["burst"]) + int(second["runs"])).override_failure_message("%s" % [second]).is_equal(0)
	assert_int(near.get_alive_count()).is_equal(3)
