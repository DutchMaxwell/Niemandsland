extends GdUnitTestSuite
## Step 04 in the table setup (step 65.7): the menu's setup shows the row "04 Lay out the table", which opens the
## page of the four ways; Create table from there hands the layout to the table. The table's own direct chooser
## keeps today's page. Red before the step: no row, no flag.

const KEY := "niemandsland/pending_table_layout"

var _prev: Variant


func before_test() -> void:
	_prev = ProjectSettings.get_setting(KEY, null)


func after_test() -> void:
	ProjectSettings.set_setting(KEY, _prev)


func _dialog(with_step: bool) -> TableSizeDialog:
	var dialog: TableSizeDialog = auto_free(TableSizeDialog.new())
	dialog.set("layout_step", with_step)
	add_child(dialog)
	return dialog


func test_the_menus_setup_has_the_row_and_the_direct_chooser_does_not() -> void:
	assert_object(_dialog(true).find_child("LayoutRow", true, false)).override_failure_message("no row 04").is_not_null()
	assert_object(_dialog(false).find_child("LayoutRow", true, false)).is_null()


func test_the_row_opens_the_four_ways_and_create_hands_the_layout_over() -> void:
	var dialog := _dialog(true)
	var row := dialog.find_child("LayoutRow", true, false) as Button
	if row == null:
		fail("no row 04")
		return
	row.pressed.emit()
	await get_tree().process_frame
	var way := dialog.find_child("Way_generated", true, false) as Button
	assert_bool(way != null and way.is_visible_in_tree()).override_failure_message("no way cards").is_true()
	var biome: Button = dialog._biome_buttons.values()[0]
	assert_bool(biome.is_visible_in_tree()).override_failure_message("the biome cards still show").is_false()
	way.pressed.emit()
	var chosen: Array = []
	dialog.size_chosen.connect(func(feet: Vector2) -> void: chosen.append(feet))
	(dialog.find_child("CreateTable", true, false) as Button).pressed.emit()
	assert_int(chosen.size()).is_equal(1)
	dialog.get("layout").call("commit")   # what the menu does on size_chosen
	assert_str(str((ProjectSettings.get_setting(KEY, {}) as Dictionary).get("path", ""))).is_not_empty()


## Spec 97 (step 97.8): the row of state one reads "05   Lay out the table" (red before: "04").
func test_the_layout_row_is_step_05() -> void:
	var row := _dialog(true).find_child("LayoutRow", true, false) as Button
	var texts: Array = row.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	assert_array(texts).contains(["05   Lay out the table"])


## Spec 97 (step 97.10): step 04 "Who is at the table?" in the setup - its row in state one, the who page, Esc back,
## row 04 of the layout page to the who page, Create table from all three states; the direct chooser has none of it.
const MANIFEST := {"alien_hives": {"name": "Alien Hives", "lists": [{"points": 3000, "file": "alien_hives_3000.json"}]}}


func _visible(dialog: Node, node_name: String) -> bool:
	var node := dialog.find_child(node_name, true, false) as Control
	return node != null and node.is_visible_in_tree() and not node.is_queued_for_deletion()


func _esc(dialog: TableSizeDialog) -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_ESCAPE
	key.pressed = true
	dialog._unhandled_key_input(key)


func test_the_opponent_row_names_the_choice_and_opens_the_who_page() -> void:
	var dialog := _dialog(true)
	var row := dialog.find_child("OpponentRow", true, false) as Button
	assert_object(row).override_failure_message("no row 04").is_not_null()
	if row == null:
		return
	var texts: Array = row.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	assert_array(texts).contains(["04   Who is at the table?", "Two players, one screen"])
	dialog.opponent.set_manifest(MANIFEST)
	assert_array(row.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)).contains(
		["NACHTMAHR · Alien Hives · 3000"])
	row.pressed.emit()
	await get_tree().process_frame
	assert_bool(_visible(dialog, "Who_solo")).override_failure_message("no who page").is_true()
	_esc(dialog)
	await get_tree().process_frame
	assert_bool(_visible(dialog, "Who_solo")).is_false()
	assert_bool(_visible(dialog, "OpponentRow")).override_failure_message("Esc did not return").is_true()


