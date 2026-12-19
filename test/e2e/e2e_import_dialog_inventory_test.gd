extends GdUnitTestSuite
## E2E — the Import OPR Army window, row 20 of the UI inventory (uimenus step 8): the share-link field with
## its example, FROM CLIPBOARD, LOAD ARMY, the link status, ASSIGN PLAYER (pre-set to the caller's slot),
## "AI-controlled (Solo)", the PREVIEW well with its empty state, CANCEL, IMPORT ARMY (disabled until an army
## is loaded), Esc = cancel. No test here fetches from the Army Forge API: a loaded army is set directly.
## test_inventory_check_names_a_removed_control proves the presence check can fail.

const WORDS := ["From clipboard", "Load army", "Cancel", "Import army"]
const LABELS := ["ARMY IMPORT", "Army Forge share link or list ID", "e.g. https://army-forge.onepagerules.com/share?id=XXX",
	"Assign player", "Preview"]

var _dlg: OPRImportDialog
var _imported: Array = []


func before_test() -> void:
	_imported = []
	_dlg = OPRImportDialog.new()
	add_child(_dlg)
	_dlg.army_imported.connect(func(army: OPRApiClient.OPRArmy, player: int, ai: bool) -> void:
		_imported.append([army, player, ai]))
	await get_tree().process_frame


func after_test() -> void:
	_dlg.queue_free()


func _button(text: String) -> Button:
	for n: Node in _dlg.find_children("*", "Button", true, false):
		if (n as Button).text == text and not n is CheckBox and not n.is_queued_for_deletion():
			return n as Button
	return null


func _label(text: String) -> Label:
	for n: Node in _dlg.find_children("*", "Label", true, false):
		if (n as Label).text == text or (text == "ARMY IMPORT" and (n as Label).text.to_upper() == "ARMY IMPORT"):
			return n as Label
	return null


func _missing() -> Array:
	var missing: Array = []
	for t: String in WORDS:
		if _button(t) == null:
			missing.append("button: %s" % t)
	for t: String in LABELS:
		if _label(t) == null:
			missing.append("label: %s" % t)
	if _dlg.share_link_input == null or _dlg.share_link_input.placeholder_text != "Paste a share link or list ID here...":
		missing.append("field: share link")
	if _dlg.ai_check == null or _dlg.ai_check.text != "AI-controlled (Solo)":
		missing.append("checkbox: AI-controlled (Solo)")
	return missing


func _load_fake_army() -> OPRApiClient.OPRArmy:
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Test Army"
	_dlg._preview_army = army
	_dlg._preview_link = _dlg.share_link_input.text.strip_edges()
	_dlg.import_btn.disabled = false
	return army


func test_every_control_of_row_20_is_in_the_window() -> void:
	assert_array(_missing()).override_failure_message("import window controls missing: %s" % str(_missing())).is_empty()
	assert_bool(_dlg.import_btn.disabled).override_failure_message("IMPORT ARMY must wait for a loaded army").is_true()
	assert_int(_dlg.player_option.item_count).is_equal(4)
	assert_int(_dlg.player_option.get_selected_id()).is_equal(1)
	assert_bool(_dlg.ai_check.button_pressed).is_false()
	assert_str(_dlg.ai_check.tooltip_text).is_not_empty()
	assert_bool(_dlg.state_panel.visible).is_true()
	assert_bool(_dlg.army_preview.visible).is_false()


func test_set_player_preselects_the_callers_slot() -> void:
	_dlg.set_player(3)
	assert_int(_dlg.player_option.get_selected_id()).is_equal(3)


func test_empty_clipboard_explains_the_click_and_preserves_a_loaded_army() -> void:
	_dlg.show()
	_dlg.read_clipboard = func() -> String: return ""
	_button("From clipboard").pressed.emit()
	assert_str(_dlg.link_status_label.text).is_equal("Clipboard is empty")
	assert_str(_dlg.share_link_input.text).is_empty()
	assert_bool(_dlg.import_btn.disabled).is_true()
	_dlg.share_link_input.text = "Ready"
	var army := _load_fake_army()
	_dlg.link_status_label.text = "Loaded!"
	_button("From clipboard").pressed.emit()
	assert_str(_dlg.link_status_label.text).is_equal("Clipboard is empty")
	assert_str(_dlg.share_link_input.text).is_equal("Ready")
	assert_bool(_dlg.import_btn.disabled).is_false()
	assert_array(_imported).is_empty()
	_button("Import army").pressed.emit()
	assert_array(_imported).is_equal([[army, 1, false]])


