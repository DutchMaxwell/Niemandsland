extends GdUnitTestSuite
## The way back of the menu pages (online, learn) and of the setup (sheets 02, 03, 07 .back): chevron, the FULL label
## and the Esc cap stand inside one frame, and the focus ring shows only after keyboard focus.
## Red before: the page's button was as wide as its text with no room for its own frame (the label read "Main m" on the
## maintainer's screen), the Esc cap stood beside the button, and opening a page lit the focus ring at rest.

var _original_size: Vector2i


func before() -> void:
	_original_size = get_tree().root.size


func after_test() -> void:
	get_tree().root.size = _original_size


func _page(window: Vector2) -> MenuPage:
	var host: Control = auto_free(Control.new())
	host.size = window
	add_child(host)
	var page := MenuPage.new()
	host.add_child(page)
	page.size = host.size
	for _i in 3:
		await get_tree().process_frame
	return page


## The label's whole text fits between the chevron and the cap, and the cap is a child inside the button's rect.
func _assert_whole(back: Button, where: String) -> void:
	assert_bool(back.clip_text).override_failure_message(where + ": the label clips").is_false()
	assert_int(back.text_overrun_behavior).override_failure_message(where + ": the label ellipsizes") \
		.is_equal(TextServer.OVERRUN_NO_TRIMMING)
	var caps: Array = back.find_children("*", "Label", true, false).filter(
		func(l: Node) -> bool: return (l as Label).text == "Esc")
	assert_int(caps.size()).override_failure_message(where + ": no Esc cap inside the button").is_equal(1)
	if caps.is_empty():
		return
	var cap := caps[0] as Label
	var frame := back.get_global_rect()
	assert_bool(frame.encloses(cap.get_global_rect())) \
		.override_failure_message("%s: cap %s outside the button %s" % [where, cap.get_global_rect(), frame]).is_true()
	var box := back.get_theme_stylebox(&"normal")
	var font := back.get_theme_font(&"font")
	var text_w := font.get_string_size(back.text, HORIZONTAL_ALIGNMENT_LEFT, -1, back.get_theme_font_size(&"font_size")).x
	var icon_w := float(back.get_theme_constant(&"icon_max_width")) + back.get_theme_constant(&"h_separation")
	var text_end := frame.position.x + box.get_margin(SIDE_LEFT) + icon_w + text_w
	assert_float(text_end).override_failure_message("%s: the label ends at %.0f, the cap starts at %.0f" % [
		where, text_end, cap.get_global_rect().position.x]).is_less_equal(cap.get_global_rect().position.x)
	assert_float(back.size.x).override_failure_message("%s: button %.0f px for %.0f px of content" % [
		where, back.size.x, box.get_margin(SIDE_LEFT) + icon_w + text_w + cap.size.x]) \
		.is_greater_equal(box.get_margin(SIDE_LEFT) + icon_w + text_w + cap.size.x)
	# the hover / press boxes pad the content as the rest box does: a state never pushes the text into the cap
	for state: StringName in [&"hover", &"pressed", &"focus"]:
		assert_float(back.get_theme_stylebox(state).get_margin(SIDE_RIGHT)).override_failure_message(
			where + ": " + state + " box pads differently").is_equal(box.get_margin(SIDE_RIGHT))


func test_the_page_way_back_shows_its_whole_label_and_its_cap_inside() -> void:
	for window: Vector2 in [Vector2(1920, 1080), Vector2(1280, 720)]:
		var page := await _page(window)
		_assert_whole(page.back, "page %s" % window)


func test_the_setup_way_back_shows_its_whole_label_and_its_cap_inside() -> void:
	get_tree().root.size = Vector2i(1920, 1080)
	var dialog: TableSizeDialog = auto_free(TableSizeDialog.new())
	add_child(dialog)
	for _i in 3:
		await get_tree().process_frame
	_assert_whole(dialog.find_child("BackWide", true, false) as Button, "setup")


## Opening a page hands the focus to the way back without its ring; the ring is the keyboard's (focus_visible).
func test_opening_a_page_focuses_the_way_back_without_the_ring() -> void:
	var runner := scene_runner("res://scenes/startup_menu.tscn")
	var view: Control = runner.scene().view
	var page := MenuPage.new()
	view.call("open_page", page)
	await runner.simulate_frames(2)
	assert_bool(page.back.has_focus()).override_failure_message("the way back has no focus").is_true()
	assert_bool(page.back.has_focus(true)).override_failure_message("the focus ring shows at rest").is_false()
