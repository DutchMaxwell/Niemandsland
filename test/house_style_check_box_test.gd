extends GdUnitTestSuite
## Every house check box shows its empty square (maintainer 03.10.2026, decision B): Godot's own unchecked icon
## draws at ~1:1 on the house panels (measured 1.04:1), so an empty box read as no box at all. The bar is the
## WCAG 1.4.11 non-text contrast for a control's boundary, 3:1, against the card fill the boxes sit on.

const MIN_CONTRAST := 3.0
const GlassmorphismTheme = preload("res://scripts/glassmorphism_theme.gd")   # the ☰ menu's outer theme (ThemeManager)


## One frame later the theme cache holds what the screen draws (read in the same frame it still answered with
## the engine's icons: measured 03.10., a probe read 1.04:1 there and 17.77:1 one frame on).
func _house_check_box(parent: Node = self) -> CheckBox:
	var box: VBoxContainer = auto_free(VBoxContainer.new())
	box.theme = HouseStyle.theme()
	var cb := CheckBox.new()
	cb.text = "Plasma Rifle"
	box.add_child(cb)
	parent.add_child(box)
	GameMenu.section(box)   # dressed as a house line, as in the game menu and the split-fire card
	await get_tree().process_frame
	return cb


## The card fill the boxes sit on: the house panel over the dark table.
func _card() -> Color:
	var p := HouseStyle.PANEL
	return Color.BLACK.lerp(Color(p.r, p.g, p.b), p.a)


func _lum(c: Color) -> float:
	var lin := func(v: float) -> float: return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)


func _pixel_contrast(pixel: Color, ground: Color) -> float:
	var a := _lum(ground.lerp(Color(pixel.r, pixel.g, pixel.b), pixel.a))
	var b := _lum(ground)
	return (maxf(a, b) + 0.05) / (minf(a, b) + 0.05)


## The strongest contrast any pixel of `icon` reaches against `ground` (WCAG ratio).
func _contrast(icon: Texture2D, ground: Color) -> float:
	var img := icon.get_image()
	if img.is_compressed():
		img.decompress()
	var best := 1.0
	for y in img.get_height():
		for x in img.get_width():
			best = maxf(best, _pixel_contrast(img.get_pixel(x, y), ground))
	return best


func test_an_empty_check_box_shows_its_square() -> void:
	var c := _contrast((await _house_check_box()).get_theme_icon(&"unchecked"), _card())
	assert_float(c).override_failure_message("the empty box reaches %.2f:1 on the card, below %.1f:1" % [c, MIN_CONTRAST]) \
		.is_greater_equal(MIN_CONTRAST)


func test_a_checked_box_stays_visible() -> void:
	var c := _contrast((await _house_check_box()).get_theme_icon(&"checked"), _card())
	assert_float(c).override_failure_message("the checked box reaches %.2f:1 on the card" % c) \
		.is_greater_equal(MIN_CONTRAST)


## Ticking a box never moves its label: both states draw at one size.
func test_empty_and_checked_share_one_size() -> void:
	var cb := await _house_check_box()
	assert_object(cb.get_theme_icon(&"unchecked").get_size()).is_equal(cb.get_theme_icon(&"checked").get_size())
	assert_object(cb.get_theme_icon(&"unchecked_disabled").get_size()) \
		.is_equal(cb.get_theme_icon(&"checked_disabled").get_size())


## The ☰ menu's sections sit under the glass theme (ThemeManager), a prompt card's do not: a house check box
## draws the same four icons in both, or a box in the menu ticks between two icon families of two sizes.
func test_the_same_boxes_with_or_without_the_glass_theme_above() -> void:
	var bare := await _house_check_box()
	var outer: Control = auto_free(Control.new())
	outer.theme = GlassmorphismTheme.get_theme()
	add_child(outer)
	var in_menu := await _house_check_box(outer)
	for icon_name: StringName in [&"unchecked", &"checked", &"unchecked_disabled", &"checked_disabled"]:
		assert_object(in_menu.get_theme_icon(icon_name)).override_failure_message("%s differs under the glass theme" % icon_name) \
			.is_same(bare.get_theme_icon(icon_name))


