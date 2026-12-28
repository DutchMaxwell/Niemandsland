extends GdUnitTestSuite
## Plan 3.0 (Q6): online Automatic needs BOTH players. One proposes (`propose_rules_automation`), the
## other confirms (`confirm_rules_automation`) — only then do both apply Automatic with the line
## "Rules automation: Automatic (agreed by P1 and P2)". A decline, or a 30 s silence, stays Manual with
## one plain line. Manual stays unilateral and immediate (maintainer A1). A bare Automatic value on the
## wire is still ignored (step 1.4): the agreement is the only door.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const MANUAL := RulesAutomation.Level.MANUAL
const AUTOMATIC := RulesAutomation.Level.AUTOMATIC


## Real NetworkManager, transport swapped out: records the commands this client sends.
class FakeNet extends "res://scripts/network_manager.gd":
	var active: bool = true
	var cmds: Array = []
	func is_multiplayer_active() -> bool:
		return active
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		cmds.append({"t": type, "p": payload, "to": target_peer})
		return true
	func is_server() -> bool:
		return true
	func get_my_peer_id() -> int:
		return 1
	func seed_host_identity() -> void:
		pass
	# The real one asks the scene tree's `multiplayer`, which an off-tree fake does not have (null).
	func set_host_name(player_name: String) -> void:
		player_names[get_my_peer_id()] = player_name

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _fake: FakeNet


func before_test() -> void:
	CoreActivation.offer_override = 1   # M-3: this suite tests the offered solo / Automatic flow, not the core
	RulesAutomation.ui_enabled_override = true
	# A named host, as on a machine with a saved player name: every machine runs the name-registration path.
	ProjectSettings.set_setting("niemandsland/player_name", "Ada")
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_fake = auto_free(FakeNet.new())
	_fake.army_manager = _main.opr_army_manager
	_fake.player_names[2] = "Bea"
	_main.network_manager = _fake


func after_test() -> void:
	ProjectSettings.set_setting("niemandsland/player_name", "")
	CoreActivation.offer_override = -1
	RulesAutomation.ui_enabled_override = false
	RulesAutomation.ui_disabled_override = false
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_fake = null


func _cmds(type: String) -> int:
	var n := 0
	for c in _fake.cmds:
		if str((c as Dictionary)["t"]) == type:
			n += 1
	return n


## The number of the newest proposal this table has sent.
func _asked() -> int:
	return int(_fake.cmds.filter(func(c: Dictionary) -> bool: return c["t"] == "propose_rules_automation").back()["p"].get("id", 0))


func _lines(needle: String) -> int:
	var n := 0
	for e in _main.battle_log.entries():
		if str((e as Dictionary)["text"]).contains(needle):
			n += 1
	return n


func test_automatic_needs_the_second_peers_confirm() -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	_main._on_network_command("sync_rules_automation", {"level": AUTOMATIC}, 2)
	assert_int(_main.opr_army_manager.rules_automation).is_equal(MANUAL)
	# A confirm that answers no proposal of ours is a bare Automatic on the wire too: ignored.
	_main._on_network_command("confirm_rules_automation", {}, 2)
	assert_int(_main.opr_army_manager.rules_automation).is_equal(MANUAL)
	# Only our own proposal, answered by the peer's confirm, turns Automatic on.
	assert_bool(_main.propose_rules_automation()).is_true()
	_main._on_network_command("confirm_rules_automation", {"id": _asked()}, 2)
	assert_int(_main.opr_army_manager.rules_automation).is_equal(AUTOMATIC)
	assert_bool(_main._rules_proposal_pending).is_false()
	assert_int(_lines("Rules automation: Automatic (agreed by P1 and P2)")).is_equal(1)


## The first proposal ran out and a second one is open when the answer to the first one arrives: the second stays open. A
## late Yes has switched the other table already, so that table is told to go back. The answer to the second counts, once.
func test_an_answer_counts_for_its_own_proposal(late: String, test_parameters := [["confirm"], ["decline"]]) -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	assert_bool(_main.propose_rules_automation()).is_true()
	var first := _asked()
	ReplacedTable.rules_proposal_runs_out(_main)
	assert_bool(_main.propose_rules_automation()).is_true()
	_fake.cmds.clear()
	RoundHarness.network_command(_main, "%s_rules_automation" % late, {"id": first}, 2)
	assert_int(_main.opr_army_manager.rules_automation).override_failure_message("a late answer switched the rules on").is_equal(MANUAL)
	assert_bool(ReplacedTable.rules_proposal_pending(_main)).override_failure_message("a late answer closed the open proposal").is_true()
	assert_int(_lines("did not agree")).is_zero()
	assert_array(_fake.cmds).is_equal([{"t": "sync_rules_automation", "p": {"level": MANUAL, "yes": first}, "to": 2}] if late == "confirm" else [])
	for copy in 2:
		RoundHarness.network_command(_main, "confirm_rules_automation", {"id": first + 1}, 2)
	assert_int(_main.opr_army_manager.rules_automation).is_equal(AUTOMATIC)
	assert_int(_lines("Rules automation: Automatic (agreed by P1 and P2)")).is_equal(1)