func test_a_real_paste_clears_the_blank_clipboard_warning() -> void:
	_dlg.show()
	_dlg.read_clipboard = func() -> String: return "   "
	_button("From clipboard").pressed.emit()
	assert_str(_dlg.link_status_label.text).is_equal("Clipboard is empty")
	_dlg.read_clipboard = func() -> String: return "List42"
	_button("From clipboard").pressed.emit()
	assert_str(_dlg.share_link_input.text).is_equal("List42")
	assert_str(_dlg.link_status_label.text).is_empty()


func test_load_army_without_a_link_says_so_and_touches_nothing() -> void:
	_button("Load army").pressed.emit()
	assert_str(_dlg.link_status_label.text).is_equal("No link entered")
	assert_bool(_dlg.import_btn.disabled).is_true()


class OfflineErrorClient extends OPRApiClient:
	func import_from_share_link(link: String) -> OPRArmy:
		var id := _extract_list_id(link)
		if id.is_empty():
			return await super.import_from_share_link(link)
		if id == "truncated":
			return await import_from_tts_json('{"gameSystem":"gf","units":[')
		if id == "bad_row":
			return await import_from_tts_json('{"units":[{"id":"u","name":"Squad","size":5},null]}')
		if id == "valid":
			return build_army_offline({
				"name": "Recovered List",
				"gameSystem": "gf",
				"listPoints": 100,
				"units": [{"id": "u", "name": "Squad", "size": 5, "quality": 4, "defense": 4, "cost": 100}],
			})
		return null


func test_share_link_without_list_id_explains_missing_id_and_recovers_on_retry() -> void:
	var client := OfflineErrorClient.new()
	var failures: Array[String] = []
	client.import_failed.connect(func(msg: String) -> void: failures.append(msg))
	_dlg.add_child(client)
	_dlg.api_client = client
	for missing_link in [
		"https://army-forge.onepagerules.com/share?name=Lost",
		"https://army-forge.onepagerules.com/share?id=&name=Lost",
		"https://army-forge.onepagerules.com/share",
	]:
		_dlg.share_link_input.text = missing_link
		await _dlg._on_fetch_from_link()
		assert_str(_dlg.link_status_label.text).is_equal("Error")
		assert_bool(_dlg.import_btn.disabled).is_true()
		assert_bool(_dlg.state_panel.visible).is_true()
		assert_str(_dlg.state_panel._headline.text).is_equal("Load failed")
		assert_str(_dlg.state_panel._detail.text).is_equal(
			"This link has no army list ID - copy the full share link"
		)
	assert_int(failures.size()).is_equal(3)
	_dlg.share_link_input.text = "valid"
	_dlg.state_panel.action_pressed.emit()
	await get_tree().process_frame
	assert_bool(_dlg.import_btn.disabled).is_false()
	assert_str(_dlg.link_status_label.text).is_equal("Loaded!")
	assert_bool(_dlg.army_preview.visible).is_true()


func test_truncated_reply_keeps_generic_retry_message_after_missing_id() -> void:
	var client := OfflineErrorClient.new()
	var failures: Array[String] = []
	client.import_failed.connect(func(msg: String) -> void: failures.append(msg))
	_dlg.add_child(client)
	_dlg.api_client = client

	_dlg.share_link_input.text = "https://army-forge.onepagerules.com/share?name=Lost"
	await _dlg._on_fetch_from_link()
	assert_str(_dlg.state_panel._detail.text).is_equal(
		"This link has no army list ID - copy the full share link"
	)

	_dlg.share_link_input.text = "truncated"
	await _dlg._on_fetch_from_link()
	assert_str(_dlg.link_status_label.text).is_equal("Error")
	assert_bool(_dlg.import_btn.disabled).is_true()
	assert_str(_dlg.state_panel._detail.text).is_equal("Check the link and your internet connection.")
	assert_str(failures[-1]).is_equal("Invalid API response format")

	_dlg.share_link_input.text = "bad_row"
	await _dlg._on_fetch_from_link()
	assert_str(_dlg.state_panel._detail.text).contains("row 2")


