extends GdUnitTestSuite
## gaps3 item 4: an AI Advance that left every model where it stood did not move. `execute_intent` reported `moved = true` for it (the
## action is not a Hold), while the core reads "not moving is Hold" from the placement (`activation::effective_kind`, the human drop floor
## 0.1 in) and volleys held: the table's volley took the moved reading (the "did not Hold" Indirect note, the per-model sight waiver and the
## overlay pick's `held` flag) that the core's did not. `execute_intent` now reports a no-move Advance / Rush as not moved, so both sides
## read the same. Real: the main scene, NmlCore, `execute_intent`, the AI volley body. Constructed: two plain units, the shooter on its own
## objective (a goal at its own centre makes the planner's Advance zero inches long).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}
const GUN := {"name": "Rifle", "range_in": 24, "attacks": 3, "count": 5, "rules": ["Indirect"]}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_saved: int


func before_test() -> void:
	_epoch_saved = AiActRecorder.rules_epoch
	# Pre-157 snapshot pin: below EPOCH_157_INDIRECT_DECLARED_HOLD a zero-move Advance keeps Hold Indirect.
	AiActRecorder.rules_epoch = 156
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.start(_main, [1, 2], 1)
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_saved
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## Walk toward a distant goal or stand on the objective, then resolve the seeded volley.
func _advance(walk: bool, seed: int) -> Dictionary:
	CoreActivation.reset_all(_main)
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "models": 5, "x_in": -6.0}, true), GUN)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "models": 5, "x_in": 6.0}, true), {})
	var sc: SoloController = _main.solo_controller
	_main._solo_core_ai_h = CoreActivation.capture(_main)
	var goal: Vector3 = sc.unit_centre(att) + (Vector3(8.0 * 0.0254, 0.0, 0.0) if walk else Vector3.ZERO)
	var report := {"unit": att, "action": AiDecision.Action.ADVANCE, "can_shoot": true}
	sc.execute_intent({"unit": att, "action": AiDecision.Action.ADVANCE, "target": foe, "goal": goal, "band_in": 6.0, "to_objective": true,
		"enemy_dist_in": 12.0, "shoot_range_in": 24.0, "shoot": true, "source": "ai"}, report)
	# The walking control skips the animation that stamps the executed move before shooting.
	if not sc.last_move_paths.is_empty():
		att.unit_properties["moved_round"] = _main.opr_army_manager.current_round
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	_main.seed_tray_rng(seed)
	await _main._run_ai_shooting(report)
	_main.battle_log.entry_added.disconnect(tap)
	var out := {"moved": bool(report["moved"]), "lines": lines, "paths": sc.last_move_paths.size()}
	if int(_main._solo_core_ai_h) != 0:
		sc._core_node_ready().release(int(_main._solo_core_ai_h))
		_main._solo_core_ai_h = 0
	Harness._free_units(_main, [att, foe])
	await get_tree().process_frame
	return out


func _said(r: Dictionary, needle: String) -> bool:
	return (r["lines"] as Array).any(func(l: Variant) -> bool: return str(l).contains(needle))


## Five models fire three dice each at 4+. Seeds 3, 4 and 5 give 10, 8 and 11 hits.
## Five saves in each case leave only seed 4 with survivors and a morale check.
# Snapshot pin: volley logs read on main at 573e44137 (docs/adr/0005-snapshot-pins.md).
const VOLLEY_LINES := {
	3: [
		"COMBAT|Att fires at Def",
		"COMBAT|AI (Att): 6 6 6 5 5 4 4 4 4 4 3 2 1 1 1 → 10 hits (4+)",
		"COMBAT|Att fires Rifle at Def — 10 hits",
		"COMBAT|Def saves on 4+",
		"COMBAT|AI (Def) defends: 6 6 5 5 4 3 3 3 3 1 → 5 blocks (4+)",
		"COMBAT|Def takes 5 wounds (0/5)",
		"COMBAT|Def destroyed",
	],
	4: [
		"COMBAT|Att fires at Def",
		"COMBAT|AI (Att): 6 5 5 4 4 4 4 4 3 3 2 2 2 1 1 → 8 hits (4+)",
		"COMBAT|Att fires Rifle at Def — 8 hits",
		"COMBAT|Def saves on 4+",
		"COMBAT|AI (Def) defends: 6 6 5 4 4 3 3 3 → 5 blocks (4+)",
		"COMBAT|Def takes 3 wounds (2/5)",
		"COMBAT|Def loses 3 models (2/5)",
		"COMBAT|AI (Def): 2 → failed (4+)",
		"COMBAT|Def fails morale — Shaken",
	],
	5: [
		"COMBAT|Att fires at Def",
		"COMBAT|AI (Att): 6 6 6 6 6 6 6 5 5 4 4 2 2 1 1 → 11 hits (4+)",
		"COMBAT|Att fires Rifle at Def — 11 hits",
		"COMBAT|Def saves on 4+",
		"COMBAT|AI (Def) defends: 6 5 5 5 4 3 3 3 2 1 1 → 5 blocks (4+)",
		"COMBAT|Def takes 5 wounds (0/5)",
		"COMBAT|Def destroyed",
	],
}


