extends GdUnitTestSuite
## The arrival card on a new table (step 49.5): three numbered lines, done / now / pending, a close box.
## Red before the step: there is no res://scripts/hud/arrival_card.gd.

const SCRIPT := "res://scripts/hud/arrival_card.gd"


func _card() -> Control:
	assert_bool(ResourceLoader.exists(SCRIPT)).override_failure_message("no arrival card").is_true()
	if not ResourceLoader.exists(SCRIPT):
		return null
	var card: Control = auto_free((load(SCRIPT) as GDScript).new())
	add_child(card)
	card.call("set_lines", ["Bring your army", "Pick an opponent", "Deploy and start"])
	await get_tree().process_frame
	return card


func test_one_line_done_makes_the_second_current_and_the_third_pending() -> void:
	var card := await _card()
	if card == null:
		return
	card.call("set_done", 1)
	assert_array([card.call("state", 0), card.call("state", 1), card.call("state", 2)]).is_equal(
		[&"done", &"now", &"next"])
	var texts: Array = card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	assert_array(texts).contains(["FIRST STEPS", "Your table is ready.", "Bring your army", "Deploy and start"])


func test_a_line_answers_with_its_index() -> void:
	var card := await _card()
	if card == null:
		return
	var pressed: Array = []
	card.connect("line_pressed", func(index: int) -> void: pressed.append(index))
	(card.find_child("Line3", true, false) as Button).pressed.emit()
	assert_array(pressed).is_equal([2])


func test_no_label_is_smaller_than_12_px() -> void:
	var card := await _card()
	if card == null:
		return
	for label: Label in card.find_children("*", "Label", true, false):
		assert_int(label.get_theme_font_size(&"font_size")).override_failure_message(label.text).is_greater_equal(12)


## Step 49.5b: a close box at the top right emits dismissed (red before: no close box).
func test_the_close_box_dismisses_the_card() -> void:
	var card := await _card()
	if card == null:
		return
	var close := card.find_child("CloseButton", true, false) as Button
	assert_object(close).override_failure_message("no close box").is_not_null()
	if close == null:
		return
	var gone: Array = []
	card.connect("dismissed", func() -> void: gone.append(true))
	close.pressed.emit()
	assert_array(gone).is_equal([true])


## Spec 97 (step 97.13): lines are done by their own flag - NACHTMAHR's army may stand before the player's
## (red before: no set_flags).
func test_a_later_line_can_be_done_first() -> void:
	var card := await _card()
	if card == null:
		return
	assert_bool(card.has_method("set_flags")).override_failure_message("no set_flags").is_true()
	if not card.has_method("set_flags"):
		return
	card.call("set_flags", [false, true])
	assert_array([card.call("state", 0), card.call("state", 1), card.call("state", 2)]).is_equal(
		[&"now", &"done", &"next"])


## Maintainer 01.12.: "NACHTMAHR brings Robot Legions" ran past the card's right edge - the row is a free child of its
## flat button, so nothing measured the text. With the longest faction of the AI roster (manifest v36) every row label
## lies inside the card, at 1080p and 720p (red before: the label ends past the card's right edge).
func test_a_long_faction_line_stays_inside_the_card() -> void:
	var original := get_tree().root.size
	for window: Vector2i in [Vector2i(1920, 1080), Vector2i(1280, 720)]:
		get_tree().root.size = window
		var card: Control = auto_free((load(SCRIPT) as GDScript).new())
		add_child(card)
		card.position = Vector2(40, 150)
		card.call("set_lines", ["Bring your army", "NACHTMAHR brings Giant Tribes Plague Disciples", "Deploy and start"])
		for _i in 3:
			await get_tree().process_frame
		var frame := card.get_global_rect()
		for line: Button in card.find_children("Line*", "Button", true, false):
			var label := line.find_children("*", "Label", true, false)[0] as Label
			var font := label.get_theme_font(&"font")
			var widest := label.size.x   # a wrapping label draws inside its box; an unwrapped one as wide as its text
			if label.autowrap_mode == TextServer.AUTOWRAP_OFF:
				widest = font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
					label.get_theme_font_size(&"font_size")).x
			var drawn := Rect2(label.global_position, Vector2(maxf(widest, 0.0), label.size.y))
			assert_bool(frame.encloses(drawn) and frame.encloses(label.get_global_rect())).override_failure_message(
				"%s: '%s' drawn %s outside the card %s" % [window, label.text, drawn, frame]).is_true()
			assert_bool(line.get_global_rect().encloses(label.get_global_rect())).override_failure_message(
				"%s: '%s' spills out of its line" % [window, label.text]).is_true()
	get_tree().root.size = original
