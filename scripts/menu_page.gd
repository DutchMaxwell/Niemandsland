class_name MenuPage
extends Control
## A page of the main menu in place of its list (the lesson page, the online hub): the backdrop stays, the
## wordmark stands small top left, then the way back "Main menu" (Esc), an eyebrow and a title over a `left`
## column; a `right` panel fills the rest of the width. MenuView.open_page shows it, `closed` takes it away.
## Where column and panel do not fit side by side the panel goes under the column (MenuFit's rule), and the page below
## the masthead scrolls as one inside the window's margin (menu/ui-scale-fit).

signal closed

const MenuView = preload("res://scripts/startup_menu_view.gd")
const TOP := 150          # the way back and the right panel start here
const RIGHT_X := 640      # the right panel's left edge
const EDGE := 64          # the right panel ends this far from the right edge
const AIR_AFTER_BACK := 26   # sheet 07 .back margin-bottom
const AIR_AFTER_TITLE := 22  # sheet 07 h1 margin-bottom
const STACK_GAP := 26        # the right panel under the column: the header's 26 px rhythm (sheet 07)
const FOOT := 62             # the page ends 12 px above the menu's version line (50 px above the bottom, MenuView)

var back: Button
var eyebrow: Label
var title: Label
var left: VBoxContainer
var right: PanelContainer
var column_width := 470
var right_x := RIGHT_X      # where the right panel starts beside the column, UI-scale units
var right_drop := 0         # how far below TOP the right panel starts beside the column
var right_width := 0        # the right panel's width; 0: it ends EDGE before the right edge
var _wordmark: VBoxContainer
var _head: VBoxContainer
var _frame: MarginContainer   # the page below the masthead, inside its scroll
var _columns: BoxContainer    # the header column and the right panel: side by side, or stacked
var _drop: Control            # right_drop above the right panel while it stands beside the column


func _init() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	theme = HouseStyle.menu_theme()
	_wordmark = VBoxContainer.new()
	var word := HBoxContainer.new()
	word.add_theme_constant_override(&"separation", 0)
	for part: String in ["NIEMANDS", "LAND"]:
		var letter := _text(part, HouseStyle.FONT_WORDMARK_SMALL, load(HouseStyle.FONT_WORDMARK_PATH) as Font)
		letter.add_theme_color_override(&"font_color", HouseStyle.ACCENT if part == "LAND" else HouseStyle.INK)
		word.add_child(letter)
	_wordmark.add_child(word)
	_wordmark.add_child(HouseStyle.signature_rule(250))
	add_child(_wordmark)
	var scroll := ScrollContainer.new()   # a window too small for the page scrolls it (menu/ui-scale-fit)
	scroll.name = "PageScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true   # keys and pad walk the page's controls into view
	scroll.mouse_filter = MOUSE_FILTER_PASS
	add_child(scroll)
	_frame = MarginContainer.new()
	_frame.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(_frame)
	_columns = BoxContainer.new()
	_frame.add_child(_columns)
	_head = VBoxContainer.new()
	_head.add_theme_constant_override(&"separation", HouseStyle.GAP_SECTION)
	_head.size_flags_horizontal = SIZE_SHRINK_BEGIN
	_head.size_flags_vertical = SIZE_SHRINK_BEGIN
	_columns.add_child(_head)
	# chevron, label and Esc cap in one frame; the frame's padding hangs outside the column so the chevron and the
	# label's line stand where the sheet draws them
	var way := MarginContainer.new()
	way.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	for side: Array in [[&"margin_left", -HouseStyle.MENU_CAP_INSET], [&"margin_top", -HouseStyle.MENU_BACK_PAD_Y],
			[&"margin_bottom", -HouseStyle.MENU_BACK_PAD_Y]]:
		way.add_theme_constant_override(side[0], side[1])
	back = HouseStyle.back_button("Main menu", false)
	back.name = "WayBack"
	back.pressed.connect(func() -> void: closed.emit())
	way.add_child(back)
	_head.add_child(way)
	_head.add_child(_air(AIR_AFTER_BACK))   # the header's rhythm of sheets 02 and 07: 26 px after the way back,
	eyebrow = _text("", HouseStyle.MENU_FONT_EYEBROW, HouseStyle.eyebrow_font())
	eyebrow.add_theme_color_override(&"font_color", HouseStyle.ACCENT)
	_head.add_child(eyebrow)
	title = _text("", 44, HouseStyle.font(500, 44))
	_head.add_child(title)
	_head.add_child(_air(AIR_AFTER_TITLE))   # ... 22 px after the title
	left = VBoxContainer.new()
	left.add_theme_constant_override(&"separation", 18)
	_head.add_child(left)
	var right_column := VBoxContainer.new()
	right_column.add_theme_constant_override(&"separation", 0)
	right_column.size_flags_vertical = SIZE_SHRINK_BEGIN
	_columns.add_child(right_column)
	_drop = Control.new()
	right_column.add_child(_drop)
	right = PanelContainer.new()
	right.theme_type_variation = HouseStyle.PANEL_VARIANT
	right_column.add_child(right)
	resized.connect(_layout)
	for part: Control in [_head, right]:   # a new track's lessons or a longer line can change what fits
		part.minimum_size_changed.connect(_layout, CONNECT_DEFERRED)


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		closed.emit()


## Left margin as the menu's (5 % of the width, at least 28 px); the wordmark at the menu's masthead height. The
## column starts at TOP and the right panel at right_x where both fit side by side before EDGE; else the panel goes
## under the column, as wide as the page between its margins. The scroll ends above the menu's version line.
func _layout() -> void:
	if size.x <= 0.0:
		return
	var margin := maxf(28, size.x * 0.05)
	_wordmark.position = Vector2(margin, 58)
	var scroll := _frame.get_parent() as ScrollContainer
	scroll.position = Vector2(0, TOP - MenuFit.MARGIN)   # the way back's frame and focus ring keep room above it
	scroll.size = Vector2(size.x, maxf(0, size.y - FOOT - TOP + MenuFit.MARGIN))
	_head.custom_minimum_size.x = column_width
	right.custom_minimum_size.x = right_width
	var column := maxf(column_width, _head.get_combined_minimum_size().x)   # a wider line keeps the panel at right_x
	_columns.add_theme_constant_override(&"separation", maxi(0, right_x - int(margin + column)))
	var stacked := MenuFit.stacks(_columns, size.x - margin - EDGE)
	_columns.vertical = stacked
	if stacked:
		_columns.add_theme_constant_override(&"separation", STACK_GAP)
	_drop.custom_minimum_size.y = 0 if stacked else right_drop
	var fill := stacked or right_width == 0
	(right.get_parent() as Control).size_flags_horizontal = SIZE_EXPAND_FILL if fill else SIZE_SHRINK_BEGIN
	for side: Array in [[&"margin_left", margin], [&"margin_top", MenuFit.MARGIN],
			[&"margin_right", margin if stacked else EDGE], [&"margin_bottom", UiMotion.LIFT_ROOM_Y]]:
		_frame.add_theme_constant_override(side[0], int(side[1]))


## Extra height between two header parts, on top of the header's own separation.
func _air(height: int) -> Control:
	var air := Control.new()
	air.custom_minimum_size.y = height - HouseStyle.GAP_SECTION * 2   # the spacer stands between two separations
	return air


func _text(text: String, font_size: int, font: Font) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override(&"font_size", font_size)
	label.add_theme_font_override(&"font", font)
	return label
