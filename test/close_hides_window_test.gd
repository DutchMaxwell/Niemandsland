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


func test_game_close_request_stops_pending_startup_and_table_work() -> void:
	var probe: MainCloseProbe = auto_free(MainCloseProbe.new())
	probe.notification(NOTIFICATION_WM_CLOSE_REQUEST)
	assert_bool(bool(probe.get("_closing"))) \
		.override_failure_message("the close request did not mark the main scene as closing").is_true()


func test_game_close_request_cancels_the_pending_table_rebuild() -> void:
	var probe: MainCloseProbe = auto_free(MainCloseProbe.new())
	var presenter: TableBiomePresenter = auto_free(TableBiomePresenter.new())
	probe.set("_table_biome_presenter", presenter)
	probe.notification(NOTIFICATION_WM_CLOSE_REQUEST)
	assert_bool(bool(presenter.get("_closed"))) \
		.override_failure_message("the close request did not cancel the pending table rebuild").is_true()
