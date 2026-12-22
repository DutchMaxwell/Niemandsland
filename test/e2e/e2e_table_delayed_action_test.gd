extends GdUnitTestSuite
## A pass hands over the turn, never spends the carrier and never starts an AI reply.

var t: SkirmishTable


func after_test() -> void:
	if t != null:
		t.teardown()


func _army(sys: String, side: int) -> GameUnit:
	var u := t.unit(sys, side, "Watch", 2, 1, -6, 0, {}, ["Delayed Action"])
	u.unit_properties["faction_folder"] = "treasure_hunters" if sys == "aofs" else "city_runners"
	t.unit(sys, 3 - side, "First", 1, 1, 6, 0)
	t.unit(sys, 3 - side, "Second", 1, 1, 10, 0)
	return u


func test_pass_before_first_attack(sys: String, side: int, test_parameters := [
		["gff", 1], ["aofs", 2]]) -> void:
	# Leave the controller unbuilt, as on a new table before either side has attacked.
	t = await SkirmishTable.boot(self, "")
	t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloHarness.turn_token(t.main, side)
	var u := _army(sys, side)
	assert_object(t.main.solo_controller).is_null()
	await t.main.solo_begin_pass(u)
	assert_str(t.main.hotseat_turn_refusal(3 - side)).is_empty()
	assert_bool(u.is_activated).is_false()
	assert_bool(SoloController.delayed_action_used_this_round(u, 1)).is_true()
	assert_int(t.count("Delayed Action: Watch passes the turn")).is_equal(1)
	SoloHarness.turn_token(t.main, side)
	await t.main.solo_begin_pass(u)
	assert_int(t.count("Delayed Action: Watch may not pass — it already passed")).is_equal(1)
	assert_str(t.main.hotseat_turn_refusal(side)).is_empty()


func test_manual_does_nothing_with_a_controller() -> void:
	t = await SkirmishTable.boot(self, "H")
	var u := _army("gff", 1)
	t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	await t.main.solo_begin_pass(u)
	assert_bool(SoloController.delayed_action_used_this_round(u, 1)).is_false()
	assert_int(t.count("Delayed Action:")).is_zero()


func test_guest_requests_host_checks_and_returns_stamp_and_turn() -> void:
	t = await SkirmishTable.boot(self, "O")
	var u := _army("aofs", 1)
	t.net.is_host = false
	await t.main.solo_begin_pass(u)
	assert_bool(SoloController.delayed_action_used_this_round(u, 1)).is_false()
	var requests := t.net.wire.filter(func(f): return f.t == "request_delayed_action" and f.to == 1)
	assert_int(requests.size()).is_equal(1)
	if requests.is_empty():
		return
	var request: Dictionary = requests.front().p
	t.net.is_host = true
	t.net.peer_to_slot[2] = 2
	t.net.command_received.emit("request_delayed_action", request, 2)
	t.net.peer_to_slot[2] = 1
	t.net.command_received.emit("request_delayed_action", request.merged({"round": 0}, true), 2)
	assert_bool(SoloController.delayed_action_used_this_round(u, 1)).is_false()
	t.net.command_received.emit("request_delayed_action", request, 2)
	assert_str(t.main.hotseat_turn_refusal(2)).is_empty()
	assert_bool(SoloController.delayed_action_used_this_round(u, 1)).is_true()
	assert_int(t.count("Delayed Action: Watch passes the turn")).is_equal(1)
	t.net.is_host = false
	u.unit_properties.erase(SoloController.DELAYED_ACTION_STAMP)
	SoloHarness.turn_token(t.main, 1)
	for frame in t.net.wire:
		if frame.t == "rpc" and frame.p.m in ["sync_unit_property", "sync_turn_state"]:
			t.net.callv(frame.p.m, frame.p.a)
	assert_str(t.main.hotseat_turn_refusal(2)).is_empty()
	assert_bool(SoloController.delayed_action_used_this_round(u, 1)).is_true()
	assert_bool(u.is_activated).is_false()


func test_pass_counts_passengers_on_either_side(side: int, own_cargo: bool, test_parameters := [
		[1, false], [2, false], [1, true], [2, true]]) -> void:
	t = await SkirmishTable.boot(self, "H")
	SoloHarness.turn_token(t.main, side)
	var u := t.unit("gff", side, "Watch", 2, 1, -6, 0, {}, ["Delayed Action", "Transport(6)"])
	u.unit_properties["faction_folder"] = "city_runners"
	var ride := t.unit("gff", 3 - side, "Ride", 1, 1, 6, 0, {}, ["Transport(6)"])
	var cargo := t.unit("gff", 3 - side, "Riders", 1, 1, 6, 1)
	if not own_cargo:
		cargo.unit_properties["embarked_in"] = ride.unit_id
	if own_cargo:
		var friends := t.unit("gff", side, "Friends", 1, 1, -6, 1)
		friends.unit_properties["embarked_in"] = u.unit_id
	await t.main.solo_begin_pass(u)
	assert_bool(SoloController.delayed_action_used_this_round(u, 1)).is_equal(not own_cargo)
	assert_str(t.main.hotseat_turn_refusal(side if own_cargo else 3 - side)).is_empty()
	if not own_cargo:
		assert_int(t.count("Delayed Action: Watch passes the turn — the opponent has 2 units left to activate, you have 1")).is_equal(1)