func test_import_army_emits_the_army_slot_and_ai_flag_then_hides_and_resets() -> void:
	_dlg.show()
	var army := _load_fake_army()
	_dlg.set_player(2)
	_dlg.ai_check.button_pressed = true
	_dlg.share_link_input.text = "https://example.invalid/x"
	_dlg._preview_link = _dlg.share_link_input.text
	_button("Import army").pressed.emit()
	assert_int(_imported.size()).override_failure_message("IMPORT ARMY did not emit army_imported").is_equal(1)
	if _imported.is_empty():
		return
	assert_object(_imported[0][0]).is_same(army)
	assert_int(_imported[0][1]).is_equal(2)
	assert_bool(_imported[0][2]).is_true()
	assert_bool(_dlg.visible).is_false()
	assert_str(_dlg.share_link_input.text).is_empty()
	assert_bool(_dlg.import_btn.disabled).is_true()
	assert_bool(_dlg.ai_check.button_pressed).is_false()


func _press_enter(code: Key, echo := false) -> void:
	for down in [true, false]:
		var key := InputEventKey.new()
		key.keycode = code
		key.pressed = down
		key.echo = echo and down
		get_viewport().push_input(key)


class LinkClient extends OPRApiClient:
	var requests: Array[String] = []

	func import_from_share_link(link: String) -> OPRArmy:
		requests.append(link)
		var army := OPRArmy.new()
		army.name = link
		army.units.append(OPRUnit.new())
		return army


func test_enter_loads_a_changed_link_before_importing_it() -> void:
	var client := LinkClient.new()
	_dlg.add_child(client)
	_dlg.api_client = client
	_dlg.show()
	await get_tree().process_frame
	_dlg.share_link_input.text = "ListA"
	_button("Load army").pressed.emit()
	assert_bool(_dlg.import_btn.disabled).is_false()
	_dlg.share_link_input.text = "ListB"
	_dlg.share_link_input.grab_focus()
	_press_enter(KEY_ENTER)
	assert_array(client.requests).is_equal(["ListA", "ListB"])
	assert_array(_imported).is_empty()
	assert_bool(_dlg.visible).is_true()
	if not _dlg.visible:
		return
	_dlg.share_link_input.text = " ListB "  # The same request after trimming.
	_press_enter(KEY_ENTER)
	assert_int(_imported.size()).is_equal(1)
	if _imported.size() == 1:
		assert_str(_imported[0][0].name).is_equal("ListB")


func test_enter_in_the_link_field_imports_the_loaded_army_once() -> void:
	_dlg.show()
	await get_tree().process_frame
	var army := _load_fake_army()
	_dlg.set_player(2)
	_dlg.ai_check.button_pressed = true
	_dlg.share_link_input.grab_focus()
	_press_enter(KEY_ENTER)
	assert_array(_imported).is_equal([[army, 2, true]])
	assert_bool(_dlg.visible).is_false()
	assert_bool(_dlg.import_btn.disabled).is_true()


func test_enter_respects_disabled_repeat_and_hidden_states() -> void:
	_dlg.show()
	await get_tree().process_frame
	var army := _load_fake_army()
	_dlg.import_btn.disabled = true
	_dlg.share_link_input.grab_focus()
	_press_enter(KEY_ENTER)
	_dlg.import_btn.disabled = false
	_dlg.share_link_input.grab_focus()
	_press_enter(KEY_ENTER, true)
	_dlg.share_link_input.release_focus()
	_press_enter(KEY_ENTER, true)
	_dlg.hide()
	_press_enter(KEY_ENTER)
	assert_array(_imported).is_empty()
	_dlg.show()
	_press_enter(KEY_KP_ENTER)
	assert_array(_imported).is_equal([[army, 1, false]])


