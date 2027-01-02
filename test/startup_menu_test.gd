extends GdUnitTestSuite
## Native routes, focus ownership and real-save state. Tests mount outside the live
## scene so the decorative 3D assets and update check never delay or network here.
var _runner: GdUnitSceneRunner
var _menu: Control

var _menu_cfg: Variant = null   # the profile's menu config: a Create table remembers the opponent there


func before_test() -> void:
	_menu_cfg = FileAccess.get_file_as_string(SetupOpponent.MENU_CFG) if FileAccess.file_exists(SetupOpponent.MENU_CFG) else null
	GameSystem.remember_pick("gf")   # an earlier suite's Create table may leave Firefight / Skirmish, which have no biome step
	_runner = scene_runner("res://scenes/startup_menu.tscn")
	_menu = _runner.scene()
	_menu.setup_lists = false   # the setup never asks the CDN for NACHTMAHR's lists here

func after_test() -> void:
	if _menu_cfg == null:
		DirAccess.remove_absolute(SetupOpponent.MENU_CFG)
	else:
		FileAccess.open(SetupOpponent.MENU_CFG, FileAccess.WRITE).store_string(_menu_cfg)
	_menu = null
	_runner = null

func test_primary_routes_are_grouped() -> void:
	var actions := _menu.find_child("MenuButtons",true,false)
	assert_int(actions.get_child_count()).is_equal(5)
	_menu.online_hub_lists = false
	_menu.view.buttons.OnlineBtn.pressed.emit()
	assert_bool(_menu.view.page_open is OnlineHub).is_true()

func test_continue_matches_actual_save_lookup() -> void:
	assert_bool(_menu.continue_btn.visible).is_equal(not SaveManager.latest_save_info().is_empty())
	assert_str(_menu._continue_path).is_equal(str(SaveManager.latest_save_info().get("path","")))

func test_first_visit_promotes_new_table_and_hides_save() -> void:
	_menu.view.set_save({})
	assert_bool(_menu.view.resume.visible).is_false()
	assert_bool(_menu.continue_btn.is_visible_in_tree()).is_false()
	assert_bool(_menu.start_battle_btn.primary).is_true()
	assert_str(_menu.view.welcome.text).is_equal("Your first table awaits.")

func test_saved_title_is_not_replaced_with_mockup_data() -> void:
	_menu.view.set_save({"name":"Meine eigene Runde","modified_unix":1727000000})
	assert_str(_menu.view.save_name.text).is_equal("Meine eigene Runde")
	assert_bool(_menu.start_battle_btn.primary).is_false()

func test_visible_focus_chain_loops_and_skips_hidden_routes() -> void:
	_menu.view.set_save({})
	var news: Control = _menu.view.news_card   # the news card joins the chain after Quit
	assert_object(_menu.start_battle_btn.get_node(_menu.start_battle_btn.focus_neighbor_top)).is_same(news)
	assert_object(_menu.exit_game_btn.get_node(_menu.exit_game_btn.focus_neighbor_bottom)).is_same(news)
	assert_object(news.get_node(news.focus_neighbor_bottom)).is_same(_menu.start_battle_btn)
	for button in _menu.view.main_buttons():
		assert_int(button.focus_mode).is_equal(Control.FOCUS_ALL)

func test_escape_closes_group_without_quit_dialog() -> void:
	_menu.view.buttons.LearnBtn.grab_focus()
	_menu.view.buttons.LearnBtn.pressed.emit()
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE
	event.pressed = true
	_menu._unhandled_key_input(event)
	if _menu.view.route_panel.visible:
		await _menu.view.route_closed
	assert_bool(_menu.view.route_panel.visible).is_false()
	assert_object(_menu._exit_card).is_null()
	assert_bool(_menu.view.buttons.LearnBtn.has_focus()).is_true()

func _esc() -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ESCAPE
		event.physical_keycode = KEY_ESCAPE
		event.pressed = down
		_menu.get_viewport().push_input(event)
	await _runner.simulate_frames(3)

## Esc answers what stands in front: an open scale question (proposed, then applied and waiting to be kept), then the Settings
## window. Quit is asked only once nothing is open.
func test_escape_in_settings_never_asks_to_quit(timeout := 60000) -> void:
	var until := Time.get_ticks_msec() + 20000
	while _menu.diorama.get_lighting_controller() == null and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	_menu.view.buttons.SettingsBtn.pressed.emit()
	await _runner.simulate_frames(3)
	var sheet: CanvasLayer = _menu._settings
	assert_bool(sheet.visible).is_true()
	var confirm := sheet.find_child("UiScaleConfirm", true, false) as UiScaleConfirm
	var slider: HSlider = sheet.find_children("*", "HSlider", true, false).filter(
		func(s: Node) -> bool: return str(s.get_meta("setting", "")) == "ui_scale")[0]
	var scale := GraphicsSettings.ui_scale
	for applied: bool in [false, true]:
		slider.value = scale + 0.2
		assert_bool(confirm.question_row().visible).is_true()
		if applied:
			confirm.apply()
			assert_float(GraphicsSettings.ui_scale).is_equal_approx(scale + 0.2, 0.001)
		await _esc()
		assert_object(_menu._exit_card).override_failure_message("Esc over the scale question asks to quit (applied: %s)" % applied).is_null()
		assert_float(GraphicsSettings.ui_scale).override_failure_message("Esc kept the new scale (applied: %s)" % applied).is_equal_approx(scale, 0.001)
		assert_bool(confirm.question_row().visible).is_false()
		assert_float(slider.value).is_equal_approx(scale, 0.001)
		assert_bool(sheet.visible).override_failure_message("one Esc closed the question and Settings (applied: %s)" % applied).is_true()
	await _esc()
	assert_object(_menu._exit_card).override_failure_message("Esc in Settings asks to quit").is_null()
	assert_bool(sheet.visible).override_failure_message("Esc did not close Settings").is_false()
	await _esc()
	assert_object(_menu._exit_card).override_failure_message("Esc on the bare menu no longer asks to quit").is_not_null()

