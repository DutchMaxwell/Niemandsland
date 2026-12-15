extends GdUnitTestSuite
## The rules core (the NmlCore GDExtension) is MANDATORY at runtime (maintainer 06.12.2026). A start without it shows
## one error screen and builds none of the menu's routes, so no table, save, lesson or online room opens; there is no
## runtime switch that turns the core off. The menu is mounted with CoreActivation's seam standing in for an absent
## (0) or loaded (1) core, so the refusal cases need no missing library. Red on main: the menu built its routes and
## only an exported build showed a warning, and NML_CORE=0 switched a loaded core off.

const MENU := "res://scenes/startup_menu.tscn"

var _env_core := ""


func before_test() -> void:
	_env_core = OS.get_environment("NML_CORE")


func after_test() -> void:
	CoreActivation.offer_override = -1
	OS.set_environment("NML_CORE", _env_core)
	BattleSim._core_env = -1


func _mount(core_loaded: bool) -> Control:
	CoreActivation.offer_override = 1 if core_loaded else 0
	var runner := scene_runner(MENU)
	var menu: Control = runner.scene()
	menu.setup_lists = false
	await runner.simulate_frames(2)
	return menu


func _cards(menu: Node) -> Array:
	return menu.get_children().filter(func(n: Node) -> bool: return n is PromptCard)


func test_the_offer_follows_the_class_table_unless_the_seam_stands_in() -> void:
	assert_bool(CoreActivation.engine_offered()).is_equal(ClassDB.class_exists("NmlCore"))
	CoreActivation.offer_override = 0
	assert_bool(CoreActivation.engine_offered()).is_false()
	CoreActivation.offer_override = 1
	assert_bool(CoreActivation.engine_offered()).is_true()


func test_without_the_core_the_menu_shows_the_error_screen_and_no_route() -> void:
	var menu := await _mount(false)
	assert_object(menu.view).override_failure_message("the menu built its routes without the core").is_null()
	assert_object(menu.find_child("MenuButtons", true, false)).is_null()
	assert_object(menu.find_child("StartBattleBtn", true, false)).is_null()
	assert_object(menu.find_child("CoreMissingScreen", false, false)).is_not_null()
	var cards := _cards(menu)
	assert_int(cards.size()).override_failure_message("no error card without the core").is_equal(1)
	if cards.size() != 1:
		return
	var card: PromptCard = cards[0]
	assert_str(card.title).is_equal(CoreLoadNotice.TITLE)
	assert_str(card.ok_button.text).is_equal("Quit")
	assert_object(card.cancel_button).override_failure_message("the error screen offers a way past it").is_null()


func test_the_error_screen_says_what_is_missing_and_how_to_fix_it() -> void:
	var menu := await _mount(false)
	var texts: Array[String] = []
	for label: Node in menu.find_children("*", "Label", true, false):
		texts.append((label as Label).text)
	var all := "\n".join(texts)
	assert_str(all).contains("rules core")
	assert_str(all).contains("releases page")
	assert_str(all).contains("core/install_gdextension.sh")


func test_answering_the_error_screen_opens_no_table() -> void:
	var previous: Variant = ProjectSettings.get_setting("niemandsland/pending_load_path", null)
	ProjectSettings.set_setting("niemandsland/pending_load_path", null)
	var menu := await _mount(false)
	var cards := _cards(menu)
	assert_int(cards.size()).is_equal(1)
	if cards.size() == 1:
		(cards[0] as PromptCard).ok_button.pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_object(menu.view).is_null()
	assert_object(ProjectSettings.get_setting("niemandsland/pending_load_path", null)).is_null()
	assert_object(menu.find_child("CoreMissingScreen", false, false)).is_not_null()
	ProjectSettings.set_setting("niemandsland/pending_load_path", previous)


func test_with_the_core_the_menu_builds_its_routes_and_no_error_screen() -> void:
	var menu := await _mount(true)
	assert_object(menu.view).is_not_null()
	assert_object(menu.find_child("StartBattleBtn", true, false)).is_not_null()
	assert_object(menu.find_child("CoreMissingScreen", false, false)).is_null()
	assert_int(_cards(menu).size()).is_equal(0)


## No runtime fallback flag: NML_CORE=0 no longer turns a loaded core off (it did on main). The fact is the class table.
func test_no_environment_switch_turns_the_core_off() -> void:
	for value: String in ["0", "off", "", "1"]:
		OS.set_environment("NML_CORE", value)
		BattleSim._core_env = -1
		assert_bool(BattleSim.core_enabled()).override_failure_message("NML_CORE=%s" % value) \
			.is_equal(ClassDB.class_exists("NmlCore"))
