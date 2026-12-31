extends GdUnitTestSuite
## Offline against the computer: while the guided deployment runs, the box "AI plays P2" stays ticked, so the computer still has
## its units to place. And a roll-off that Clear Table interrupted changes nothing in the deployment that is started after it.
## Real: scenes/main.tscn, the Solo panel's box, the Deploy and roll-off buttons' own handlers, Clear Table. Constructed: the
## units, and the step the deployment is in.

const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const WayIn := preload("res://test/support/coop_wayin_facade.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const DEPLOYMENT := OPRArmyManager.GamePhase.DEPLOYMENT
const PLAYING := OPRArmyManager.GamePhase.PLAYING

var _t: SkirmishTable
var _main: Node


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## P1 against the computer in seat 2, before the deployment.
func _table() -> void:
	if _t == null:
		_t = await SkirmishTable.boot(self, "S")
		_main = _t.main
	for seat: int in [1, 2]:
		var army := OPRApiClient.OPRArmy.new()
		army.name = "Army%d" % seat
		_main.opr_army_manager.armies[seat] = army   # the Solo panel has a box for every army
		_t.unit("gf", seat, "Unit%d" % seat, 1, 1, 60.0, 10.0 * seat)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = DEPLOYMENT


## The player takes the tick off the computer's box in the Solo panel.
func _untick() -> void:
	WayIn.refresh_solo_panel(_main)
	var box := WayIn.find_ai_plays_checkbox(_main, 2)
	assert_bool(box.button_pressed).is_true()
	box.button_pressed = false
	await E2EBoot.settle(get_tree(), 4)


func test_the_box_stays_ticked_while_the_guide_runs(step: String,
		_test_parameters := [["rolloff"], ["rolling"], ["side"], ["main"], ["scout"]]) -> void:
	await _table()
	var zone := Rect2(Vector2(-0.9, 0.3), Vector2(1.8, 0.3))
	assert_int(_main.solo_controller.deploy_begin(zone, [], Callable(), Callable(), 7)).is_equal(1)
	Facade.set_deploy_fsm(_main, {"phase": step, "human_turn": true, "human_out": false})
	await _untick()
	assert_array(_main.solo_ai_slots.keys()).override_failure_message("the computer lost its seat").is_equal([2])
	assert_int(_main.solo_controller.deploy_pending()).override_failure_message("the computer has nothing left to place").is_equal(1)
	assert_str(Facade.toast_text(_main)).contains("Computer seats are locked once deployment starts.")
	assert_bool(WayIn.find_ai_plays_checkbox(_main, 2).button_pressed).override_failure_message("the box shows no computer").is_true()


## Before the deployment, after it, and in a battle that began while the guide was still open, the box is free as before.
func test_the_box_is_free_while_no_guide_runs(when: String, _test_parameters := [["before"], ["after"], ["battle"]]) -> void:
	await _table()
	if when != "before":
		Facade.set_deploy_fsm(_main, {"phase": "done" if when == "after" else "main", "human_turn": true, "human_out": false})
	if when == "battle":
		_main.opr_army_manager.game_phase = PLAYING
	await _untick()
	assert_dict(_main.solo_ai_slots).is_empty()


## Clear Table in the first or the second pause of the roll-off, then two armies and Start Deployment again.
func test_an_old_roll_changes_nothing_in_the_next_deployment(wait_s: float, _test_parameters := [[0.2], [0.8]]) -> void:
	await _table()
	Facade.set_normal_pace(_main)
	SoloHarness.instant(_main, false)
	Facade.start_deploy_pressed(_main)
	Facade.deploy_panel_btn1(_main).pressed.emit()
	await get_tree().create_timer(wait_s).timeout
	assert_str(str(Facade.deploy_fsm(_main).get("phase"))).is_equal("rolling")
	var computer_rolls := _t.count("Deployment roll-off: NACHTMAHR rolls")
	assert_int(computer_rolls).is_equal(0 if wait_s < 0.6 else 1)
	await ReplacedTable.clear_table(_main)
	await _table()
	Facade.start_deploy_pressed(_main)
	var next := Facade.deploy_fsm(_main)
	assert_str(str(next.get("phase"))).is_equal("rolloff")
	await get_tree().create_timer(1.5).timeout
	assert_dict(Facade.deploy_fsm(_main)).override_failure_message("the old roll wrote into the new deployment").is_equal(next)
	assert_int(_t.count("Deployment roll-off: NACHTMAHR rolls")).override_failure_message("the old roll went on").is_equal(computer_rolls)