func test_cancel_and_escape_hide_and_reset_without_importing() -> void:
	_dlg.show()
	_dlg.share_link_input.text = "abc"
	_button("Cancel").pressed.emit()
	assert_bool(_dlg.visible).is_false()
	assert_str(_dlg.share_link_input.text).is_empty()
	_dlg.show()
	_dlg.share_link_input.text = "abc"
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	_dlg._unhandled_key_input(esc)
	assert_bool(_dlg.visible).is_false()
	assert_str(_dlg.share_link_input.text).is_empty()
	assert_int(_imported.size()).is_equal(0)


func test_preview_shows_the_army_name_and_totals() -> void:
	var army := _load_fake_army()
	army.game_system = "gf"
	army.points = 1000
	_dlg._show_loaded()
	_dlg._update_preview()
	var texts: Array = _dlg.army_preview.find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text)
	assert_array(texts).contains(["Test Army", "Grimdark Future", "1000 PTS · 0 UNITS"])


class CappedList extends OPRApiClient:
	func import_from_share_link(link: String) -> OPRArmy:
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://test/fixtures/setup_opponent/probe_list.json"))
		data.listPoints = 875
		if link != "none":
			data.pointsLimit = int(link)
		return build_army_offline(data)


func test_preview_warns_only_above_the_lists_own_limit_and_keeps_import_available() -> void:
	_dlg.api_client = CappedList.new()
	_dlg.add_child(_dlg.api_client)
	for link in ["750", "875", "1000", "none"]:
		_dlg.share_link_input.text = link
		await _dlg._on_fetch_from_link()
		assert_bool(_dlg.import_btn.disabled).is_false()
		assert_int(_dlg._preview_army.points).is_equal(875)
		var warning := _label("125 pts over the 750-point limit")
		if link == "750":
			assert_object(warning).is_not_null()
			assert_str(_dlg.link_status_label.text).is_equal("Over limit")
		else:
			assert_object(warning).is_null()
			assert_str(_dlg.link_status_label.text).is_equal("Loaded!")