## This table's Yes came too late, so the other one sends it back to Manual. When that arrives after this table has agreed to
## the next proposal, both have switched and it changes nothing; before, and when nothing else was asked, it counts. A player's
## own switch to Manual always counts.
func test_a_late_yes_is_taken_back_and_no_newer_one(case: String, level: int, test_parameters := [["alone", MANUAL],
		["the next card is open", MANUAL], ["agreed again", AUTOMATIC], ["agreed again, then switched off", MANUAL]]) -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	RoundHarness.network_command(_main, "propose_rules_automation", {"id": 1}, 2)
	await _agree()
	assert_int(_main.opr_army_manager.rules_automation).is_equal(AUTOMATIC)
	if case != "alone":
		RoundHarness.network_command(_main, "propose_rules_automation", {"id": 2}, 2)
	if case.begins_with("agreed again"):
		await _agree()
	RoundHarness.network_command(_main, "sync_rules_automation", {"level": MANUAL, "yes": 1}, 2)
	if case.ends_with("switched off"):
		RoundHarness.network_command(_main, "sync_rules_automation", {"level": MANUAL}, 2)
	assert_int(_main.opr_army_manager.rules_automation).override_failure_message(case).is_equal(level)
	if case == "the next card is open":
		await _agree()
		assert_int(_main.opr_army_manager.rules_automation).override_failure_message("the Yes to the next one").is_equal(AUTOMATIC)


## The player presses Agree on the open card.
func _agree() -> void:
	var cards: Array = _main.get_children().filter(func(n: Node) -> bool: return n is PromptCard and n.title == "Turn on automatic rules?" \
			and not n.is_queued_for_deletion())
	assert_int(cards.size()).is_equal(1)
	(cards[0] as PromptCard).ok_button.pressed.emit()
	await _runner.simulate_frames(2)


## Asked again while the card is still open: one card, and its answer names the newer proposal and goes to who asked.
func test_the_answer_names_the_newest_proposal() -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	for id: int in [4, 5]:
		RoundHarness.network_command(_main, "propose_rules_automation", {"id": id}, 2)
	await _agree()
	assert_array(_fake.cmds.filter(func(c: Dictionary) -> bool: return c["t"] == "confirm_rules_automation")) \
		.is_equal([{"t": "confirm_rules_automation", "p": {"id": 5}, "to": 2}])


## Another player asks while the card is open: the card names that player from then on, and the answer goes there with that
## proposal's number.
func test_a_second_player_who_asks_takes_the_card_over() -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	_fake.player_names = {2: "Ann", 3: "Ben"}
	RoundHarness.network_command(_main, "propose_rules_automation", {"id": 2}, 2)
	await _runner.simulate_frames(2)
	RoundHarness.network_command(_main, "propose_rules_automation", {"id": 1}, 3)
	await _runner.simulate_frames(2)
	var asks: Array = _main.find_children("*", "Label", true, false).filter(func(l: Label) -> bool:
		return l.text.contains("asks to turn Rules automation on") and l.is_visible_in_tree()).map(func(l: Label) -> String: return l.text.left(3))
	assert_array(asks).is_equal(["Ben"])
	await _agree()
	assert_array(_fake.cmds.filter(func(c: Dictionary) -> bool: return c["t"] == "confirm_rules_automation")) \
		.is_equal([{"t": "confirm_rules_automation", "p": {"id": 1}, "to": 3}])


func test_a_guest_can_propose_and_the_chip_shows_it_is_waiting() -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	assert_bool(_main.propose_rules_automation()).is_true()
	assert_int(_cmds("propose_rules_automation")).is_equal(1)
	assert_bool(_main._rules_proposal_pending).is_true()
	_main._update_rules_chip()
	if _main._rules_chip != null:
		assert_bool(_main._rules_chip.text.to_lower().contains("other player")).is_true()


func test_a_peers_automatic_proposal_asks_the_player() -> void:
	_main._on_rules_proposal(2)
	assert_int(_cmds("decline_rules_automation")).is_equal(0)
	assert_object(_main._rules_agreement_card).is_not_null()


