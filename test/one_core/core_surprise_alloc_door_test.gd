extends GdUnitTestSuite
## D-PAR1 for the core's Surprise Attack burst (OpenSpec one-core-beats, task 3.4): "a pick that belongs to a human player is asked of
## the player through the core, not decided by it". The table's burst (`_solo_apply_surprise_attack` -> `_solo_apply_wounds`) opens the
## owner's #172 prompt ("CLICK a model per wound") wherever the allocation matters. The core's burst asks the same owner: the door
## probes `wound_alloc:<bearer>:<target>:surprise` (`CoreActivation.surprise_alloc_probes`), the core asks it after the burst's saves,
## and the clicked models take the wounds.
## Real: the main scene (not batch), NmlCore, the AI body's seams for a Hold with no shot (`SoloHarness.ai_core_activation`), the
## radial End of a hotseat activation, the owner's prompt. Constructed: a gf alien_hives bearer with "Surprise Attack(6)" 4 in from a
## human unit of five Tough(3) models (Defense 4, so most bursts wound).
## RED before this fix: the core landed the burst by its own casualty order and asked nobody (0 prompts on every seed).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SEEDS := 6
const SURPRISE_DICE_SEED := 4100   # the hotseat case's global dice stream, per seed (see the case)
const PICK := 2   # the model the owner clicks (the core's own order does not start there: the control case pins it)
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _foe: GameUnit
var _asks := 0
var _clicks := 0
var _click_n := 0   # clicks on PICK per prompt before the right-click


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	CoreActivation._env = 1
	CoreActivation.ai_runs = 0
	_asks = 0
	_main.battle_log.entry_added.connect(func(e: Dictionary) -> void:
		if str(e.get("text", "")).contains("CLICK a model per wound"):
			_asks += 1
			_clicks = 0)
	var timer := Timer.new()
	timer.wait_time = 0.05
	_main.add_child(timer)
	timer.timeout.connect(func() -> void:
		if _foe != null and SoloHarness.wound_pick(_main, _foe, PICK if _clicks < _click_n else -1):
			_clicks += 1)
	timer.start()


func after_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	CoreActivation._hotseat_env = -1
	_foe = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(player: int, unit_name: String, x_in: float, rules: Array, models: int, tough: int, defense := 4) -> GameUnit:
	var u := ParityTable._make_unit(_main, {"player": player, "name": unit_name, "models": models, "x_in": x_in, "z_step_in": 1.2,
		"quality": 3, "defense": defense, "tough": tough, "game_system": "gf", "faction_folder": "alien_hives", "rules": rules}, RIFLE)
	for m in u.models:
		(m as ModelInstance).node.set_meta("model_instance", m)
	return u


func _wounds(u: GameUnit) -> int:
	var n := 0
	for m in u.models:
		n += int((m as ModelInstance).wounds_current) if (m as ModelInstance).is_alive else 0
	return n


## What one burst did to `_foe`: the wounds it took, the owner's prompts, and whether PICK took a wound.
func _outcome(w0: int, asks0: int) -> Dictionary:
	var m := _foe.models[PICK] as ModelInstance
	return {"took": w0 - _wounds(_foe), "asks": _asks - asks0, "picked_hurt": not m.is_alive or int(m.wounds_current) < int(m.wounds_max)}


## The AI bearer's activation through the core: a Hold with no shot, the burst alone (the body's seams, solo vs the human seat 1).
func _ai_burst(seed_n: int, clicks: int) -> Dictionary:
	var att := _unit(2, "Att", -2.0, ["Surprise Attack(6)"], 3, 1)
	_foe = _unit(1, "Def", 2.0, [], 5, 3)
	_click_n = clicks
	var w0 := _wounds(_foe)
	var asks0 := _asks
	var runs := CoreActivation.ai_runs
	_main.seed_tray_rng(seed_n)
	_main.solo_controller.last_move_paths = []
	var report := {"unit": att, "target": null, "action": AiDecision.Action.HOLD, "moved": false, "can_shoot": false}
	var act: Dictionary = await SoloHarness.ai_core_activation(_main, att, report, CoreActivation.capture(_main, true), null, [])
	var out := _outcome(w0, asks0).merged({"takes": bool(act["takes"]), "ran": CoreActivation.ai_runs - runs,
		"used": bool(att.unit_properties.get("surprise_attack_used", false))})
	Harness._free_units(_main, [att, _foe])
	_foe = null
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame
	return out