func test_the_x_cancels_and_the_sheet_is_house_style_and_owns_its_clicks() -> void:
	var root := _dlg.get_child(0) as Control
	assert_int(root.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	assert_object(root.theme).is_same(HouseStyle.menu_theme())   # sheet 04's scale (step 85)
	assert_str(String(_button("Import army").theme_type_variation)).is_equal(String(HouseStyle.PRIMARY))
	assert_str(String(_button("Load army").theme_type_variation)).is_equal(String(HouseStyle.PRIMARY))
	assert_str(String(_button("Cancel").theme_type_variation)).is_equal(String(HouseStyle.BUTTON))
	_dlg.show()
	_dlg.share_link_input.text = "abc"
	(_dlg.find_child("CloseButton", true, false) as Button).pressed.emit()
	assert_bool(_dlg.visible).is_false()
	assert_str(_dlg.share_link_input.text).is_empty()


func test_inventory_check_names_a_removed_control() -> void:
	assert_array(_missing()).is_empty()
	var cancel := _button("Cancel")
	var parent := cancel.get_parent()
	parent.remove_child(cancel)
	var missing := _missing()
	parent.add_child(cancel)
	assert_array(missing).contains_exactly(["button: Cancel"])


## The window loses the old layer's marks: no "///" line, sentence-case captions and buttons, the empty state in the body
## and caption styles instead of the wordmark font (sheet 04; red on main: "/// NODE-01", capitals, the wordmark font).
func test_the_window_has_no_old_layer_marks() -> void:
	for l: Node in _dlg.find_children("*", "Label", true, false):
		assert_bool((l as Label).text.begins_with("///")).override_failure_message("old mark: %s" % (l as Label).text).is_false()
	var headline: Label = _dlg.state_panel._headline
	assert_str(headline.text).is_equal("No army loaded")
	assert_str(String(headline.theme_type_variation)).is_equal(String(HouseStyle.BODY))
	assert_bool(headline.has_theme_font_override("font")).override_failure_message("the headline still wears the wordmark font").is_false()
	assert_str(String(_dlg.state_panel._detail.theme_type_variation)).is_equal(String(HouseStyle.CAPTION))


func _visible_segments() -> Array:
	var row := _dlg.find_child("PlayerSegments", true, false)
	return [] if row == null else row.get_children().filter(func(b: Node) -> bool: return (b as Button).visible)


## Step 86, maintainer 27.11.: Assign player is a segment pair "Player 1 (Blue) | Player 2 (Red)" driving the same
## value; the hidden dropdown stays in sync (red on main: a four-item dropdown).
func test_assign_player_is_a_pair_of_segments() -> void:
	var segments := _visible_segments()
	assert_array(segments.map(func(b: Button) -> String: return b.text)).is_equal(["Player 1 (Blue)", "Player 2 (Red)"])
	assert_bool(_dlg.player_option.visible).is_false()
	if segments.size() < 2:
		return
	(segments[1] as Button).pressed.emit()
	assert_int(_dlg.player_option.get_selected_id()).is_equal(2)
	assert_bool(HouseStyle.is_selected(segments[1])).is_true()
	assert_bool(HouseStyle.is_selected(segments[0])).is_false()


## A room hands a third or fourth guest seat 3 or 4: the window still pre-selects that seat and imports for it.
func test_a_third_seat_keeps_its_own_segment() -> void:
	_dlg.set_player(3)
	var texts: Array = _visible_segments().map(func(b: Button) -> String: return b.text)
	assert_array(texts).is_equal(["Player 1 (Blue)", "Player 2 (Red)", "Player 3 (Green)"])
	_load_fake_army()
	_dlg.import_btn.pressed.emit()
	assert_int(int(_imported[0][1])).is_equal(3)


## Step 50 (sheet 04): the preview is a header and one row per unit - the name with quality, defense and weapons under
## it, the model count and the points in mono gold (red before: one rich-text block of bullet lines).
func test_the_preview_is_one_row_per_unit() -> void:
	var army := _load_fake_army()
	army.game_system = "gf"
	army.points = 590
	for spec: Array in [["Command Squad", 5, 310, 4, 4], ["Line Infantry", 10, 280, 5, 5]]:
		var unit := OPRApiClient.OPRUnit.new()
		unit.name = spec[0]
		unit.size = spec[1]
		unit.cost = spec[2]
		unit.quality = spec[3]
		unit.defense = spec[4]
		army.units.append(unit)
	_dlg._show_loaded()
	_dlg._update_preview()
	var texts: Array = _dlg.army_preview.find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text)
	assert_array(texts).contains(["Command Squad", "× 5", "310", "Line Infantry", "× 10", "280", "590 PTS · 2 UNITS"])
	var cost: Label = _dlg.army_preview.find_children("*", "Label", true, false).filter(
		func(l: Node) -> bool: return (l as Label).text == "310")[0]
	assert_object(cost.get_theme_font("font")).is_same(HouseStyle.mono())


## Step 85 (sheet 04): in a wide window the import is one 1320 px sheet titled "Bring your army." with the inputs left
## and the preview right, Cancel and Import army under the preview; a narrow window stacks them as before (red before:
## one 620 px column).
func test_a_wide_window_shows_two_columns() -> void:
	_dlg._fit_to(Vector2(1920, 1080))
	await get_tree().process_frame
	await get_tree().process_frame
	assert_object(_label("Bring your army.")).override_failure_message("no title").is_not_null()
	var sheet := _dlg.find_child("Sheet", true, false) as Control
	assert_float(sheet.size.x).is_greater_equal(1300.0)
	var link := _dlg.share_link_input.get_global_rect()
	var preview: Rect2 = (_dlg.army_preview.get_parent() as Control).get_global_rect()
	assert_float(preview.position.x).override_failure_message("the preview is not right of the link").is_greater(link.end.x)
	assert_float(_button("Import army").get_global_rect().position.x).is_greater(link.end.x)
	_dlg._fit_to(Vector2(1024, 768))
	for _i in 2:
		await get_tree().process_frame
	assert_float(_dlg.army_preview.get_parent().get_global_rect().position.y).is_greater(_dlg.share_link_input.get_global_rect().end.y)


