extends GdUnitTestSuite
## MenuFit (menu/ui-scale-fit): a capped sheet stays inside its window, a two-column box stacks when its columns do
## not fit and goes back side by side when they do, and a box exactly on the edge does not flip back and forth.

const COLUMN := 600.0
const GAP := 20.0

var _window: SubViewport
var _sheet: PanelContainer
var _box: BoxContainer


## A sheet centred in a window of the given size (a SubViewport stands in: a headless window does not resize), with a
## two-column box of 600-unit columns inside.
func _page(window: Vector2i, design := Vector2(1340, 0)) -> void:
	_window = auto_free(SubViewport.new())
	_window.size = window
	get_tree().root.add_child(_window)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_window.add_child(center)
	_sheet = PanelContainer.new()
	_sheet.custom_minimum_size = design
	_sheet.add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())   # no padding: the room is the window less its margins
	center.add_child(_sheet)
	_box = BoxContainer.new()
	_box.add_theme_constant_override(&"separation", int(GAP))
	_sheet.add_child(_box)
	for i in 2:
		var column := Control.new()
		column.custom_minimum_size = Vector2(COLUMN, 300)
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_box.add_child(column)
	MenuFit.cap(_sheet)
	MenuFit.wrap(_box)
	await _settle()


func _settle() -> void:
	for _i in 4:
		await get_tree().process_frame


func test_the_need_is_the_columns_and_the_gap() -> void:
	await _page(Vector2i(1920, 1080))
	assert_float(MenuFit.side_by_side_need(_box)).is_equal(COLUMN * 2 + GAP)


func test_two_600_unit_columns_stack_in_900_units_of_room() -> void:
	await _page(Vector2i(948, 700))   # 900 units of room inside the 24-unit margins
	assert_bool(_box.vertical).override_failure_message("columns side by side in 900 units").is_true()
	var room := Rect2(Vector2.ZERO, Vector2(_window.size)).grow(-MenuFit.MARGIN)
	assert_bool(room.encloses(_sheet.get_global_rect())).override_failure_message(
		"sheet %s outside %s" % [_sheet.get_global_rect(), room]).is_true()


func test_columns_that_fit_stay_side_by_side_and_the_sheet_keeps_its_design() -> void:
	await _page(Vector2i(1920, 1080))
	assert_bool(_box.vertical).is_false()
	assert_vector(_sheet.custom_minimum_size).is_equal(Vector2(1340, 0))


func test_the_columns_follow_the_window_both_ways() -> void:
	await _page(Vector2i(1920, 1080))
	_window.size = Vector2i(948, 700)
	await _settle()
	assert_bool(_box.vertical).override_failure_message("did not stack when the window shrank").is_true()
	_window.size = Vector2i(1920, 1080)
	await _settle()
	assert_bool(_box.vertical).override_failure_message("did not go back side by side").is_false()


## Room exactly the side-by-side need: the box stays side by side and does not flip over the next frames.
func test_a_box_on_the_edge_does_not_flip_back() -> void:
	var edge := int(COLUMN * 2 + GAP + MenuFit.MARGIN * 2)
	await _page(Vector2i(edge, 700), Vector2(0, 0))
	var seen: Array = []
	for _i in 12:
		await get_tree().process_frame
		seen.append(_box.vertical)
	assert_array(seen).override_failure_message("orientation over 12 frames %s" % [seen]).not_contains([true])
	_window.size = Vector2i(edge - 1, 700)
	await _settle()
	seen.clear()
	for _i in 12:
		await get_tree().process_frame
		seen.append(_box.vertical)
	assert_array(seen).override_failure_message("orientation over 12 frames %s" % [seen]).not_contains([false])


func test_a_sheet_larger_than_the_window_is_capped_to_its_margins() -> void:
	await _page(Vector2i(1280, 720), Vector2(1340, 840))
	assert_vector(_sheet.custom_minimum_size).is_equal(Vector2(1280 - 48, 720 - 48))


## The UI scale changes the window's visible size: the capped sheet follows it (1920 x 1080 at 2.0 is 960 x 540).
## A sheet whose scroll holds it taller than the window gives up the scroll's height, and takes it back in a tall window.
func test_a_capped_sheet_shortens_its_scroll_to_the_window() -> void:
	await _page(Vector2i(1920, 1080), Vector2(0, 0))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 900
	_box.add_child(scroll)
	MenuFit.cap(_sheet, Vector2(MenuFit.MARGIN, MenuFit.MARGIN), scroll)
	await _settle()
	assert_float(scroll.custom_minimum_size.y).is_equal(900.0)
	_window.size = Vector2i(1920, 600)
	await _settle()
	assert_float(_sheet.get_combined_minimum_size().y).is_equal(600.0 - MenuFit.MARGIN * 2)
	_window.size = Vector2i(1920, 1080)
	await _settle()
	assert_float(scroll.custom_minimum_size.y).is_equal(900.0)


func test_a_capped_sheet_follows_the_ui_scale() -> void:
	var root := get_tree().root
	var kept := [root.size, root.content_scale_factor]
	root.size = Vector2i(1920, 1080)
	root.content_scale_factor = 1.0
	var sheet: PanelContainer = auto_free(PanelContainer.new())
	sheet.custom_minimum_size = Vector2(1340, 840)
	root.add_child(sheet)
	MenuFit.cap(sheet)
	await _settle()
	var at_one := sheet.custom_minimum_size
	root.content_scale_factor = 2.0
	await _settle()
	var at_two := sheet.custom_minimum_size
	root.content_scale_factor = kept[1]
	root.size = kept[0]
	sheet.get_parent().remove_child(sheet)
	assert_vector(at_one).is_equal(Vector2(1340, 840))
	var visible := Vector2(1920, 1080) / 2.0
	assert_vector(at_two).is_equal(visible - Vector2(48, 48))


func test_every_capped_sheet_follows_the_ui_scale_not_only_the_first() -> void:
	var root := get_tree().root
	var kept := [root.size, root.content_scale_factor]
	root.size = Vector2i(1920, 1080)
	root.content_scale_factor = 1.0
	var sheets: Array[PanelContainer] = []
	for i in 2:
		var sheet: PanelContainer = auto_free(PanelContainer.new())
		sheet.custom_minimum_size = Vector2(1340, 840)
		root.add_child(sheet)
		MenuFit.cap(sheet)
		sheets.append(sheet)
	await _settle()
	root.content_scale_factor = 2.0
	await _settle()
	var got := sheets.map(func(s: PanelContainer) -> Vector2: return s.custom_minimum_size)
	root.content_scale_factor = kept[1]
	root.size = kept[0]
	for sheet in sheets:
		sheet.get_parent().remove_child(sheet)
	var capped := Vector2(1920, 1080) / 2.0 - Vector2(48, 48)
	assert_array(got).is_equal([capped, capped])
