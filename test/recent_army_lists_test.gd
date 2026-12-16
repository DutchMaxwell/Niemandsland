extends GdUnitTestSuite
## Step 51.1: the store of the recent army lists (sheet 04). Red before: there is no RecentArmyLists.

const PATH := "user://recent_lists_test.cfg"


func after_test() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))


func _entry(i: int) -> Dictionary:
	return {"link": "https://army-forge.onepagerules.com/share?id=L%d" % i, "name": "List %d" % i, "system": "gf", "points": 1000 + i}


func test_six_links_leave_five_newest_first() -> void:
	for i in 6:
		RecentArmyLists.remember(_entry(i), PATH)
	var lists := RecentArmyLists.load_all(PATH)
	assert_int(lists.size()).is_equal(5)
	assert_str(str(lists[0].name)).is_equal("List 5")
	assert_str(str(lists[4].name)).is_equal("List 1")
	assert_int(int(lists[0].points)).is_equal(1005)


func test_a_repeated_link_is_stored_once_on_top() -> void:
	for i: int in [1, 2, 1]:
		RecentArmyLists.remember(_entry(i), PATH)
	var lists := RecentArmyLists.load_all(PATH)
	assert_array(lists.map(func(e: Dictionary) -> String: return str(e.name))).is_equal(["List 1", "List 2"])


func test_a_broken_file_reads_as_empty() -> void:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	f.store_string("[recent\nlists = {{{ not a list")
	f.close()
	assert_array(RecentArmyLists.load_all(PATH)).is_empty()


func test_an_import_remembers_its_list() -> void:
	var dlg := OPRImportDialog.new()
	dlg.recent_path = PATH
	add_child(dlg)
	await get_tree().process_frame
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Iron Vanguard"
	army.game_system_abbrev = "gf"
	army.points = 2000
	dlg._preview_army = army
	dlg.share_link_input.text = "https://army-forge.onepagerules.com/share?id=IRON"
	dlg._preview_link = dlg.share_link_input.text
	dlg.import_btn.disabled = false
	dlg.import_btn.pressed.emit()
	var lists := RecentArmyLists.load_all(PATH)
	assert_int(lists.size()).is_equal(1)
	if lists.size() == 1:
		assert_str(str(lists[0].link)).is_equal("https://army-forge.onepagerules.com/share?id=IRON")
		assert_str(str(lists[0].system)).is_equal("gf")
	dlg.queue_free()


class StubClient extends OPRApiClient:
	var asked: Array = []

	func import_from_share_link(link: String) -> OPRArmy:
		asked.append(link)
		return null


## Step 51.2 (sheet 04): three stored lists show three rows with their tag and points; Load puts the stored link into
## the field and loads it (fresh, through the client); no stored list, no section (red before: no section at all).
func test_the_import_shows_the_recent_lists_and_load_fetches_one() -> void:
	for i in 3:
		RecentArmyLists.remember(_entry(i), PATH)
	var dlg := OPRImportDialog.new()
	dlg.recent_path = PATH
	add_child(dlg)
	dlg.hide()
	await get_tree().process_frame
	var stub := StubClient.new()
	dlg.api_client = stub
	dlg.add_child(stub)
	dlg.show()
	await get_tree().process_frame
	var section := dlg.find_child("RecentLists", true, false) as Control
	assert_object(section).override_failure_message("no recent lists").is_not_null()
	if section == null:
		dlg.queue_free()
		return
	var texts: Array = section.find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text)
	assert_array(texts).contains(["RECENT LISTS", "List 2", "List 1", "List 0", "GF", "1002 PTS"])
	var load_buttons := section.find_children("*", "Button", true, false).filter(func(b: Node) -> bool: return (b as Button).text == "Load")
	assert_int(load_buttons.size()).is_equal(3)
	(load_buttons[0] as Button).pressed.emit()
	await get_tree().process_frame
	assert_str(dlg.share_link_input.text).is_equal(str(_entry(2).link))
	assert_array(stub.asked).is_equal([str(_entry(2).link)])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	dlg.hide()
	dlg.show()
	assert_bool(section.visible).override_failure_message("a section without lists").is_false()
	dlg.queue_free()


class PreviewClient extends OPRApiClient:
	func import_from_share_link(link: String) -> OPRArmy:
		var army := OPRArmy.new()
		army.name = "Army " + link
		army.game_system_abbrev = "gf"
		army.units.append(OPRUnit.new())
		return army


