extends GdUnitTestSuite
## The deployment distance gates measure DEPLOYED units only. A unit still on its side tray (beside the table) is not
## on the battlefield: it is no "friendly unit" for "within 6\" of a friendly unit" and no "enemy unit" for "more than
## 12\" from enemy units". The player's path on the REAL main.tscn: the Ambush mission (catalog phases), the human is the
## attacker, the AI defender has placed its half; the attacker's first unit, placed legally in the open, is accepted.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const INCH := 0.0254
const TRAY_X := 1.02   # the side trays stand just off the 72" table's short edges (half width 0.9144 m)

var _runner: GdUnitSceneRunner
var _main: Node
var _deploy: RollOffFacade
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	_deploy = RollOffFacade.new(_main)
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)
	SoloHarness.instant(_main)


func after_test() -> void:
	SoloController.mission_reset("end", {})
	MissionCatalog.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _reg(u: GameUnit, cost: int) -> GameUnit:
	var opr := OPRApiClient.OPRUnit.new()
	opr.cost = cost
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _move(u: GameUnit, p: Vector3) -> void:
	for m in u.models:
		(m as ModelInstance).node.global_position = p


## Ambush: phase 1 the defender (AI) places half in its own zone; phase 2 the attacker places all, anywhere, over 12"
## from enemy units and within 6" of a friendly unit. The AI's tray stands beside the table at z = +0.2 m, where the
## attacker will stand.
func _start() -> Array:
	var ai_tray := Vector3(-TRAY_X, 0.0, 0.2)
	for i in range(4):
		_reg(E2EBoot.make_unit(_main, 2, "Ai%d" % i, [ai_tray + Vector3(0.0, 0.0, 0.03 * i)]), 100 - i * 10)
	var hu: Array = []
	for i in range(2):
		hu.append(_reg(E2EBoot.make_unit(_main, 1, "Hu%d" % i, [Vector3(TRAY_X, 0.0, -0.3 + 0.05 * i)]), 50))
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	_deploy.arm_mission("ambush")
	_deploy.set_solo_fsm({"phase": "side", "winner_is_ai": true, "human_turn": false, "human_out": false,
		"objectives": [], "blocked_normal": Callable(), "blocked_flying": Callable(), "seed": 5,
		"w": 1.8288, "d": 1.2192, "depth": 0.3048, "human_placed": {}, "outcome": []})
	await _deploy.begin_side(true)
	return hu


func test_the_attackers_first_unit_is_not_measured_against_its_own_tray() -> void:
	var hu := await _start()
	assert_int(int(_deploy.solo_fsm()["phase_i"])).override_failure_message("the defender's half is down").is_equal(1)
	assert_int(int(_deploy.solo_fsm()["phase_left"])).is_equal(2)
	# The table's centre line, far from every placed AI unit (the AI's own zone is the -Z band).
	_move(hu[0], Vector3(0.3, 0.0, 0.2))
	assert_str(_deploy.human_gate_violation(hu[0])).override_failure_message(
		"the first attacker unit is judged against the units still on its tray").is_empty()
	_deploy.human_done_one()
	assert_int(int(_deploy.solo_fsm()["phase_left"])).override_failure_message("the hand-over was refused").is_equal(1)


func test_the_enemys_tray_is_no_enemy_unit_for_the_12_inch_gate() -> void:
	var hu := await _start()
	# 0.25 m (9.8") from the AI's tray, over 12" from every AI unit on the table.
	_move(hu[0], Vector3(-TRAY_X + 0.25, 0.0, 0.2))
	assert_str(_deploy.human_gate_violation(hu[0])).override_failure_message(
		"the AI's tray counts as an enemy unit").is_empty()
	_deploy.human_done_one()
	assert_int(int(_deploy.solo_fsm()["phase_left"])).is_equal(1)
	# The gates still bite on the table: the second unit 3" from an AI unit that stands is refused.
	var ai_down: Array = (_main.solo_controller._deploy_alt.get("placed", []) as Array)
	assert_int(ai_down.size()).is_greater(0)
	var c: Vector3 = _main.solo_controller.unit_centre(ai_down[0])
	_move(hu[1], c + Vector3(0.0, 0.0, 3.0 * INCH))
	assert_str(_deploy.human_gate_violation(hu[1])).contains("from enemy units")
