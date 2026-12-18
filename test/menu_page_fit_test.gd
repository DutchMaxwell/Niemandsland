extends GdUnitTestSuite
## A menu page in place of the list (the lesson page, Play online) fits its window at every UI scale
## (menu/ui-scale-fit): the right panel goes under the left column when the two do not fit side by side, and the page
## below the masthead scrolls as one inside the window's margin. Where the page fits, nothing moves. Red before: at
## UI scale 2.0 (960 x 540 UI-scale units) the right panel stood beside the column, past the window's right edge.

const TUTORIAL_CFG := "user://menu_page_fit_test_tutorial.cfg"
const TRIAL_CFG := "user://menu_page_fit_test_trial.cfg"
const AT_2_0 := Vector2(960, 540)   # a 1920 x 1080 window at UI scale 2.0, UI-scale units


func after_test() -> void:
	DirAccess.remove_absolute(TUTORIAL_CFG)
	DirAccess.remove_absolute(TRIAL_CFG)


func _show(page: MenuPage, room: Vector2) -> MenuPage:
	var host: Control = auto_free(Control.new())
	host.size = room
	add_child(host)
	host.add_child(page)
	page.size = room
	for i in 3:
		await get_tree().process_frame
	return page


func _lessons(room: Vector2) -> MenuPage:
	var page := LearnPage.new().setup(TutorialProgress.new(TUTORIAL_CFG), SpielschuleProgress.new(TRIAL_CFG), false)
	return await _show(page, room)


func _online(room: Vector2) -> MenuPage:
	var hub := OnlineHub.new()
	hub.lists_on_open = false
	return await _show(hub, room)


## The right panel inside the window's margin and under the whole left column.
func _assert_stacked_inside(page: MenuPage, what: String) -> void:
	var panel := page.right.get_global_rect()
	assert_float(panel.end.x).override_failure_message("%s: the right panel ends at x %.0f, past %.0f" % [what,
		panel.end.x, AT_2_0.x - MenuFit.MARGIN]).is_less_equal(AT_2_0.x - MenuFit.MARGIN + 0.5)
	var column_end := 0.0
	for part: Control in page.left.get_children():
		column_end = maxf(column_end, part.get_global_rect().end.y)
	assert_float(panel.position.y).override_failure_message("%s: the right panel starts at y %.0f, beside the column (ends %.0f)"
		% [what, panel.position.y, column_end]).is_greater_equal(column_end)


## The page scrolls as one: scrolled to the end, the right panel's last row lies inside the page's scroll.
func _assert_scrolls_to(page: MenuPage, last: Control, what: String) -> void:
	var scroll := page.find_child("PageScroll", true, false) as ScrollContainer
	assert_object(scroll).override_failure_message("%s: the page has no scroll" % what).is_not_null()
	if scroll == null:
		return
	assert_float(scroll.get_global_rect().end.y).override_failure_message("%s: the scroll runs into the version line" % what) \
		.is_less_equal(AT_2_0.y - MenuPage.FOOT + MenuFit.MARGIN + 0.5)
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
	await get_tree().process_frame
	assert_float(last.get_global_rect().end.y).override_failure_message("%s: the last row ends at y %.0f under the scroll"
		% [what, last.get_global_rect().end.y]).is_less_equal(scroll.get_global_rect().end.y + 0.5)


func test_the_lesson_page_stacks_and_scrolls_at_ui_scale_2() -> void:
	var page := await _lessons(AT_2_0)
	_assert_stacked_inside(page, "lesson page")
	var cards := page.right.find_children("Lesson*", "Button", true, false)
	await _assert_scrolls_to(page, cards[cards.size() - 1] as Control, "lesson page")


func test_play_online_stacks_and_scrolls_at_ui_scale_2() -> void:
	var page := await _online(AT_2_0)
	_assert_stacked_inside(page, "Play online")
	await _assert_scrolls_to(page, page.right, "Play online")


## UI scale 1.0 in a 1920 x 1080 window: both pages stand where the sheets draw them, with no scroll.
func test_nothing_moves_where_the_page_fits() -> void:
	var lessons := await _lessons(Vector2(1920, 1080))
	assert_vector(lessons.right.get_global_rect().position).is_equal(Vector2(MenuPage.RIGHT_X, MenuPage.TOP))
	assert_float(lessons.right.get_global_rect().end.x).is_equal(1920.0 - MenuPage.EDGE)
	var online := await _online(Vector2(1920, 1080))
	assert_vector(online.right.get_global_rect().position).is_equal(Vector2(720, 196))
	assert_float(online.right.size.x).is_equal(760.0)
	for page: MenuPage in [lessons, online]:
		var scroll := page.find_child("PageScroll", true, false) as ScrollContainer
		if scroll != null:
			assert_bool(scroll.get_v_scroll_bar().visible).override_failure_message("a scroll bar where the page fits").is_false()