func _loaded_sheet() -> OPRImportDialog:
	var dlg := OPRImportDialog.new()
	dlg.recent_path = PATH
	add_child(dlg)
	dlg.api_client = PreviewClient.new()
	dlg.add_child(dlg.api_client)
	dlg.show()
	dlg.share_link_input.text = "First"
	dlg.fetch_btn.pressed.emit()
	assert_bool(dlg.import_btn.disabled).is_false()
	return dlg


func test_a_link_edit_retires_the_preview_and_only_a_fresh_load_enters_history() -> void:
	var dlg := _loaded_sheet()
	var imports: Array = []
	dlg.army_imported.connect(func(army, _seat, _ai): imports.append(army.name))
	dlg.share_link_input.text = "Second"
	dlg.share_link_input.text_changed.emit("Second")
	assert_bool(dlg.import_btn.disabled).is_true()
	assert_bool(dlg.army_preview.visible).is_false()
	assert_str(dlg.link_status_label.text).is_empty()
	dlg.import_btn.pressed.emit()
	assert_array(imports).is_empty()
	assert_array(RecentArmyLists.load_all(PATH)).is_empty()
	dlg.fetch_btn.pressed.emit()
	dlg.import_btn.pressed.emit()
	assert_array(imports).is_equal(["Army Second"])
	var history := RecentArmyLists.load_all(PATH)
	assert_int(history.size()).is_equal(1)
	if history.size() == 1:
		assert_str(history[0].link).is_equal("Second")
		assert_str(history[0].name).is_equal("Army Second")
	dlg.queue_free()


func test_programmatic_link_change_cannot_import_the_previous_list() -> void:
	var dlg := _loaded_sheet()
	# Like assigning clipboard text, setting LineEdit.text does not emit text_changed.
	dlg.share_link_input.text = "Second"
	dlg.import_btn.pressed.emit()
	assert_bool(dlg.visible).is_true()
	assert_bool(dlg.import_btn.disabled).is_true()
	assert_array(RecentArmyLists.load_all(PATH)).is_empty()
	dlg.queue_free()


func test_replace_confirm_cannot_accept_a_different_preview() -> void:
	var dlg := _loaded_sheet()
	dlg.army_manager = auto_free(OPRArmyManager.new())
	dlg.army_manager.armies[1] = OPRApiClient.OPRArmy.new()
	dlg.set_player(1)
	dlg.import_btn.pressed.emit()
	await get_tree().process_frame
	var card: PromptCard
	for child in get_tree().root.get_children():
		if child is PromptCard:
			card = child
	assert_object(card).is_not_null()
	if card != null:
		dlg.share_link_input.text = "Second"
		dlg.fetch_btn.pressed.emit()
		card.ok_button.pressed.emit()
		await get_tree().process_frame
		assert_array(RecentArmyLists.load_all(PATH)).is_empty()
		assert_bool(dlg.visible).is_true()
	dlg.queue_free()


class ListTotals extends OPRApiClient:
	func import_from_share_link(link: String) -> OPRArmy:
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://test/fixtures/setup_opponent/probe_list.json"))
		if link == "missing":
			data.erase("listPoints")
		else:
			data.listPoints = int(link)
		return build_army_offline(data)


func test_preview_and_reopened_history_share_the_reported_total(
		link: String, expected: String, test_parameters := [["missing", "PTS UNKNOWN"], ["0", "0 PTS"], ["875", "875 PTS"]]) -> void:
	var dlg := OPRImportDialog.new()
	dlg.recent_path = PATH
	add_child(dlg)
	dlg.api_client = ListTotals.new()
	dlg.add_child(dlg.api_client)
	dlg.share_link_input.text = link
	await dlg._on_fetch_from_link()
	# The unit sum differs from every declared value here.
	assert_int(dlg._preview_army.get_total_points()).is_greater(0)
	var labels := dlg.army_preview.find_children("*", "Label", true, false)
	assert_bool(labels.any(func(l): return l.text.begins_with(expected + " · "))).is_true()
	dlg.import_btn.pressed.emit()
	dlg.show()
	await get_tree().process_frame
	var section := dlg.find_child("RecentLists", true, false)
	var history := section.find_children("*", "Label", true, false)
	assert_bool(history.any(func(l): return l.text == expected)).is_true()
	dlg.queue_free()
