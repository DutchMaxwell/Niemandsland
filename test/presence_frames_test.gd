extends GdUnitTestSuite
## A quiet-wire check names what must not be sent: every message except cursor/camera presence.
## These tests prove the filter drops all three presence methods and still keeps every real message.

const PresenceFrames := preload("res://test/support/presence_frames.gd")


func test_the_filter_keeps_every_message_that_is_not_presence() -> void:
	var cursor := {"t": "rpc", "p": {"m": "sync_cursor_position", "a": [0.1, 0.2]}, "to": 0}
	var camera := {"t": "rpc", "p": {"m": "sync_camera_direction", "a": [0.0, 0.0, 1.0]}, "to": 0}
	var camera_pos := {"m": "sync_camera_position", "a": [0.0, 1.0, 0.0]}
	var array_cursor := ["rpc", {"m": "sync_cursor_position", "a": [0.1, 0.2]}, 0]
	var direct_camera := ["sync_camera_direction", [0.0, 0.0, 1.0]]
	var real_dict := {"t": "rpc", "p": {"m": "clear_objects_networked", "a": [[], true]}, "to": 0}
	var real_direct := {"m": "sync_unit_created", "a": []}
	var real_array := ["rpc", {"m": "sync_game_state", "a": []}, 2]
	var kept := (
		PresenceFrames
		. without_presence(
			[
				cursor,
				camera,
				camera_pos,
				array_cursor,
				direct_camera,
				real_dict,
				real_direct,
				real_array,
			]
		)
	)
	(
		assert_array(kept)
		. override_failure_message("a quiet-wire check would miss a real message: %s" % str(kept))
		. is_equal([real_dict, real_direct, real_array])
	)


func test_each_presence_method_is_dropped_in_every_recorded_shape() -> void:
	for method in PresenceFrames.METHODS:
		assert_bool(PresenceFrames.is_presence({"t": "rpc", "p": {"m": method, "a": []}})).is_true()
		assert_bool(PresenceFrames.is_presence({"m": method, "a": []})).is_true()
		assert_bool(PresenceFrames.is_presence(["rpc", {"m": method, "a": []}, 0])).is_true()
		assert_bool(PresenceFrames.is_presence([method, []])).is_true()
	assert_bool(PresenceFrames.is_presence({"t": "sync_table_settings", "p": {}})).is_false()
	assert_bool(PresenceFrames.is_presence(["sync_table_settings", {}, 0])).is_false()