@warning_ignore('unused_parameter')
func test_an_advance_that_left_every_model_in_place_fires_as_stationary(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	for seed in [3, 4, 5]:
		var core := await _advance(false, seed)
		assert_int(int(core["paths"])).override_failure_message("the fixture must plan a zero move: %s" % str(core)).is_equal(0)
		assert_bool(bool(core["moved"])).override_failure_message("seed %d: the planner calls a zero Advance moved" % seed).is_false()
		assert_bool(_said(core, "did not Hold")).override_failure_message("seed %d: a unit that stood still did not Hold: %s" % [seed, str(core["lines"])]).is_false()
		assert_array(core["lines"]).override_failure_message("seed %d: stationary volley differs from the frozen log" % seed).is_equal(VOLLEY_LINES[seed])
		assert_bool(_said(core, "Att fires Rifle at Def")).override_failure_message("seed %d: the core's volley fired: %s" % [seed, str(core["lines"])]).is_true()
	var walked := await _advance(true, 3)
	assert_bool(bool(walked["moved"])).override_failure_message("control: an Advance that walked is moved").is_true()
	assert_int(int(walked["paths"])).is_greater(0)
	assert_bool(_said(walked, "did not Hold")).override_failure_message("control: a moved Indirect unit says it did not Hold").is_true()


## Choose the goal. The planner, the movement report and the log in the activation body run as in play.
class ObjectiveController extends SoloController:
	var foe: GameUnit
	var declared: int
	var walk: bool

	func _act(unit: GameUnit, _start: Dictionary = {}) -> Dictionary:
		var goal := unit_centre(unit) + (Vector3(4.0 * 0.0254, 0, 0) if walk else Vector3.ZERO)
		var report := {"unit": unit, "target": foe, "action": declared, "to_objective": true, "shoot": false, "can_shoot": false}
		execute_intent({"unit": unit, "action": declared, "target": foe, "goal": goal, "band_in": 6.0,
			"to_objective": true, "enemy_dist_in": 12.0, "source": "ai"}, report)
		return report


func test_the_log_calls_a_stationary_move_a_hold(declared: int, walk: bool, epoch: int, expected: String, test_parameters := [
	[AiDecision.Action.ADVANCE, false, 199, "holds its position"],
	[AiDecision.Action.RUSH, false, 199, "holds its position"],
	[AiDecision.Action.ADVANCE, true, 199, "advances (→ an objective)"],
	[AiDecision.Action.ADVANCE, false, 198, "advances (→ an objective)"],
]) -> void:
	AiActRecorder.rules_epoch = epoch
	var sc := ObjectiveController.new()
	_main.add_child(sc)
	sc.setup(_main.opr_army_manager, _main.network_manager, _main.movement_range_controller)
	_main.solo_controller = sc
	SoloHarness.start(_main, [2])
	sc.declared = declared
	sc.walk = walk
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "models": 1, "x_in": -6.0}, true), {})
	sc.foe = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "models": 1, "x_in": 6.0}, true), {})
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main, att)
	_main.battle_log.entry_added.disconnect(tap)
	assert_bool(sc.last_move_paths.is_empty()).is_equal(not walk)
	assert_array(lines).contains(["MOVEMENT|%s %s" % [att.get_name(), expected]])
	Harness._free_units(_main, [att, sc.foe])
