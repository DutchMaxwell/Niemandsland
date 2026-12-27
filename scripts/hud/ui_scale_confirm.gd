class_name UiScaleConfirm
extends CanvasLayer
## The UI Scale slider's confirmation flow (#5085): moving the slider only proposes a scale; an inline question
## ("Apply UI scale 1.25x?", Apply / Cancel) settles it. Apply sets and saves the scale, then a centred
## "Keep this scale?" card counts down and puts the previous scale back unless the player keeps it - the
## operating-system pattern for a screen resolution, so a scale that pushes controls out of reach undoes itself.
## Escape cancels the question or reverts from the card. Scales are content scale factors (1.0 = 100 %).

## Emitted when the live scale is settled again after a cancel or a revert: the slider shows `value`.
signal settled(value: float)

## Above every table and menu layer, so the card stays on top and reachable at any scale.
const LAYER := 125
## The card's countdown, in seconds.
const KEEP_SECONDS := 10.0

var keep_seconds := KEEP_SECONDS
var _pending := -1.0     # the proposed scale while the question shows, else -1
var _previous := -1.0    # the scale to go back to while the card shows, else -1
var _left := 0.0         # seconds left on the card
var _question: HBoxContainer
var _question_label: Label
var _card: Control
var _card_label: Label
var _ghost: UiScaleGhost


func _init(sheet: Control) -> void:
	name = "UiScaleConfirm"
	layer = LAYER
	set_process(false)
	_question = HBoxContainer.new()
	_question.visibility_layer = UiScaleCapture.LIVE_ONLY
	_question.add_theme_constant_override(&"separation", HouseStyle.GAP_CONTROL)
	_question_label = HouseStyle.label("", HouseStyle.BODY)
	_question_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_question.add_child(_question_label)
	_question.add_child(_button("Apply", HouseStyle.PRIMARY, apply))
	_question.add_child(_button("Cancel", HouseStyle.BUTTON, cancel))
	_question.hide()
	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(centre)
	var words := VBoxContainer.new()
	words.add_theme_constant_override(&"separation", HouseStyle.GAP_CONTROL)
	words.add_child(HouseStyle.label("Keep this scale?", HouseStyle.EYEBROW))
	_card_label = HouseStyle.label("", HouseStyle.BODY)
	words.add_child(_card_label)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", HouseStyle.GAP_CONTROL)
	buttons.add_child(_button("Keep", HouseStyle.PRIMARY, keep))
	buttons.add_child(_button("Revert", HouseStyle.BUTTON, revert))
	words.add_child(buttons)
	_card = HouseStyle.card(words)
	_card.add_to_group(PromptCard.COVERING)
	_card.theme = HouseStyle.theme()
	centre.add_child(_card)
	_card.hide()
	_ghost = UiScaleGhost.new(sheet)   # the new layout over the live UI while the question shows
	add_child(_ghost)


## The inline question row; the Settings window puts it under the slider.
func question_row() -> Control:
	return _question


## The slider moved to `value`: propose it (the live scale stays) or, back at the live scale, drop the question.
func propose(value: float) -> void:
	if is_equal_approx(value, GraphicsSettings.ui_scale):
		_pending = -1.0
		_question.hide()
		_ghost.fade_out()
		return
	_pending = value
	_ghost.follow(value)
	_question_label.text = "Apply UI scale %.2fx?" % value
	_question.show()


func apply() -> void:
	if _pending < 0.0:
		return
	_previous = GraphicsSettings.ui_scale
	_ghost.fade_out()
	GraphicsSettings.apply_ui_scale(_pending)
	_pending = -1.0
	_question.hide()
	_left = keep_seconds
	_show_left()
	_card.show()
	set_process(true)


func cancel() -> void:
	if _pending < 0.0:
		return
	_ghost.fade_out()
	_pending = -1.0
	_question.hide()
	settled.emit(GraphicsSettings.ui_scale)


func keep() -> void:
	_previous = -1.0
	_card.hide()
	set_process(false)


func revert() -> void:
	if _previous < 0.0:
		return
	GraphicsSettings.apply_ui_scale(_previous)
	_previous = -1.0
	_card.hide()
	set_process(false)
	settled.emit(GraphicsSettings.ui_scale)


func _process(delta: float) -> void:
	_left -= delta
	if _left <= 0.0:
		revert()
		return
	_show_left()


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"ui_cancel"):
		return
	if _previous >= 0.0:
		revert()
	elif _pending >= 0.0:
		cancel()
	else:
		return
	get_viewport().set_input_as_handled()


func _show_left() -> void:
	_card_label.text = "Reverting in %d s" % ceili(_left)


static func _button(text: String, variant: StringName, on_press: Callable) -> Button:
	var b := HouseStyle.button(text, variant)
	b.pressed.connect(on_press)
	return b
