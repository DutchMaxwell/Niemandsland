extends GdUnitTestSuite

const SCRIPT := "res://scripts/whats_new_dialog.gd"
const STATE := "user://whats_new_dialog_test.cfg"
var _version: String

func before_test() -> void:
	_version = WhatsNewContent.version()
	DirAccess.remove_absolute(STATE)

func after_test() -> void:
	ProjectSettings.set_setting("application/config/version", _version)
	DirAccess.remove_absolute(STATE)

func test_automatic_open_once_and_manual_reopen_after_escape() -> void:
	assert_bool(FileAccess.file_exists(SCRIPT)).is_true()
	if not FileAccess.file_exists(SCRIPT):
		return
	var dialog = auto_free(load(SCRIPT).new())
	dialog.state_path = STATE
	add_child(dialog)
	assert_bool(dialog.open(true)).is_true()
	assert_bool(dialog.visible).is_true()
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE
	event.pressed = true
	dialog._input(event)
	assert_bool(dialog.visible).is_false()
	assert_bool(dialog.open(true)).is_false()
	assert_bool(dialog.visible).is_false()
	assert_bool(dialog.open()).is_true()
	dialog.hide()
	var restarted = auto_free(load(SCRIPT).new())
	restarted.state_path = STATE
	add_child(restarted)
	assert_bool(restarted.open(true)).is_false()
	ProjectSettings.set_setting("application/config/version", _version + ".next")
	assert_bool(restarted.open(true)).is_true()
	assert_str(restarted.title).contains(_version + ".next")

## English only (maintainer decision): a German OS locale still gets the English sheet, and there
## is no language switch (red on main: German copy and an English | Deutsch pair).
func test_cards_use_house_style_and_stay_english_under_a_german_locale() -> void:
	var before := TranslationServer.get_locale()
	TranslationServer.set_locale("de_DE")
	var dialog = auto_free(load(SCRIPT).new())
	dialog.state_path = STATE
	add_child(dialog)
	dialog.open()
	TranslationServer.set_locale(before)
	assert_object(dialog.theme).is_same(HouseStyle.menu_theme())
	assert_int(dialog._cards.get_child_count()).is_equal(5)
	for card: PanelContainer in dialog._cards.get_children():
		assert_str(card.theme_type_variation).is_equal(HouseStyle.CARD)
		# Title and body only: highlight stills are added separately.
		assert_int(card.get_child(0).get_child_count()).is_equal(2)
	assert_str(dialog.title).is_equal("What's new in %s" % _version)
	assert_str(dialog.get_ok_button().text).is_equal("Close")
	dialog.open(false, true)
	assert_str(dialog.get_ok_button().text).is_equal("Back to the table")
	assert_str(dialog._cards.get_child(0).get_child(0).get_child(0).text).is_equal("Firefight and Skirmish on Automatic")
	for b: Node in dialog.find_children("*", "Button", true, false):
		assert_bool((b as Button).text in ["English", "Deutsch"]).is_false()



## Release notes as drawn (sheet 08): a full-width Close with its Esc cap, a card with a picture is a row
## (150 x 84), a card without one is the text alone and no placeholder is drawn
## (red on main: a 760 x 650 window, a placeholder slot).
func test_release_notes_have_a_full_width_close_and_no_placeholder() -> void:
	var dialog = auto_free(load(SCRIPT).new())
	dialog.state_path = STATE
	add_child(dialog)
	dialog.open()
	dialog.size = dialog.DIALOG_SIZE   # the menu's size: a headless run wraps the window to its controls
	await get_tree().process_frame
	assert_that(dialog.DIALOG_SIZE).is_equal(Vector2i(708, 884))
	var closer: Button = dialog._close_button
	assert_str(closer.text).is_equal("Close")
	assert_float(closer.size.y).is_equal(float(HouseStyle.MENU_H_ACTION))
	assert_float(closer.size.x).is_greater(500.0)
	assert_str((closer.get_child(0) as Label).text).is_equal("Esc")
	assert_bool(dialog.get_ok_button().visible).is_false()
	for l: Node in dialog.find_children("*", "Label", true, false):
		assert_bool((l as Label).text == "Image coming soon").is_false()
	assert_object(dialog._picture("")).is_null()
	assert_object(dialog._picture("res://nowhere.png")).is_null()
	var picture: TextureRect = dialog._picture(TableSizeDialog.preview_path("urban_ruins"))
	assert_object(picture).is_not_null()
	if picture != null:
		assert_that(picture.custom_minimum_size).is_equal(Vector2(150, 84))
		picture.free()


## Gap review 28.11. (sheet 08): the release notes sheet takes the height its cards need instead of leaving the lower
## half of an 884 px sheet empty (red before: the list ended far above the Close row).
func test_the_release_notes_sheet_fits_its_cards() -> void:
	get_tree().root.size = Vector2i(1920, 1080)
	var dialog = auto_free(load(SCRIPT).new())
	dialog.state_path = STATE
	add_child(dialog)
	dialog.open()
	await get_tree().process_frame
	dialog.size = dialog.DIALOG_SIZE   # the menu's size: a headless run wraps the window to its controls
	if dialog.has_method("_fit_to_cards"):
		dialog.call("_fit_to_cards")
	for _i in 3:
		await get_tree().process_frame
	var scroll := dialog._cards.get_parent() as Control
	var spare: float = scroll.size.y - dialog._cards.size.y
	assert_float(spare).override_failure_message("%d px empty under the cards of a %d px sheet" % [int(spare), dialog.size.y]
		).is_less_equal(2.0)
	assert_int(dialog.size.y).is_less_equal(884)


## Gap review 28.11. (sheet 08): "Close" and its Esc cap stand side by side as one group in the middle of the gold button
## (red before: the word in the middle, the cap far off at the right edge).
func test_close_and_its_cap_are_one_group_in_the_middle() -> void:
	var dialog = auto_free(load(SCRIPT).new())
	dialog.state_path = STATE
	add_child(dialog)
	dialog.open()
	for _i in 3:
		await get_tree().process_frame
	var closer: Button = dialog._close_button
	var cap := closer.get_child(0) as Control
	var font := closer.get_theme_font(&"font")
	var text_w := font.get_string_size(closer.text, HORIZONTAL_ALIGNMENT_LEFT, -1, closer.get_theme_font_size(&"font_size")).x
	var group := text_w + 10.0 + cap.size.x
	var group_start := cap.position.x + cap.size.x - group
	var off := group_start + group / 2.0 - closer.size.x / 2.0
	assert_float(absf(off)).override_failure_message("the group stands %d px off the middle" % int(off)).is_less_equal(3.0)
