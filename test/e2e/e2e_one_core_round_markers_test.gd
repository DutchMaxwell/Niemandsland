extends GdUnitTestSuite
## E2E proof that mission-marker round end (secret reveals for both human and AI attackers, relic
## pickup, destructible markers + demolition VP) and end-of-game winner verdicts (`end_verdict` /
## `winner_side`) resolve through `NmlCore` rather than the GDScript table helpers.
## Real: scenes/main.tscn, NmlCore GDExtension, SoloController, TerrainOverlay, BattleLog.
## Constructed: minimal deterministic units and markers.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const IN2M := 0.0254
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const SIDE := {"models": 1, "quality": 4, "defense": 4, "tough": 1, "x_in": 0.0, "z_in": 0.0,
	"z_step_in": 1.2, "rules": [], "game_system": "gf", "faction_folder": "robot_legions"}

var _runner: GdUnitSceneRunner
var _main: Node = null
var _root_before: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.solo_controller.ai_slot = 2
	_main.solo_controller.human_slot = 1
	_main.solo_controller.game_rounds = 4
	_main.battle_log.clear()
	SoloController.mission_reset("end", {})
	RoundHarness.reset_round_state(_main)
	_main.terrain_overlay.update_objectives([], [])
	_clear_units()


func after_test() -> void:
	SoloController.mission_reset("end", {})
	if is_instance_valid(_main):
		RoundHarness.reset_round_state(_main)
		_clear_units()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	await E2EBoot.settle(get_tree())


func _clear_units() -> void:
	var army: OPRArmyManager = _main.opr_army_manager
	for id in army.game_units.keys():
		var u: GameUnit = army.game_units[id]
		for m in u.models:
			if is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.queue_free()
	army.game_units.clear()


func test_secret_markers_reveal_and_pick_up_relic_for_both_human_and_ai_attacker(timeout := 120000) -> void:
	# Test both attacker=1 (human) and attacker=2 (AI — exercises unmasked viewer=0 capture).
	for att in [1, 2]:
		_clear_units()
		_main.battle_log.clear()
		RoundHarness.clear_controller(_main)
		SoloHarness.controller(_main)
		_main.solo_controller.ai_slot = 2
		_main.solo_controller.human_slot = 1
		_main.solo_controller.game_rounds = 4
		_main.opr_army_manager.current_round = 1
		SoloController.mission_reset("extract", {}, [
			{"secret": "", "revealed": false},
			{"secret": "relic", "revealed": false, "carry": true, "carried_by": ""},
		])
		SoloController.mission_roles = {"attacker": att, "defender": 3 - att}
		_main.terrain_overlay.update_objectives([Vector3.ZERO, Vector3(IN2M, 0, 0)], [0, 0])
		var u: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": att, "name": "Raider", "x_in": 0.0}, true), RIFLE)
		var lines: Array = []
		var on_entry := func(e: Dictionary) -> void: lines.append(str(e["text"]))
		_main.battle_log.entry_added.connect(on_entry)
		var h: int = RoundHarness.core_round_end(_main)
		_main.battle_log.entry_added.disconnect(on_entry)
		assert_int(h).override_failure_message("core declined secret markers (attacker=%d)" % att).is_not_equal(0)
		RoundHarness.release_core_handle(_main, h)
		assert_bool(bool(SoloController.mission_markers[0]["revealed"])).is_true()
		assert_bool(bool(SoloController.mission_markers[0].get("destroyed", false))).is_true()
		assert_bool(bool(SoloController.mission_markers[1]["revealed"])).is_true()
		assert_str(str(SoloController.mission_markers[1]["carried_by"])).is_equal(u.unit_id)
		assert_int(_main.terrain_overlay.get_objective_owner(0)).is_equal(0)
		assert_int(_main.terrain_overlay.get_objective_owner(1)).is_equal(att)
		assert_array(lines).is_equal([
			"Secret marker 1 revealed by Raider: empty",
			"Secret marker 2 revealed by Raider: RELIC",
			"Relic picked up by Raider",
			"Objective 2 seized by P%d" % att,
		])
		assert_int(RoundHarness.core_live_handles(_main)).is_equal(0)
	await E2EBoot.settle(get_tree())


func test_destructible_markers_and_demolition_vp_resolve_through_core(timeout := 120000) -> void:
	SoloController.mission_reset("round_vp", {"mode": "demolition"}, [
		{"owned_by": 1, "destructible": true, "destroyed": false},
		{"owned_by": 2, "destructible": true, "destroyed": false},
	])
	_main.terrain_overlay.update_objectives([Vector3(-20.0 * IN2M, 0, 0), Vector3(0, 0, 0)], [1, 2])
	ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Sapper", "x_in": 0.0}, true), RIFLE)
	var lines: Array = []
	var on_entry := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(on_entry)
	var h: int = RoundHarness.core_round_end(_main)
	_main.battle_log.entry_added.disconnect(on_entry)
	assert_int(h).override_failure_message("core declined destructible markers").is_not_equal(0)
	RoundHarness.release_core_handle(_main, h)
	assert_bool(bool(SoloController.mission_markers[0]["destroyed"])).is_false()
	assert_bool(bool(SoloController.mission_markers[1]["destroyed"])).is_true()
	assert_int(int(SoloController.mission_markers[1].get("destroyed_seq", 0))).is_equal(1)
	assert_int(int(SoloController.mission_destroy_seq[0])).is_equal(1)
	assert_array(SoloController.mission_vp).is_equal([1, 0])
	assert_array(lines).is_equal([
		"Objective 2 seized by P1",
		"Mission marker of P2 DESTROYED by P1 (round 1)",
		"Mission VP after round 1: P1 1 — P2 0",
	])
	assert_int(RoundHarness.core_live_handles(_main)).is_equal(0)
	await E2EBoot.settle(get_tree())