func test_row_04_of_the_layout_page_opens_the_who_page_and_back() -> void:
	var dialog := _dialog(true)
	if dialog.find_child("OpponentRow", true, false) == null:
		fail("no row 04")
		return
	(dialog.find_child("LayoutRow", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	(dialog.find_child("Change4", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	assert_bool(_visible(dialog, "Who_solo")).is_true()
	assert_bool(_visible(dialog, "Way_generated")).is_false()
	(dialog.find_child("LayoutRow", true, false) as Button).pressed.emit()   # the who page's row 05
	await get_tree().process_frame
	assert_bool(_visible(dialog, "Way_generated")).is_true()


func test_create_works_from_every_state() -> void:
	for state: String in ["", "who", "layout"]:
		var dialog := _dialog(true)
		if dialog.find_child("OpponentRow", true, false) == null:
			fail("no row 04")
			return
		var chosen: Array = []
		dialog.size_chosen.connect(func(feet: Vector2) -> void: chosen.append(feet))
		if not state.is_empty():
			dialog._show_state(state)
			await get_tree().process_frame
		for button: Button in dialog.find_children("CreateTable", "Button", true, false):
			if button.is_visible_in_tree() and not button.is_queued_for_deletion():
				button.pressed.emit()
		if state.is_empty():
			dialog._confirm()
		assert_int(chosen.size()).override_failure_message("state '%s'" % state).is_equal(1)


func test_the_direct_chooser_has_no_opponent_row() -> void:
	var dialog := _dialog(false)
	assert_object(dialog.find_child("OpponentRow", true, false)).is_null()
	assert_object(dialog.opponent).is_null()


func test_waiting_for_solo_is_visible_and_resolves_even_on_the_layout_page() -> void:
	var dialog := _dialog(true)
	dialog.opponent.apply_pick({"who": "solo"})
	dialog.opponent.loading = true
	assert_str(dialog._opponent_name.text).contains("Loading Solo")
	assert_dict(dialog.opponent.choice()).is_equal({"who": "local", "label": "Two players, one screen"})
	(dialog.find_child("LayoutRow", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	var labels := dialog._step04.find_children("*", "Label", true, false)
	assert_int(labels.filter(func(l: Label) -> bool: return l.text.contains("Loading Solo")).size()).is_equal(2)
	dialog.opponent.set_manifest(MANIFEST)
	assert_int(labels.filter(func(l: Label) -> bool: return l.text == "NACHTMAHR · Alien Hives · 3000").size()).is_equal(2)
	assert_str(dialog._opponent_name.text).is_equal("NACHTMAHR · Alien Hives · 3000")


func test_explicit_choices_stay_visible_during_and_after_loading(who: String, test_parameters := [["local"], ["online"]]) -> void:
	var dialog := _dialog(true)
	dialog.opponent.loading = true
	dialog.opponent.choose_who(who)
	var expected := "Online room" if who == "online" else "Two players, one screen"
	assert_str(dialog._opponent_name.text).is_equal(expected)
	dialog.opponent.set_manifest(MANIFEST)
	assert_str(dialog._opponent_name.text).is_equal(expected)


func test_create_from_the_layout_page_takes_the_newly_chosen_size() -> void:
	var dialog := _dialog(true)
	var layout: SetupLayout = dialog.layout
	layout.set_table(Vector2(6, 4), dialog.selected_system)
	layout.editor.place_prefab(TerrainPrefabs.keys()[0], Vector2i(3, 3), 0, false, false)
	dialog._select_size("square")
	assert_vector(layout.editor.table_size_feet).is_equal(Vector2(4, 4))
	dialog._show_state("layout")
	await get_tree().process_frame
	layout.open_editor()
	await get_tree().process_frame
	layout.editor.undo()
	assert_vector(layout.editor.table_size_feet).override_failure_message("Undo resurrected the old setup editor size").is_equal(Vector2(4, 4))
	assert_int(layout.editor._undo_stack.size()).override_failure_message("Undo stayed alive across a setup size change").is_equal(0)
	layout.editor._on_close_pressed()
	var chosen: Array = []
	dialog.size_chosen.connect(func(feet: Vector2) -> void: chosen.append(feet))
	(dialog.find_child("CreateTable", true, false) as Button).pressed.emit()
	assert_int(chosen.size()).is_equal(1)
	assert_vector(chosen[0]).override_failure_message("Create table did not keep the newly chosen 4 x 4 ft").is_equal(Vector2(4, 4))
	assert_str(dialog.selected_size).is_equal("square")


func test_going_back_from_the_layout_page_takes_the_newly_chosen_size() -> void:
	var dialog := _dialog(true)
	dialog.custom_inches = Vector2(84, 60)
	dialog._select_size("custom")
	var layout: SetupLayout = dialog.layout
	assert_vector(layout.editor.table_size_feet).is_equal(Vector2(7, 5))
	layout.editor.place_prefab(TerrainPrefabs.keys()[0], Vector2i(3, 3), 0, false, false)
	dialog._select_size("standard")
	assert_vector(layout.editor.table_size_feet).is_equal(Vector2(6, 4))
	dialog._show_state("layout")
	await get_tree().process_frame
	layout.open_editor()
	await get_tree().process_frame
	layout.editor.undo()
	assert_vector(layout.editor.table_size_feet).override_failure_message("Undo resurrected the old custom size").is_equal(Vector2(6, 4))
	assert_int(layout.editor._undo_stack.size()).override_failure_message("Undo stayed alive across a setup size change").is_equal(0)
	layout.editor._on_close_pressed()
	_esc(dialog)
	await get_tree().process_frame
	assert_str(dialog.selected_size).override_failure_message("the selector kept the old custom size").is_equal("standard")
	assert_vector(dialog.chosen_inches()).override_failure_message("the selector did not keep the newly chosen standard size").is_equal(Vector2(72, 48))


func test_no_freed_inner_page_is_used_after_returning_to_state_one() -> void:
	var dialog := _dialog(true)
	var row := dialog.find_child("OpponentRow", true, false) as Button
	row.pressed.emit()
	await get_tree().process_frame
	_esc(dialog)
	await get_tree().process_frame
	var chosen: Array = []
	dialog.size_chosen.connect(func(feet: Vector2) -> void: chosen.append(feet))
	dialog._create.pressed.emit()
	assert_int(chosen.size()).override_failure_message("Create table after the who page was freed did not create the table").is_equal(1)

	var again := _dialog(true)
	var row_again := again.find_child("OpponentRow", true, false) as Button
	row_again.pressed.emit()
	await get_tree().process_frame
	_esc(again)
	await get_tree().process_frame
	row_again.pressed.emit()
	await get_tree().process_frame
	assert_bool(_visible(again, "Who_solo")).override_failure_message("row 04 did not open the who page after the way back").is_true()
