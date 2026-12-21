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


func _preview_texts(dialog: OPRImportDialog) -> Array:
	var labels := dialog.army_preview.find_children("*", "Label", true, false)
	return labels.map(func(l: Node) -> String: return (l as Label).text)


func _preview_army(abbrev: String, army_name: String, book_version: String) -> OPRApiClient.OPRArmy:
	var army := _army(abbrev, army_name)
	army.game_system = GameSystem.label(abbrev)
	army.book_version = book_version
	var unit := OPRApiClient.OPRUnit.new()
	unit.name = "Squad"
	army.units.append(unit)
	return army


## The preview names the core rules separately from the list's Army Forge book, so AoF: Regiments
## (3.5.1 core in this release) never reads as if the build plays the 3.6.1 book.
func test_aofr_preview_names_core_351_and_book_361_and_warns() -> void:
	assert_bool(_main.set_table_system("aofr", "P1")).is_true()
	var dialog: OPRImportDialog = _main.opr_import_dialog
	dialog._preview_army = _preview_army("aofr", "Goblin Regiments", "3.6.1")
	dialog._show_loaded()
	dialog._update_preview()
	var texts := _preview_texts(dialog)
	assert_array(texts).override_failure_message("the aofr preview does not name its core: %s" % [texts]).contains(["Core 3.5.1"])
	assert_array(texts).override_failure_message("the aofr preview does not name the book: %s" % [texts]).contains(["Book 3.6.1"])
	var joined := "\n".join(texts)
	assert_str(joined).override_failure_message("the aofr preview has no rules warning: '%s'" % joined).contains(
		"Army Forge serves 3.6.1 books, this build plays the 3.5.1 core rules")


## GFF and AoFS play the 3.6.1 core: their preview shows Core 3.6.1 + Book 3.6.1 and no warning.
func test_gff_and_aofs_previews_name_core_361_with_book_361_and_no_warning() -> void:
	for system: String in ["gff", "aofs"]:
		assert_bool(_main.set_table_system(system, "P1")).is_true()
		var dialog: OPRImportDialog = _main.opr_import_dialog
		dialog._preview_army = _preview_army(system, "Skirmish Squad", "3.6.1")
		dialog._show_loaded()
		dialog._update_preview()
		var texts := _preview_texts(dialog)
		assert_array(texts).override_failure_message(
			"the %s preview does not name its core: %s" % [system, texts]).contains(["Core 3.6.1"])
		assert_array(texts).override_failure_message(
			"the %s preview does not name the book: %s" % [system, texts]).contains(["Book 3.6.1"])
		assert_str("\n".join(texts)).override_failure_message(
			"a 3.6.1 book on %s must be silent: %s" % [system, texts]).not_contains("Army Forge serves")


func test_gf_preview_names_core_361_with_book_361_and_no_warning() -> void:
	assert_bool(_main.set_table_system("gf", "P1")).is_true()
	var dialog: OPRImportDialog = _main.opr_import_dialog
	dialog._preview_army = _preview_army("gf", "Battle Brothers", "3.6.1")
	dialog._show_loaded()
	dialog._update_preview()
	var texts := _preview_texts(dialog)
	assert_array(texts).override_failure_message("the GF preview does not name its core: %s" % [texts]).contains(["Core 3.6.1"])
	assert_array(texts).override_failure_message("the GF preview does not name the book: %s" % [texts]).contains(["Book 3.6.1"])
	assert_str("\n".join(texts)).override_failure_message("a 3.6.1 book on GF must be silent: %s" % [texts]).not_contains(
		"Army Forge serves")


## The preview itself names a list/table system mismatch and refuses the import there, not only as
## a short toast after the click.
func test_preview_warns_about_a_list_table_system_mismatch() -> void:
	assert_bool(_main.set_table_system("aofs", "P1")).is_true()
	var dialog: OPRImportDialog = _main.opr_import_dialog
	dialog._preview_army = _preview_army("gf", "Grim List", "3.6.1")
	dialog._show_loaded()
	dialog._update_preview()
	var texts := _preview_texts(dialog)
	var joined := "\n".join(texts)
	assert_str(joined).override_failure_message("the preview does not name the mismatched systems: '%s'" % joined).contains(
		"This list is for Grimdark Future, this table plays Age of Fantasy: Skirmish")
	assert_bool(dialog.import_btn.disabled).override_failure_message(
		"the preview still offers Import army for a mismatched list").is_true()
