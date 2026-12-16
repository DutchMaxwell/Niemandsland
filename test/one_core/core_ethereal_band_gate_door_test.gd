extends GdUnitTestSuite
## Core door proof for `MovementRangeController.move_bands_for_props` -> `NmlCore.registry_move_bands`
## (`unit::ethereal_band_gate`): legacy always-on penalty through epoch 72, no placement vs same-activation
## vs stale-activation stamps from epoch 73, empty/absent board untraced, and exact single band_trace line.

const MovementScript := preload("res://scripts/movement_range_controller.gd")

var _epoch0 := 0
var _serial0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	_serial0 = AiActRecorder.activation_serial


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0
	AiActRecorder.activation_serial = _serial0


func _ethereal_props(stamp: Variant, board: Variant = null) -> Dictionary:
	var p := {
		"name": "Ghost",
		"game_system": "aof",
		"faction_folder": "ghostly_undead",
		"special_rules": ["Ethereal"],
	}
	if stamp != null:
		p["teleport_activation"] = int(stamp)
	if board != null:
		p["activation_board"] = board
	return p


func test_ethereal_band_gate_epoch_72_legacy_applies_without_trace() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	AiActRecorder.activation_serial = 11
	var board := {"positions": [Vector3.ZERO]}
	var b := MovementScript.move_bands_for_props(_ethereal_props(-1, board))
	assert_int(int(b["advance"])).is_equal(0)
	assert_int(int(b["rush"])).is_equal(6)
	assert_int(int(b["charge"])).is_equal(6)
	assert_bool(board.has("band_trace")) \
		.override_failure_message("epoch 72 legacy path must not write an epoch-73 Ethereal band_trace") \
		.is_false()
	assert_int(AiActRecorder.activation_serial).is_equal(11)


func test_ethereal_band_gate_epoch_73_unplaced_stale_and_placed_with_exact_trace() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	AiActRecorder.activation_serial = 17

	# Missing stamp, -1, and stale serials (16, 18) keep full 6/12/12 and write the exact not-placed trace.
	for stamp in [null, -1, 16, 18]:
		var board := {"positions": [Vector3.ZERO]}
		var props := _ethereal_props(stamp, board)
		var b := MovementScript.move_bands_for_props(props)
		assert_int(int(b["advance"])).is_equal(6)
		assert_int(int(b["rush"])).is_equal(12)
		assert_int(int(b["charge"])).is_equal(12)
		assert_str(str(board.get("band_trace", ""))) \
			.is_equal("Ethereal: not placed — no movement penalty this activation")
		assert_int(AiActRecorder.activation_serial).is_equal(17)

	# Matching activation serial applies -6/-6 -> 0/6/6 and writes the exact placed trace.
	var placed_board := {"positions": [Vector3.ZERO]}
	var placed_props := _ethereal_props(17, placed_board)
	var bp := MovementScript.move_bands_for_props(placed_props)
	assert_int(int(bp["advance"])).is_equal(0)
	assert_int(int(bp["rush"])).is_equal(6)
	assert_int(int(bp["charge"])).is_equal(6)
	assert_str(str(placed_board.get("band_trace", ""))) \
		.is_equal("Ethereal: placed — -6\"/-6\" for this activation")
	assert_int(int(placed_props["teleport_activation"])).is_equal(17)
	assert_int(AiActRecorder.activation_serial).is_equal(17)


func test_ethereal_band_gate_empty_and_absent_board_stay_untraced() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	AiActRecorder.activation_serial = 21

	var empty_board := {}
	var b_empty := MovementScript.move_bands_for_props(_ethereal_props(21, empty_board))
	assert_int(int(b_empty["advance"])).is_equal(0)
	assert_int(int(b_empty["rush"])).is_equal(6)
	assert_bool(empty_board.is_empty()) \
		.override_failure_message("empty activation_board must not receive band_trace") \
		.is_true()

	var b_abs := MovementScript.move_bands_for_props(_ethereal_props(-1, null))
	assert_int(int(b_abs["advance"])).is_equal(6)
	assert_int(int(b_abs["rush"])).is_equal(12)


func test_ethereal_band_gate_direct_core_door_and_non_ethereal_passthrough() -> void:
	var core := CoreActivation.rules_core()
	var fast: Dictionary = core.ethereal_band_gate("Fast", -1, 5, 2, 4, AiActRecorder.EPOCH_73_V36)
	assert_bool(bool(fast["apply"])).is_true()
	assert_bool(bool(fast["placed"])).is_false()
	assert_str(str(fast["trace"])).is_empty()
	var placed: Dictionary = core.ethereal_band_gate("Ethereal", 5, 5, -6, -6, AiActRecorder.EPOCH_73_V36)
	assert_bool(bool(placed["apply"])).is_true()
	assert_bool(bool(placed["placed"])).is_true()
	assert_str(str(placed["trace"])).is_equal("Ethereal: placed — -6\"/-6\" for this activation")
	var stale: Dictionary = core.ethereal_band_gate("Ethereal", 4, 5, -6, -6, AiActRecorder.EPOCH_73_V36)
	assert_bool(bool(stale["apply"])).is_false()
	assert_bool(bool(stale["placed"])).is_false()
	assert_str(str(stale["trace"])).is_equal("Ethereal: not placed — no movement penalty this activation")
