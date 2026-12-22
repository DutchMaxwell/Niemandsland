extends GdUnitTestSuite
## A card's added answers (Second Wind, Blast split) share one row only while every word fits its button. Else each gets
## its own full-width row: the way out stays last and apart, a long list scrolls inside the card.

const NAMES := ["Mortificator Penitent-Engines", "Inquisitorial Henchmen-Retinue", "Battle-Brother Terminators", "Possessed Henchmen"]


## The card on a screen of `size` (the game's own viewport is not the player's).
func _card(choices: int, size := Vector2i(1920, 1080), names: Array = NAMES) -> PromptCard:
	var screen: SubViewport = auto_free(SubViewport.new())
	screen.size = size
	add_child(screen)
	var card := PromptCard.new("Second Wind — P1", "The round is about to end. One unit may activate again.", "", "Not this round")
	card.cancel_value = "none"
	for i in choices:
		card.add_action("Activate %s again" % names[i % names.size()], i)
	screen.add_child(card)
	for _i in 4:
		await get_tree().process_frame
	return card


func _choices(card: PromptCard) -> Array:
	return card.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.text.begins_with("Activate "))


## No word of a button's text is wider than the room the button has for it (else the word breaks inside).
func _assert_words_whole(card: PromptCard) -> void:
	for b: Button in card.find_children("*", "Button", true, false):
		var box := b.get_theme_stylebox(&"normal")
		var room := b.size.x - box.get_margin(SIDE_LEFT) - box.get_margin(SIDE_RIGHT)
		var font := b.get_theme_font(&"font")
		for word in b.text.split(" "):
			var wide := font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size(&"font_size")).x
			assert_float(wide).override_failure_message("'%s' breaks: %.0f px in %.0f px" % [word, wide, room]).is_less_equal(room)


func test_four_units_stand_one_per_row_and_the_way_out_stays_apart() -> void:
	var card := await _card(4)
	var rows := _choices(card)
	assert_int(rows.size()).is_equal(4)
	for i in range(1, rows.size()):
		assert_float(rows[i].global_position.y).override_failure_message("two choices share a row").is_greater_equal(
			rows[i - 1].global_position.y + rows[i - 1].size.y)
		assert_float(rows[i].size.x).is_equal(rows[0].size.x)
	assert_float(rows[0].size.x).override_failure_message("a choice is not as wide as the card").is_greater(PromptCard.WIDTH * 0.8)
	var way_out := card.cancel_button.global_position.y
	assert_float(way_out - (rows[3].global_position.y + rows[3].size.y)).is_greater_equal(float(HouseStyle.GAP_SECTION))
	_assert_words_whole(card)


func test_two_long_names_already_take_a_row_each() -> void:
	var card := await _card(2)
	var rows := _choices(card)
	assert_float(rows[1].global_position.y).is_greater(rows[0].global_position.y)
	_assert_words_whole(card)


## No word breaks here, but side by side a label would stand four lines high.
func test_a_label_of_more_than_two_lines_takes_a_row_each() -> void:
	var card := await _card(2, Vector2i(1920, 1080), ["Surveillance Ministry Assassin", "Inquisitorial Officer"])
	var rows := _choices(card)
	assert_float(rows[1].global_position.y).override_failure_message("a four-line button stays in the row").is_greater(
		rows[0].global_position.y)
	_assert_words_whole(card)


func test_short_names_that_fit_stay_side_by_side() -> void:
	var card := await _card(2, Vector2i(1920, 1080), ["Wardens", "Guards"])
	var rows := _choices(card)
	assert_float(rows[1].global_position.y).is_equal(rows[0].global_position.y)
	assert_object(card.find_child("Choices", true, false)).is_null()
	_assert_words_whole(card)


func test_a_long_list_scrolls_inside_the_card_at_720p() -> void:
	var card := await _card(14, Vector2i(1280, 720))
	var panel := card.find_child("Card", true, false) as Control
	assert_float(panel.size.y).override_failure_message("the card is taller than the screen").is_less_equal(720.0)
	var out := card.cancel_button.global_position.y + card.cancel_button.size.y
	assert_float(out).override_failure_message("the way out is off the screen").is_less_equal(720.0)
	var list := card.find_child("Choices", true, false) as ScrollContainer
	assert_object(list).is_not_null()
	assert_float(list.get_v_scroll_bar().max_value).override_failure_message("nothing to scroll").is_greater(list.size.y)
	_assert_words_whole(card)


func test_esc_still_takes_the_way_out_of_a_stacked_card() -> void:
	var card := await _card(4)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	card._input(esc)
	assert_str(str(await card.answer())).is_equal("none")