## Sheet 04's finish: the field names are muted eyebrows in capitals, "Import army" carries its Enter cap and stands 44 px
## high (red before: sentence-case captions, no cap, 40 px).
func test_the_import_reads_as_sheet_04() -> void:
	var caption := _label("Army Forge share link or list ID")
	assert_bool(caption != null and caption.uppercase).override_failure_message("not an eyebrow").is_true()
	var import := _button("Import army")
	var caps := import.find_children("*", "Label", false, false).filter(func(l: Node) -> bool: return (l as Label).text == "Enter")
	assert_int(caps.size()).is_equal(1)
	assert_float(import.custom_minimum_size.y).is_equal(float(HouseStyle.MENU_H_ACTION))


## Gap review 28.11. (sheet 04 finish): on open the link field takes the focus, not "Open Army Forge" in a white box; the
## field is 46 px with the example under it; one line per unit (the profile is the row's tooltip); system and rules as
## bordered chips; the 44 px close box (red before: focus on the link, Q4+ D4+ lines, plain gold system text, 28 px box).
func test_the_import_finish_matches_sheet_04() -> void:
	_dlg.visible = false
	_dlg.visible = true
	for _i in 3:
		await get_tree().process_frame
	assert_object(_dlg.get_viewport().gui_get_focus_owner()).override_failure_message("the field does not take the focus").is_same(_dlg.share_link_input)
	assert_float(_dlg.share_link_input.custom_minimum_size.y).is_equal(float(HouseStyle.MENU_H_FIELD))
	var example := _label("e.g. https://army-forge.onepagerules.com/share?id=XXX")
	assert_float(example.get_global_rect().position.y).override_failure_message("the example is above the field").is_greater(
		_dlg.share_link_input.get_global_rect().position.y)
	var close := _dlg.find_child("CloseButton", true, false) as Button
	assert_float(close.custom_minimum_size.x).is_equal(float(HouseStyle.MENU_SHEET_CLOSE))
	var army := _load_fake_army()
	army.game_system = "gf"
	army.book_version = "3.6.0"
	var unit := OPRApiClient.OPRUnit.new()
	unit.name = "Command Squad"
	unit.quality = 4
	unit.defense = 4
	army.units.append(unit)
	_dlg._show_loaded()
	_dlg._update_preview()
	var labels: Array = _dlg.army_preview.find_children("*", "Label", true, false)
	var texts: Array = labels.map(func(l: Node) -> String: return (l as Label).text)
	assert_array(texts).override_failure_message("a second line per unit: %s" % [texts]).not_contains(["Q4+ D4+"])
	assert_array(texts).contains(["Core 3.6.1"])
	assert_array(texts).contains(["Book 3.6.0"])
	var name_row := (labels.filter(func(l: Node) -> bool: return (l as Label).text == "Command Squad")[0] as Node).get_parent() as Control
	assert_str(name_row.tooltip_text).contains("Q4+ D4+")
	var chips: Array = labels.filter(func(l: Node) -> bool: return (l as Label).text == "Core 3.6.1")
	assert_bool(not chips.is_empty() and (chips[0] as Label).has_theme_stylebox_override("normal")).override_failure_message(
		"no rimmed rules chip").is_true()


## Gap review 28.11. b (sheet 04, left column): ASSIGN PLAYER stands above its pair, the pair is one joined 40 px group,
## the sections keep the sheet's 24 px apart, "From clipboard" carries its icon and the sheet stands about 780 px high (810 drawn)
## (red before: the eyebrow in line with the pair, two separate buttons, 10 px sections, no icon, a 705 px sheet).
func test_the_left_column_keeps_the_rhythm_of_sheet_04() -> void:
	_dlg._opponent_line.visible = true   # as at an offline table, where the sheet is measured
	_dlg._fit_to(Vector2(1920, 1080))
	for _i in 3:
		await get_tree().process_frame
	var eyebrow := _label("Assign player").get_global_rect()
	var pair := _visible_segments()
	var first := (pair[0] as Button).get_global_rect()
	var second := (pair[1] as Button).get_global_rect()
	assert_float(eyebrow.end.y).override_failure_message("ASSIGN PLAYER is not above its pair").is_less_equal(first.position.y)
	assert_float(second.position.x).override_failure_message("the pair is not joined").is_equal_approx(first.end.x, 0.5)
	assert_float(first.size.y).is_equal(40.0)
	var clipboard := _button("From clipboard")
	assert_float(eyebrow.position.y - clipboard.get_global_rect().end.y).override_failure_message(
		"the sections are packed").is_greater_equal(22.0)
	assert_object(clipboard.icon).override_failure_message("From clipboard has no icon").is_not_null()
	var sheet := _dlg.find_child("Sheet", true, false) as Control
	assert_float(sheet.size.y).override_failure_message("sheet %d px high" % sheet.size.y).is_greater_equal(760.0)