func test_accepting_a_proposal_applies_logs_and_confirms_back() -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	_main._on_rules_agreement_response(true, 2)
	assert_int(_main.opr_army_manager.rules_automation).is_equal(AUTOMATIC)
	assert_int(_lines("Rules automation: Automatic (agreed by P1 and P2)")).is_equal(1)
	assert_int(_cmds("confirm_rules_automation")).is_equal(1)


func test_declining_a_proposal_stays_manual() -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	_main._on_rules_agreement_response(false, 2)
	assert_int(_main.opr_army_manager.rules_automation).is_equal(MANUAL)
	assert_int(_lines("did not agree")).is_equal(1)
	assert_int(_cmds("decline_rules_automation")).is_equal(1)


func test_manual_is_unilateral_and_immediate() -> void:
	_main.opr_army_manager.rules_automation = AUTOMATIC
	_main._on_network_command("sync_rules_automation", {"level": MANUAL}, 2)
	assert_int(_main.opr_army_manager.rules_automation).is_equal(MANUAL)


func test_waiting_state_reverts_on_timeout() -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	_main.propose_rules_automation()
	assert_bool(_main._rules_proposal_pending).is_true()
	_main._on_rules_agreement_timeout()
	assert_bool(_main._rules_proposal_pending).is_false()
	assert_int(_main.opr_army_manager.rules_automation).is_equal(MANUAL)
	assert_int(_lines("did not confirm, rules stay manual")).is_equal(1)
	_main._update_rules_chip()
	if _main._rules_chip != null:
		assert_bool(_main._rules_chip.text.to_lower().contains("other player")).is_false()


func test_the_start_question_is_due_once_per_online_room_without_an_ai_seat() -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	_main.solo_ai_slots = {}
	assert_bool(_main._rules_start_question_due()).is_false()   # nobody else in the room could agree
	_fake.connected_peers.append(2)
	assert_bool(_main._rules_start_question_due()).is_true()
	_main.solo_ai_slots = {2: true}
	assert_bool(_main._rules_start_question_due()).is_false()   # an AI seat: automation is locked on
	_main.solo_ai_slots = {}
	_fake.active = false
	assert_bool(_main._rules_start_question_due()).is_false()   # a local table
	_fake.active = true
	_main._rules_start_asked = true
	assert_bool(_main._rules_start_question_due()).is_false()   # asked once in this room


func test_the_start_question_keeps_the_invite_player_list_readable() -> void:
	_main.opr_army_manager.rules_automation = MANUAL
	_main.solo_ai_slots = {}
	_fake.is_host = true
	_fake.connected_peers.append(2)
	_fake.peer_to_slot[2] = 2
	var invite: Control = (load("res://scripts/hud/invite_card.gd") as GDScript).new()
	_main.get_node("UI").add_child(invite)
	invite.call("setup", _main)
	invite.call("open", "ABC123", "Multiplayer is manual play.")
	await _runner.simulate_frames(4)
	SoloHarness.ask_rules_start_question(_main)
	await _runner.simulate_frames(4)
	var prompt: PromptCard = null
	for child in _main.get_children():
		if child is PromptCard and (child as PromptCard).title == "Play with rules automation?":
			prompt = child as PromptCard
	assert_object(prompt).override_failure_message("no rules automation prompt").is_not_null()
	if prompt == null:
		return
	var prompt_rect := (prompt.find_child("Card", true, false) as Control).get_global_rect()
	var rows := invite.find_children("Player*", "PanelContainer", true, false)
	assert_int(rows.size()).is_greater_equal(2)
	for row in rows:
		var row_rect := (row as Control).get_global_rect()
		assert_bool(prompt_rect.intersects(row_rect)) \
			.override_failure_message("the prompt covers a player row: %s vs %s" % [prompt_rect, row_rect]) \
			.is_false()


func test_the_start_question_is_due_again_after_recreating_a_room() -> void:
	# Room A: the start question was shown → _rules_start_asked is true.
	_main.opr_army_manager.rules_automation = MANUAL
	_main.solo_ai_slots = {}
	_main._rules_start_asked = true                # what _ask_rules_start_question sets
	assert_bool(_main._rules_start_question_due()).is_false()   # asked in room A
	# Room B: _on_internet_room_ready must reset the flag.
	# FakeNet now provides is_server() and get_my_peer_id() so this runs headless. The named host (before_test)
	# registers its name with the room.
	_main._on_internet_room_ready("NEW")
	assert_str(str(_fake.player_names.get(1, ""))).is_equal("Ada")
	_fake.connected_peers.append(2)
	assert_bool(_main._rules_start_question_due()).is_true()    # room B with its second player — question is due again
