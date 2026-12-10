extends GdUnitTestSuite
## The "Spotted" token from the player's side. Precision Spotter (army book, GF DAO Union 3.5.3, no page): "Once per activation,
## pick one enemy unit within 30" and in line of sight of this model and roll one die, on a 4+ place a marker on it. Friendly
## units may remove markers from their target before rolling to hit to get +X to hit rolls when attacking, where X is the number
## of removed markers." The rules core places and spends every marker now; the token on the marked unit follows the count where
## the core's delta lands (`CoreActivation._land_pools`): on with the first marker, off with the last.
## RED on main: the AI Spotter's markers land as a count only, the player's unit shows no token (8 of 8 seeds measured).
## Real: the main scene, NmlCore, the AI activation as the solo loop runs it, the token library. Constructed: a 3-model DAO Union
## Spotter squad with no gun and a 5-model rifle squad (AI), the player's 5-model squad 20" from the Spotters.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "dao_union", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []}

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
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main, true)
	CoreActivation._env = 1
	CoreActivation.reset_all(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _token(u: GameUnit) -> bool:
	return u.models.any(func(m: ModelInstance) -> bool: return m.has_marker("Spotted"))


## One AI activation of `unit`, as the solo loop runs it.
func _activate(unit: GameUnit) -> void:
	_main.solo_controller._peeked_unit = unit
	await SoloHarness.activate_one_ai(_main)
	_main.solo_controller._peeked_unit = null


## The AI's Spotters mark the player's squad: the token stands with the markers. The AI's Gunners then fire at it and remove
## every marker for the to-hit bonus: the token goes with the last one.
func test_the_spotted_token_follows_the_markers_the_core_places_and_spends(timeout := 180000) -> void:
	var marked_seeds := 0
	for s in 4:
		var spotters := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Spotters", "models": 3, "x_in": -10.0,
			"rules": ["Precision Spotter"]}, true), {"name": "Blade", "range_in": 0, "attacks": 1, "count": 3, "rules": []})
		var gunners := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Gunners", "models": 5, "x_in": -14.0}, true), RIFLE)
		var marked := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Marked", "models": 5, "x_in": 10.0}, true), RIFLE)
		_main.seed_tray_rng(s)
		await _activate(spotters)
		var placed := int(marked.unit_properties.get("spot_markers", 0))
		marked_seeds += 1 if placed > 0 else 0
		assert_bool(_token(marked)).override_failure_message("seed %d: %d marker(s) placed, token shown: %s" % [s, placed, _token(marked)]) \
			.is_equal(placed > 0)
		await _activate(gunners)
		var left := int(marked.unit_properties.get("spot_markers", 0))
		assert_bool(_token(marked)).override_failure_message("seed %d: %d of %d marker(s) left, token shown: %s" % [s, left, placed,
			_token(marked)]).is_equal(left > 0)
		Harness._free_units(_main, [spotters, gunners, marked])
		await _main.get_tree().process_frame
	assert_int(marked_seeds).override_failure_message("fixture: the Spotters never marked the squad").is_greater(0)