## Gap review 28.11. b (sheet 04): with no army loaded "Import army" is one flat translucent gold fill; a rim of the same
## translucent gold over the fill drew a light seam that read as focus on a button that cannot be pressed (red before:
## a 1 px rim). The same holds for every disabled gold button of the house style.
func test_the_disabled_import_button_has_no_rim() -> void:
	assert_bool(_dlg.import_btn.disabled).is_true()
	var box := _dlg.import_btn.get_theme_stylebox(&"disabled") as StyleBoxFlat
	assert_int(box.border_width_bottom + box.border_width_left + box.border_width_top + box.border_width_right) \
		.override_failure_message("the disabled Import army keeps a rim").is_equal(0)


## Gap review 28.11. b (sheet 04, details): the link's example is mono, "Need an opponent?" carries its shield, and the
## columns and that line keep the sheet's air, so the sheet stands about 810 px high (red before: the example in Inter,
## no shield, a 777 px sheet).
func test_the_import_details_match_sheet_04() -> void:
	_dlg._opponent_line.visible = true
	_dlg._fit_to(Vector2(1920, 1080))
	for _i in 3:
		await get_tree().process_frame
	var example := _label("e.g. https://army-forge.onepagerules.com/share?id=XXX")
	assert_object(example.get_theme_font("font")).is_same(HouseStyle.mono())
	assert_int(_dlg._opponent_line.find_children("*", "TextureRect", false, false).size()).override_failure_message(
		"no shield before the line").is_equal(1)
	var sheet := _dlg.find_child("Sheet", true, false) as Control
	assert_float(sheet.size.y).override_failure_message("sheet %d px high" % sheet.size.y).is_greater_equal(795.0)


## The player pair is one joined control (sheet 04 .seg): the second segment has no rim of its own on the left and no
## round inner corner; a third seat joins the frame as its last segment.
func test_the_player_pair_is_one_control() -> void:
	var pair := _visible_segments()
	var second := (pair[1] as Button).get_theme_stylebox(&"normal") as StyleBoxFlat
	assert_int(second.border_width_left + second.corner_radius_top_left).is_equal(0)
	_dlg.set_player(3)
	var three := _visible_segments()
	var middle := (three[1] as Button).get_theme_stylebox(&"normal") as StyleBoxFlat
	assert_int(middle.corner_radius_top_right).is_equal(0)


## Gap review 29.11. (sheet 04): "Load army" hugs its words (it stood 214 px wide), the preview's name is 26 px and the
## facts line stands 12 px under it (red before: 214 px, 22 px, the facts touching the name).
func test_the_preview_head_and_load_army_keep_the_sheets_measures() -> void:
	var army := _load_fake_army()
	army.game_system = "gf"
	_dlg._show_loaded()
	_dlg._update_preview()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_float(_dlg.fetch_btn.size.x).override_failure_message("Load army is %d px" % int(_dlg.fetch_btn.size.x)) \
		.is_less(160.0)
	var name_label: Label = null
	var facts: Label = null
	for l: Node in _dlg.army_preview.find_children("*", "Label", true, false):
		if (l as Label).text == "Test Army":
			name_label = l as Label
		elif (l as Label).text.contains(" PTS"):
			facts = l as Label
	assert_int(name_label.get_theme_font_size(&"font_size")).is_equal(26)
	var head := name_label.get_parent() as Control
	assert_float(facts.global_position.y - head.get_global_rect().end.y).is_equal(12.0)
