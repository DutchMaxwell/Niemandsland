extends GdUnitTestSuite
## The offer predicate and the loaded switch. Missing-core startup refusal lives in core_required_test.gd.

const MainScript := preload("res://scripts/main.gd")
const L := RulesAutomation.Level


func before_test() -> void:
	RulesAutomation.ui_enabled_override = true


func after_test() -> void:
	CoreActivation.offer_override = -1
	RulesAutomation.ui_enabled_override = false


func _main() -> Node:
	var m: Node = MainScript.new()
	m.opr_army_manager = auto_free(OPRArmyManager.new())
	m.battle_log = auto_free(BattleLog.new())
	m.next_round_btn = Button.new()
	var box := VBoxContainer.new()
	box.add_child(m.next_round_btn)
	m.rules_panel_box = VBoxContainer.new()
	box.add_child(m.rules_panel_box)
	auto_free(box)
	add_child(box)
	auto_free(m)
	return m


func _lines(m: Node, needle: String) -> int:
	var n := 0
	for e in m.battle_log.entries():
		if str((e as Dictionary)["text"]).contains(needle):
			n += 1
	return n


func test_the_offer_follows_the_class_table_unless_the_seam_stands_in() -> void:
	assert_bool(CoreActivation.engine_offered()).is_equal(ClassDB.class_exists("NmlCore"))
	CoreActivation.offer_override = 0
	assert_bool(CoreActivation.engine_offered()).is_false()
	CoreActivation.offer_override = 1
	assert_bool(CoreActivation.engine_offered()).is_true()


func test_the_automatic_switch_works_with_the_core() -> void:
	CoreActivation.offer_override = 1
	var m := _main()
	assert_bool(m.set_rules_automation(L.AUTOMATIC, "P1")).is_true()
	assert_int(m.opr_army_manager.rules_automation).is_equal(L.AUTOMATIC)
	assert_int(_lines(m, CoreLoadNotice.ENGINE_OFF_LINE)).is_equal(0)
