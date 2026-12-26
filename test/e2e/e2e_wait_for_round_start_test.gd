extends GdUnitTestSuite
## Leave a real recovery die in the tray while trying the card and Next Round.

const ReserveFacade := preload("res://test/support/reserve_facade.gd")
const RedeployFacade := preload("res://test/support/redeploy_facade.gd")
const WAIT := "Wait for the round to start."

var t: SkirmishTable


func after_test() -> void:
	if t != null:
		t.teardown()
		t = null


func _board(seat: String) -> GameUnit:
	t = await SkirmishTable.boot(self, seat)
	var recovery := t.unit("gf", 1, "Brothers", 1, 3, 0, 0, {}, ["Battleborn"])
	recovery.is_shaken = true
	t.unit("gf", 2, "Rivals", 1, 3, 10, 0)
	return t.unit("gf", 1, "Scout", 1, 3, -4, 0)


func _closed(u: GameUnit) -> void:
	assert_bool(await t.start(u)).is_false()
	assert_int(t.count(WAIT)).is_equal(1)
	if CoreActivation.session_open(u.unit_id):
		t.main.radial_menu_controller.card_cancel_activation(u)


func test_recovery_holds_both_buttons(
	seat: String,
	path: String,
	test_parameters := [["H", "auto"], ["O", "auto"], ["H", "load"], ["H", "end"]]
) -> void:
	var u := await _board(seat)
	SoloHarness.instant(t.main, false)
	var rolls := []
	t.main.dice_roller_control.roll_started.connect(func() -> void: rolls.append(1))
	t.main.opr_army_manager.current_round = 2
	ReserveFacade.start_round(t.main, 1)
	assert_array(rolls).has_size(1)
	if seat == "O":
		assert_array(_turns()).is_equal([0])
	await _closed(u)
	SoloHarness.instant(t.main)
	await ReserveFacade.next_round(t.main)
	assert_int(t.count(WAIT)).is_equal(2)
	assert_int(t.main.opr_army_manager.current_round).is_equal(2)
	if path == "load":
		RedeployFacade.load_replaces_table(t.main)
		assert_str(t.main.hotseat_turn_refusal(1)).is_empty()
	if path == "end":
		RoundHarness.set_game_finished(t.main, true)
	t.main.dice_roller_control.roll_finnished.emit(6)
	assert_bool(await t.start(u)).is_equal(path != "end")
	if path != "end":
		t.main.radial_menu_controller.card_cancel_activation(u)


func test_guest_waits_for_the_opening_side(
	disconnect: bool, test_parameters := [[true], [false]]
) -> void:
	var u := await _board("O")
	t.net.is_host = false
	t.net.remote_round_advanced.emit()
	t.net.turn_state_received.emit(0)
	await _closed(u)
	if disconnect:
		t.net.active = false
		RoundHarness.network_disconnected(t.main)
	else:
		t.net.turn_state_received.emit(1)
	assert_bool(await t.start(u)).is_true()
	t.main.radial_menu_controller.card_cancel_activation(u)


func _turns() -> Array:
	var result := []
	for frame in t.net.wire:
		if frame.t == "rpc" and frame.p.m == "sync_turn_state":
			result.append(frame.p.a[0])
	return result


func test_no_eligible_unit_still_releases_the_guest() -> void:
	t = await SkirmishTable.boot(self, "O")
	await t.main.hotseat_record_activation(1)
	assert_array(_turns()).is_equal([0, 1])


func test_guest_opens_when_host_acted_last() -> void:
	t = await SkirmishTable.boot(self, "O")
	for side in [1, 2]:
		var unit := t.unit("gf", side, "Squad", 1, 3, 10 * side, 0)
		unit.take_activation(true, t.main.opr_army_manager.current_round)
	await t.main.hotseat_record_activation(1)
	assert_array(_turns()).is_equal([0, 2])
	assert_str(t.main.hotseat_turn_refusal(2)).is_empty()


func test_next_round_waits_and_sends_the_opener(
	seat: String, test_parameters := [["O"], ["H"]]
) -> void:
	var u := await _board(seat)
	SoloHarness.instant(t.main, false)
	var rolls := []
	t.main.dice_roller_control.roll_started.connect(func() -> void: rolls.append(1))
	ReserveFacade.next_round(t.main)
	assert_array(rolls).has_size(1)
	if seat == "O":
		assert_array(_turns()).is_equal([0])
	await _closed(u)
	SoloHarness.instant(t.main)
	await ReserveFacade.next_round(t.main)
	assert_int(t.count(WAIT)).is_equal(2)
	assert_int(t.main.opr_army_manager.current_round).is_equal(2)
	t.main.dice_roller_control.roll_finnished.emit(6)
	if seat == "O":
		assert_array(_turns()).is_equal([0, 1])
	assert_bool(await t.start(u)).is_true()
	t.main.radial_menu_controller.card_cancel_activation(u)


func test_solo_waits_for_recovery_after_advancing_or_loading(
	resume: bool,
	online: bool,
	interrupt: String,
	test_parameters := [
		[false, false, ""],
		[true, false, ""],
		[true, true, ""],
		[false, false, "load"],
		[true, true, "disconnect"]
	]
) -> void:
	var u := await _board("O" if online else "S")
	if online:
		SoloHarness.start(t.main, [3], 1)
	RoundHarness.set_ai_took_last(t.main, true)
	SoloHarness.instant(t.main, false)
	var rolls := []
	t.main.dice_roller_control.roll_started.connect(func() -> void: rolls.append(1))
	if resume:
		t.main.opr_army_manager.current_round = 2
		t.main.opr_army_manager.rule_state["pending_round_start"] = 2
		SoloHarness.finish_load(t.main)
	else:
		ReserveFacade.next_round(t.main)
	assert_array(rolls).has_size(1)
	if online:
		assert_array(_turns()).is_equal([0])
		assert_int(RoundHarness.hotseat_side_on_turn(t.main)).is_equal(0)
	if interrupt == "disconnect":
		t.net.active = false
		t.net.is_host = false
		RoundHarness.network_disconnected(t.main)
	await _closed(u)
	SoloHarness.instant(t.main)
	await ReserveFacade.next_round(t.main)
	assert_int(t.count(WAIT)).is_equal(2)
	assert_int(t.main.opr_army_manager.current_round).is_equal(2)
	if interrupt == "load":
		RedeployFacade.load_replaces_table(t.main)
		assert_str(t.main.hotseat_turn_refusal(1)).is_empty()
	t.main.dice_roller_control.roll_finnished.emit(6)
	if online and interrupt.is_empty():
		assert_array(_turns()).is_equal([0, 1])
	assert_bool(await t.start(u)).is_true()
	t.main.radial_menu_controller.card_cancel_activation(u)


func test_guest_of_a_coop_game_waits_for_the_host(
	resume: bool,
	disconnect: bool,
	test_parameters := [[false, true], [false, false], [true, false]]
) -> void:
	var u := await _board("O")
	SoloHarness.start(t.main, [3], 1)
	t.net.is_host = false
	if resume:
		t.net.sync_turn_state(0)
	else:
		t.net.sync_round_advance(true)
	await _closed(u)
	if disconnect:
		t.net.active = false
		RoundHarness.network_disconnected(t.main)
	else:
		t.net.sync_turn_state(0 if resume else 1, 0, true)
	assert_bool(await t.start(u)).is_true()
	t.main.radial_menu_controller.card_cancel_activation(u)
