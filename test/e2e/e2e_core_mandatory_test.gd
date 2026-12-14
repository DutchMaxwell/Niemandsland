extends GdUnitTestSuite
## AI designation through the Solo panel and import dialog.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const OFF := CoreLoadNotice.ENGINE_OFF_LINE

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	RulesAutomation.ui_enabled_override = true
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	CoreActivation.offer_override = -1
	RulesAutomation.ui_enabled_override = false
	RulesAutomation.ui_disabled_override = false
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _off_lines() -> int:
	var n := 0
	for e in _main.battle_log.entries():
		if str((e as Dictionary)["text"]) == OFF:
			n += 1
	return n


func test_the_ai_tick_is_refused_with_one_line() -> void:
	CoreActivation.offer_override = 0
	_main._on_solo_ai_toggled(true, 2)
	assert_bool(_main.solo_ai_slots.is_empty()).is_true()
	assert_int(_off_lines()).is_equal(1)


func test_the_ai_tick_works_with_the_core() -> void:
	CoreActivation.offer_override = 1
	_main._on_solo_ai_toggled(true, 2)
	assert_bool(_main.solo_ai_slots.has(2)).is_true()
	assert_int(_off_lines()).is_equal(0)


func test_untick_stays_possible_without_the_core() -> void:
	_main.solo_ai_slots = {2: true}   # a seat that was there before (a save, a peer)
	CoreActivation.offer_override = 0
	_main._on_solo_ai_toggled(false, 2)
	assert_bool(_main.solo_ai_slots.is_empty()).is_true()
	assert_int(_off_lines()).is_equal(0)


func test_an_import_with_the_ai_box_ticked_seats_the_ai_with_the_core() -> void:
	CoreActivation.offer_override = 1
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Synthetic"
	await _main._on_opr_army_imported(army, 2, true)
	assert_bool(_main.solo_ai_slots.has(2)).is_true()
	assert_int(_off_lines()).is_equal(0)
