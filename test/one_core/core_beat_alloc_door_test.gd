extends GdUnitTestSuite
## D-PAR1 for the core's wounding pre-attack beats (SPEC_BEATS DOOR-1 rev2, Option A): Breath Attack and Storm Attack land their
## wounds on a HUMAN defender through the owner's pick, as the Surprise burst does (`core_surprise_alloc_door_test.gd`). The door
## probes `wound_alloc:<bearer>:<target>:breath` / `:storm:<k>` (`CoreActivation.surprise_alloc_probes`), the core asks after the
## saves, and the clicked model takes the wounds. An AI-owned defender is never probed: the core's casualty order lands there.
## Real: the main scene, NmlCore, the AI body's seams for a Hold with no shot (`SoloHarness.ai_core_activation`), the owner's prompt.
## Constructed: the bearer 4 in from a human unit of five Tough(3) models (Defense 4).
## RED before rev2: the core landed Breath / Storm wounds by its own casualty order and asked nobody (0 prompts on every seed).
## Planted fault P9: drop the breath / storm tails from `surprise_alloc_probes` -> 0 prompts.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SEEDS := 6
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


func _unit(player: int, unit_name: String, x_in: float, rules: Array, models: int, tough: int, defense := 4, faction := "alien_hives") -> GameUnit:
	var u := ParityTable._make_unit(_main, {"player": player, "name": unit_name, "models": models, "x_in": x_in, "z_step_in": 1.2,
		"quality": 3, "defense": defense, "tough": tough, "game_system": "gf", "faction_folder": faction, "rules": rules}, RIFLE)
	for m in u.models:
		(m as ModelInstance).node.set_meta("model_instance", m)
	return u


func _wounds(u: GameUnit) -> int:
	var n := 0
	for m in u.models:
		n += int((m as ModelInstance).wounds_current) if (m as ModelInstance).is_alive else 0
	return n


## What one beat did to `_foe`: the wounds it took, the owner's prompts, and whether PICK took a wound.
func _outcome(w0: int, asks0: int) -> Dictionary:
	var m := _foe.models[PICK] as ModelInstance
	return {"took": w0 - _wounds(_foe), "asks": _asks - asks0, "picked_hurt": not m.is_alive or int(m.wounds_current) < int(m.wounds_max)}


func _ai_setup() -> void:
	CoreSlice.path_override = CoreSlice.DENY_PATH
	CoreSlice.reset_cache()
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)


## The AI bearer's activation through the core: a Hold with no shot, the beat alone.
func _ai_beat(rule: String, faction: String, seed_n: int, clicks: int) -> Dictionary:
	var att := _unit(2, "Att", -2.0, [rule], 3, 1, 4, faction)
	_foe = _unit(1, "Def", 2.0, [], 5, 3)
	_click_n = clicks
	var w0 := _wounds(_foe)
	var asks0 := _asks
	var runs := CoreActivation.ai_runs
	_main.seed_tray_rng(seed_n)
	_main.solo_controller.last_move_paths = []
	var probes: Array = CoreActivation.surprise_alloc_probes(_main, att, [])
	var report := {"unit": att, "target": null, "action": AiDecision.Action.HOLD, "moved": false, "can_shoot": false}
	if CoreActivation.carries_beat(att):
		report["core_beats"] = true   # the body's beats guard: the beat is the core call's (main.gd `_solo_activate_one_ai_body`)
	var act: Dictionary = await SoloHarness.ai_core_activation(_main, att, report, CoreActivation.capture(_main, true), null, [])
	var out := _outcome(w0, asks0).merged({"takes": bool(act["takes"]), "ran": CoreActivation.ai_runs - runs, "probes": probes})
	Harness._free_units(_main, [att, _foe])
	_foe = null
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame
	return out


## Breath Attack and Storm of War on a human unit whose allocation matters, 6 seeds each: the core takes the activation, every beat
## that wounds asks the owner, and the clicked model takes the wounds.
@warning_ignore('unused_parameter')
func test_breath_and_storm_ask_the_human_owner_and_land_the_picks(timeout := 900000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	_ai_setup()
	for row in [["Breath Attack", "alien_hives", ":breath"], ["Storm of War", "daemons_of_war", ":storm:0"]]:
		var wounded := 0
		for s in SEEDS:
			var r := await _ai_beat(row[0], row[1], s, 3)
			var why := "%s seed %d: %s" % [row[0], s, r]
			assert_bool(bool(r["takes"])).override_failure_message("not taken, " + why).is_true()
			assert_int(int(r["ran"])).override_failure_message("the core did not run, " + why).is_equal(1)
			assert_bool((r["probes"] as Array).any(func(id: Variant) -> bool: return str(id).ends_with(row[2]))) \
				.override_failure_message("no %s probe, %s" % [row[2], why]).is_true()
			if int(r["took"]) > 0:
				wounded += 1
				assert_int(int(r["asks"])).override_failure_message("the owner was not asked, " + why).is_greater_equal(1)
				assert_bool(bool(r["picked_hurt"])).override_failure_message("the clicked model took no wound, " + why).is_true()
			else:
				assert_int(int(r["asks"])).override_failure_message("asked with nothing to place, " + why).is_equal(0)
		assert_int(wounded).override_failure_message("%s: no seed wounded the foe" % row[0]).is_greater(0)


## An AI-owned defender is never probed (the core's casualty order lands there): a human bearer of each wounding beat facing an AI
## unit probes nothing; facing a human unit (hotseat-style both human) it probes the beat's ids.
func test_an_ai_defender_is_never_probed() -> void:
	_ai_setup()
	for row in [["Breath Attack", "alien_hives"], ["Storm of War", "daemons_of_war"], ["Crossing Attack(2)", "high_elf_fleets"],
			["Surprise Attack(6)", "alien_hives"]]:
		var bearer := _unit(1, "Bearer", -2.0, [row[0]], 3, 1, 4, row[1])
		var ai_foe := _unit(2, "AiFoe", 2.0, [], 5, 3)
		assert_array(CoreActivation.surprise_alloc_probes(_main, bearer, [])).override_failure_message(
			"%s: an AI defender was probed" % row[0]).is_empty()
		var ai_bearer := _unit(2, "AiBearer", -6.0, [row[0]], 3, 1, 4, row[1])
		var ids: Array = CoreActivation.surprise_alloc_probes(_main, ai_bearer, [])
		assert_bool(ids.any(func(id: Variant) -> bool: return str(id).begins_with("wound_alloc:%s:" % ai_bearer.unit_id))) \
			.override_failure_message("%s: the human defender was not probed: %s" % [row[0], ids]).is_true()
		Harness._free_units(_main, [bearer, ai_foe, ai_bearer])
		await _main.get_tree().process_frame
