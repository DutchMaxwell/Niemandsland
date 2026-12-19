extends GdUnitTestSuite
## The window must leave the screen at once when the player closes it, before engine teardown.

class MenuCloseProbe extends "res://scripts/startup_menu.gd":
	var hid_window := false
	func _hide_window_for_close() -> void:
		hid_window = true


class MainCloseProbe extends "res://scripts/main.gd":
	var hid_window := false
	func _hide_window_for_close() -> void:
		hid_window = true


func test_menu_close_request_hides_the_window() -> void:
	var probe: MenuCloseProbe = auto_free(MenuCloseProbe.new())
	probe.notification(NOTIFICATION_WM_CLOSE_REQUEST)
	assert_bool(probe.hid_window).is_true()


func test_game_close_request_hides_the_window() -> void:
	var probe: MainCloseProbe = auto_free(MainCloseProbe.new())
	probe.notification(NOTIFICATION_WM_CLOSE_REQUEST)
	assert_bool(probe.hid_window).is_true()
