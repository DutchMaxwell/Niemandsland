extends GdUnitTestSuite
## Online both players may press Next Round for the same round: one of them still has the confirm card open, or the guest's
## request is on its way while the host moves on. The room goes on by ONE round; the late press counts for the round it was
## asked in and is not carried into the next one.

const ROUND := 2

var t: SkirmishTable


func after_test() -> void:
	if t != null:
		t.teardown()


func _setup(host: bool) -> void:
	t = await SkirmishTable.boot(self, "O")
	t.net.is_host = host
	t.net.peer_to_slot[1] = 1 if host else 2
	t.net.peer_to_slot[2] = 2
	t.net.human_slots = [2]
	t.main.opr_army_manager.current_round = ROUND
	t.unit("gff", 1, "Leader", 1, 3, -6, 0)
	t.unit("gff", 2, "Enemy", 1, 3, 8, 0)


func _requests() -> Array:
	return t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_next_round")


func _confirm_card() -> PromptCard:
	t.main.next_round_btn.pressed.emit()
	await t.runner.simulate_frames(2)
	return SoloHarness.action_confirm(t.main)


func test_the_guests_card_is_confirmed_after_the_host_moved_on() -> void:
	await _setup(false)
	var card := await _confirm_card()
	t.net.sync_round_advance()   # the host pressed it meanwhile
	await t.runner.simulate_frames(6)
	if is_instance_valid(card):
		card.resolve(true)
	await t.runner.simulate_frames(6)
	assert_int(t.main.opr_army_manager.current_round).is_equal(ROUND + 1)
	assert_array(_requests()).override_failure_message("the guest asks for another round").is_empty()


func test_the_hosts_card_is_confirmed_after_the_guests_request() -> void:
	await _setup(true)
	var card := await _confirm_card()
	t.net.command_received.emit("request_next_round", {"round": ROUND}, 2)
	await t.runner.simulate_frames(10)
	if is_instance_valid(card):
		card.resolve(true)
	await t.runner.simulate_frames(10)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the room went on by two rounds").is_equal(ROUND + 1)


func test_the_guests_request_arrives_after_the_host_moved_on() -> void:
	await _setup(true)
	(await _confirm_card()).resolve(true)
	await t.runner.simulate_frames(10)
	assert_int(t.main.opr_army_manager.current_round).is_equal(ROUND + 1)
	t.net.command_received.emit("request_next_round", {"round": ROUND}, 2)   # pressed in the old round
	await t.runner.simulate_frames(10)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the room went on by two rounds").is_equal(ROUND + 1)
	t.net.command_received.emit("request_next_round", {"round": ROUND + 1}, 2)   # pressed in this one
	await t.runner.simulate_frames(10)
	assert_int(t.main.opr_army_manager.current_round).is_equal(ROUND + 2)


func test_a_guests_press_names_its_round() -> void:
	await _setup(false)
	(await _confirm_card()).resolve(true)
	await t.runner.simulate_frames(6)
	assert_array(_requests().map(func(f: Dictionary) -> Variant: return f.p)).is_equal([{"round": ROUND}])