func test_group_focus_cycles_inside_group() -> void:
	_menu.view.show_route("help")
	var report: Button = _menu.view.buttons.ReportProblemBtn
	assert_object(report.get_node(report.focus_next)).is_same(_menu.view.route_back)
	assert_object(_menu.view.route_back.get_node(_menu.view.route_back.focus_next)).is_same(_menu.view.buttons.HelpTutorialBtn)

func test_existing_routes_keep_their_own_handlers() -> void:
	for pair in [[_menu.start_battle_btn,_menu._on_start_battle_pressed],[_menu.continue_btn,_menu._on_continue_pressed],
		[_menu.load_battle_btn,_menu._on_load_battle_pressed],[_menu.credits_btn,_menu._on_credits_pressed]]:
		assert_bool(pair[0].pressed.is_connected(pair[1])).is_true()

## Enter in the host's name field is "Prepare table" (red on main: nothing happened).
func test_enter_in_the_host_name_field_prepares_the_table() -> void:
	_menu.online_hub_lists = false
	_menu._open_online_hub()
	assert_object(_menu._table_setup).is_null()
	var hub: OnlineHub = _menu.view.page_open
	hub.name_field.text_submitted.emit(hub.name_field.text)
	assert_object(_menu._table_setup).is_not_null()
	var dialog: TableSizeDialog = _menu._table_setup
	dialog.opponent.choose_who("local")
	assert_str(dialog._back.text).is_equal("←  Back to Play online")
	assert_str((dialog.find_child("BackWide", true, false) as Button).text).is_equal("Back to Play online")
	assert_str((dialog._wide_only[0] as Label).text.strip_edges()).is_equal("PLAY ONLINE  /  PREPARE YOUR TABLE")
	dialog._on_close()
	assert_bool(hub.prepare_button.has_focus()).is_true()


func test_load_opens_real_nml_file_dialog() -> void:
	_menu.load_battle_btn.pressed.emit()
	assert_object(_menu._save_browser).is_not_null()
	_menu._save_browser.browse_button.pressed.emit()
	assert_int(_menu._save_browser.file_dialog.file_mode).is_equal(FileDialog.FILE_MODE_OPEN_FILE)
	assert_bool(_menu._save_browser.file_dialog.visible).is_true()
	_menu._save_browser.file_dialog.hide()

func test_tutorial_entry_arms_existing_runtime_flags() -> void:
	var mode = ProjectSettings.get_setting("niemandsland/tutorial_mode",false)
	var lesson = ProjectSettings.get_setting("niemandsland/tutorial_lesson","")
	_menu._arm_tutorial_flags("T-04")
	var result = ProjectSettings.get_setting("niemandsland/tutorial_lesson")
	ProjectSettings.set_setting("niemandsland/tutorial_mode",mode)
	ProjectSettings.set_setting("niemandsland/tutorial_lesson",lesson)
	assert_str(result).is_equal("T-04")


func test_return_from_lesson_opens_chapter_picker_and_clears_flag() -> void:
	var key := "niemandsland/open_game_school"
	var previous: Variant = ProjectSettings.get_setting(key, false)
	ProjectSettings.set_setting(key, true)
	var menu: Control = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	add_child(menu)
	await get_tree().process_frame
	var found: bool = menu.view.page_open is LearnPage   # the lesson page, not a window
	var cleared: bool = not ProjectSettings.get_setting(key, false)
	ProjectSettings.set_setting(key, previous)
	assert_bool(found).is_true()
	assert_bool(cleared).is_true()


func test_normal_menu_boot_does_not_open_chapter_picker() -> void:
	var key := "niemandsland/open_game_school"
	var previous: Variant = ProjectSettings.get_setting(key, false)
	ProjectSettings.set_setting(key, false)
	var menu: Control = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	add_child(menu)
	await get_tree().process_frame
	var found: bool = menu.view.page_open != null
	ProjectSettings.set_setting(key, previous)
	assert_bool(found).is_false()

func test_menu_never_creates_game_or_atmosphere_controllers() -> void:
	assert_object(_menu.find_child("NetworkManager",true,false)).is_null()
	assert_object(_menu.find_child("AtmosphereController",true,false)).is_null()
	assert_bool(_menu.diorama._diorama_built).is_false()

