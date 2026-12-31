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
		"w": 1.8288, "d": 1.2192, "human_placed": {}, "outcome": []})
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


## Co-op: two people play one side, and the mission measures from the units of the side, whichever seat each of them has. The
## computer keeps its distance from both armies too.
func test_the_units_of_both_partners_count_in_every_seat_order() -> void:
	var sc: SoloController = _main.solo_controller
	_main.solo_coop_table = true
	for ai: int in [3, 2, 1]:
		var seats := [1, 2, 3].filter(func(s: int) -> bool: return s != ai)
		_main.solo_ai_slots = {ai: true}
		sc.ai_slot = ai
		sc.human_slot = seats[0]
		var note := "computer on seat %d: " % ai
		var mine := _reg(E2EBoot.make_unit(_main, seats[0], "Mine%d" % ai, [Vector3.ZERO]), 50)
		var far := _reg(E2EBoot.make_unit(_main, seats[0], "Far%d" % ai, [Vector3(TRAY_X, 0.0, 0.0)]), 50)
		var partner := _reg(E2EBoot.make_unit(_main, seats[1], "Partner%d" % ai, [Vector3(4.0 * INCH, 0.0, 0.0)]), 50)
		_deploy.set_solo_fsm({"phases": [], "phase_gates": {"min_from_enemy_in": 12, "max_from_friend_in": 6}})
		# The partner's unit stands: it is the side's first, so the next one has to stand within 6" of it.
		_move(mine, Vector3(-20.0 * INCH, 0.0, 0.0))
		assert_str(_deploy.human_gate_violation(mine)).override_failure_message(
			note + "the partner's unit was not seen, so this one passed as the first of the side").contains("of a friendly unit")
		# 4" from the partner's unit and 24" from the own one.
		_move(far, Vector3(-24.0 * INCH, 0.0, 0.0))
		_move(mine, Vector3.ZERO)
		assert_str(_deploy.human_gate_violation(mine)).override_failure_message(
			note + "a unit beside the partner's is refused").is_empty()
		assert_str(_deploy.human_gate_violation(partner)).override_failure_message(
			note + "the partner's own unit is refused").is_empty()
		# The computer places a unit whose mission keeps it more than 12" from the enemy; the objective stands beside the partner's.
		_move(far, Vector3(TRAY_X, 0.0, 0.0))
		_move(mine, Vector3(TRAY_X, 0.0, 0.1))
		_move(partner, Vector3(0.0, 0.0, -18.0 * INCH))
		var foe := _reg(E2EBoot.make_unit(_main, ai, "Foe%d" % ai, [Vector3(-TRAY_X, 0.0, 0.0)]), 50)
		sc.deploy_army(Rect2(-36.0 * INCH, -24.0 * INCH, 72.0 * INCH, 12.0 * INCH), [Vector2(0.0, -18.0 * INCH)], Callable(), Callable(), 11,
			{"min_from_enemy_in": 12})
		var at: Vector3 = (foe.models[0] as ModelInstance).node.global_position
		assert_float(absf(at.x)).override_failure_message(note + "the computer's unit was not placed").is_less(36.0 * INCH)
		assert_float(Vector2(at.x, at.z + 18.0 * INCH).length() / INCH).override_failure_message(
			note + "the computer stands beside the partner's unit").is_greater(12.0)
		for u: GameUnit in [mine, far, partner, foe]:
			_main.opr_army_manager.game_units.erase(u.unit_id)