## A disabled box is the same pair, dimmer (and dimming it must leave the enabled icons as they were).
func test_a_disabled_box_is_dimmer_than_an_enabled_one() -> void:
	var cb := await _house_check_box()
	for state: String in ["unchecked", "checked"]:
		var on := _contrast(cb.get_theme_icon(StringName(state)), _card())
		var off := _contrast(cb.get_theme_icon(StringName(state + "_disabled")), _card())
		assert_float(off).override_failure_message("%s: disabled %.2f:1 is not dimmer than enabled %.2f:1" % [state, off, on]) \
			.is_less(on)


## Gap review 28.11. (sheets 02, 04, 08): the menu's check box is the sheet's 22 px square instead of the heavy 26 px
## one (red before: 26 px). The checked box keeps 3:1; the empty box's rim is covered by the test below.
func test_the_menu_check_box_is_the_sheets_square_and_keeps_its_contrast() -> void:
	var t := HouseStyle.menu_theme()
	var off := t.get_icon(&"unchecked", &"CheckBox")
	assert_int(off.get_width()).override_failure_message("the menu box is %d px" % off.get_width()).is_equal(22)
	assert_float(_contrast(t.get_icon(&"checked", &"CheckBox"), _card())).is_greater_equal(MIN_CONTRAST)


## Maintainer 29.11.: the menu's empty box (sheets 02, 04, 08 .check) has the sheet's fine rim - one pixel of the rim
## colour round a dark well; the next pixel in is the well. RED before 29.11.: a 2 px rim of muted ink.
func test_the_menu_box_has_a_one_pixel_line_rim() -> void:
	var img := HouseStyle.menu_theme().get_icon(&"unchecked", &"CheckBox").get_image()
	var mid := img.get_height() / 2
	var rim := img.get_pixel(0, mid)
	assert_float(rim.a).override_failure_message("no rim at the edge").is_greater(0.9)
	var want := HouseStyle.CHECK_RIM
	var off := maxf(maxf(absf(rim.r - want.r), absf(rim.g - want.g)), absf(rim.b - want.b))
	assert_bool(off < 0.04).override_failure_message("rim %s is not the line colour" % rim.to_html()).is_true()
	assert_float(img.get_pixel(1, mid).a).override_failure_message("the rim is wider than 1 px").is_less(0.5)


## Maintainer 03.12.: the menu's empty box keeps its 1 px rim but reaches WCAG 1.4.11's 3:1 on every ground a menu box
## sits on - the overlay sheet, the house panel over the table, a well on the sheet and the chosen card. RED on main:
## the LINE rim reached ~1.8:1 on the panel (1.3:1 on the chosen card).
func test_the_empty_menu_box_rim_reaches_three_to_one_on_every_menu_ground() -> void:
	var img := HouseStyle.menu_theme().get_icon(&"unchecked", &"CheckBox").get_image()
	var rim := img.get_pixel(0, img.get_height() / 2)
	var sheet := HouseStyle.SHEET_FILL
	var w := HouseStyle.WELL
	var grounds := {"sheet": sheet, "panel": _card(), "well on the sheet": sheet.lerp(Color(w.r, w.g, w.b), w.a),
		"chosen card": HouseStyle.CARD_CHOSEN}
	for ground_name: String in grounds:
		var g: Color = grounds[ground_name]
		var c := _pixel_contrast(rim, g)
		assert_float(c).override_failure_message("the empty menu box's rim reaches %.2f:1 on the %s" % [c, ground_name]) \
			.is_greater_equal(MIN_CONTRAST)


## Sample the far end of the track so a bright knob on the left cannot pass for a visible switch.
func _check_off_switch(theme: Theme, ground: Color) -> void:
	var toggle: CheckButton = auto_free(CheckButton.new())
	toggle.theme = theme
	add_child(toggle)
	await get_tree().process_frame
	var off := toggle.get_theme_icon(&"unchecked")
	assert_object(off.get_size()).is_equal(toggle.get_theme_icon(&"checked").get_size())
	var img := off.get_image()
	var rim := img.get_pixel(img.get_width() - 1, img.get_height() / 2)
	var contrast := _pixel_contrast(rim, ground)
	assert_float(contrast).override_failure_message("off switch track reaches %.2f:1" % contrast) \
		.is_greater_equal(MIN_CONTRAST)


func test_the_table_off_switch_has_a_visible_track() -> void:
	await _check_off_switch(HouseStyle.theme(), _card())


func test_the_menu_off_switch_has_a_visible_track() -> void:
	await _check_off_switch(HouseStyle.menu_theme(), HouseStyle.SHEET_FILL)
