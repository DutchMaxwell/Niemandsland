extends GdUnitTestSuite

const GUEST := 2

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _table(guest: bool) -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3], 1)
	_t.unit("gf", 1, "Mine", 1, 1, 0.0, 12.0, {}, [])
	_t.unit("gf", 1, "Other", 1, 1, 10.0, 12.0, {}, [])
	_t.unit("gf", 2, "Theirs", 1, 1, -10.0, 12.0, {}, [])
	_t.unit("gf", 2, "Friend", 1, 1, -16.0, 12.0, {}, [])
	_t.unit("gf", 3, "Foe", 1, 1, 0.0, -12.0, {}, [])
	_t.seat_guest(30.0)
	_t.net.player_names = {1: "Ada", GUEST: "Bo"}
	_t.net.host_grants = true
	if guest:
		_t.net.is_host = false
		_t.net.my_slot = GUEST
		_t.net.my_peer = GUEST
	await _t.runner.simulate_frames(3)
	_t.net.wire.clear()


func _unit(called: String) -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == called:
			return u
	return null


func _open_offer(called: String) -> GameUnit:
	var bearer := _unit(called)
	bearer.unit_properties.merge({"faction_folder": "human_defense_force", "special_rules": ["Coordinate"]}, true)
	SoloHarness.instant(_t.main, false)
	assert_bool(await _t.start(bearer)).is_true()
	(func() -> void: await _t.end(bearer)).call()
	await _t.runner.simulate_frames(10)
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("no offer").is_same(bearer)
	assert_int(_t.main._table_coordinate_bearer_id) \
		.override_failure_message("the offer with a computer seat did not register its bearer").is_equal(bearer.get_instance_id())
	_t.net.wire.clear()
	return bearer


func _undo_after_offer(called: String, guest: bool) -> void:
	await _table(guest)
	var bearer := await _open_offer(called)
	var receiver := _unit("Friend" if called == "Theirs" else "Other")
	await _t.main.radial_menu_controller.card_toggle_activation(bearer)
	await _t.runner.simulate_frames(10)
	assert_bool(_t.main._solo_target_mode.has("coordinate")) \
		.override_failure_message("the rings stay after undo").is_false()
	assert_int(_t.count("Coordinate: hand-off cancelled — activation undone")).is_equal(1)
	await SoloHarness.click_target(_t.main, receiver)
	await _t.runner.simulate_frames(10)
	assert_int(_t.main._solo_coordinate_hold_id).override_failure_message("a hand-off was booked after undo").is_zero()
	assert_bool(receiver.was_activated_via_coordinate()).is_false()
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "coordinate_activation").size()) \
		.override_failure_message("the partner was asked for a hand-off after undo").is_zero()


func test_host_undo_after_offer_removes_rings() -> void:
	await _undo_after_offer("Mine", false)


func test_guest_undo_after_offer_removes_rings() -> void:
	await _undo_after_offer("Theirs", true)