func _ai_setup() -> void:
	CoreSlice.path_override = CoreSlice.DENY_PATH
	CoreSlice.reset_cache()
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)


## The AI bearer's burst on a human unit whose allocation matters, 6 seeds: the core takes the activation and fires the burst, and
## every burst that wounds asks the owner once; the owner clicks PICK three times and right-clicks, and PICK takes the wounds.
@warning_ignore('unused_parameter')
func test_the_core_burst_asks_the_human_owner_and_lands_the_picks(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	_ai_setup()
	var wounded := 0
	for s in SEEDS:
		var r := await _ai_burst(s, 3)
		var why := "seed %d: %s" % [s, r]
		assert_bool(bool(r["takes"]) and bool(r["used"])).override_failure_message("not taken or no latch, " + why).is_true()
		assert_int(int(r["ran"])).override_failure_message("the core did not run, " + why).is_equal(1)
		if int(r["took"]) > 0:
			wounded += 1
			assert_int(int(r["asks"])).override_failure_message("the owner was not asked, " + why).is_equal(1)
			assert_bool(bool(r["picked_hurt"])).override_failure_message("the clicked model took no wound, " + why).is_true()
		else:
			assert_int(int(r["asks"])).override_failure_message("asked with nothing to place, " + why).is_equal(0)
	assert_int(wounded).override_failure_message("no seed's burst wounded the foe").is_greater(0)


## Control: the owner right-clicks at once (no pick). The burst still asks, and the core's own order lands the wounds; it never
## starts at PICK, so the case above shows the owner's clicks, not the core's order.
@warning_ignore('unused_parameter')
func test_a_right_click_leaves_the_core_order_which_spares_the_pick(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	_ai_setup()
	var wounded := 0
	for s in SEEDS:
		var r := await _ai_burst(s, 0)
		if int(r["took"]) > 0:
			wounded += 1
			assert_int(int(r["asks"])).override_failure_message("seed %d: not asked %s" % [s, r]).is_equal(1)
			assert_bool(bool(r["picked_hurt"])).override_failure_message("seed %d: the core's order reached PICK %s" % [s, r]).is_false()
	assert_int(wounded).is_greater(0)


## Hotseat: a human bearer's End goes through the core, whose burst lands on the OTHER human's unit. That owner is asked too, and the
## clicked model takes the wounds (on main the table never landed these wounds at all). A burst of 6 dice wounds on these seeds.
func test_the_core_burst_at_a_hotseat_end_asks_the_other_player(seed_n: int, test_parameters := [[0], [1], [2]]) -> void:
	if not ClassDB.class_exists("NmlCore"):
		return
	CoreActivation._hotseat_env = 1
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	_main.solo_ai_slots = {}
	SoloHarness.fresh_hotseat_turn(_main)
	SoloHarness.controller(_main)
	SoloHarness.turn_token(_main, 1)
	var bearer := _unit(1, "Lurker", -2.0, ["Surprise Attack(6)"], 1, 1)
	_unit(1, "Second", -6.0, [], 1, 1)
	_foe = _unit(2, "Foe", 2.0, [], 5, 3, 6)
	_click_n = 3
	var w0 := _wounds(_foe)
	_main.seed_tray_rng(seed_n)
	# The burst rolls the PHYSICAL tray (batch off): its throw reads the global RNG, never `_tray_rng`. Seed that stream
	# here too, so the dice do not depend on what an earlier suite left in it (CI slice order: a suite that seeds it).
	seed(SURPRISE_DICE_SEED + seed_n)
	var taken: bool = CoreActivation.is_core_unit(_main, bearer)
	var opened: bool = await E2EBoot.start_activation(_main, bearer)
	await _main.radial_menu_controller._toggle_activation({"game_unit": bearer})
	await E2EBoot.settle(get_tree(), 8)
	var r := _outcome(w0, 0)
	var why := "seed %d: %s" % [seed_n, r]
	assert_bool(taken and opened and bearer.is_activated).override_failure_message("not taken or not ended, " + why).is_true()
	assert_bool(bool(bearer.unit_properties.get("surprise_attack_used", false))).override_failure_message("no latch, " + why).is_true()
	assert_int(int(r["took"])).override_failure_message("fixture: the burst did not wound, " + why).is_greater(0)
	assert_int(int(r["asks"])).override_failure_message("the other player was not asked, " + why).is_equal(1)
	assert_bool(bool(r["picked_hurt"])).override_failure_message("the clicked model took no wound, " + why).is_true()
