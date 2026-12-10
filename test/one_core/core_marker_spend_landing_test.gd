extends GdUnitTestSuite
## The marker pools the rules core alone writes land without a core/table split when an AI volley spends them.
## Precision Spotter (army book, GF DAO Union 3.5.3, no page): "Friendly units may remove markers from their target before rolling
## to hit to get +X to hit rolls when attacking, where X is the number of removed markers." Precision Tag reads the same.
## The core places these markers (R5) and spends them (the table's spend left with #3566), so a landed count that differs
## from the table's is the core's own write, not a split.
## RED on main: an AI shooter with no pre-attack beat (`_beat_actor` null) that spends the markers push_errors
## "land_delta: Marked.spot_markers differs (table 2, core 0)"; the count lands.
## Real: the main scene, NmlCore, the AI activation as the solo loop runs it. Constructed: a 5-model rifle squad (AI) and the
## player's 5-model squad 12" away carrying 2 markers.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "dao_union", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []}
const SEEDS := 3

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


## The AI's Gunners (no pre-attack beat) activate as the solo loop runs them and fire at the player's squad carrying 2 markers
## of `pool`: the core spends them (all Spotter markers; one Tag token per volley under rules 3.6). Returns per seed the
## markers left and the land_delta errors of that activation.
func _spend(pool: String) -> Array:
	var out: Array = []
	for s in SEEDS:
		var gunners := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Gunners", "models": 5, "x_in": -6.0}, true), RIFLE)
		var marked := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Marked", "models": 5, "x_in": 6.0}, true), RIFLE)
		marked.unit_properties[pool] = 2
		_main.seed_tray_rng(s)
		var log := ErrLogger.new()
		OS.add_logger(log)
		_main.solo_controller._peeked_unit = gunners
		await SoloHarness.activate_one_ai(_main)
		_main.solo_controller._peeked_unit = null
		OS.remove_logger(log)
		out.append({"seed": s, "left": int(marked.unit_properties.get(pool, 0)),
			"errs": Array(log.errs).filter(func(e: String) -> bool: return e.contains("land_delta"))})
		Harness._free_units(_main, [gunners, marked])
		await _main.get_tree().process_frame
	return out


func _assert_spent_without_split(pool: String, runs: Array) -> void:
	for run in runs:
		assert_int(int(run["left"])).override_failure_message("%s seed %d: the volley did not spend the markers (%d left)" % [
			pool, run["seed"], run["left"]]).is_less(2)
		assert_array(run["errs"]).override_failure_message("%s seed %d: land_delta splits %s" % [pool, run["seed"], run["errs"]]) \
			.is_empty()


func test_an_ai_volley_spends_the_spotter_markers_without_a_split(timeout := 180000) -> void:
	_assert_spent_without_split("spot_markers", await _spend("spot_markers"))


func test_an_ai_volley_spends_the_tag_markers_without_a_split(timeout := 180000) -> void:
	_assert_spent_without_split("tag_markers", await _spend("tag_markers"))