## Step 44: from the menu the settings sheet is modal with the scrim (red on main: no scrim, clicks pass through to the
## menu behind it). The table keeps it see-through (e2e_settings_inventory_test).
func test_settings_from_the_menu_are_modal_with_the_scrim() -> void:
	await assert_error(func() -> void: _menu._on_settings_pressed()).is_success()
	var root := _menu._settings.get_child(0) as Control
	assert_bool((root.get_node("Scrim") as ColorRect).visible).override_failure_message("no scrim in the menu").is_true()
	assert_int(root.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	_menu._settings.hide()

func test_rebuild_keeps_main_actions_usable() -> void:
	_menu._on_diorama_rebuild_started()
	assert_bool(_menu.start_battle_btn.is_visible_in_tree()).is_true()
	assert_bool(_menu.start_battle_btn.disabled).is_false()
	assert_str(_menu.view.status.text).contains("Preparing background")

func test_new_table_configuration_can_cancel_without_leaving_menu() -> void:
	_menu.start_battle_btn.pressed.emit()
	assert_object(_menu._table_setup).is_not_null()
	_menu._table_setup.opponent.choose_who("online")
	assert_str(_menu._table_setup._back.text).is_equal("←  Back to main menu")
	assert_str((_menu._table_setup.find_child("BackWide", true, false) as Button).text).is_equal("Back to main menu")
	assert_bool(_menu._transitioning).is_false()
	assert_bool(_menu.view.visible).is_false()
	_menu._table_setup._on_close()
	assert_bool(_menu.view.visible).is_true()
	assert_object(_menu._table_setup).is_null()
	assert_bool(_menu._transitioning).is_false()

func test_host_setup_cancel_does_not_arm_network_or_table_state() -> void:
	var pending = ProjectSettings.get_setting("niemandsland/pending_internet_lobby",false)
	var setup = ProjectSettings.get_setting("niemandsland/pending_table_setup",{})
	_menu._show_table_setup({"niemandsland/pending_internet_lobby":true})
	_menu._table_setup._on_close()
	assert_bool(ProjectSettings.get_setting("niemandsland/pending_internet_lobby",false)).is_equal(pending)
	assert_dict(ProjectSettings.get_setting("niemandsland/pending_table_setup",{})).is_equal(setup)

class MenuTransitionProbe extends "res://scripts/startup_menu.gd":
	var entered_game := false
	func _transition_to_game() -> void:
		entered_game = true

func test_host_creation_commits_selected_table_and_network_settings_together() -> void:
	var keys := ["niemandsland/pending_table_setup","niemandsland/pending_internet_lobby","niemandsland/internet_is_host","niemandsland/internet_relay_url","niemandsland/player_name","niemandsland/internet_public"]
	var previous := {}
	for key in keys:
		previous[key] = ProjectSettings.get_setting(key,null)
	var probe = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	probe.set_script(MenuTransitionProbe)
	add_child(probe)
	probe.setup_lists = false
	probe.online_hub_lists = false
	probe._open_online_hub()
	var hub: OnlineHub = probe.view.page_open
	hub.public_check.button_pressed = true
	hub.prepare_button.pressed.emit()
	var started_early: bool = probe.entered_game
	probe._table_setup._select_biome("arid_desert")
	probe._table_setup._select_size("square")
	probe._table_setup._confirm()
	await get_tree().create_timer(HudTokens.DUR_COMMIT + 0.1).timeout   # the commit beat, then the screen change
	var result := {}
	for key in keys:
		result[key] = ProjectSettings.get_setting(key,null)
		ProjectSettings.set_setting(key,previous[key])
	assert_bool(started_early).is_false()
	assert_bool(probe.entered_game).is_true()
	assert_vector(result["niemandsland/pending_table_setup"].size).is_equal(Vector2(4,4))
	assert_str(result["niemandsland/pending_table_setup"].biome).is_equal("arid_desert")
	assert_bool(result["niemandsland/pending_internet_lobby"]).is_true()
	assert_bool(result["niemandsland/internet_is_host"]).is_true()
	assert_bool(result["niemandsland/internet_public"]).is_true()

func test_grassland_card_hands_main_a_table_biome_id() -> void:
	# The chooser's selection reaches table.set_biome unchanged (main.gd), which rejects ids outside
	# table.gd BIOMES — the Grassland card used to send "grassland" ("Unknown biome", table unchanged).
	var previous = ProjectSettings.get_setting("niemandsland/pending_table_setup",null)
	var probe = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	probe.set_script(MenuTransitionProbe)
	add_child(probe)
	probe.setup_lists = false
	probe._on_start_battle_pressed()
	var card: Button = null
	for key in probe._table_setup._biome_buttons:
		if probe._table_setup._biome_buttons[key].text == "Grassland":
			card = probe._table_setup._biome_buttons[key]
	assert_object(card).is_not_null()
	if card == null:
		return
	card.pressed.emit()
	probe._table_setup._confirm()
	var setup = ProjectSettings.get_setting("niemandsland/pending_table_setup",{})
	ProjectSettings.set_setting("niemandsland/pending_table_setup",previous)
	assert_str(setup.biome).is_equal("temperate_grassland")
	assert_bool(preload("res://scripts/table.gd").BIOMES.has(setup.biome)).is_true()

## The error screen's card (the refusal itself: test/core_required_test.gd): the player's paragraph, the developer's
## paragraph under it, one Quit button and no way past it.
func test_core_missing_dialog_shows_the_notice_with_quit_only() -> void:
	var card: Variant = _menu._show_core_missing_dialog()
	assert_bool(card is PromptCard).override_failure_message("the core notice is not a prompt card").is_true()
	if card is not PromptCard:
		return
	assert_bool(card.get_parent() == _menu).is_true()
	assert_str(card.title).is_equal(CoreLoadNotice.TITLE)
	assert_str(card.ok_button.text).is_equal(CoreLoadNotice.QUIT)
	assert_object(card.cancel_button).is_null()
	var texts := _label_texts(card)
	assert_bool(texts.has(CoreLoadNotice.TEXT)).is_true()
	assert_bool(texts.has(CoreLoadNotice.DEV_TEXT)).is_true()   # its own paragraph
	card.ok_button.pressed.emit()
	assert_bool(await card.answer()).is_true()

## The report card: the saved path in a mono well, "Open folder" beside OK (sheet 08; red on main: one text with the path).
func test_the_report_card_shows_the_path_in_a_well_with_an_open_folder_action() -> void:
	var card: Variant = _menu._show_report_saved("/home/x/niemandsland_report_2026-11-26.zip")
	assert_bool(card is PromptCard).override_failure_message("no report card").is_true()
	if card is not PromptCard:
		return
	await get_tree().process_frame
	var well: Label = null
	for label: Node in card.find_children("*", "Label", true, false):
		if (label as Label).text.ends_with("niemandsland_report_2026-11-26.zip"):
			well = label as Label
	assert_object(well).is_not_null()
	if well != null:
		assert_object(well.get_theme_font("font")).is_same(HouseStyle.mono())
		assert_str(String(well.get_parent().theme_type_variation)).is_equal(String(HouseStyle.CARD))
	var actions: Array = card.ok_button.get_parent().get_children()
	assert_str((actions[0] as Button).text).is_equal("Open folder")
	assert_str((actions[1] as Button).text).is_equal("OK")
	(actions[0] as Button).pressed.emit()
	assert_str(str(await card.answer())).is_equal("folder")


## The one-line notice made a window as wide as its text (1,489 px); the card wraps at its own width.
func test_core_missing_notice_wraps_its_line() -> void:
	var card: Variant = _menu._show_core_missing_dialog()
	assert_bool(card is PromptCard).override_failure_message("the core notice is not a prompt card").is_true()
	if card is not PromptCard:
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var panel: Control = card.find_child("Card", true, false)
	assert_float(panel.size.x).override_failure_message("the notice card is %s px wide" % panel.size.x).is_less(700.0)
	for label: Node in card.find_children("*", "Label", true, false):
		if CoreLoadNotice.TEXT.contains((label as Label).text):
			assert_bool((label as Label).autowrap_mode != TextServer.AUTOWRAP_OFF).is_true()
	card.ok_button.pressed.emit()


## Auto-update unavailable and Report a problem are the same OK-only card; the helper is what they call.
func test_notice_is_an_ok_only_card_that_frees_itself() -> void:
	assert_bool(_menu.has_method("_show_notice")).override_failure_message("no notice helper").is_true()
	if not _menu.has_method("_show_notice"):
		return
	var card: PromptCard = _menu.call("_show_notice", "Report a problem", "Saved an anonymised diagnostics file to:\nx")
	assert_str(card.title).is_equal("Report a problem")
	assert_object(card.cancel_button).is_null()
	card.ok_button.pressed.emit()
	await get_tree().create_timer(0.45).timeout  # the card fades out first
	assert_bool(not is_instance_valid(card) or card.is_queued_for_deletion()).is_true()


## The longest answer to a failed update fits on its card, and the card fits in the window.
func test_the_notice_of_a_failed_update_fits_the_window() -> void:
	var why := "there is not enough free space on the disk, 1024 MB are needed"
	var card: PromptCard = _menu.call("_show_notice", "Update not installed", SelfUpdater.notice(why, false, UpdateChecker.RELEASES_PAGE_URL))
	await get_tree().process_frame
	await get_tree().process_frame
	var panel: Control = card.find_child("Card", true, false)
	assert_bool(_menu.get_viewport_rect().encloses(panel.get_global_rect())).override_failure_message("card %s" % panel.get_global_rect()).is_true()
	assert_str(" ".join(_label_texts(card))).contains(why).contains("unzip it over your Niemandsland folder")
	card.ok_button.pressed.emit()


func _label_texts(root: Node) -> Array[String]:
	var texts: Array[String] = []
	for label: Node in root.find_children("*", "Label", true, false):
		texts.append((label as Label).text)
	return texts


## Footer links lost letters on hover ("Help & feedba"): only the resting state had the 10 px box, the theme's
## own hover box is wider and left the text less room. RED on main (hover and pressed differ), GREEN with one box.
func test_footer_links_keep_one_box_for_every_state() -> void:
	for id: String in ["HelpBtn","CreditsBtn","ExitGameBtn"]:
		var link: Button = _menu.view.buttons[id]
		var rest := link.get_theme_stylebox("normal").get_minimum_size()
		for state: String in ["hover","pressed"]:
			var box := link.get_theme_stylebox(state).get_minimum_size()
			assert_vector(box).override_failure_message("%s: the %s box needs %s, the resting box %s" % [id,state,box,rest]).is_equal(rest)

## Step 61: the setup fades in from the menu and out to the table over the screen time (red on main: it pops in
## at full opacity and is gone at once). Reduce Motion stays off here (the test profile's default).
func test_the_table_setup_fades_in_and_out() -> void:
	var previous = ProjectSettings.get_setting("niemandsland/pending_table_setup", null)
	var probe = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	probe.set_script(MenuTransitionProbe)
	add_child(probe)
	probe.setup_lists = false
	probe._on_start_battle_pressed()
	var dialog: Window = probe._table_setup
	var content := dialog.get_child(0) as Control
	assert_float(content.modulate.a).override_failure_message("the setup pops in").is_less(0.5)
	await get_tree().create_timer(HudTokens.DUR_SCREEN + 0.15).timeout
	assert_float(content.modulate.a).is_equal_approx(1.0, 0.01)
	dialog._confirm()
	await get_tree().create_timer(HudTokens.DUR_COMMIT + 0.05).timeout   # the commit beat (step 62) comes first
	assert_bool(probe.entered_game).is_true()
	assert_bool(is_instance_valid(dialog) and dialog.visible).override_failure_message("the setup is gone at once").is_true()
	await get_tree().create_timer(HudTokens.DUR_SCREEN + 0.15).timeout
	ProjectSettings.set_setting("niemandsland/pending_table_setup", previous)
	assert_bool(is_instance_valid(dialog)).override_failure_message("the faded setup is not freed").is_false()

## Boot and menu share one colour: a cover in the sheet colour stands over the backdrop and fades off after the
## backdrop's first frame. RED on main: no cover.
func test_boot_cover_has_the_sheet_colour_and_fades_off() -> void:
	var cover := _menu.find_child("BootCover", true, false) as ColorRect
	assert_object(cover).override_failure_message("the menu has no boot cover").is_not_null()
	if cover == null:
		return
	assert_vector(Vector3(cover.color.r, cover.color.g, cover.color.b)).is_equal_approx(
		Vector3(HouseStyle.SHEET_FILL.r, HouseStyle.SHEET_FILL.g, HouseStyle.SHEET_FILL.b), Vector3.ONE * 0.001)
	assert_int(cover.mouse_filter).is_equal(Control.MOUSE_FILTER_IGNORE)
	assert_int(cover.get_index()).is_less(_menu.view.get_index())
	await get_tree().create_timer(1.2).timeout
	assert_bool(not is_instance_valid(cover) or cover.is_queued_for_deletion()).override_failure_message(
		"the cover stayed over the menu").is_true()

## Step 29: a new table's loading picture names it - biome, system and size over the biome's picture; a load keeps
## the plain overlay (red on main: the overlay only says LOADING).
func test_the_loading_picture_names_a_new_table() -> void:
	var previous = ProjectSettings.get_setting("niemandsland/pending_table_setup", null)
	ProjectSettings.set_setting("niemandsland/pending_table_setup", {"size": Vector2(6, 4), "biome": "urban_ruins", "system": "gf"})
	var overlay: LoadingOverlay = auto_free(LoadingOverlay.new())
	add_child(overlay)
	if _menu.has_method("_name_the_table"):
		_menu._name_the_table(overlay)
	ProjectSettings.set_setting("niemandsland/pending_table_setup", null)   # the plain case below: no setup pending
	assert_str(overlay._title.text).override_failure_message("the overlay does not name the table").is_equal("Urban ruins")
	assert_str(overlay._subtitle.text if overlay.get("_subtitle") != null else "").is_equal("Grimdark Future · 6 × 4 ft")
	assert_object(overlay.find_child("Backdrop", true, false)).override_failure_message("no biome picture").is_not_null()
	var plain: LoadingOverlay = auto_free(LoadingOverlay.new())
	add_child(plain)
	if _menu.has_method("_name_the_table"):
		_menu._name_the_table(plain)   # no pending setup any more: the plain overlay
	ProjectSettings.set_setting("niemandsland/pending_table_setup", previous)
	assert_bool(plain._title.visible).override_failure_message("a load must keep the plain overlay").is_false()

## The music bows out: its player moves to the root, outlives the menu's scene change and ends in silence
## instead of being cut. RED on main: nothing hands the player over.
func test_music_bows_out_to_silence_on_the_root() -> void:
	assert_bool(_menu.has_method("_hand_over_music")).override_failure_message("no hand-over of the music").is_true()
	if not _menu.has_method("_hand_over_music") or _menu._music_player == null:
		return
	var player: AudioStreamPlayer = _menu._music_player
	player.volume_db = -12.0
	_menu.call("_hand_over_music")
	assert_bool(player.get_parent() == get_tree().root).is_true()
	_menu.queue_free()
	await get_tree().create_timer(0.35).timeout
	assert_bool(is_instance_valid(player)).override_failure_message("the player did not outlive the menu").is_true()
	var last := 0.0
	var deadline := Time.get_ticks_msec() + 1500
	while is_instance_valid(player) and Time.get_ticks_msec() < deadline:
		last = player.volume_db
		await get_tree().process_frame
	assert_bool(is_instance_valid(player)).override_failure_message("the player never went away").is_false()
	assert_float(last).override_failure_message("the music was not silent at the end: %s dB" % last).is_less(-60.0)


## While a sheet is open the music sits at -18 dB and returns to the bed when it closes. RED on main: no ducking.
func test_music_sits_lower_while_a_sheet_is_open() -> void:
	var player: AudioStreamPlayer = _menu._music_player
	if player == null:
		return
	player.volume_db = -12.0
	_menu._on_credits_pressed()
	await get_tree().create_timer(0.5).timeout
	assert_float(player.volume_db).override_failure_message("the music stayed at %s dB" % player.volume_db).is_equal_approx(-18.0, 0.5)
	for child: Node in _menu.get_children():
		if child is AcceptDialog:
			(child as AcceptDialog).hide()
	await get_tree().create_timer(0.5).timeout
	assert_float(player.volume_db).is_equal_approx(-12.0, 0.5)



## Step 62, the commit beat: Create table sweeps a fill across its button over DUR_COMMIT and plays the commit tone,
## and only then does the screen change (red on main: the screen changes at once, no sweep).
func test_create_table_commits_with_a_sweep_before_the_screen_changes() -> void:
	var probe = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	probe.set_script(MenuTransitionProbe)
	add_child(probe)
	probe.setup_lists = false
	probe._on_start_battle_pressed()
	var create: Button = probe._table_setup._create
	probe._table_setup._confirm()
	assert_bool(probe.entered_game).override_failure_message("the screen changed before the beat").is_false()
	assert_object(create.find_child("CommitSweep", false, false)).override_failure_message("no sweep on Create table").is_not_null()
	await get_tree().create_timer(HudTokens.DUR_COMMIT + 0.1).timeout
	assert_bool(probe.entered_game).is_true()
	assert_bool(UiFeedback.has_method("play_commit")).override_failure_message("no commit tone").is_true()


## Spec 97 (step 97.11): Create table carries who is at the table. Solo stores NACHTMAHR's list and no online key;
## the online room from "Start battle" is a private room under the saved name; a hub start switched to Solo is no
## room; the online card locks the Automatic rules pick (red before: no opponent in the setup's hand-over).
const OPP_KEY := "niemandsland/pending_table_opponent"
const HOST_KEYS := ["niemandsland/pending_internet_lobby", "niemandsland/internet_is_host",
	"niemandsland/internet_relay_url", "niemandsland/player_name", "niemandsland/internet_public"]
const MANIFEST := {"alien_hives": {"name": "Alien Hives", "lists": [{"points": 3000, "file": "alien_hives_3000.json"}]}}


func _create_with(who: String, host_settings: Dictionary = {}) -> Dictionary:
	var keys: Array = HOST_KEYS + [OPP_KEY, "niemandsland/pending_table_setup", "niemandsland/pending_table_layout"]
	var previous := {}
	for key: String in keys:
		previous[key] = ProjectSettings.get_setting(key, null)
		ProjectSettings.set_setting(key, null)
	var probe = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	probe.set_script(MenuTransitionProbe)
	add_child(probe)
	probe.setup_lists = false
	probe._show_table_setup(host_settings)
	var opponent: SetupOpponent = probe._table_setup.get("opponent")
	if opponent == null:
		for key: String in keys:
			ProjectSettings.set_setting(key, previous[key])
		return {}
	opponent.set_manifest(MANIFEST)
	opponent.choose_who(who)
	probe._table_setup._confirm()
	await get_tree().create_timer(HudTokens.DUR_COMMIT + 0.1).timeout
	var result := {}
	for key: String in keys:
		result[key] = ProjectSettings.get_setting(key, null)
		ProjectSettings.set_setting(key, previous[key])
	return result


func test_solo_hands_nachtmahrs_list_over_and_no_room() -> void:
	var result := await _create_with("solo")
	assert_dict(result).override_failure_message("no opponent in the setup").is_not_empty()
	if result.is_empty():
		return
	assert_dict(result[OPP_KEY]).is_equal({"who": "solo", "file": "alien_hives_3000.json", "slot": 2,
		"label": "NACHTMAHR · Alien Hives · 3000"})
	assert_object(result["niemandsland/pending_internet_lobby"]).is_null()


func test_an_online_room_from_start_battle_is_private_under_the_saved_name() -> void:
	var result := await _create_with("online")
	if result.is_empty():
		fail("no opponent in the setup")
		return
	assert_bool(result["niemandsland/pending_internet_lobby"]).is_true()
	assert_bool(result["niemandsland/internet_is_host"]).is_true()
	assert_bool(result["niemandsland/internet_public"]).is_false()
	assert_str(str(result["niemandsland/internet_relay_url"])).is_equal(InternetLobby.DEFAULT_RELAY_URL)
	assert_str(str(result["niemandsland/player_name"])).is_equal(PlayerIdentity.load_saved_name())
	assert_str(str(result[OPP_KEY].who)).is_equal("online")


func test_a_hub_start_switched_to_solo_opens_no_room() -> void:
	var hub := OnlineHub.host_settings("Ashfall", InternetLobby.DEFAULT_RELAY_URL, true)
	var result := await _create_with("solo", hub)
	if result.is_empty():
		fail("no opponent in the setup")
		return
	for key: String in HOST_KEYS:
		assert_object(result[key]).override_failure_message(key).is_null()


func test_the_online_card_locks_automatic_rules() -> void:
	var probe = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	probe.set_script(MenuTransitionProbe)
	add_child(probe)
	probe.setup_lists = false
	probe._show_table_setup()
	var dialog: TableSizeDialog = probe._table_setup
	dialog.selected_rules = RulesAutomation.Level.AUTOMATIC
	var opponent: SetupOpponent = dialog.get("opponent")
	if opponent == null:
		fail("no opponent in the setup")
		return
	opponent.choose_who("online")
	assert_int(dialog.selected_rules).is_equal(RulesAutomation.Level.MANUAL)
	assert_bool(dialog.online).is_true()
	dialog._on_close()


## Spec 97 (step 97.12): Create table remembers the opponent; the next setup opens on it (a hub start does not).
func test_the_next_setup_opens_on_the_remembered_opponent() -> void:
	await _create_with("local")
	var probe = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	probe.set_script(MenuTransitionProbe)
	add_child(probe)
	probe.setup_lists = false
	probe._show_table_setup()
	assert_str(probe._table_setup.opponent.who).is_equal("local")
	probe._table_setup._on_close()


## Sheet 08 / 01: the core notice is a warning, its title gold; the version line has its dot (red before: accent title,
## no dot).
func test_the_core_notice_title_is_gold_and_the_version_line_has_its_dot() -> void:
	var card: PromptCard = _menu._show_core_missing_dialog()
	var title := card.get("_title_label") as Label
	assert_str(title.get_theme_color("font_color").to_html(false)).is_equal(HouseStyle.GOLD.to_html(false))
	card.ok_button.pressed.emit()
	assert_str(_menu.view.version.text).contains("OnePageRules  ·  ")


## Gap review 28.11. (sheet 06b): after "Create table" the setup faded out onto the engine's grey (76, 76, 76) for about
## 0.3 s - the menu hidden, the loading picture still fading in from 0. Now the clear colour is the sheet colour and the
## loading picture stands opaque from its first frame (red before: clear colour (0.3, 0.3, 0.3), no such helper).
func test_the_hand_over_never_shows_the_engine_grey() -> void:
	var clear: Color = ProjectSettings.get_setting("rendering/environment/defaults/default_clear_color", Color(0.3, 0.3, 0.3))
	assert_bool(clear.is_equal_approx(HouseStyle.SHEET_FILL)).override_failure_message("clear colour %s" % clear).is_true()
	assert_bool(_menu.has_method("_add_loading_overlay")).override_failure_message("no opaque hand-over overlay").is_true()
	if not _menu.has_method("_add_loading_overlay"):
		return
	var overlay: LoadingOverlay = _menu.call("_add_loading_overlay")
	await get_tree().process_frame
	assert_float(overlay._content.modulate.a).override_failure_message("the loading picture fades in over bare grey").is_equal(1.0)
	overlay.queue_free()


## Gap review 29.11. (sheets 01, 01b): the headline, the save name and the row titles read lighter and wider than drawn.
## The browser sets Inter's optical size from the text size (display cut from 32 px); the engine left it at 14 px. They
## now carry it, and the save name stands at 500 as drawn (red before: no optical-size axis, the save name at 400).
func test_the_menu_titles_use_inters_optical_size() -> void:
	var server := TextServerManager.get_primary_interface()
	var axes := func(font: Font) -> Dictionary:
		return (font as FontVariation).variation_opentype if font is FontVariation else {}
	var expected := [[_menu.view.welcome.get_theme_font("font"), 500, 32],
		[_menu.view.save_name.get_theme_font("font"), 500, 26],
		[_menu.view.buttons.OnlineBtn.title_font(), 500, 22]]
	for row: Array in expected:
		var got: Dictionary = axes.call(row[0])
		assert_int(int(got.get(server.name_to_tag("wght"), 400))).is_equal(row[1])
		assert_int(int(got.get(server.name_to_tag("opsz"), 14))).override_failure_message(
			"optical size %s, drawn %d" % [got.get(server.name_to_tag("opsz"), "unset"), row[2]]).is_equal(row[2])


## Gap review 29.11. (sheet 06b): the loading block stood low until the table's gate named its stages, then jumped up by
## the marks' row and its air (about 100 px). The hand-over's picture carries the marks from its first frame, so the gate's
## names move nothing (red before: the eyebrow rose by the row's height when set_stages arrived).
func test_the_hand_over_block_does_not_move_when_the_stages_arrive() -> void:
	var overlay: LoadingOverlay = _menu.call("_add_loading_overlay")
	await get_tree().process_frame
	await get_tree().process_frame
	var before := overlay._label.global_position.y
	overlay.set_stages(PackedStringArray(TableRevealGate.STAGES))   # what the gate does once main is up
	await get_tree().process_frame
	await get_tree().process_frame
	var moved := overlay._label.global_position.y - before
	assert_float(moved).override_failure_message("the block moved %.0f px when the stages arrived" % moved).is_equal_approx(0.0, 0.5)
	assert_int(overlay.find_children("StageMarks", "", true, false).size()).override_failure_message(
		"the stage row is built twice").is_equal(1)
	overlay.queue_free()


## Gap review 28.11. (06b), second half: the setup fades out onto the loading picture, not onto its own window's clear
## colour - the window drops its background for the fade (red before: one flat frame of (14, 22, 28) between them).
func test_the_setup_fades_out_onto_the_loading_picture() -> void:
	var probe = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	probe.set_script(MenuTransitionProbe)
	add_child(probe)
	probe.setup_lists = false
	probe._show_table_setup()
	var setup: Window = probe._table_setup
	setup._confirm()
	await get_tree().create_timer(HudTokens.DUR_COMMIT + 0.05).timeout   # the commit beat, then the fade starts
	assert_bool(probe.entered_game).is_true()
	assert_bool(is_instance_valid(setup) and setup.transparent_bg).override_failure_message(
		"the fading setup draws its own background").is_true()


## Gap review 28.11. (sheet 08): the report card names the folder and the file ("Desktop / file.zip"), not the full path
## with the user's home in it (red before: "/home/player/Desktop/niemandsland_report_….zip").
func test_the_report_card_names_folder_and_file_only() -> void:
	var card: Variant = _menu._show_report_saved("/home/player/Desktop/niemandsland_report_2026-11-26.zip")
	if card is not PromptCard:
		fail("no report card")
		return
	var texts: Array = (card as Node).find_children("*", "Label", true, false).map(
		func(l: Node) -> String: return (l as Label).text)
	assert_array(texts).contains(["Desktop / niemandsland_report_2026-11-26.zip"])
	assert_bool(texts.any(func(t: String) -> bool: return t.contains("/home/"))).override_failure_message(
		"the card shows the home folder").is_false()


## Maintainer 29.11.: the menu's sheets blur the scene behind their scrim, as sheets 05, 08 and 09 draw it (the settings
## sheet, the dialogs, the cards); the table keeps the plain scrim. RED on main: every scrim is a flat colour.
func test_the_menu_sheets_blur_what_stands_behind_them() -> void:
	var blurs := func(scrim: CanvasItem) -> bool:
		return scrim != null and scrim.material is ShaderMaterial \
			and (scrim.material as ShaderMaterial).shader.resource_path == "res://shaders/sheet_blur.gdshader"
	_menu._on_settings_pressed()
	assert_bool(blurs.call(_menu._settings.get_child(0).get_node("Scrim"))).override_failure_message("settings: flat scrim").is_true()
	_menu._settings.hide()
	_menu._on_credits_pressed()
	assert_bool(blurs.call(_menu.find_child("DialogScrim", false, false))).override_failure_message("credits: flat scrim").is_true()
	_menu._on_exit_pressed()
	await get_tree().process_frame
	assert_bool(blurs.call(_menu._exit_card._scrim)).override_failure_message("quit card: flat scrim").is_true()
	_menu._exit_card.queue_free()
	var away := _menu.get_parent()
	away.remove_child(_menu)
	var table_card: PromptCard = auto_free(PromptCard.new("At the table", "", "OK", ""))
	add_child(table_card)
	table_card._fade(true)
	assert_object(table_card._scrim.material).override_failure_message("the blur outlived the menu").is_null()
	away.add_child(_menu)


## Maintainer 29.11.: "Menu background" is the Graphics page's seventh row, after Table frame (sheet 05), not a row of
## Display. RED on main: it stands on Display.
func test_menu_background_is_the_last_graphics_row() -> void:
	_menu._on_settings_pressed()
	var settings: Node = _menu._settings
	var graphics: Node = settings._page("Graphics")
	var row: Node = null
	for label: Node in settings.find_children("*", "Label", true, false):
		if (label as Label).text == "Menu background":
			row = label
	assert_object(row).override_failure_message("no Menu background row").is_not_null()
	assert_bool(graphics.is_ancestor_of(row)).override_failure_message("Menu background is not on Graphics").is_true()
	assert_bool(graphics.get_child(graphics.get_child_count() - 1).is_ancestor_of(row)) \
		.override_failure_message("Menu background is not the page's last row").is_true()
	settings.hide()


## The files of the game are about to change under it: the live scene gives way to its still and nothing is loaded any more. When the
## update has failed, the scene comes back only over files that are known to be whole.
func test_the_backdrop_stands_still_while_an_update_changes_the_files(whole: bool, test_parameters := [[true], [false]]) -> void:
	var diorama: MenuDiorama = _menu.diorama
	_menu._on_update_progress("Extracting", -1.0, null)
	assert_object(diorama._camera).is_not_null()
	_menu._on_update_progress("Installing", -1.0, null)
	assert_int(diorama.get_child_count()).is_equal(0)
	assert_float(diorama._cover_alpha).is_equal(1.0)
	await _runner.simulate_frames(5)
	assert_int(diorama.get_child_count()).is_equal(0)
	assert_float(diorama._cover_alpha).is_equal(1.0)
	var updater := SelfUpdater.new()
	_menu.add_child(updater)
	updater.old_version_works = whole
	var path := OS.get_environment("PATH")
	OS.set_environment("PATH", "/nowhere")   # no browser is found, so none comes up
	_menu._on_update_failed("the disk is full", null, updater, "")
	OS.set_environment("PATH", path)
	await _runner.simulate_frames(5)
	assert_int(diorama.get_child_count()).is_equal(1 if whole else 0)
	assert_bool(diorama._camera != null).is_equal(whole)


## An update that fails in the frame in which the exchange began: what has just been taken down is not taken down once more.
func test_the_backdrop_is_taken_down_once(comes_back: bool, test_parameters := [[false], [true]]) -> void:
	var diorama: MenuDiorama = _menu.diorama
	await assert_error(_rests_and.bind(diorama, comes_back)).is_success()
	await _runner.simulate_frames(5)
	assert_int(diorama.get_child_count()).is_equal(1 if comes_back else 0)


func _rests_and(diorama: MenuDiorama, comes_back: bool) -> void:
	diorama.rest(true)
	diorama.rest(not comes_back)


class MenuThatEnds extends "res://scripts/startup_menu.gd":
	var ended := false

	func _end_game() -> void:
		ended = true


## Nobody plays on over files that may have changed underneath: when the player has read the notice, the game ends. Over a whole version it goes on.
func test_closing_the_notice_ends_a_game_that_may_not_be_whole(whole: bool, test_parameters := [[true], [false]]) -> void:
	var menu: Control = auto_free(load("res://scenes/startup_menu.tscn").instantiate())
	menu.set_script(MenuThatEnds)
	add_child(menu)
	menu.setup_lists = false
	var updater := SelfUpdater.new()
	menu.add_child(updater)
	updater.old_version_works = whole
	var path := OS.get_environment("PATH")
	OS.set_environment("PATH", "/nowhere")   # no browser is found, so none comes up
	menu._on_update_failed("the disk is full", null, updater, "")
	OS.set_environment("PATH", path)
	await _runner.simulate_frames(5)
	var cards := menu.get_children().filter(func(child: Node) -> bool: return child is PromptCard)
	assert_array(cards).has_size(1)
	assert_bool(menu.ended).is_false()
	cards[0].ok_button.pressed.emit()
	for i in 240:
		if menu.ended or not is_instance_valid(cards[0]):
			break
		await get_tree().process_frame
	await _runner.simulate_frames(5)
	assert_bool(menu.ended).is_equal(not whole)
