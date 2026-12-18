extends GdUnitTestSuite
## E2E - Load Game inside a running game replaces the table, and with it the previous table's guided-deployment
## prompt and presented unit card (acceptance 0.3.16). Both stayed on screen after the load; End activation on the
## stale card sent a unit the rules core no longer knew ("refused ... UnknownUnit"). Real: main.tscn, its guided
## deployment, unit dock, save and in-game load path; constructed: the two armies' units and the save file.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const ReserveFacade := preload("res://test/support/reserve_facade.gd")
const SAVE := "user://load_inside_game_stale_ui_test.nml"
const TRAY_P2 := Vector3(1.2, 0.0, 0.3)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _f: RollOffFacade


func before_test() -> void:
	CoreActivation.offer_override = 1   # the offered solo flow, as e2e_roll_off_button_test
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.instant(_main)
	_f = RollOffFacade.new(_main)


func after_test() -> void:
	CoreActivation.offer_override = -1
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_f = null


func _reg(pid: int, unit_name: String, at: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at, at + Vector3(0.03, 0.0, 0.0)])
	var opr := OPRApiClient.OPRUnit.new()
	opr.cost = 100
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func test_a_load_inside_a_game_clears_the_deployment_prompt_and_the_old_card(timeout := 120000) -> void:
	var mine := _reg(1, "Rifles", -TRAY_P2)
	_reg(2, "Raiders", TRAY_P2)
	_f.tick_ai(2)
	await _f.press_start_deployment()
	await E2EBoot.settle(get_tree())
	assert_bool(ReserveFacade.prompt_open(_main)).override_failure_message("no deployment prompt to go stale").is_true()
	_main.unit_dock.present_unit(mine)
	await E2EBoot.settle(get_tree())
	assert_object(_main.unit_dock.get_presented_unit()).is_same(mine)
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_main, SAVE)
	await E2EBoot.settle(get_tree())
	await get_tree().create_timer(0.4).timeout   # the card's slide-out
	assert_bool(ReserveFacade.prompt_open(_main)) \
		.override_failure_message("the previous table's deployment prompt survived the load").is_false()
	var shown: GameUnit = _main.unit_dock.get_presented_unit()
	assert_bool(shown == mine) \
		.override_failure_message("the previous table's unit card survived the load").is_false()
	assert_bool(shown == null or _main.opr_army_manager.get_all_game_units().has(shown)).is_true()
