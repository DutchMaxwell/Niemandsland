extends GdUnitTestSuite
## "Start Deployment" pressed a second time re-applied the armed mission before any guard looked at the
## game: during the guided deployment a double click wiped the Attack & Defend roles, and a press in the
## middle of the battle set the mission VP back to 0, returned captured markers to neutral and opened a
## new roll-off. The press is now refused once the battle runs, and ignored while a deployment runs.
## Real: scenes/main.tscn and the real handler; the roles mission is a synthetic catalog entry, as in
## e2e_mission_roles_test.gd.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _f: RollOffFacade


func before_test() -> void:
	CoreActivation.offer_override = 1   # the offered solo flow, as e2e_deploy_needs_a_tick_test
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.instant(_main)
	MissionCatalog._catalog()["roles_fixture"] = {"name": "Roles Fixture", "family": "attack_defend", "rounds": 6,
		"scoring": "end", "deployment": "front_line", "roles": true, "attacker_points_factor": 1.25,
		"markers": {"count": 1, "placement": "table_centre"}}
	SoloHarness.start(_main, [2])   # NACHTMAHR plays P2: the guided deployment is on offer
	_f = RollOffFacade.new(_main)
	_f.arm_mission("roles_fixture")


func after_test() -> void:
	CoreActivation.offer_override = -1
	SoloController.mission_reset("end", {})
	MissionCatalog.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_f = null


## The mission ledger mid-game: VP 3 : 1, marker 1 held by P1, marker 2 by P2, P1 attacks.
func _mission_mid_game() -> void:
	SoloController.mission_reset("end", {}, [{"owned_by": 1}, {"owned_by": 2}])
	SoloController.mission_vp = [3, 1]
	SoloController.mission_roles = {"attacker": 1, "defender": 2}


func _owners() -> Array:
	var out: Array = []
	for m in SoloController.mission_markers:
		out.append(int((m as Dictionary).get("owned_by", 0)))
	return out


func test_a_press_mid_battle_leaves_the_mission_and_the_deployment_alone(timeout := 120000) -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	_f.set_solo_fsm({"phase": "done"})   # the guided deployment finished, round 1 began
	_mission_mid_game()
	await _f.press_start_deployment()
	assert_that(SoloController.mission_vp).override_failure_message(
		"the press mid-battle reset the mission VP to %s" % [SoloController.mission_vp]).is_equal([3, 1])
	assert_that(_owners()).override_failure_message(
		"the press mid-battle returned captured markers: owners %s" % [_owners()]).is_equal([1, 2])
	assert_that(SoloController.mission_roles).override_failure_message(
		"the press mid-battle wiped the roles: %s" % [SoloController.mission_roles]).is_equal({"attacker": 1, "defender": 2})
	assert_str(_f.solo_phase()).override_failure_message(
		"the press mid-battle opened a new deployment (phase '%s')" % _f.solo_phase()).is_equal("done")
	assert_str(_f.toast_text()).override_failure_message("no toast says why the press did nothing") \
		.contains("battle is running")


func test_a_second_press_during_the_roll_off_keeps_the_roles(timeout := 120000) -> void:
	assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message("fixture: deployment").is_true()
	_f.set_solo_fsm({"phase": "rolloff"})   # the first press opened the roll-off
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	await _f.press_start_deployment()
	assert_that(SoloController.mission_roles).override_failure_message(
		"a second press during deployment wiped the roles: %s" % [SoloController.mission_roles]) \
		.is_equal({"attacker": 1, "defender": 2})
	assert_str(_f.solo_phase()).is_equal("rolloff")


func test_a_fresh_table_after_a_finished_deployment_still_deploys(timeout := 120000) -> void:
	# A finished deployment left behind on a cleared table (back in deployment) must not block the next game.
	assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message("fixture: deployment").is_true()
	_f.set_solo_fsm({"phase": "done"})
	await _f.press_start_deployment()
	assert_str(_f.solo_phase()).override_failure_message("the next game's Start Deployment was refused").is_equal("rolloff")
	await E2EBoot.settle(get_tree())