## The core counts two sides. On a co-op table side 2 is the computer and seat 2 a person: every line of the round end names the
## side that holds or scores. On a table without co-op the sides are the two players, letter for letter as before.
func test_the_round_end_names_the_side_and_not_a_seat(
	coop: bool, person: int, computer: int, ours: String, theirs: String,
	test_parameters := [
		[true, 2, 3, "your side", "NACHTMAHR"],
		[false, 1, 2, "P1", "P2"],
	]
) -> void:
	_main.solo_coop_table = coop
	_main.solo_ai_slots = {computer: true}
	_main.solo_controller.ai_slot = computer
	assert_bool(_main.is_coop_table()).is_equal(coop)
	SoloController.mission_reset("round_vp", {"mode": "demolition"}, [
		{"owned_by": 1, "destructible": true, "destroyed": false},
		{"owned_by": 2, "destructible": true, "destroyed": false},
	])
	_main.terrain_overlay.update_objectives([Vector3(-20.0 * IN2M, 0, 0), Vector3(0, 0, 0)], [1, 2])
	ParityTable._make_unit(_main, SIDE.merged({"player": person, "name": "Sapper", "x_in": 0.0}, true), RIFLE)
	ParityTable._make_unit(_main, SIDE.merged({"player": computer, "name": "Raider", "x_in": -20.0}, true), RIFLE)
	var lines: Array = []
	var on_entry := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(on_entry)
	var h: int = RoundHarness.core_round_end(_main)
	_main.battle_log.entry_added.disconnect(on_entry)
	assert_int(h).override_failure_message("the core refused the round end").is_not_equal(0)
	RoundHarness.release_core_handle(_main, h)
	_main.solo_coop_table = false
	assert_array(_main.terrain_overlay.get_objective_owners()).is_equal([2, 1])
	assert_array(lines).is_equal([
		"Objective 1 seized by %s" % theirs,
		"Objective 2 seized by %s" % ours,
		"Mission marker of %s DESTROYED by %s (round 1)" % [ours, theirs],
		"Mission marker of %s DESTROYED by %s (round 1)" % [theirs, ours],
		"Mission VP after round 1: %s %d — %s %d" % [ours, SoloController.mission_vp[0], theirs, SoloController.mission_vp[1]],
	])
	await E2EBoot.settle(get_tree())


func test_end_verdict_and_winner_side_route_through_core_for_all_modes(timeout := 120000) -> void:
	# Role mission `extract`: attacker P1 carries relic within 6" of edge -> core header initializes & returns p1.
	SoloController.mission_reset("extract", {}, [{"carry": true, "carried_by": ""}])
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	_main.terrain_overlay.update_objectives([Vector3(33.0 * IN2M, 0, 0)], [0])
	ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Guard", "x_in": 0.0}, true), RIFLE)
	assert_bool(RoundHarness.core_header_done(_main)).is_false()
	assert_str(_main.solo_controller.end_verdict([0], 0, 1)).is_equal("p1")
	assert_bool(RoundHarness.core_header_done(_main)).override_failure_message("end_verdict bypassed NmlCore").is_true()
	assert_int(RoundHarness.core_live_handles(_main)).is_equal(0)

	# Role mission `escort`: mobile marker in defender zone (deploy_edge=1, z=-18") -> defender P2.
	SoloController.mission_reset("escort", {}, [{"mobile": true, "deploy_edge": 1}])
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	_main.terrain_overlay.update_objectives([Vector3(0, 0, -18.0 * IN2M)], [0])
	assert_str(SoloController.winner_side(_main.solo_controller, [0], 0, 1)).is_equal("p2")
	assert_int(RoundHarness.core_live_handles(_main)).is_equal(0)

	# Controller-less `winner_side(null, ...)`: sabotage, round_vp, objective majority, surviving models.
	SoloController.mission_reset("sabotage", {}, [
		{"owned_by": 1, "destroyed": true}, {"owned_by": 2, "destroyed": false},
	])
	assert_str(SoloController.winner_side(null, [], 1, 1)).is_equal("p2")

	SoloController.mission_reset("round_vp", {})
	SoloController.mission_vp = [7, 4]
	assert_str(SoloController.winner_side(null, [2, 2], 1, 1)).is_equal("p1")

	SoloController.mission_reset("end", {})
	assert_str(SoloController.winner_side(null, [1, 2, 2], 5, 1)).is_equal("p2")
	assert_str(SoloController.winner_side(null, [], 3, 1)).is_equal("p1")
	await E2EBoot.settle(get_tree())
