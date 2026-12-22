extends GdUnitTestSuite
## Online the other seat can move the round on while a question of the ending round is still open. The question belongs to
## that round: its card closes as declined, and the End that waited for the answer books nothing in the new round.

const ROUND := 2

var t: SkirmishTable
var bearer: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()


func _setup(host: bool) -> void:
	t = await SkirmishTable.boot(self, "O")
	SoloHarness.instant(t.main, false)
	t.net.is_host = host
	t.net.peer_to_slot[2] = 2
	t.main.opr_army_manager.current_round = ROUND
	bearer = t.unit("gff", 1, "Leader", 1, 1, -6, 0, {}, ["Ambush Re-Deployment"])
	t.unit("gff", 1, "Scout", 1, 1, -2, 5)
	t.unit("gff", 2, "Enemy", 1, 1, 12, 0)
	t.unit("gff", 2, "Rearguard", 1, 1, 12, 6)


func _card() -> PromptCard:
	for c in t.main.get_children():
		if c is PromptCard and not c.is_queued_for_deletion():
			return c
	return null


func test_the_round_ends_under_an_open_withdrawal_card(host: bool, clicked: bool, test_parameters := [
		[true, false], [false, false], [true, true]]) -> void:
	await _setup(host)
	var ended := [0]
	t.main.radial_menu_controller.unit_activated.connect(func(_gu: GameUnit) -> void: ended[0] += 1)
	await t.start(bearer)
	t.end(bearer)
	await t.runner.simulate_frames(4)
	assert_object(_card()).override_failure_message("the owner is asked").is_not_null()
	t.net.wire.clear()
	if clicked:   # "Withdraw" is pressed, the card is still closing when the round moves on
		_card().resolve(true)
	if host:
		t.net.command_received.emit("request_next_round", {}, 2)   # the guest presses Next Round
	else:
		t.net.sync_round_advance()   # the host pressed it
	await t.runner.simulate_frames(6)
	assert_int(t.main.opr_army_manager.current_round).is_equal(ROUND + 1)
	assert_object(_card()).override_failure_message("the card of the last round still stands").is_null()
	if _card() != null:   # what the player would click next
		_card().resolve(true)
		await t.runner.simulate_frames(6)
	assert_bool(SoloController.unit_in_reserve(bearer)).override_failure_message("a late yes withdraws in the new round").is_false()
	assert_bool(bearer.is_activated).is_false()
	assert_int(t.count("Ambush Re-Deployment: Leader stays on the table — its once-per-game use is still open")).is_equal(1)
	assert_int(ended[0]).override_failure_message("the old End reaches the new round").is_zero()
	assert_str(t.main.hotseat_turn_refusal(1)).override_failure_message("the turn moved on although nobody acted").is_empty()
	assert_bool(t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_unit_activation")) \
		.override_failure_message("the old End is sent to the other table").is_false()
	assert_bool(await t.start(bearer)).override_failure_message("the unit acts in the new round").is_true()
