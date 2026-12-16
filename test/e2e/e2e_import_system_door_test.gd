extends GdUnitTestSuite
## PLAN_GAME_SYSTEM_SWITCH step 7 over the real scenes/main.tscn: a list of another game system than the table's is refused at
## the real import handler (nothing stored, nothing spawned, one log line), a list of the table's own system imports.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _army(abbrev: String, army_name: String) -> OPRApiClient.OPRArmy:
	var a := OPRApiClient.OPRArmy.new()
	a.name = army_name
	a.game_system_abbrev = abbrev
	return a


func _refusals() -> int:
	var n := 0
	for e in _main.battle_log.entries():
		if str((e as Dictionary)["text"]).begins_with("Import refused: "):
			n += 1
	return n


func test_a_gf_list_is_refused_on_an_aofs_table_and_an_aofs_list_imports() -> void:
	assert_bool(_main.set_table_system("aofs", "P1")).is_true()
	var minis_before := get_tree().get_nodes_in_group("miniature").size()
	await _main._on_opr_army_imported(_army("gf", "Grim List"), 1, false)
	await E2EBoot.settle(get_tree())
	assert_bool(_main.opr_army_manager.armies.has(1)).override_failure_message("the refused list was stored").is_false()
	assert_int(get_tree().get_nodes_in_group("miniature").size()).is_equal(minis_before)
	assert_int(_refusals()).is_equal(1)
	assert_str(_main.opr_army_manager.table_system).is_equal("aofs")
	await _main._on_opr_army_imported(_army("aofs", "Skirmish List"), 1, false)
	await E2EBoot.settle(get_tree())
	assert_bool(_main.opr_army_manager.armies.has(1)).override_failure_message("the table's own system was refused").is_true()
	assert_int(_refusals()).is_equal(1)

class LocalLists extends OPRApiClient:
	func import_from_share_link(link: String) -> OPRArmy:
		var army := OPRArmy.new()
		army.name = link
		army.game_system_abbrev = "aof" if link == "Fantasy" else "gf"
		var unit := OPRUnit.new()
		unit.name = "Patrol"
		army.units.append(unit)
		return army


func test_recent_lists_only_remember_the_army_the_table_accepted() -> void:
	const PATH := "user://recent_table_admission_test.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	assert_bool(_main.set_table_system("gf", "P1")).is_true()
	var dialog: OPRImportDialog = _main.opr_import_dialog
	dialog.recent_path = PATH
	dialog.api_client = LocalLists.new()
	dialog.add_child(dialog.api_client)
	for i in 5:
		RecentArmyLists.remember({"link": "prior%d" % i}, PATH)
	var before := RecentArmyLists.load_all(PATH)
	dialog.share_link_input.text = "Fantasy"
	await dialog._on_fetch_from_link()
	dialog.import_btn.pressed.emit()
	await E2EBoot.settle(get_tree())
	assert_int(_refusals()).is_equal(1)
	assert_bool(_main.opr_army_manager.armies.has(1)).is_false()
	assert_array(RecentArmyLists.load_all(PATH)).is_equal(before)
	dialog.share_link_input.text = "Accepted"
	await dialog._on_fetch_from_link()
	dialog.import_btn.pressed.emit()
	await _runner.simulate_frames(12)
	assert_bool(_main.opr_army_manager.armies.has(1)).is_true()
	var recent := RecentArmyLists.load_all(PATH)
	assert_int(recent.size()).is_equal(5)
	assert_str(recent[0].link).is_equal("Accepted")
	assert_str(recent[1].link).is_equal("prior4")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
