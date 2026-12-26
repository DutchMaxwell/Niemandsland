extends GdUnitTestSuite
## Embarked units have no model on the table to click. The Units strip must reach each local army.

var _t: SkirmishTable
var _peer: MultiplayerPeer


class Guest extends SkirmishTable.WireNet:
	func get_my_player_slot() -> int:
		return 2


func before_test() -> void:
	_peer = multiplayer.multiplayer_peer
	# Match a fresh process even if an earlier suite left a room.
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func after_test() -> void:
	_t.teardown()
	multiplayer.multiplayer_peer = _peer


func _riders(side: int) -> GameUnit:
	var x_in := -6.0 if side == 1 else 6.0
	var truck := _t.unit("gf", side, "Truck", 1, 5, x_in, 0, {}, ["Transport(6)"])
	var riders := _t.unit("gf", side, "Riders", 1, 1, x_in, 2)
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(riders, truck, true)).is_true()
	return riders


func test_units_strip_reaches_each_local_passenger(seat: String, local_side: int,
		test_parameters := [["H", 0], ["left room", 0], ["S", 1], ["S", 2], ["O", 1], ["O", 2]]) -> void:
	_t = await SkirmishTable.boot(self, "H" if seat == "left room" else seat)
	var dock: UnitDock = _t.main.unit_dock
	if seat == "left room":
		_t.main.network_manager.disconnect_game()
	elif seat == "S" and local_side == 2:
		_t.main.solo_ai_slots = {1: true}
	elif seat == "O":
		dock.network_manager = _t.net if local_side == 1 else auto_free(Guest.new())
	var riders := [_riders(1), _riders(2)]
	dock.rebuild()
	await _t.runner.simulate_frames(3)
	for side in [1, 2]:
		var unit: GameUnit = riders[side - 1]
		if local_side > 0 and side != local_side:
			assert_bool(dock._cards.has(unit.unit_id)).is_false()
			continue
		assert_bool(_t.press_button("▲  Units")).is_true()
		await _t.runner.simulate_frames(2)
		assert_bool(dock._cards.has(unit.unit_id)).override_failure_message(
			"Missing passenger card for side %d" % side).is_true()
		if not dock._cards.has(unit.unit_id):
			return
		var card: CardVisual = dock._cards[unit.unit_id].card
		assert_bool(card.is_visible_in_tree()).is_true()
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		click.double_click = true
		card.gui_input.emit(click)
		assert_object(dock.get_presented_unit()).is_same(unit)
