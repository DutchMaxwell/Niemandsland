extends GdUnitTestSuite
## An Attack & Defend phase zone is judged like every deployment zone: every base fully within it (the core's
## deploy_break, base edge; GF / AoF 3.6 "placing one unit each within 12" of their table edge"). A unit whose centre
## stands in the phase zone but whose base hangs over its edge is refused and stays owed; moved fully inside it counts.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const INCH := 0.0254
const TRAY := Vector3(5.0, 0.0, 0.0)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	MissionCatalog._catalog()["phase_fixture"] = {"name": "Phase Fixture", "family": "attack_defend", "rounds": 6,
		"scoring": "end", "deployment": "front_line", "roles": true,
		"deploy_phases": [["defender", "half", "centre_disc_12"], ["attacker", "all", "edge_band_12"],
			["defender", "rest", "anywhere"]],
		"markers": {"count": 1, "placement": "table_centre"}}
	SoloHarness.start(_main)
	SoloHarness.instant(_main)


func after_test() -> void:
	SoloController.mission_reset("end", {})
	MissionCatalog.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _reg(u: GameUnit, cost: int = 0) -> GameUnit:
	var opr := OPRApiClient.OPRUnit.new()
	opr.cost = cost
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _move(u: GameUnit, p: Vector3) -> void:
	for m in u.models:
		(m as ModelInstance).node.global_position = p


func test_a_base_hanging_over_the_phase_zone_edge_is_refused() -> void:
	var f := RollOffFacade.new(_main)
	for i in range(3):
		_reg(E2EBoot.make_unit(_main, 2, "Ai%d" % i, [TRAY]), 100 - i * 10)
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	f.arm_mission("phase_fixture")
	f.set_solo_fsm({"phase": "side", "winner_is_ai": true, "human_turn": false, "human_out": false,
		"objectives": [], "blocked_normal": Callable(), "blocked_flying": Callable(), "seed": 5,
		"w": 1.8288, "d": 1.2192, "human_placed": {}, "outcome": []})
	var h1 := _reg(E2EBoot.make_unit(_main, 1, "Hu1", [TRAY]))
	_reg(E2EBoot.make_unit(_main, 1, "Hu2", [TRAY]))
	await f.begin_side(true)
	assert_int(int(f.solo_fsm()["phase_left"])).is_equal(2)
	# The 12" band's inner edge is z = -12": the centre 0.1" inside it, the base over the edge.
	_move(h1, Vector3(0.0, 0.0, -12.1 * INCH))
	assert_str(f.phase_zone_violation(h1)).override_failure_message("a base over the phase zone's edge was admitted") \
		.contains("fully inside")
	f.human_done_one()
	assert_int(int(f.solo_fsm()["phase_left"])).override_failure_message("refused: still owes 2").is_equal(2)
	_move(h1, Vector3(0.0, 0.0, -14.0 * INCH))
	assert_str(f.phase_zone_violation(h1)).is_empty()
	f.human_done_one()
	assert_int(int(f.solo_fsm()["phase_left"])).is_equal(1)
