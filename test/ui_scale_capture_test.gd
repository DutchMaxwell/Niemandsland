extends GdUnitTestSuite
## UiScaleCapture (#5085 task 1.2, the capture behind the UI Scale ghost): a capture lays the UI out at the new scale
## and puts the live scale back by itself, without saving; an Apply during a capture keeps the applied scale; a
## receiver that is gone is not called. Headless draws nothing, so the picture is null here; the stills of the ghost
## prove the picture itself. The script is loaded by path so the suite reports a missing module instead of a parse error.

const CAPTURE_PATH := "res://scripts/hud/ui_scale_capture.gd"

var _before: float
var _capture: Script
var _calls: Array = []


func before_test() -> void:
	_before = GraphicsSettings.ui_scale
	GraphicsSettings.apply_ui_scale(_before)   # the saved value matches the live one before each case
	_calls.clear()
	_capture = load(CAPTURE_PATH) if ResourceLoader.exists(CAPTURE_PATH) else null


func after_test() -> void:
	GraphicsSettings.apply_ui_scale(_before)


func _done(picture: Texture2D) -> void:
	_calls.append(picture)


func _saved_scale() -> float:
	var config := ConfigFile.new()
	config.load("user://graphics_settings.cfg")
	return float(config.get_value("graphics", "ui_scale", 1.0))


func _other() -> float:
	return 2.0 if _before < 1.5 else 1.0


func test_a_capture_lays_the_ui_out_at_the_new_scale_and_leaves_the_live_scale() -> void:
	assert_object(_capture).override_failure_message("no capture module at " + CAPTURE_PATH).is_not_null()
	if _capture == null:
		return
	var root := get_tree().root
	var seen: Array[float] = []
	var tap := func() -> void: seen.append(root.content_scale_factor)
	root.size_changed.connect(tap)
	_capture.make(root, _other(), [], _done)
	await get_tree().process_frame
	await get_tree().process_frame
	root.size_changed.disconnect(tap)
	assert_array(seen).override_failure_message("never laid out at %.2f: %s" % [_other(), seen]).contains([_other()])
	assert_float(root.content_scale_factor).override_failure_message("live scale not put back").is_equal_approx(_before, 0.001)
	assert_float(_saved_scale()).override_failure_message("a capture saved a scale").is_equal_approx(_before, 0.001)
	assert_array(_calls).override_failure_message("the receiver was not called exactly once").has_size(1)


func test_an_apply_during_a_capture_keeps_the_applied_scale() -> void:
	assert_object(_capture).override_failure_message("no capture module at " + CAPTURE_PATH).is_not_null()
	if _capture == null:
		return
	_capture.make(get_tree().root, _other(), [], _done)
	GraphicsSettings.apply_ui_scale(1.25)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_float(get_tree().root.content_scale_factor).override_failure_message("the capture undid an Apply") \
		.is_equal_approx(1.25, 0.001)


func test_a_receiver_that_is_gone_is_not_called() -> void:
	assert_object(_capture).override_failure_message("no capture module at " + CAPTURE_PATH).is_not_null()
	if _capture == null:
		return
	var gone := Node.new()
	var receiver := Callable(gone, "set_name").bind("called")
	gone.free()
	_capture.make(get_tree().root, _other(), [], receiver)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_float(get_tree().root.content_scale_factor).is_equal_approx(_before, 0.001)
