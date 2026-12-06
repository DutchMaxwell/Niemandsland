extends GdUnitTestSuite
## CoreLoadNotice: the pure part of the rules core's start check. The boot line says whether
## NmlCore loaded; the error screen's words say what is missing and how to fix it (the screen
## itself: test/core_required_test.gd). No scene, no dialog, no ClassDB.


func test_boot_line_when_the_core_loaded() -> void:
	assert_str(CoreLoadNotice.boot_line(true)).is_equal("core: NmlCore loaded")


func test_boot_line_when_the_core_is_missing() -> void:
	assert_str(CoreLoadNotice.boot_line(false)).is_equal(
		"core: NmlCore NOT loaded - the game cannot start; reinstall the game"
	)


func test_dialog_texts_are_set() -> void:
	assert_str(CoreLoadNotice.TITLE).is_equal("Rules core missing")
	assert_str(CoreLoadNotice.TEXT).contains("cannot start")
	assert_str(CoreLoadNotice.TEXT).contains("releases page")
	assert_str(CoreLoadNotice.DEV_TEXT).contains("core/install_gdextension.sh")
	assert_str(CoreLoadNotice.QUIT).is_equal("Quit")
	assert_str(CoreLoadNotice.REFUSED_LINE).starts_with("core: start refused")


func test_the_screen_text_is_the_players_paragraph_then_the_developers() -> void:
	var want := CoreLoadNotice.TEXT + "\n\n" + CoreLoadNotice.DEV_TEXT
	assert_str(CoreLoadNotice.screen_text()).is_equal(want)
